# Etherscan 交易记录详解

## 你在 Etherscan 上看到了什么？

打开你的地址页面 `0x05Ea...43D3`，会看到类似这样的列表：

```
┌──────────────────────────────────────────────────────────────────┐
│  Txn Hash        │ Method           │ From      │ To          │
├──────────────────────────────────────────────────────────────────┤
│ 0xabc123...def   │ Create Proxy     │ 0x05Ea... │ ProxyFactory│  ← 方法调用
│ 0x789012...345   │ Contract Creation │ 0x05Ea... │ [Contract]  │  ← 部署合约
│ 0xdef456...abc   │ Set Price Feed   │ 0x05Ea... │ PriceOracle │  ← 方法调用
│ 0x345678...901   │ Contract Creation │ 0x05Ea... │ [Contract]  │  ← 部署合约
│ ...              │ ...              │ ...       │ ...         │
└──────────────────────────────────────────────────────────────────┘
```

关键概念：**不是每一行对应一个合约地址，也不是每个合约地址对应一行。**



## 三种交易类型

### 类型 1：Contract Creation（合约创建）

```
标识：To 栏显示 "[Contract Creation]" 或空白

┌────────────────────────────────────────────────────────┐
│ Txn Hash: 0x7a3f...1b2c                                │
│ Method:   Contract Creation                            │
│ From:     0x05Ea984a85a40cDe91203D0f87A57747aBD543D3  │
│ To:       [Contract 0xA222D307131770f13344b1A28...]   │  ← 新合约地址在这里！
│ Value:    0 ETH                                        │
└────────────────────────────────────────────────────────┘
```

**这就是部署一个合约的交易**。EVM 的规则是：如果一笔交易的 `to` 字段为空，EVM 就会从交易数据中解析出字节码并创建新合约。

部署脚本中产生 Contract Creation 的步骤：

| 步骤 | 创建的合约 | 地址 |
|------|-----------|------|
| `new PriceOracle()` | PriceOracle | `0xA222D3...55f1` |
| `new NFT()` | NFT 实现 | `0x4a51...78bD` |
| `new Auction()` | Auction 实现 | `0xF496...ADeb` |
| `new ProxyFactory()` | ProxyFactory | `0x364E...83b5` |

每一条 Contract Creation 都有自己的**交易哈希（Txn Hash）**。

### 类型 2：Method Call（方法调用）

```
标识：To 栏显示已有合约地址，Method 栏显示函数名

┌────────────────────────────────────────────────────────┐
│ Txn Hash: 0xb2d4...8e1a                                │
│ Method:   Set Price Feed                               │
│ From:     0x05Ea984a85a40cDe91203D0f87A57747aBD543D3  │
│ To:       0xA222D307131770f13344b1A2818BA25828B855f1  │  ← 调用这个合约
│ Value:    0 ETH                                        │
└────────────────────────────────────────────────────────┘
```

**这是调用已有合约的某个函数**。本项目中：
- 调用 `PriceOracle.setPriceFeed(0x0, ethFeedAddress, 3600)` 注册 ETH/USD 价格馈送

每一条 Method Call 也有自己的交易哈希。

### 类型 3：Internal Transaction（内部交易）⚠️ 最容易迷惑

```
这些不会出现在主交易列表中！需要点击 "Internal Txns" 标签才能看到。

┌────────────────────────────────────────────────────────┐
│ Parent Txn: 0x5c8e...9f2a  (ProxyFactory.createProxy)  │
│                                                        │
│   Internal Tx #1:                                      │
│   Type:     Contract Creation (CREATE)                 │
│   From:     0x364E...83b5 (ProxyFactory)               │  ← 注意！不是你的 EOA
│   To:       0xB9BeE3Ad5DeD32853dee862d18C35995cA70c48b│  ← NFT 代理诞生了
│                                                        │
│   Internal Tx #2:                                      │
│   Type:     Call (DELEGATECALL)                        │
│   From:     0xB9Be...c48b (NFT Proxy)                  │
│   To:       0x4a51...78bD (NFT Implementation)          │  ← 初始化调用
└────────────────────────────────────────────────────────┘
```

