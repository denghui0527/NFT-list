# 合约验证完整指南

## 什么是合约验证？为什么要验证？

### 问题

区块链上的合约是以**字节码**（bytecode）形式存储的——一串人类无法读懂的十六进制字符。

```
// 链上存储的合约（不可读）
0x608060405234801561001057600080fd5b50600436106100...
```

### 验证做了什么？

合约验证将**源代码**上传到 Etherscan，Etherscan 用相同的编译器设置重新编译你的代码，然后将编译结果与链上的字节码逐一比对。如果完全匹配，说明"链上的字节码确实是这段源代码编译出来的"。

```
链上字节码 ←→ 本地源码重新编译后的字节码
    │                    │
    └────── 匹配！✅ ──────┘
```

### 验证后你能得到什么？

- ✅ 源码在 Etherscan 上公开可见，任何人都能审计
- ✅ Etherscan 自动生成 Read/Write 合约交互界面
- ✅ 用户不需要懂 Solidity 也能通过网页调用合约函数
- ✅ 项目可信度大幅提升



## 第一步：获取 Etherscan API Key

### 1.1 注册 Etherscan 账号

访问 https://etherscan.io/register ，免费注册。

### 1.2 创建 API Key

登录后访问 https://etherscan.io/myapikey ，点击 **Add** 创建一个新 Key。

### 1.3 配置到项目

将 API Key 写入 `.env` 文件：

```bash
# .env
ETHERSCAN_API_KEY="你的API_KEY"
```

**安全提醒：`.env` 文件不要提交到 Git！** 确保 `.gitignore` 里包含 `.env`。



## 第二步：配置 Hardhat

### 2.1 安装验证插件

```bash
npm install @nomicfoundation/hardhat-verify
```

（本项目中已随 `hardhat-toolbox-mocha-ethers` 自动安装）

### 2.2 修改 hardhat.config.ts

```typescript
import dotenv from "dotenv";
dotenv.config();

export default defineConfig({
  // ... 其他配置 ...

  verify: {
    etherscan: {
      apiKey: process.env.ETHERSCAN_API_KEY,
    },
  },
});
```

`verify.etherscan.apiKey` 告诉 Hardhat 用哪个 Key 去调用 Etherscan 的验证 API。



## 第三步：理解验证的对象

部署后，链上有 7 个合约地址，但**不是每个都需要手动验证**：

```
部署结果：
┌──────────────────────────────────────────────────────────┐
│                                                          │
│  需要验证的（4个）：                                       │
│  ├── PriceOracle       0xA222...  ← 独立合约，直接验证     │
│  ├── NFT 实现          0x4a51...  ← UUPS 实现合约          │
│  ├── Auction 实现      0xF496...  ← UUPS 实现合约          │
│  └── ProxyFactory      0x364E...  ← 独立合约，直接验证     │
│                                                          │
│  不需要手动验证的（自动识别）：                              │
│  ├── NFT 代理          0xB9Be...  ← ERC1967Proxy 标准字节码 │
│  └── Auction 代理      0x0B61...  ← ERC1967Proxy 标准字节码 │
│                                                          │
│  说明：                                                   │
│  用户通过「代理地址」交互，Etherscan 检测到它是 ERC-1967   │
│  代理后，会自动显示「实现合约」的代码和接口。                │
│  所以只需要验证实现合约，代理自动关联。                      │
│                                                          │
└──────────────────────────────────────────────────────────┘
```

### 为什么验证实现合约而不是代理合约？

```
用户 → NFT 代理 (0xB9Be...) → delegatecall → NFT 实现 (0x4a51...)
         ↑                                      ↑
    存储在这里                              代码在这里
    (Etherscan 自动识别代理)               (需要验证这个)
```

`delegatecall` 的原理：执行实现合约的代码，但读写代理合约的存储。Etherscan 通过读取 ERC-1967 标准存储槽（slot `0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc`）自动找到实现地址。



## 第四步：执行验证

### 验证命令格式

```bash
npx hardhat verify --network <网络名> <合约地址> [构造参数...]
```

### 4.1 验证 PriceOracle

```bash
npx hardhat verify --network sepolia 0xA222D307131770f13344b1A2818BA25828B855f1
```

**没有构造参数**——虽然 PriceOracle 构造函数是 `Ownable(msg.sender)`，但 `msg.sender` 是部署时的调用者，不需要作为验证参数传入。

**实际输出及解读：**

