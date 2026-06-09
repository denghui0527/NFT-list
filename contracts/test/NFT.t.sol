// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import { Test } from "forge-std/Test.sol";
import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { IERC721 } from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import { IERC721Errors } from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import { NFT } from "../NFT.sol";

/**
 * @title NFTTest
 * @notice NFT 合约的 Solidity 单元测试
 *
 * 测试覆盖：
 * - 初始化（通过代理）
 * - NFT 铸造（单个和批量）
 * - Token URI
 * - 所有权和转移
 * - 权限控制（仅所有者操作）
 * - 基础 URI 更新
 */
contract NFTTest is Test {
    NFT public nft;
    ERC1967Proxy public proxy;
    address public owner;
    address public alice;
    address public bob;

    function setUp() public {
        owner = makeAddr("owner");
        alice = makeAddr("alice");
        bob = makeAddr("bob");

        // 部署实现合约
        NFT implementation = new NFT();

        // 编码初始化数据
        bytes memory initData = abi.encodeWithSelector(NFT.initialize.selector, "TestNFT", "TNFT", "https://test.com/api/nft/", owner);

        // 部署代理（使用 vm.prank 确保 owner 是正确的地址）
        vm.prank(owner);
        proxy = new ERC1967Proxy(address(implementation), initData);

        // 将代理地址转换为 NFT 类型
        nft = NFT(address(proxy));
    }

    // ==================== 初始化测试 ====================

    function test_Initialization() public view {
        assertEq(nft.name(), "TestNFT");
        assertEq(nft.symbol(), "TNFT");
        assertEq(nft.baseURI(), "https://test.com/api/nft/");
        assertEq(nft.owner(), owner);
        assertEq(nft.nextTokenId(), 1); // 从 1 开始
    }

    function test_ImplementationCannotReinitialize() public {
        // 验证实现合约通过代理正确初始化后，不能再次初始化
        // UUPS 模式中，直接调用实现合约的 initialize 应该失败
        // OZ v5.x 使用 ERC-7201 命名空间存储保护初始化

        // 部署一个新的实现合约（不通过代理）
        NFT freshImpl = new NFT();
        // 构造函数中的 _disableInitializers() 设置 initialized = type(uint64).max
        // 这应该阻止后续的 initialize 调用
        vm.expectRevert();
        freshImpl.initialize("Test", "T", "", owner);
    }

    // ==================== 铸造测试 ====================

    function test_Mint() public {
        vm.prank(owner);
        uint256 tokenId = nft.safeMint(alice);

        assertEq(tokenId, 1);
        assertEq(nft.ownerOf(1), alice);
        assertEq(nft.balanceOf(alice), 1);
        assertEq(nft.nextTokenId(), 2);
    }

    function test_Mint_RevertIfNotOwner() public {
        vm.prank(alice);
        vm.expectRevert();
        nft.safeMint(bob);
    }

    function test_BatchMint() public {
        vm.prank(owner);
        nft.batchMint(alice, 5);

        assertEq(nft.balanceOf(alice), 5);
        assertEq(nft.ownerOf(1), alice);
        assertEq(nft.ownerOf(5), alice);
        assertEq(nft.nextTokenId(), 6);
    }

    function test_Mint_MultipleRecipients() public {
        vm.startPrank(owner);
        nft.safeMint(alice);
        nft.safeMint(bob);
        nft.safeMint(alice);
        vm.stopPrank();

        assertEq(nft.balanceOf(alice), 2);
        assertEq(nft.balanceOf(bob), 1);
        assertEq(nft.ownerOf(1), alice);
        assertEq(nft.ownerOf(2), bob);
        assertEq(nft.ownerOf(3), alice);
    }

    // ==================== Token URI 测试 ====================

    function test_TokenURI() public {
        vm.prank(owner);
        nft.safeMint(alice);

        // URI 应该是以 / 结尾的 baseURI + tokenId
        // 实际预期: https://test.com/api/nft/1 (因为 baseURI 已经以 / 结尾)
        string memory uri = nft.tokenURI(1);
        assertEq(uri, "https://test.com/api/nft/1");
    }

    function test_TokenURI_RevertsForNonExistentToken() public {
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 999));
        nft.tokenURI(999);
    }

    function test_SetBaseURI() public {
        vm.prank(owner);
        nft.setBaseURI("https://newuri.com/");

        // 验证事件
        vm.prank(owner);
        nft.safeMint(alice);
        assertEq(nft.tokenURI(1), "https://newuri.com/1");
    }

    function test_SetBaseURI_RevertIfNotOwner() public {
        vm.prank(alice);
        vm.expectRevert();
        nft.setBaseURI("https://evil.com/");
    }

    // ==================== 转移测试 ====================

    function test_Transfer() public {
        vm.prank(owner);
        nft.safeMint(alice);

        vm.prank(alice);
        nft.safeTransferFrom(alice, bob, 1);

        assertEq(nft.ownerOf(1), bob);
    }

    function test_Transfer_RevertIfNotOwner() public {
        vm.prank(owner);
        nft.safeMint(alice);

        vm.prank(bob);
        vm.expectRevert();
        nft.safeTransferFrom(alice, bob, 1);
    }

    // ==================== 授权测试 ====================

    function test_Approve() public {
        vm.prank(owner);
        nft.safeMint(alice);

        vm.prank(alice);
        nft.approve(bob, 1);

        assertEq(nft.getApproved(1), bob);
    }

    function test_ApprovedTransfer() public {
        vm.prank(owner);
        nft.safeMint(alice);

        vm.prank(alice);
        nft.approve(bob, 1);

        vm.prank(bob);
        nft.safeTransferFrom(alice, bob, 1);

        assertEq(nft.ownerOf(1), bob);
    }

    function test_SetApprovalForAll() public {
        vm.prank(owner);
        nft.safeMint(alice);

        vm.prank(alice);
        nft.setApprovalForAll(bob, true);

        assertTrue(nft.isApprovedForAll(alice, bob));
    }

    // ==================== UUPS 升级测试 ====================

    function test_Upgrade_RevertIfNotOwner() public {
        // 部署新实现
        NFT newImpl = new NFT();

        vm.prank(alice);
        vm.expectRevert();
        nft.upgradeToAndCall(address(newImpl), "");
    }

    function test_Upgrade_OnlyOwner() public {
        NFT newImpl = new NFT();

        vm.prank(owner);
        nft.upgradeToAndCall(address(newImpl), "");

        // 升级后状态应该保持不变
        assertEq(nft.name(), "TestNFT");
        assertEq(nft.symbol(), "TNFT");
    }
}
