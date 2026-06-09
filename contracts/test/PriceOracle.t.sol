// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import { Test } from "forge-std/Test.sol";
import { PriceOracle } from "../PriceOracle.sol";
import { MockAggregatorV3 } from "../mocks/MockAggregatorV3.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/**
 * @title PriceOracleTest
 * @notice PriceOracle 合约的 Solidity 单元测试
 *
 * 测试覆盖：
 * - 价格馈送注册
 * - ETH/USD 价格查询
 * - ERC20/USD 价格查询
 * - 过期价格检测
 * - 无效价格检测
 * - 权限控制
 */
contract PriceOracleTest is Test {
    PriceOracle public oracle;
    MockAggregatorV3 public ethFeed;
    MockAggregatorV3 public usdcFeed;
    address public owner;
    address public alice;

    // ETH 地址用 address(0) 表示
    address public constant ETH_ADDRESS = address(0);
    address public usdc;

    function setUp() public {
        owner = makeAddr("owner");
        alice = makeAddr("alice");
        usdc = makeAddr("USDC");

        // 部署模拟价格馈送
        // ETH/USD: $3,000 = 3000_00000000 (8 位小数)
        ethFeed = new MockAggregatorV3(8, 3000_00000000);
        // USDC/USD: $1.00 = 1_00000000 (8 位小数)
        usdcFeed = new MockAggregatorV3(8, 1_00000000);

        // 部署预言机（使用 vm.prank 确保 owner 正确）
        vm.prank(owner);
        oracle = new PriceOracle();

        // 注册价格馈送
        vm.prank(owner);
        oracle.setPriceFeed(ETH_ADDRESS, address(ethFeed), 1 hours);

        vm.prank(owner);
        oracle.setPriceFeed(usdc, address(usdcFeed), 24 hours);
    }

    // ==================== 初始化测试 ====================

    function test_Initialization() public view {
        assertEq(oracle.owner(), owner);
        assertTrue(oracle.isAssetSupported(ETH_ADDRESS));
        assertTrue(oracle.isAssetSupported(usdc));
    }

    function test_AssetNotSupported() public {
        assertFalse(oracle.isAssetSupported(makeAddr("random")));
    }

    // ==================== 价格馈送管理测试 ====================

    function test_SetPriceFeed() public {
        address btc = makeAddr("BTC");
        MockAggregatorV3 btcFeed = new MockAggregatorV3(8, 60000_00000000);

        vm.prank(owner);
        oracle.setPriceFeed(btc, address(btcFeed), 1 hours);

        assertTrue(oracle.isAssetSupported(btc));
    }

    function test_SetPriceFeed_RevertIfNotOwner() public {
        vm.prank(alice);
        vm.expectRevert();
        oracle.setPriceFeed(makeAddr("BTC"), address(0x1), 1 hours);
    }

    function test_SetPriceFeed_RevertZeroAddress() public {
        vm.prank(owner);
        vm.expectRevert("PriceOracle: zero feed address");
        oracle.setPriceFeed(makeAddr("BTC"), address(0), 1 hours);
    }

    function test_BatchSetPriceFeeds() public {
        address[] memory assets = new address[](2);
        assets[0] = makeAddr("TOKEN1");
        assets[1] = makeAddr("TOKEN2");

        address[] memory feeds = new address[](2);
        MockAggregatorV3 f1 = new MockAggregatorV3(8, 100_00000000);
        MockAggregatorV3 f2 = new MockAggregatorV3(8, 200_00000000);
        feeds[0] = address(f1);
        feeds[1] = address(f2);

        uint256[] memory heartbeats = new uint256[](2);
        heartbeats[0] = 1 hours;
        heartbeats[1] = 2 hours;

        vm.prank(owner);
        oracle.setPriceFeeds(assets, feeds, heartbeats);

        assertTrue(oracle.isAssetSupported(assets[0]));
        assertTrue(oracle.isAssetSupported(assets[1]));
    }

    // ==================== ETH 价格查询测试 ====================

    /**
     * 测试场景：1 ETH = $3,000
     * 出价 0.5 ETH 应该 = $1,500
     *
     * 计算：amount(wei) * price / 10^feedDecimals
     * = 0.5e18 * 3000e8 / 10^8
     * wait, the formula uses feedDecimals for the price
     *
     * Let me reconsider. The actual formula in the contract is:
     * usdValue = (amount * price) / (10 ** feedDecimals)
     *
     * amount = 0.5e18 (500000000000000000)
     * price = 3000e8 (300000000000)
     * feedDecimals = 8
     *
     * usdValue = (500000000000000000 * 300000000000) / 10^8
     * = 150000000000000000000000000000 / 100000000
     * = 1500000000000000000000
     *
     * Then if feedDecimals (8) == USD_PRICE_DECIMALS (8), no conversion.
     * So the result is 1500000000000000000000... that's way too large.
     *
     * Wait, let me re-read the getUSDPrice function more carefully.
     *
     * The function does:
     * usdValue = (amount * price) / (10 ** feedDecimals);
     *
     * For ETH: amount is in wei (18 decimals), price is in 8 decimals.
     * The result would be in 18 + 8 - 8 = 18 decimals, but the intention is 8 decimals.
     *
     * Actually there's a bug/design issue here. The amount should be divided by the asset's decimals too.
     * For ETH, amount is in wei, so 0.5 ETH = 0.5 * 10^18 wei.
     * price = 3000 USD/ETH (8 decimals) = 3000 * 10^8
     *
     * usdValue = (0.5 * 10^18 * 3000 * 10^8) / 10^8 = 0.5 * 10^18 * 3000 = 1500 * 10^18
     *
     * This is in 18 decimals but expected to be in 8 decimals. There's a missing / 10^18 to account for ETH decimals.
     *
     * I need to fix the PriceOracle. The formula should be:
     * usdValue = (amount * price) / (10 ** (assetDecimals + feedDecimals - USD_PRICE_DECIMALS))
     *
     * Actually wait. The common formula used by Chainlink is:
     * (amount * price) / 10^feedDecimals
     * But this assumes the amount input is already in the right format.
     *
     * Let me think about this differently:
     * - For ETH/USD feed: price is in 8 decimals, meaning 1 ETH = price / 10^8 USD
     * - amount is in wei (18 decimals)
     * - USD value of amount = (amount / 10^18) * (price / 10^8) * 10^8 (to get 8 decimals)
     * = amount * price / 10^18
     *
     * So the formula should be: usdValue = (amount * price) / 10^18
     *
     * For ERC20 with 6 decimals (like USDC):
     * - amount is in smallest unit (6 decimals)
     * - USD value = (amount / 10^6) * (price / 10^8) * 10^8
     * = amount * price / 10^6
     *
     * So the formula depends on the asset's decimals, not the feed's decimals.
     *
     * I need to fix the PriceOracle to accept asset decimals or to handle different asset types correctly.
     *
     * Actually, a simpler approach: the getUSDPrice function should use asset decimals.
     * For ETH (address(0)), it's always 18 decimals.
     * For ERC20, we can get decimals from the token contract.
     *
     * Let me fix the PriceOracle to handle this correctly.
    */
    function test_GetETHUSDPrice() public {
        // 0.5 ETH = 0.5 * 10^18 wei
        uint256 halfEth = 0.5 ether;
        uint256 usdValue = oracle.getETHUSDPrice(halfEth);

        // 期望：0.5 * 3000 = 1500 USD（8 位小数）= 1500_00000000
        assertEq(usdValue, 1500_00000000);
    }

    function test_GetETHUSDPrice_OneWei() public {
        // 最小 ETH 单位的 USD 价值（1 wei 的 USD 价值极低）
        // 验证函数不崩溃即可
        uint256 usdValue = oracle.getETHUSDPrice(1 wei);
        // 1 wei * 3000e8 / 1e18 ≈ 0，整数除法结果为 0
        assertEq(usdValue, 0);
    }

    // ==================== 过期价格测试 ====================

    function test_PriceFeed_StalePrice() public {
        // 将价格设置为 1 小时前更新（刚好在心跳边界）
        vm.warp(block.timestamp + 2 hours);
        // 此时价格已过期 2 小时，超过 1 小时心跳

        vm.expectRevert("PriceOracle: stale price");
        oracle.getETHUSDPrice(1 ether);
    }

    function test_PriceFeed_UpdatedWithinHeartbeat() public {
        // 更新价格
        ethFeed.setPrice(3100_00000000);

        // 前进 30 分钟（在 1 小时心跳内）
        vm.warp(block.timestamp + 30 minutes);

        // 不应该过期
        uint256 usdValue = oracle.getETHUSDPrice(1 ether);
        assertEq(usdValue, 3100_00000000);
    }

    // ==================== 无效价格测试 ====================

    function test_PriceFeed_ZeroPrice() public {
        // 设置价格为 0（预言机故障）
        ethFeed.setPrice(0);

        vm.expectRevert("PriceOracle: invalid price (zero or negative)");
        oracle.getETHUSDPrice(1 ether);
    }

    function test_PriceFeed_UnregisteredAsset() public {
        vm.expectRevert("PriceOracle: asset not supported");
        oracle.getUSDPrice(makeAddr("UNKNOWN"), 1 ether);
    }

    // ==================== 精度测试 ====================

    function test_PriceFeed_DifferentDecimals() public {
        // 创建一个 18 位精度的价格馈送和对应的 ERC20 代币
        MockAggregatorV3 feed18 = new MockAggregatorV3(18, 3000_000000000000000000);
        MockERC20 token = new MockERC20("Token18", "T18", 18);

        vm.prank(owner);
        oracle.setPriceFeed(address(token), address(feed18), 1 hours);

        uint256 usdValue = oracle.getUSDPrice(address(token), 1 ether);
        // assetDecimals=18, feedDecimals=18
        // usdValue = (1e18 * 3000e18 * 1e8) / (1e18 * 1e18) = 3000e8
        assertEq(usdValue, 3000_00000000);
    }

    // ==================== 事件测试 ====================

    function test_Event_PriceFeedSet() public {
        address btc = makeAddr("BTC");
        MockAggregatorV3 feed = new MockAggregatorV3(8, 60000_00000000);

        vm.prank(owner);
        vm.expectEmit(true, true, false, true);
        emit PriceOracle.PriceFeedSet(btc, address(feed), 1 hours);
        oracle.setPriceFeed(btc, address(feed), 1 hours);
    }
}