```
=== Etherscan ===

📤 Submitted source code for verification on Etherscan:
  contracts/PriceOracle.sol:PriceOracle          ← 告诉你要验证哪个文件里的哪个合约
  Address: 0xA222D307131770f13344b1A2818BA25828B855f1

⏳ Waiting for verification result...

The initial verification attempt ... failed using the minimal compiler input.
Trying again with the full solc input ...               ← 第一次用最小输入失败（正常现象）
                                                         第二次用完整编译输入重试

✅ Contract verified successfully on Etherscan!         ← 验证成功！
  Explorer: https://sepolia.etherscan.io/address/0xA222D3...#code
```

**"minimal compiler input failed" 是正常的吗？** 是的。Hardhat 先尝试只提交 PriceOracle.sol 这一个文件的最小输入；如果因为依赖（OpenZeppelin、Chainlink 等）导致不匹配，它会自动用完整编译输入重试。**第二次几乎总能成功。**

### 4.2 验证 NFT 实现

```bash
npx hardhat verify --network sepolia 0x4a5164a97D3866bc8E6A9C26eE1177d5092778bD
```

**同样没有构造参数。** NFT 的构造函数只有 `_disableInitializers()`，没有任何需要传入的参数。

```
✅ Contract verified successfully on Etherscan!
  contracts/NFT.sol:NFT
  Explorer: https://sepolia.etherscan.io/address/0x4a51...#code
```

### 4.3 验证 Auction 实现

```bash
npx hardhat verify --network sepolia 0xF49634Ce1c44261a8f5D77671d0d83656fa8ADeb
```

```
✅ Contract verified successfully on Etherscan!
  contracts/Auction.sol:Auction
  Explorer: https://sepolia.etherscan.io/address/0xF496...#code
```

### 4.4 验证 ProxyFactory

```bash
npx hardhat verify --network sepolia 0x364E08EEcf993303f4E63d3d4412162baDbb83b5
```

```
✅ Contract verified successfully on Etherscan!
  contracts/ProxyFactory.sol:ProxyFactory
  Explorer: https://sepolia.etherscan.io/address/0x364E...#code
```

### 4.5 代理合约怎么办？

尝试验证代理合约：

```bash
npx hardhat verify --network sepolia 0xB9BeE3Ad5DeD32853dee862d18C35995cA70c48b
```

```
HHE80009: The address contains a contract whose bytecode
does not match any of your local contracts.
```

**这是正常的！** 代理合约是 OpenZeppelin 的 `ERC1967Proxy`，不是我们项目里写的合约。Hardhat 在我们本地项目中找不到匹配的源码。

**但实际上已经自动处理了：**
- Blockscout 和 Sourcify 会自动验证 ERC1967Proxy（已知的标准合约）
- Etherscan 检测到实现合约已验证后，会自动在代理页面上显示实现合约的接口

访问 NFT 代理地址的 Etherscan 页面，你会看到三个 Tab：
- **Code**: 显示字节码（ERC1967Proxy 的标准代码）
- **Read as Proxy**: 自动读取实现合约的只读方法
- **Write as Proxy**: 自动生成实现合约的写入方法



## 第五步：验证后检查

### 5.1 在 Etherscan 上查看已验证的代码

打开任意一个验证成功的地址，点击 **Contract** 标签：

```
https://sepolia.etherscan.io/address/0xA222D307131770f13344b1A2818BA25828B855f1#code
```

你应该看到：
- ✅ 绿色的 "Contract Source Code Verified" 标记
- ✅ 完整的 Solidity 源代码
- ✅ 构造函数参数（如果有的话）
- ✅ 编译器版本和优化设置

### 5.2 通过 Etherscan 直接交互

验证后，**Read Contract** 和 **Write Contract** 标签会自动生成：

```
┌─────────────────────────────────────────┐
│  Contract  │  Read Contract  │  Write Contract  │
├─────────────────────────────────────────┤
│                                         │
│  ✓ name() → "MyNFT"                     │
│  ✓ ownerOf(1) → 0x05Ea...              │
│  ✓ nextTokenId() → 2                    │
│                                         │
│  Write:                                 │
│  ✓ safeMint(address to)                │
│  ✓ setBaseURI(string newBaseURI)       │
│                                         │
│  连接 MetaMask 后可以直接在网页上调用     │
└─────────────────────────────────────────┘
```

### 5.3 验证代理关联

