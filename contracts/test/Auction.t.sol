// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import { Test } from "forge-std/Test.sol";
import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { IERC721 } from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { NFT } from "../NFT.sol";
import { Auction } from "../Auction.sol";
import { PriceOracle } from "../PriceOracle.sol";
import { MockAggregatorV3 } from "../mocks/MockAggregatorV3.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/**
 * @title AuctionTest
 * @notice Auction 合约的 Solidity 单元测试
 *
 * 测试覆盖：
 * - 拍卖创建（ETH 和 ERC20）
 * - ETH 出价
 * - ERC20 出价
 * - 拍卖结束（有/无出价）
 * - 拍卖取消
 * - 退款提取
 * - 平台手续费
 * - 权限控制
 * - 边界条件和错误处理
 */
contract AuctionTest is Test {
    // 合约实例
    NFT public nft;
    Auction public auction;
    PriceOracle public oracle;
    MockERC20 public usdc;
    MockAggregatorV3 public ethFeed;
    MockAggregatorV3 public usdcFeed;

    // 参与角色
    address public owner;
    address public seller;
    address public bidder1;
    address public bidder2;
    address public feeRecipient;

    // ETH 用 address(0) 表示
    address public constant ETH_ADDRESS = address(0);

    function setUp() public {
        // 创建角色
        owner = makeAddr("owner");
        seller = makeAddr("seller");
        bidder1 = makeAddr("bidder1");
        bidder2 = makeAddr("bidder2");
        feeRecipient = makeAddr("feeRecipient");

        // ===== 1. 部署 Mock ERC20（模拟 USDC）—— 需要在 PriceOracle 注册前部署 =====
        usdc = new MockERC20("USD Coin", "USDC", 6);

        // ===== 2. 部署 PriceOracle =====
        ethFeed = new MockAggregatorV3(8, 3000_00000000); // $3,000/ETH
        usdcFeed = new MockAggregatorV3(8, 1_00000000); // $1.00/USDC
        vm.prank(owner);
        oracle = new PriceOracle();

        vm.startPrank(owner);
        oracle.setPriceFeed(ETH_ADDRESS, address(ethFeed), 1 hours);
        oracle.setPriceFeed(address(usdc), address(usdcFeed), 24 hours);
        vm.stopPrank();

        // ===== 3. 部署 NFT（通过 UUPS 代理） =====
        NFT nftImpl = new NFT();
        bytes memory nftInitData = abi.encodeWithSelector(NFT.initialize.selector, "MyNFT", "MNFT", "https://metadata.io/nft/", owner);
        vm.prank(owner);
        ERC1967Proxy nftProxy = new ERC1967Proxy(address(nftImpl), nftInitData);
        nft = NFT(address(nftProxy));

        // ===== 4. 部署 Auction（通过 UUPS 代理） =====
        Auction auctionImpl = new Auction();
        bytes memory auctionInitData =
            abi.encodeWithSelector(Auction.initialize.selector, address(oracle), feeRecipient, owner);
        vm.prank(owner);
        ERC1967Proxy auctionProxy = new ERC1967Proxy(address(auctionImpl), auctionInitData);
        auction = Auction(address(auctionProxy));

        // ===== 5. 给测试账户提供资金 =====
        vm.deal(seller, 10 ether);
        vm.deal(bidder1, 100 ether);
        vm.deal(bidder2, 100 ether);

        // 给 bidder 铸造 USDC
        usdc.mint(bidder1, 10000_000000); // $10,000 USDC
        usdc.mint(bidder2, 10000_000000); // $10,000 USDC

        // ===== 6. 为 seller Mint NFT =====
        vm.prank(owner);
        nft.safeMint(seller); // tokenId = 1
    }

    // ==================== 辅助函数 ====================

    /// @dev 创建 ETH 拍卖的辅助函数
    function _createEthAuction() internal returns (uint256) {
        vm.prank(seller);
        nft.approve(address(auction), 1);

        vm.prank(seller);
        uint256 id = auction.createAuction(address(nft), 1, 0.1 ether, 1 days, Auction.PaymentToken.ETH, address(0));

        return id;
    }

    /// @dev 创建 ERC20 拍卖的辅助函数
    function _createErc20Auction() internal returns (uint256) {
        vm.prank(seller);
        nft.approve(address(auction), 1);

        vm.prank(seller);
        uint256 id = auction.createAuction(address(nft), 1, 100_000000, 1 days, Auction.PaymentToken.ERC20, address(usdc));

        return id;
    }

    // ==================== 初始化测试 ====================

    function test_Initialization() public view {
        assertEq(auction.owner(), owner);
        assertEq(auction.priceOracle(), address(oracle));
        assertEq(auction.feeRecipient(), feeRecipient);
        assertEq(auction.platformFeeBps(), 250); // 2.5%
        assertEq(auction.nextAuctionId(), 1);
    }

    // ==================== 创建拍卖测试 ====================

    function test_CreateAuction_ETH() public {
        vm.startPrank(seller);
        nft.approve(address(auction), 1);

        uint256 auctionId = auction.createAuction(address(nft), 1, 0.1 ether, 1 days, Auction.PaymentToken.ETH, address(0));
        vm.stopPrank();

        assertEq(auctionId, 1);

        Auction.AuctionDetail memory detail = auction.getAuction(1);
        assertEq(detail.seller, seller);
        assertEq(detail.nftContract, address(nft));
        assertEq(detail.tokenId, 1);
        assertEq(detail.minBid, 0.1 ether);
        assertEq(uint256(detail.paymentToken), uint256(Auction.PaymentToken.ETH));
        assertEq(uint256(detail.status), uint256(Auction.AuctionStatus.ACTIVE));

        // NFT 应该已转移给拍卖合约
        assertEq(nft.ownerOf(1), address(auction));
    }

    function test_CreateAuction_ERC20() public {
        vm.startPrank(seller);
        nft.approve(address(auction), 1);

        uint256 auctionId = auction.createAuction(address(nft), 1, 100_000000, 1 days, Auction.PaymentToken.ERC20, address(usdc));
        vm.stopPrank();

        Auction.AuctionDetail memory detail = auction.getAuction(auctionId);
        assertEq(uint256(detail.paymentToken), uint256(Auction.PaymentToken.ERC20));
        assertEq(detail.erc20Token, address(usdc));
        assertEq(detail.minBid, 100_000000);
        assertEq(nft.ownerOf(1), address(auction));
    }

    function test_CreateAuction_EmitsEvent() public {
        vm.startPrank(seller);
        nft.approve(address(auction), 1);

        uint256 expectedEndTime = block.timestamp + 1 days;
        vm.expectEmit(true, true, false, true);
        emit Auction.AuctionCreated(1, seller, address(nft), 1, 0.1 ether, expectedEndTime, Auction.PaymentToken.ETH, address(0));
        auction.createAuction(address(nft), 1, 0.1 ether, 1 days, Auction.PaymentToken.ETH, address(0));
        vm.stopPrank();
    }

    // ==================== 创建拍卖错误测试 ====================

    function test_Revert_CreateAuction_ZeroNFT() public {
        vm.prank(seller);
        vm.expectRevert("Auction: zero NFT address");
        auction.createAuction(address(0), 1, 0.1 ether, 1 days, Auction.PaymentToken.ETH, address(0));
    }

    function test_Revert_CreateAuction_ZeroMinBid() public {
        vm.prank(seller);
        vm.expectRevert("Auction: minBid must be > 0");
        auction.createAuction(address(nft), 1, 0, 1 days, Auction.PaymentToken.ETH, address(0));
    }

    function test_Revert_CreateAuction_InvalidDuration() public {
        // 太短
        vm.prank(seller);
        vm.expectRevert("Auction: invalid duration");
        auction.createAuction(address(nft), 1, 0.1 ether, 30 seconds, Auction.PaymentToken.ETH, address(0));

        // 太长
        vm.prank(seller);
        vm.expectRevert("Auction: invalid duration");
        auction.createAuction(address(nft), 1, 0.1 ether, 31 days, Auction.PaymentToken.ETH, address(0));
    }

    function test_Revert_CreateAuction_ERC20WithoutToken() public {
        vm.prank(seller);
        vm.expectRevert("Auction: must specify ERC20 token");
        auction.createAuction(address(nft), 1, 100, 1 days, Auction.PaymentToken.ERC20, address(0));
    }

    function test_Revert_CreateAuction_WithoutApproval() public {
        vm.prank(seller);
        vm.expectRevert();
        auction.createAuction(address(nft), 1, 0.1 ether, 1 days, Auction.PaymentToken.ETH, address(0));
    }

    // ==================== ETH 出价测试 ====================

    function test_Bid_ETH() public {
        uint256 auctionId = _createEthAuction();

        vm.prank(bidder1);
        auction.bid{ value: 0.5 ether }(auctionId);

        Auction.AuctionDetail memory detail = auction.getAuction(auctionId);
        assertEq(detail.highestBidder, bidder1);
        assertEq(detail.highestBid, 0.5 ether);
    }

    function test_Bid_ETH_Multiple() public {
        uint256 auctionId = _createEthAuction();

        // bidder1 出价 0.5 ETH
        vm.prank(bidder1);
        auction.bid{ value: 0.5 ether }(auctionId);

        // bidder2 出价 1 ETH（应该超过 bidder1）
        vm.prank(bidder2);
        auction.bid{ value: 1 ether }(auctionId);

        Auction.AuctionDetail memory detail = auction.getAuction(auctionId);
        assertEq(detail.highestBidder, bidder2);
        assertEq(detail.highestBid, 1 ether);

        // bidder1 应该有 0.5 ETH 的待提取退款
        assertEq(auction.pendingReturns(bidder1, auctionId), 0.5 ether);
    }

    function test_Bid_ETH_EmitsEvent() public {
        uint256 auctionId = _createEthAuction();

        vm.prank(bidder1);
        vm.expectEmit(true, true, false, true);
        emit Auction.BidPlaced(auctionId, bidder1, 0.5 ether, Auction.PaymentToken.ETH);
        auction.bid{ value: 0.5 ether }(auctionId);
    }

    // ==================== ETH 出价错误测试 ====================

    function test_Revert_Bid_AuctionNotActive() public {
        uint256 auctionId = _createEthAuction();

        // 结束拍卖（无出价），之后拍卖状态不再是 ACTIVE
        vm.warp(block.timestamp + 2 days);
        auction.endAuction(auctionId);

        vm.prank(bidder1);
        vm.expectRevert("Auction: not active");
        auction.bid{ value: 0.5 ether }(auctionId);
    }

    function test_Revert_Bid_AuctionEnded() public {
        uint256 auctionId = _createEthAuction();

        vm.warp(block.timestamp + 2 days);

        vm.prank(bidder1);
        vm.expectRevert("Auction: already ended");
        auction.bid{ value: 0.5 ether }(auctionId);
    }

    function test_Revert_Bid_SellerCannotBid() public {
        uint256 auctionId = _createEthAuction();

        vm.prank(seller);
        vm.expectRevert("Auction: seller cannot bid");
        auction.bid{ value: 0.5 ether }(auctionId);
    }

    function test_Revert_Bid_BelowMinimum() public {
        uint256 auctionId = _createEthAuction();

        vm.prank(bidder1);
        vm.expectRevert("Auction: bid below minimum");
        auction.bid{ value: 0.05 ether }(auctionId);
    }

    function test_Revert_Bid_NotHigher() public {
        uint256 auctionId = _createEthAuction();

        vm.prank(bidder1);
        auction.bid{ value: 0.5 ether }(auctionId);

        vm.prank(bidder2);
        vm.expectRevert("Auction: bid must exceed current highest");
        auction.bid{ value: 0.5 ether }(auctionId);
    }

    function test_Revert_Bid_WrongPaymentType() public {
        // 创建一个 ERC20 拍卖，但用 ETH 函数出价
        uint256 auctionId = _createErc20Auction();

        vm.prank(bidder1);
        vm.expectRevert("Auction: not an ETH auction");
        auction.bid{ value: 500_000000 }(auctionId);
    }

    // ==================== ERC20 出价测试 ====================

    function test_Bid_ERC20() public {
        uint256 auctionId = _createErc20Auction();

        vm.startPrank(bidder1);
        usdc.approve(address(auction), 500_000000); // $500
        auction.bidERC20(auctionId, 500_000000);
        vm.stopPrank();

        Auction.AuctionDetail memory detail = auction.getAuction(auctionId);
        assertEq(detail.highestBidder, bidder1);
        assertEq(detail.highestBid, 500_000000);

        // USDC 应该已转移到拍卖合约
        assertEq(usdc.balanceOf(address(auction)), 500_000000);
    }

    function test_Bid_ERC20_Multiple() public {
        uint256 auctionId = _createErc20Auction();

        // bidder1 出价 500
        vm.startPrank(bidder1);
        usdc.approve(address(auction), 500_000000);
        auction.bidERC20(auctionId, 500_000000);
        vm.stopPrank();

        // bidder2 出价 1000（超过 bidder1）
        vm.startPrank(bidder2);
        usdc.approve(address(auction), 1000_000000);
        auction.bidERC20(auctionId, 1000_000000);
        vm.stopPrank();

        Auction.AuctionDetail memory detail = auction.getAuction(auctionId);
        assertEq(detail.highestBidder, bidder2);
        assertEq(detail.highestBid, 1000_000000);

        // bidder1 应该有退款
        assertEq(auction.pendingReturns(bidder1, auctionId), 500_000000);
    }

    function test_Revert_Bid_ERC20_WrongPaymentType() public {
        // 创建一个 ETH 拍卖，但用 ERC20 函数出价
        uint256 auctionId = _createEthAuction();

        vm.startPrank(bidder1);
        usdc.approve(address(auction), 500_000000);
        vm.expectRevert("Auction: not an ERC20 auction");
        auction.bidERC20(auctionId, 500_000000);
        vm.stopPrank();
    }

    function test_Revert_Bid_ERC20_WithoutApproval() public {
        uint256 auctionId = _createErc20Auction();

        vm.prank(bidder1);
        vm.expectRevert();
        auction.bidERC20(auctionId, 500_000000);
    }

    // ==================== 结束拍卖测试 ====================

    function test_EndAuction_WithBids() public {
        uint256 auctionId = _createEthAuction();

        // 多人出价
        vm.prank(bidder1);
        auction.bid{ value: 0.5 ether }(auctionId);

        vm.prank(bidder2);
        auction.bid{ value: 1 ether }(auctionId);

        // 快进到结束时间
        vm.warp(block.timestamp + 2 days);

        uint256 sellerBalanceBefore = seller.balance;

        auction.endAuction(auctionId);

        // 卖家收到资金（扣除 2.5% 手续费）
        uint256 expectedFee = (1 ether * 250) / 10000; // 0.025 ether
        uint256 expectedProceeds = 1 ether - expectedFee; // 0.975 ether
        assertEq(seller.balance - sellerBalanceBefore, expectedProceeds);

        // 手续费接收者收到手续费
        assertEq(feeRecipient.balance, expectedFee);

        // NFT 转移给出价最高者
        assertEq(nft.ownerOf(1), bidder2);
    }

    function test_EndAuction_NoBids() public {
        uint256 auctionId = _createEthAuction();

        // 快进到结束时间（无人出价）
        vm.warp(block.timestamp + 2 days);

        auction.endAuction(auctionId);

        // NFT 归还卖家
        assertEq(nft.ownerOf(1), seller);
    }

    function test_EndAuction_ERC20() public {
        uint256 auctionId = _createErc20Auction();

        vm.startPrank(bidder1);
        usdc.approve(address(auction), 500_000000);
        auction.bidERC20(auctionId, 500_000000);
        vm.stopPrank();

        vm.warp(block.timestamp + 2 days);

        auction.endAuction(auctionId);

        // 卖家收到 USDC（扣除手续费）
        uint256 expectedFee = (500_000000 * 250) / 10000; // 12500000 = $12.5
        uint256 expectedProceeds = 500_000000 - expectedFee;
        assertEq(usdc.balanceOf(seller), expectedProceeds);
        assertEq(usdc.balanceOf(feeRecipient), expectedFee);

        // NFT 转移给出价最高者
        assertEq(nft.ownerOf(1), bidder1);
    }

    function test_Revert_EndAuction_TooEarly() public {
        uint256 auctionId = _createEthAuction();

        vm.expectRevert("Auction: not yet ended");
        auction.endAuction(auctionId);
    }

    function test_Revert_EndAuction_AlreadyEnded() public {
        uint256 auctionId = _createEthAuction();

        vm.warp(block.timestamp + 2 days);
        auction.endAuction(auctionId);

        vm.expectRevert("Auction: not active");
        auction.endAuction(auctionId);
    }

    // ==================== 取消拍卖测试 ====================

    function test_CancelAuction() public {
        uint256 auctionId = _createEthAuction();

        vm.prank(seller);
        auction.cancelAuction(auctionId);

        // NFT 归还卖家
        assertEq(nft.ownerOf(1), seller);

        // 拍卖状态应该为已取消
        Auction.AuctionDetail memory detail = auction.getAuction(auctionId);
        assertEq(uint256(detail.status), uint256(Auction.AuctionStatus.CANCELLED));
    }

    function test_Revert_CancelAuction_NotSeller() public {
        uint256 auctionId = _createEthAuction();

        vm.prank(bidder1);
        vm.expectRevert("Auction: not seller");
        auction.cancelAuction(auctionId);
    }

    function test_Revert_CancelAuction_BidsExist() public {
        uint256 auctionId = _createEthAuction();

        vm.prank(bidder1);
        auction.bid{ value: 0.5 ether }(auctionId);

        vm.prank(seller);
        vm.expectRevert("Auction: bids exist");
        auction.cancelAuction(auctionId);
    }

    // ==================== 退款提取测试 ====================

    function test_Withdraw() public {
        uint256 auctionId = _createEthAuction();

        vm.prank(bidder1);
        auction.bid{ value: 0.5 ether }(auctionId);

        // bidder2 超出价
        vm.prank(bidder2);
        auction.bid{ value: 1 ether }(auctionId);

        // bidder1 提取退款
        uint256 balanceBefore = bidder1.balance;
        vm.prank(bidder1);
        auction.withdraw(auctionId);

        assertEq(bidder1.balance - balanceBefore, 0.5 ether);
        assertEq(auction.pendingReturns(bidder1, auctionId), 0);
    }

    function test_Revert_Withdraw_NoReturns() public {
        uint256 auctionId = _createEthAuction();

        vm.prank(bidder1);
        vm.expectRevert("Auction: no pending returns");
        auction.withdraw(auctionId);
    }

    // ==================== 平台手续费测试 ====================

    function test_SetPlatformFee() public {
        vm.prank(owner);
        auction.setPlatformFee(500); // 5%

        assertEq(auction.platformFeeBps(), 500);
    }

    function test_Revert_SetPlatformFee_TooHigh() public {
        vm.prank(owner);
        vm.expectRevert("Auction: fee too high (max 10%)");
        auction.setPlatformFee(1500);
    }

    function test_Revert_SetPlatformFee_NotOwner() public {
        vm.prank(bidder1);
        vm.expectRevert();
        auction.setPlatformFee(500);
    }

    // ==================== USD 价格查询测试 ====================

    function test_GetAuctionUsdValue() public {
        uint256 auctionId = _createEthAuction();

        vm.prank(bidder1);
        auction.bid{ value: 0.5 ether }(auctionId);

        // 0.5 ETH * $3000 = $1500
        uint256 usdValue = auction.getAuctionUsdValue(auctionId);

        // 1500 美元（8 位小数）= 1500_00000000
        assertEq(usdValue, 1500_00000000);
    }

    function test_GetAuctionUsdValue_NoBids() public {
        uint256 auctionId = _createEthAuction();
        uint256 usdValue = auction.getAuctionUsdValue(auctionId);
        assertEq(usdValue, 0);
    }

    // ==================== UUPS 升级测试 ====================

    function test_AuctionUpgrade() public {
        Auction newImpl = new Auction();

        vm.prank(owner);
        auction.upgradeToAndCall(address(newImpl), "");

        // 升级后状态应该保持不变
        assertEq(auction.platformFeeBps(), 250);
        assertEq(auction.nextAuctionId(), 1);
    }

    function test_Revert_AuctionUpgrade_NotOwner() public {
        Auction newImpl = new Auction();

        vm.prank(bidder1);
        vm.expectRevert();
        auction.upgradeToAndCall(address(newImpl), "");
    }

    // ==================== 时间相关测试 ====================

    function test_IsAuctionActive() public {
        uint256 auctionId = _createEthAuction();
        assertTrue(auction.isAuctionActive(auctionId));

        vm.warp(block.timestamp + 2 days);
        assertFalse(auction.isAuctionActive(auctionId));
    }
}
