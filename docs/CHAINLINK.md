# Chainlink 预言机集成详解

## 什么是预言机？

区块链是确定性的、封闭的系统。智能合约运行在 EVM 中，只能访问链上数据。
但很多应用场景需要外部数据：

- **DeFi**: 资产价格（ETH/USD, BTC/USD）
- **保险**: 天气数据、航班状态
- **游戏**: 随机数、比赛结果
- **供应链**: 物流追踪数据

预言机（Oracle）就是连接链下数据和链上合约的桥梁。

## Chainlink 去中心化预言机网络

Chainlink 维护了一个去中心化的预言机网络（Decentralized Oracle Network, DON）：

```
┌─────────────────────────────────────────────┐
│              Chainlink DON                    │
│                                               │
│  ┌──────┐  ┌──────┐  ┌──────┐  ┌──────┐     │
│  │Node 1│  │Node 2│  │Node 3│  │Node N│     │
│  │      │  │      │  │      │  │      │     │
│  │ Binance│ │Coinbase││ Kraken││  ... │     │
│  └──┬───┘  └──┬───┘  └──┬───┘  └──┬───┘     │
│     │         │         │         │          │
│     └─────────┴────┬────┴─────────┘          │
│                    │                          │
│            ┌───────▼───────┐                  │
│            │   Aggregator  │                  │
│            │  (Medianized) │                  │
│            └───────┬───────┘                  │
└────────────────────┼──────────────────────────┘
                     │
                     │ latestRoundData()
                     ▼
            ┌─────────────────┐
            │   Your Contract │
            └─────────────────┘
```

### 关键特点

1. **去中心化**: 多个独立节点防止单点故障
2. **数据聚合**: 节点从多个数据源获取数据，Aggregator 计算加权中位数
3. **经济安全**: 节点需要质押 LINK 代币，恶意行为会损失质押金
4. **透明度**: 所有价格更新记录在链上，可审计

## AggregatorV3Interface 详解

### 核心接口

```solidity
interface AggregatorV3Interface {
    function latestRoundData()
        external
        view
        returns (
            uint80 roundId,          // 当前轮次编号
            int256 answer,           // 价格数据
            uint256 startedAt,       // 本轮开始时间戳
            uint256 updatedAt,       // 本轮更新时间戳
            uint80 answeredInRound   // 本轮回答节点数
        );

    function decimals() external view returns (uint8);
    function description() external view returns (string memory);
    function version() external view returns (uint256);
}
```

### 价格精度说明

不同交易对有不同的精度：

| 交易对 | Decimals | 示例 (answer 值) | 实际价格 |
|--------|----------|------------------|----------|
| ETH/USD | 8 | 3000_00000000 | $3,000.00 |
| BTC/USD | 8 | 60000_00000000 | $60,000.00 |
| USDC/USD | 8 | 1_00000000 | $1.00 |
| ETH/BTC | 18 | 50000000000000000 | 0.05 BTC |

### 价格计算公式

在本项目中，`PriceOracle.getUSDPrice()` 的实现公式：

```
USD价值(8位小数) = (amount × price × 10^8) / (10^assetDecimals × 10^feedDecimals)
```

**示例：0.5 ETH 的美元价值**
- amount = 0.5 ETH = 500,000,000,000,000,000 wei (18 decimals)
- price = 3000.00000000 (8 decimals) = 300,000,000,000
- usdValue = (0.5e18 × 3000e8 × 1e8) / (1e18 × 1e8)
- = 1500e8
- = 1500.00000000 (8 decimals) = **$1,500.00**

**示例：100 USDC 的美元价值**
- amount = 100 USDC = 100,000,000 (6 decimals)
- price = 1.00000000 (8 decimals) = 100,000,000
- usdValue = (100e6 × 1e8 × 1e8) / (1e6 × 1e8)
- = 100e8
- = **$100.00**

## 本项目的 PriceOracle 实现

### 架构

```
Auction.sol
    │
    │ getAuctionUsdValue(auctionId)
    ▼
PriceOracle.sol
    │
    │ getUSDPrice(asset, amount)
    ├──→ asset == address(0) → 使用 ETH 价格馈送
    └──→ asset != address(0) → 使用对应 ERC20 价格馈送
         │
         ▼
    AggregatorV3Interface
         │
         │ latestRoundData()
         ▼
    (roundId, answer, startedAt, updatedAt, answeredInRound)
         │
         ├── 检查 1: answer > 0（价格有效性）
         ├── 检查 2: block.timestamp - updatedAt ≤ heartbeat（价格新鲜度）
         └── 计算: (amount × answer × 10^8) / (10^assetDecimals × 10^feedDecimals)
```

### 安全措施

1. **新鲜度检查（Staleness Check）**
```solidity
require(block.timestamp - updatedAt_ <= heartbeat, "PriceOracle: stale price");
```
- ETH/USD 心跳时间：1 小时
- ERC20/USD 心跳时间：24 小时
- 如果 Chainlink 网络停止更新，过期的价格会被拒绝

2. **零价格检查**
```solidity
require(answer > 0, "PriceOracle: invalid price (zero or negative)");
```
- 防止预言机返回无效价格导致计算错误

3. **精度处理**
- 自动适配不同价格馈送的精度
- 统一输出为 8 位小数（USD 标准精度）

## Sepolia 测试网价格馈送地址

| 交易对 | 地址 | 心跳 |
|--------|------|------|
| ETH/USD | 0x694AA1769357215DE4FAC081bf1f309aDC325306 | 1h |
| BTC/USD | 0x1b44F3514812d835EB1BDB0acB33d3fA3351Ee43 | 1h |
| LINK/USD | 0xc59E3633BAAC79493d908e63626716e204A45EdF | 1h |
| USDC/USD | 0xA2F78ab2355fe2f984D808B5CeE7FD0A93D5270E | 24h |

完整列表：https://docs.chain.link/data-feeds/price-feeds/addresses

## 本地测试

在本地测试环境中，没有真实的 Chainlink 预言机。项目提供了 `MockAggregatorV3` 合约：

```solidity
contract MockAggregatorV3 {
    int256 private _answer;
    uint8 private _decimals;

    function setPrice(int256 newAnswer) external;
    function latestRoundData() external view returns (...);
}
```

通过 `setPrice()` 可以模拟价格变化，测试各种市场条件。

## 扩展方向

1. **多预言机聚合**: 使用多个 Chainlink 馈送取中位数
2. **TWAP 价格**: 使用时间加权平均价格防止闪电贷操纵
3. **自定义预言机**: 为没有 Chainlink 馈送的代币创建自定义价格源
4. **价格偏差保护**: 设定最大价格波动阈值，异常时暂停合约
5. **链下计算 + 链上验证**: 使用 Chainlink Functions 进行复杂计算