访问 NFT 代理地址 `0xB9BeE3Ad5DeD32853dee862d18C35995cA70c48b`：
- 点击 **Read as Proxy** → 应该能看到 NFT 实现合约的所有读取方法
- 点击 **Write as Proxy** → 应该能看到 NFT 实现合约的所有写入方法



## 完整命令速查

```bash
# ===== 一次性列出所有验证命令 =====

# 1. PriceOracle（独立合约，无构造参数）
npx hardhat verify --network sepolia 0xA222D307131770f13344b1A2818BA25828B855f1

# 2. NFT 实现（UUPS 实现，构造参数为空）
npx hardhat verify --network sepolia 0x4a5164a97D3866bc8E6A9C26eE1177d5092778bD

# 3. Auction 实现（UUPS 实现，构造参数为空）
npx hardhat verify --network sepolia 0xF49634Ce1c44261a8f5D77671d0d83656fa8ADeb

# 4. ProxyFactory（独立合约，无构造参数）
npx hardhat verify --network sepolia 0x364E08EEcf993303f4E63d3d4412162baDbb83b5
```



## 常见问题排查

### Q1: "already verified"
```
HHE80022: The contract ... is already verified.
```

**原因：** 这个合约已经被验证过了。不需要重复操作。

### Q2: "bytecode does not match"
```
HHE80009: The address contains a contract whose bytecode
does not match any of your local contracts.
```

**可能原因：**
1. 验证的是代理合约而非实现合约 → 验证实现合约地址
2. 部署后修改了源代码但没重新编译 → 用 `npx hardhat build` 重新编译
3. 部署时用了不同的编译器版本或优化设置 → 检查 `hardhat.config.ts` 与部署时一致
4. 构造函数参数不对 → 检查是否有遗漏的参数

### Q3: "Failed to verify" 一直失败

**调试步骤：**
```bash
# 1. 确认编译和部署用的是同一份代码
npx hardhat build

# 2. 检查合约地址是否正确
# 3. 检查网络是否正确（--network sepolia）
# 4. 尝试用 --force 强制重新验证
npx hardhat verify --network sepolia --force <地址>
```

### Q4: 如何验证有构造参数的合约？

```bash
# 示例：如果 PriceOracle 构造函数接受一个 address 参数
npx hardhat verify --network sepolia 0x... "0x1234..."
#                                              ↑
#                                         参数跟在地址后面，空格分隔

# 多个参数
npx hardhat verify --network sepolia 0x... "arg1" "arg2" 123
```

### Q5: 修改合约后重新部署，需要重新验证吗？

**是的。** 每次部署新地址都需要重新验证。旧地址的验证记录会保留。



## UUPS 验证的特殊说明

### 实现合约的构造函数

NFT 和 Auction 的构造函数都是：

```solidity
/// @custom:oz-upgrades-unsafe-allow constructor
constructor() {
    _disableInitializers();
}
```

`_disableInitializers()` 是 OpenZeppelin 的内部函数，不需要传参。验证时**不需要提供任何构造参数**。

### 为什么验证实现而不是代理？

| | 代理合约 | 实现合约 |
|---|---|---|
| 包含代码？ | 否（只有 delegatecall 逻辑） | **是（所有业务逻辑）** |
| 需要验证？ | 否（Etherscan 自动识别） | **是** |
| 用户交互？ | **是（所有交易发往代理）** | 否（直接调用会被 `_disableInitializers` 阻止） |
| 升级时 | 不变（同一个代理地址） | 部署新的实现 → 验证新实现 |

### 代理合约在 Etherscan 上的显示

Etherscan 检测到合约是 ERC-1967 代理后会：
1. 读取 `_IMPLEMENTATION_SLOT`（`0x360894a...`）找到实现地址
2. 如果实现合约已验证，在代理页面上显示实现的 Read/Write 接口
3. 在 **Contract** 标签下显示 "This is a proxy contract"



## 本项目的验证结果

| # | 合约 | 地址 | 状态 |
|---|------|------|:--:|
| 1 | PriceOracle | `0xA222D307131770f13344b1A2818BA25828B855f1` | ✅ |
| 2 | NFT 实现 | `0x4a5164a97D3866bc8E6A9C26eE1177d5092778bD` | ✅ |
| 3 | Auction 实现 | `0xF49634Ce1c44261a8f5D77671d0d83656fa8ADeb` | ✅ |
| 4 | ProxyFactory | `0x364E08EEcf993303f4E63d3d4412162baDbb83b5` | ✅ |

部署网络：Sepolia (Chain ID: 11155111)
验证时间：2026-06-09
