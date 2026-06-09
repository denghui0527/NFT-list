# NFT Auction Market — 项目架构文档

## 项目概述

这是一个去中心化 NFT 拍卖市场，支持 ETH 和 ERC20 代币出价，集成 Chainlink 预言机进行实时价格转换，采用 UUPS 代理模式实现合约可升级。

## 技术栈

| 组件 | 技术 | 版本 |
|------|------|------|
| 开发框架 | Hardhat | 3.x |
| 智能合约 | Solidity | 0.8.28 |
| 测试框架 | Mocha + Chai (TS) + forge-std (Sol) | - |
| 合约库 | OpenZeppelin | 5.6.1 |
| 预言机 | Chainlink | 1.5.0 |
| 链交互 | ethers.js | 6.x |
| 类型生成 | TypeChain | - |

## 项目结构

```
.
├── contracts/                    # Solidity 合约源码
│   ├── NFT.sol                   # ERC-721 NFT 合约（UUPS）
│   ├── Auction.sol               # 拍卖市场合约（UUPS）
│   ├── PriceOracle.sol           # Chainlink 价格预言机封装
│   ├── ProxyFactory.sol          # 代理工厂（辅助部署）
│   ├── mocks/
│   │   ├── MockAggregatorV3.sol  # 模拟 Chainlink 价格馈送
│   │   └── MockERC20.sol         # 模拟 ERC20 代币
│   └── test/                     # Solidity 单元测试
│       ├── NFT.t.sol
│       ├── Auction.t.sol
│       └── PriceOracle.t.sol
├── test/                         # TypeScript 集成测试
│   └── NFTMarketplace.ts
├── scripts/                      # 部署脚本
│   └── deploy.ts
├── docs/                         # 文档
│   ├── ARCHITECTURE.md           # 本文件
│   ├── CHAINLINK.md              # Chainlink 集成详解
│   ├── TESTING.md                # 测试指南
│   ├── DEPLOYMENT.md             # 部署指南
│   └── LEARNING.md               # 学习要点
├── hardhat.config.ts             # Hardhat 配置
└── package.json
```

## 合约架构

```
┌────────────────────────────────────────────────────────────┐
│                        用户层                              │
│  ┌─────────┐    ┌──────────┐    ┌───────────┐            │
│  │  Seller  │    │  Bidder  │    │  Owner    │            │
│  └────┬─────┘    └────┬─────┘    └─────┬─────┘            │
│       │              │               │                    │
│       │ createAuction│ bid/          │ manage             │
│       │ cancel       │ bidERC20      │ upgrade            │
└───────┼──────────────┼───────────────┼────────────────────┘
        │              │               │
        ▼              ▼               ▼
┌───────────────────────────────────────────────────────────┐
│                     Auction.sol (Proxy)                    │
│  ┌──────────────────────────────────────────────────────┐ │
│  │  拍卖管理：createAuction / bid / bidERC20 / end /   │ │
│  │  cancel / withdraw                                   │ │
│  │  平台手续费：2.5%（可配置）                           │ │
│  │  安全：ReentrancyGuard / Pull-over-Push              │ │
│  └──────────────────────────────────────────────────────┘ │
│                          │                                 │
│           ┌──────────────┼──────────────┐                 │
│           ▼              ▼              ▼                 │
│  ┌────────────┐  ┌────────────┐  ┌──────────────┐       │
│  │  NFT.sol   │  │PriceOracle │  │  ERC20 Token │       │
│  │  (Proxy)   │  │    .sol    │  │  (e.g. USDC) │       │
│  │            │  │            │  │              │       │
│  │ ERC-721    │  │ Chainlink  │  │ ERC20        │       │
│  │ UUPS       │  │ Aggregator │  │ Standard     │       │
│  └────────────┘  └─────┬──────┘  └──────────────┘       │
│                        │                                  │
└────────────────────────┼──────────────────────────────────┘
                         │
                         ▼
              ┌─────────────────────┐
              │  Chainlink Network  │
              │  (Off-chain Oracle) │
              │                     │
              │  ETH/USD: $3,000    │
              │  USDC/USD: $1.00    │
              └─────────────────────┘
```

## 核心业务逻辑

### 拍卖生命周期

```
创建拍卖 ──→ 接受出价 ──→ 拍卖结束 ──→ 结算
  │              │              │
  │              │              ├── 有出价: NFT → 赢家, 资金 → 卖家
  │              │              └── 无出价: NFT → 卖家
  │              │
  │              └── 被超过的出价者可以提取退款
  │
  └── 取消（仅限无出价时）
```

### 数据流

1. **创建拍卖**: Seller approve NFT → Auction.createAuction() → NFT 转入 Auction 托管
2. **ETH 出价**: Bidder 发送 ETH → Auction.bid{value}() → 前出价者获得退款记录
3. **ERC20 出价**: Bidder approve ERC20 → Auction.bidERC20() → 代币转入 Auction
4. **价格查询**: Auction → PriceOracle.getUSDPrice() → Chainlink Aggregator → 返回 USD 价值
5. **结算**: Auction.endAuction() → NFT/资金转移 + 平台手续费扣除

## 安全设计

### 安全措施清单

1. **ReentrancyGuard**: 所有涉及 ETH/ERC20 转账的函数使用 `nonReentrant` 修饰符
2. **Pull-over-Push**: 退款采用用户主动提取模式，防止恶意合约攻击
3. **Checks-Effects-Interactions**: 先修改状态，后执行外部调用
4. **SafeERC20**: 使用 OpenZeppelin 的 safeTransfer/safeTransferFrom
5. **NFT 托管**: 拍卖期间 NFT 由合约持有，防止双重销售
6. **价格过期检查**: Chainlink 价格超过心跳时间则拒绝使用
7. **零价格检查**: 拒绝预言机返回零或负价格
8. **UUPS 安全管理**: `_disableInitializers()` 防止实现合约被直接初始化

### 手续费模型

- 默认费率：2.5%（250 basis points）
- 可配置范围：0% - 10%（通过 `setPlatformFee` 调整）
- 结算时自动扣除并转入 `feeRecipient`

## 升级机制

### UUPS 代理模式

```
                       ┌─────────────────┐
                       │   ERC1967Proxy  │
                       │  (Storage Layer)│
                       │                 │
                       │  address impl ──┼────┐
                       └─────────────────┘    │
                               │              │
                               │ delegatecall │
                               ▼              │
                       ┌─────────────────┐    │
                       │  NFT V1 (Impl)  │◄───┘
                       │  (Logic Layer)  │
                       └─────────────────┘
                               │
                               │ upgradeTo
                               ▼
                       ┌─────────────────┐
                       │  NFT V2 (Impl)  │
                       │  (New Logic)    │
                       └─────────────────┘
```

升级步骤：
1. 部署新的实现合约 V2
2. Owner 通过代理调用 `upgradeTo(V2地址)`
3. 所有存储数据保持不变，逻辑切换到 V2

## Gas 优化

1. **UUPS 而非 Transparent Proxy**: 将升级逻辑放在实现合约中，代理层更薄
2. **Storage Gap**: 预留 50 个存储槽位，方便未来版本添加变量
3. **ERC-7201 命名空间存储**: OZ v5 使用 hash-based storage slots，避免冲突
4. **结构体 packing**: 枚举和布尔值可以打包减少存储槽位
