// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import { ERC721Upgradeable } from "@openzeppelin/contracts-upgradeable/token/ERC721/ERC721Upgradeable.sol";
import { OwnableUpgradeable } from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import { UUPSUpgradeable } from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import { Initializable } from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";

/**
 * @title NFT
 * @notice 基于 ERC721 的 NFT 合约，支持 UUPS 代理升级
 *
 * ## 技术详解：ERC721 标准
 *
 * ERC721 是以太坊上非同质化代币（NFT）的标准接口。每个代币都是独一无二的，
 * 由 tokenId 标识。与 ERC20 不同，ERC721 代币不可分割，不可互换。
 *
 * ### 核心接口
 * - balanceOf(owner): 查询地址持有的 NFT 数量
 * - ownerOf(tokenId): 查询某个 NFT 的持有者
 * - safeTransferFrom(from, to, tokenId): 安全转移 NFT
 * - approve(to, tokenId): 授权某个地址操作指定 NFT
 * - setApprovalForAll(operator, approved): 批量授权
 * - getApproved(tokenId): 查询单个授权
 * - isApprovedForAll(owner, operator): 查询批量授权
 *
 * ### 元数据扩展 (ERC721Metadata)
 * - name(): NFT 合集名称
 * - symbol(): NFT 合集符号
 * - tokenURI(tokenId): 返回代币元数据的 URI（通常是 JSON 文件的 IPFS/HTTP 链接）
 *
 * ## 技术详解：UUPS 代理升级模式
 *
 * ### 为什么需要合约升级？
 * 区块链上的合约代码是不可变的。但业务需求会变化：
 * - 修复 Bug
 * - 添加新功能
 * - 优化 Gas 消耗
 * - 适配新的协议标准
 *
 * ### 代理模式原理
 * 代理模式将合约分为两部分：
 * 1. **代理合约（Proxy）**: 存储所有状态数据，将函数调用委托给实现合约
 * 2. **实现合约（Implementation）**: 包含实际的业务逻辑代码
 *
 * 用户 → 代理合约（存储） → delegatecall → 实现合约（逻辑）
 *
 * ### UUPS vs 透明代理
 *
 * | 特性 | UUPS | 透明代理 |
 * |------|------|----------|
 * | 升级函数位置 | 实现合约中 | 代理合约中 |
 * | Gas 效率 | 更高 | 较低 |
 * | 部署成本 | 更低 | 较高 |
 * | 复杂度 | 中等 | 较简单 |
 * | 风险 | 升级函数可能被移除 | 函数选择器冲突 |
 *
 * ### UUPS 工作流程
 * 1. 部署实现合约 V1
 * 2. 部署 ERC1967Proxy，指向实现合约 V1，传入初始化数据
 * 3. 所有交互通过代理合约地址进行
 * 4. 升级时：部署实现合约 V2，调用 upgradeTo(V2地址)
 * 5. 升级必须在代理合约上调用，由实现合约的 _authorizeUpgrade 控制权限
 *
 * ### 关键注意事项
 * - 构造函数不能用于初始化（使用 initialize 函数替代）
 * - 状态变量顺序不能改变（只能追加）
 * - 不能删除已有变量
 * - 不能改变变量类型
 * - 预留存储间隙（storage gap）供未来扩展
 */