**这就是为什么你看到代理合约地址出现但找不到对应的交易哈希！**

当 `ProxyFactory.createProxy()` 执行时，它在**内部**用 `new ERC1967Proxy(...)` 创建了新合约。这个创建动作没有独立的交易哈希——它嵌在父交易内部。



## 本项目的完整交易清单

按时间顺序列出部署脚本产生的所有交易：

### 主交易列表（Transactions 标签）

```
Tx #1  Contract Creation
       创建: PriceOracle @ 0xA222D307131770f13344b1A2818BA25828B855f1
       Hash: 0x...(一串64位十六进制)

Tx #2  Method Call: setPriceFeed(address,address,uint256)
       To: 0xA222...55f1 (PriceOracle)
       Hash: 0x...(一串64位十六进制)

Tx #3  Contract Creation
       创建: NFT Implementation @ 0x4a5164a97D3866bc8E6A9C26eE1177d5092778bD
       Hash: 0x...

Tx #4  Contract Creation
       创建: ProxyFactory @ 0x364E08EEcf993303f4E63d3d4412162baDbb83b5
       Hash: 0x...

Tx #5  Method Call: createProxy(address,bytes)
       To: 0x364E...83b5 (ProxyFactory)
       Hash: 0x...
       ↓ 这笔交易内部创建了新合约！见 Internal Txns ↓

Tx #6  Contract Creation
       创建: Auction Implementation @ 0xF49634Ce1c44261a8f5D77671d0d83656fa8ADeb
       Hash: 0x...

Tx #7  Method Call: createProxy(address,bytes)
       To: 0x364E...83b5 (ProxyFactory)
       Hash: 0x...
       ↓ 这笔交易内部也创建了新合约 ↓
```

### 内部交易列表（Internal Txns 标签）

在 **Tx #5** 内部：
```
Internal #1: CREATE → NFT Proxy @ 0xB9BeE3Ad5DeD32853dee862d18C35995cA70c48b
Internal #2: DELEGATECALL → NFT.initiailize("MyNFT", "MNFT", ...)
```

在 **Tx #7** 内部：
```
Internal #1: CREATE → Auction Proxy @ 0x0B614616D1B21F693c918F677309b6F9d6261803
Internal #2: DELEGATECALL → Auction.initialize(oracle, feeRecipient, owner)
```

**总结：7 笔主交易 → 4 次 Contract Creation（主列表）+ 2 次 Internal Creation（内部列表）= 6 个新合约 = 缺少的那 2 个就是代理合约。**



## 为什么你看到的和预期不一样？

### 困惑 1："有些 hash 值我从来没在部署输出里见过"

每个交易都有唯一的 64 位十六进制哈希。部署脚本只输出了**合约地址**，没有输出**交易哈希**。它们是不同的东西：

```
交易哈希: 0x7a3f9b2c1d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b0c1d2e3f4a5b6c7d8e9f0a
          ↑ 64 字符，标识"这笔交易"

合约地址: 0xA222D307131770f13344b1A2818BA25828B855f1
          ↑ 40 字符，标识"这个合约"
```

### 困惑 2："0xF496... 这个地址我没部署过啊？"

`0xF49634Ce1c44261a8f5D77671d0d83656fa8ADeb` 是 **Auction 实现合约**，由部署脚本中 `new Auction()` 这行代码创建。它在 Tx #6 的 Contract Creation 中产生。

你之所以觉得没见过，是因为部署脚本输出中它藏在第 24 行：

```
4. Deploying Auction Contract (UUPS Proxy)...
   Auction Implementation: 0xF49634Ce1c44261a8f5D77671d0d83656fa8ADeb  ← 就是这个！
   Auction Proxy: 0x0B614616D1B21F693c918F677309b6F9d6261803
```

