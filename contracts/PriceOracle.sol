// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { AggregatorV3Interface } from "@chainlink/contracts/src/v0.8/shared/interfaces/AggregatorV3Interface.sol";

/**
 * @title PriceOracle
 * @notice Chainlink 预言机价格查询合约
 *
 * 本合约封装了 Chainlink 的 AggregatorV3Interface，提供统一的 USD 价格查询接口。
 * 支持 ETH 和任意 ERC20 代币的价格查询。
 *
 * ## 技术详解：Chainlink 预言机是如何工作的？
 *
 * ### 1. 什么是预言机（Oracle）？
 * 区块链是确定性的、封闭的系统。智能合约无法直接访问链下数据（如资产价格、
 * 天气数据、比赛结果等）。预言机就是连接链下数据和链上合约的桥梁。
 *
 * ### 2. Chainlink 的去中心化预言机网络
 * Chainlink 维护了一个去中心化的预言机网络（DON），由多个独立的节点组成：
 * - 每个节点从多个数据源获取价格数据
 * - 节点们对数据进行共识后提交到链上的 Aggregator 合约
 * - Aggregator 合约计算加权中位数，提供最可靠的价格
 *
 * ### 3. AggregatorV3Interface
 * 这是 Chainlink 价格馈送的标准接口。核心方法是 `latestRoundData()`，
 * 返回：
 * - roundId: 当前轮次编号
 * - answer: 价格数据（以指定的 decimals 表示）
 * - startedAt: 本轮开始时间
 * - updatedAt: 本轮更新时间
 * - answeredInRound: 本轮回答的节点数
 *
 * ### 4. 价格精度（Decimals）
 * 不同价格馈送有不同精度：
 * - ETH/USD: 8 位小数（answer = 3000_00000000 表示 $3,000）
 * - BTC/USD: 8 位小数
 * - USDC/USD: 8 位小数
 * - 非美元交易对（如 ETH/BTC）: 18 位小数
 *
 * ### 5. 安全性最佳实践
 * - 检查 answer > 0：防止预言机返回无效价格
 * - 检查 staleness：确保价格在有效时间内（心跳检测）
 * - 使用多个预言机聚合（更高级的应用场景）
 */