contract NFT is Initializable, ERC721Upgradeable, OwnableUpgradeable, UUPSUpgradeable {
    /// @notice 下一个可铸造的 tokenId
    uint256 private _nextTokenId;

    /// @notice 基础 URI（所有 token 的元数据前缀）
    string private _baseTokenURI;

    /// @notice 存储间隙（为未来升级预留 50 个槽位）
    /// 这确保后续版本添加新变量时不会覆盖已有变量的存储槽位
    uint256[50] private __gap;

    // ==================== 事件 ====================

    /// @notice NFT 铸造事件
    event NFTMinted(address indexed to, uint256 indexed tokenId);

    /// @notice 基础 URI 更新事件
    event BaseURIUpdated(string oldBaseURI, string newBaseURI);

    /// @notice 合约升级事件（记录升级历史）
    event ContractUpgraded(address indexed newImplementation);

    // ==================== 构造函数（禁用） ====================

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        // 禁用实现合约的初始化
        // 这是 UUPS 模式的安全措施：防止攻击者直接初始化实现合约
        _disableInitializers();
    }

    // ==================== 初始化 ====================

    /**
     * @notice 初始化合约（替代构造函数）
     * @param name_ NFT 合集名称
     * @param symbol_ NFT 合集符号
     * @param baseURI_ 基础元数据 URI
     * @param initialOwner 初始所有者地址
     *
     * 注意：初始化函数只能调用一次（通过 initializer 修饰符保证）
     */
    function initialize(string memory name_, string memory symbol_, string memory baseURI_, address initialOwner) public initializer {
        __ERC721_init(name_, symbol_);
        __Ownable_init(initialOwner);

        _baseTokenURI = baseURI_;
        _nextTokenId = 1; // 从 1 开始，避免与默认值 0 混淆
    }

    // ==================== 铸造功能 ====================

    /**
     * @notice 铸造新的 NFT
     * @param to 接收者地址
     * @return tokenId 新铸造的 tokenId
     *
     * 只有合约所有者可以调用。在实际项目中，通常会有：
     * - 白名单机制（Merkle Tree）
     * - 铸造费用
     * - 每个地址的铸造上限
     * - 铸造时间窗口
     */
    function safeMint(address to) external onlyOwner returns (uint256) {
        return _mintNFT(to);
    }

    /**
     * @notice 批量铸造 NFT（方便测试和空投）
     * @param to 接收者地址
     * @param quantity 铸造数量
     */
    function batchMint(address to, uint256 quantity) external onlyOwner {
        for (uint256 i = 0; i < quantity; i++) {
            _mintNFT(to);
        }
    }

    // ==================== 元数据 ====================

    /**
     * @notice 更新基础 URI
     * @param newBaseURI 新的基础 URI
     *
     * 实战场景：NFT 项目方在 reveal 阶段更新元数据
     * - 铸造前：baseURI 指向占位元数据
     * - Reveal 后：更新 baseURI 指向真实元数据
     */
    function setBaseURI(string memory newBaseURI) external onlyOwner {
        string memory oldBaseURI = _baseTokenURI;
        _baseTokenURI = newBaseURI;
        emit BaseURIUpdated(oldBaseURI, newBaseURI);
    }

    /**
     * @notice 返回 token 的完整元数据 URI
     * @return 完整的 token URI
     *
     * 重写 ERC721 的 tokenURI 以支持动态 baseURI + tokenId 拼接
     */
    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        _requireOwned(tokenId);

        if (bytes(_baseTokenURI).length == 0) {
            return "";
        }
        // 如果 baseURI 不以 / 结尾，添加 /
        if (bytes(_baseTokenURI)[bytes(_baseTokenURI).length - 1] != bytes("/")[0]) {
            return string(abi.encodePacked(_baseTokenURI, "/", _toString(tokenId)));
        }
        return string(abi.encodePacked(_baseTokenURI, _toString(tokenId)));
    }

    // ==================== 查询功能 ====================

    /**
     * @notice 返回下一个可铸造的 tokenId
     */
    function nextTokenId() external view returns (uint256) {
        return _nextTokenId;
    }

    /**
     * @notice 返回当前基础 URI
     */
    function baseURI() external view returns (string memory) {
        return _baseTokenURI;
    }

    // ==================== UUPS 升级授权 ====================

    /**
     * @notice 授权合约升级（UUPS 要求实现）
     * @param newImplementation 新的实现合约地址
     *
     * 只有合约所有者可以升级。在实际项目中，建议使用：
     * - 多签钱包（如 Gnosis Safe）作为所有者
     * - 时间锁（TimelockController）延迟升级
     * - DAO 治理投票决定升级
     */
    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {
        emit ContractUpgraded(newImplementation);
    }

    // ==================== 内部函数 ====================

    /**
     * @dev 内部铸造逻辑
     */
    function _mintNFT(address to) private returns (uint256) {
        uint256 tokenId = _nextTokenId;
        _nextTokenId++;
        _safeMint(to, tokenId);
        emit NFTMinted(to, tokenId);
        return tokenId;
    }

    /**
     * @dev 将 uint256 转换为字符串（高效的纯 Solidity 实现）
     * 来自 OpenZeppelin 的 Strings 库
     */
    function _toString(uint256 value) internal pure returns (string memory) {
        if (value == 0) {
            return "0";
        }
        uint256 temp = value;
        uint256 digits;
        while (temp != 0) {
            digits++;
            temp /= 10;
        }
        bytes memory buffer = new bytes(digits);
        while (value != 0) {
            digits -= 1;
            buffer[digits] = bytes1(uint8(48 + uint256(value % 10)));
            value /= 10;
        }
        return string(buffer);
    }
}