### 困惑 3："代理地址从哪冒出来的？"

代理地址（`0xB9Be...c48b` 和 `0x0B61...1803`）不是在主交易列表中直接创建的——它们在 Internal Transaction 中诞生。你需要：

1. 找到 `createProxy` 的交易哈希（Tx #5 或 #7）
2. 点击进入交易详情页
3. 切换到 **"Internal Txns"** 标签
4. 就能看到代理合约的创建过程



## Etherscan 页面导航指南

### 你的地址主页
```
https://sepolia.etherscan.io/address/0x05Ea984a85a40cDe91203D0f87A57747aBD543D3
```

| 标签 | 显示内容 |
|------|---------|
| **Transactions** | 你的 EOA 发起的全部交易（7 笔部署交易） |
| **Internal Txns** | 由你的交易**触发**但不由你直接发起的内部操作 |
| **Token Transfers** | ERC20/ERC721/ERC1155 代币转移 |

### 单笔交易详情页
```
点击任意 Txn Hash → 进入交易详情
```

| 区域 | 关键信息 |
|------|---------|
| **Overview** | From、To、Value、Gas |
| **To** 栏 | 如果是 `[Contract 0x... Created]` → 这是部署合约的交易 |
| **Internal Txns** 标签 | 这笔交易内部发生了什么（嵌套合约创建、委托调用等） |
| **Logs** 标签 | 合约发出的事件（如 `AuctionCreated`、`BidPlaced`） |

### 合约地址页面
```
https://sepolia.etherscan.io/address/0xA222D307131770f13344b1A2818BA25828B855f1
```

| 标签 | 显示内容 |
|------|---------|
| **Transactions** | 与这个合约交互的所有交易 |
| **Internal Txns** | 合约作为 `from` 或 `to` 的内部操作 |
| **Contract** | 源代码（验证后才显示）、ABI |
| **Read Contract** | 只读函数调用界面（验证后） |
| **Write Contract** | 写入函数调用界面（验证后，需连接钱包） |



## 交易 vs 合约 对照表

```
部署脚本执行了什么              主交易列表                 内部交易列表
──────────────────────────  ──────────────────  ────────────────────────
                            Tx #1: Contract Creation
new PriceOracle()           → PriceOracle
                            0xA222D3...55f1

                            Tx #2: Method Call
oracle.setPriceFeed(ETH)    → PriceOracle.setPriceFeed

                            Tx #3: Contract Creation
new NFT()                   → NFT Implementation
                            0x4a51...78bD

                            Tx #4: Contract Creation
new ProxyFactory()          → ProxyFactory
                            0x364E...83b5

                            Tx #5: Method Call              CREATE → NFT Proxy
proxyFactory.createProxy()  → ProxyFactory.createProxy      0xB9Be...c48b
                                                           DELEGATECALL → NFT.init()

                            Tx #6: Contract Creation
new Auction()               → Auction Implementation
                            0xF496...ADeb

                            Tx #7: Method Call              CREATE → Auction Proxy
proxyFactory.createProxy()  → ProxyFactory.createProxy      0x0B61...1803
                                                           DELEGATECALL → Auction.init()
```



## 速查：从 Etherscan 找答案

| 你想知道的 | 去哪里看 |
|-----------|---------|
| 某个合约是谁部署的？ | 合约地址页 → Contract 标签 → "Contract Creator" |
| 某个合约什么时候创建的？ | 合约地址页 → 第一笔交易的 timestamp |
| 代理合约指向哪个实现？ | 合约地址页 → Read as Proxy → 顶部会显示实现地址 |
| 某笔交易干了什么？ | 交易哈希 → Logs 标签 → 查看事件 |
| 某笔交易内部创建了什么？ | 交易哈希 → Internal Txns 标签 |
| 为什么余额变了？ | 地址页 → 查看 Value 列 + Internal Txns 的 Value |