contract PriceOracle is Ownable {
    /// @notice 价格精度：8 位小数
    uint256 public constant USD_PRICE_DECIMALS = 8;

    /// @notice ETH/USD 价格馈送的心跳时间（1 小时）
    uint256 public constant ETH_HEARTBEAT = 1 hours;

    /// @notice ERC20/USD 价格馈送的心跳时间（24 小时）
    uint256 public constant ERC20_HEARTBEAT = 24 hours;

    /// @notice 资产地址 => Chainlink 价格馈送合约地址
    /// address(0) 代表 ETH
    mapping(address => address) public priceFeeds;

    /// @notice 自定义心跳时间
    mapping(address => uint256) public heartbeats;

    // ==================== 事件 ====================

    /// @notice 价格馈送注册事件
    event PriceFeedSet(address indexed asset, address indexed feed, uint256 heartbeat);

    /// @notice 价格查询事件
    event PriceQueried(address indexed asset, uint256 amount, uint256 usdValue, uint256 updatedAt);

    // ==================== 构造函数 ====================
    constructor() Ownable(msg.sender) {}

    // ==================== 管理功能 ====================

    /**
     * @notice 设置资产的价格馈送地址
     * @param asset 资产地址（address(0) 代表 ETH）
     * @param feed Chainlink AggregatorV3 合约地址
     * @param heartbeat 价格有效时间（秒）
     *
     * Sepolia 测试网上的常用价格馈送地址：
     * - ETH/USD: 0x694AA1769357215DE4FAC081bf1f309aDC325306
     * - BTC/USD: 0x1b44F3514812d835EB1BDB0acB33d3fA3351Ee43
     * - LINK/USD: 0xc59E3633BAAC79493d908e63626716e204A45EdF
     * - USDC/USD: 0xA2F78ab2355fe2f984D808B5CeE7FD0A93D5270E
     */
    function setPriceFeed(address asset, address feed, uint256 heartbeat) external onlyOwner {
        require(feed != address(0), "PriceOracle: zero feed address");
        priceFeeds[asset] = feed;
        heartbeats[asset] = heartbeat > 0 ? heartbeat : ERC20_HEARTBEAT;
        emit PriceFeedSet(asset, feed, heartbeats[asset]);
    }

    /**
     * @notice 批量设置价格馈送
     */
    function setPriceFeeds(
        address[] calldata assets,
        address[] calldata feeds,
        uint256[] calldata heartbeatValues
    ) external onlyOwner {
        require(assets.length == feeds.length && feeds.length == heartbeatValues.length, "PriceOracle: length mismatch");
        for (uint256 i = 0; i < assets.length; i++) {
            priceFeeds[assets[i]] = feeds[i];
            heartbeats[assets[i]] = heartbeatValues[i] > 0 ? heartbeatValues[i] : ERC20_HEARTBEAT;
            emit PriceFeedSet(assets[i], feeds[i], heartbeats[assets[i]]);
        }
    }

    // ==================== 价格查询 ====================

    /**
     * @notice 获取资产的最新价格
     * @param feedAddress Chainlink 价格馈送地址
     * @param heartbeat 心跳时间（超过此时间视为过期）
     * @return price 价格（8 位小数）
     * @return updatedAt 更新时间
     */
    function getLatestPrice(address feedAddress, uint256 heartbeat)
        public
        view
        returns (uint256 price, uint256 updatedAt)
    {
        require(feedAddress != address(0), "PriceOracle: feed not registered");

        AggregatorV3Interface feed = AggregatorV3Interface(feedAddress);
        (, int256 answer,, uint256 updatedAt_,) = feed.latestRoundData();

        // 安全检查 1：价格必须大于 0
        require(answer > 0, "PriceOracle: invalid price (zero or negative)");

        // 安全检查 2：价格不能过期（staleness check）
        // 如果预言机网络出现问题，价格可能长时间不更新
        require(block.timestamp - updatedAt_ <= heartbeat, "PriceOracle: stale price");

        price = uint256(answer);
        updatedAt = updatedAt_;
    }

    /**
     * @notice 获取资产的 USD 价值
     * @param asset 资产地址（address(0) 代表 ETH）
     * @param amount 资产数量（以该资产的最小单位计）
     * @return usdValue 美元价值（8 位小数）
     *
     * ## 计算公式详解
     *
     * Chainlink 价格馈送返回的价格 = 1 完整资产单位的美元价格
     * 例如 ETH/USD = 3000.00000000（8 位小数）
     *
     * USD 价值 = 资产数量（已归一化） × 价格（已归一化）
     *
     * 完整公式：
     *   usdValue = (amount × price × 10^USD_DECIMALS) / (10^assetDecimals × 10^feedDecimals)
     *
     * 计算示例：
     *   - ETH/USD 价格 = 3000_00000000（8 位小数）
     *   - amount = 0.5 ETH = 500000000000000000 wei（18 位小数）
     *   - usdValue = (0.5e18 × 3000e8 × 1e8) / (1e18 × 1e8)
     *              = 1500e8（即 $1,500.00，8 位小数）
     *
     *   - USDC/USD 价格 = 1_00000000（8 位小数）
     *   - amount = 100 USDC = 100_000000（6 位小数）
     *   - usdValue = (100e6 × 1e8 × 1e8) / (1e6 × 1e8)
     *              = 100e8（即 $100.00，8 位小数）
     */
    function getUSDPrice(address asset, uint256 amount) external view returns (uint256 usdValue) {
        address feedAddr = priceFeeds[asset];
        require(feedAddr != address(0), "PriceOracle: asset not supported");

        uint256 heartbeat = heartbeats[asset];
        (uint256 price,) = getLatestPrice(feedAddr, heartbeat);

        AggregatorV3Interface feed = AggregatorV3Interface(feedAddr);
        uint8 feedDecimals = feed.decimals();

        // 获取资产的精度
        uint8 assetDecimals;
        if (asset == address(0)) {
            // ETH 固定为 18 位小数
            // 注意：WETH 也是 18 位小数，但如果用户传入 WETH 地址，
            // 需要单独注册（因为会走下面的 ERC20 分支）
            assetDecimals = 18;
        } else {
            // ERC20 代币：从合约读取 decimals
            assetDecimals = IERC20Metadata(asset).decimals();
        }

        // 核心计算公式：
        // usdValue(8 decimals) = (amount * price * 10^8) / (10^assetDecimals * 10^feedDecimals)
        //
        // 为避免精度损失，先做乘法再做除法
        // 使用 * 10^USD_PRICE_DECIMALS 将结果标准化为 8 位小数
        usdValue = (amount * price * (10 ** USD_PRICE_DECIMALS)) / (10 ** assetDecimals * 10 ** feedDecimals);
    }

    /**
     * @notice 获取 ETH 的 USD 价格（便捷函数）
     * @param amountInWei ETH 数量（以 wei 计）
     * @return usdValue 美元价值（8 位小数）
     */
    function getETHUSDPrice(uint256 amountInWei) external view returns (uint256 usdValue) {
        return this.getUSDPrice(address(0), amountInWei);
    }

    /**
     * @notice 检查资产是否已注册价格馈送
     */
    function isAssetSupported(address asset) external view returns (bool) {
        return priceFeeds[asset] != address(0);
    }
}
