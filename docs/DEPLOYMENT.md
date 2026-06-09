# Deployment Guide — NFT Auction Market

## 部署前准备

### 环境要求

- Node.js >= 18
- npm >= 9
- Hardhat 3.x

### 环境变量

创建 `.env` 文件（或直接设置环境变量）：

```bash
# Sepolia 测试网
export SEPOLIA_RPC_URL="https://sepolia.infura.io/v3/YOUR_INFURA_KEY"
export SEPOLIA_PRIVATE_KEY="your_private_key_here"
```

也可以使用 `.env` 文件 + `dotenv`（需自行安装）。

### 获取测试网 ETH

Sepolia 水龙头：
- https://sepoliafaucet.com/
- https://www.alchemy.com/faucets/ethereum-sepolia

## 本地部署

### 1. 编译合约

```bash
npx hardhat build
```

### 2. 启动本地节点（可选）

```bash
npx hardhat node
```

### 3. 部署到本地 Hardhat 网络

```bash
npm run deploy:local
# 或
npx hardhat run scripts/deploy.ts
```

输出示例：
```
============================================================
NFT Auction Market — Deployment
============================================================
Network: hardhat
Deployer: 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266
Balance: 10000.0 ETH

1. Deploying Mock Chainlink Price Feeds (local network)...
   ETH/USD Price Feed: 0x...
   USDC/USD Price Feed: 0x...
   Mock USDC Token: 0x...

2. Deploying PriceOracle...
   PriceOracle: 0x...

3. Deploying NFT Contract (UUPS Proxy)...
   NFT Implementation: 0x...
   NFT Proxy: 0x...

4. Deploying Auction Contract (UUPS Proxy)...
   Auction Implementation: 0x...
   Auction Proxy: 0x...

============================================================
DEPLOYMENT SUMMARY
============================================================
Network:            hardhat
Deployer:           0x...
PriceOracle:        0x...
NFT Proxy:          0x...
Auction Proxy:      0x...
ETH/USD Feed:       0x...
USDC/USD Feed:      0x...
============================================================
```

## Sepolia 测试网部署

### 1. 设置环境变量

```bash
export SEPOLIA_RPC_URL="https://sepolia.infura.io/v3/YOUR_KEY"
export SEPOLIA_PRIVATE_KEY="your_private_key"
```

### 2. 部署

```bash
npm run deploy:sepolia
# 或
npx hardhat run scripts/deploy.ts --network sepolia
```

部署脚本会自动检测网络类型：
- **本地网络**: 部署模拟 Chainlink 价格馈送和 Mock ERC20
- **Sepolia**: 使用真实的 Chainlink 价格馈送地址

### 3. 记录部署地址

部署完成后，记录所有合约地址：

| 合约 | 代理地址 | 实现地址 |
|------|----------|----------|
| PriceOracle | `0x...` | - |
| NFT | `0x...` (Proxy) | `0x...` (Impl) |
| Auction | `0x...` (Proxy) | `0x...` (Impl) |

### 4. 验证合约（可选）

```bash
npx hardhat verify --network sepolia <ORACLE_ADDRESS>
npx hardhat verify --network sepolia <NFT_IMPL_ADDRESS>
npx hardhat verify --network sepolia <AUCTION_IMPL_ADDRESS>
```

注意：验证的是实现合约地址，不是代理地址。

## 部署后验证

### 1. 铸造一个测试 NFT

```bash
# 使用 Hardhat console 交互
npx hardhat console --network sepolia
```

```javascript
const { ethers } = await network.create();
const [owner] = await ethers.getSigners();
const nft = await ethers.getContractAt("NFT", "NFT_PROXY_ADDRESS");
await nft.connect(owner).safeMint(owner.address);
console.log("NFT minted! Token ID: 1");
```

### 2. 创建拍卖

```javascript
const auction = await ethers.getContractAt("Auction", "AUCTION_PROXY_ADDRESS");

// 授权 Auction 转移 NFT
await nft.connect(owner).approve("AUCTION_PROXY_ADDRESS", 1);

// 创建 ETH 拍卖
await auction.connect(owner).createAuction(
  "NFT_PROXY_ADDRESS",
  1,
  ethers.parseEther("0.01"),  // minBid
  86400,                       // duration (1 day)
  0,                            // PaymentToken.ETH
  "0x0000000000000000000000000000000000000000"
);
```

### 3. 验证 Chainlink 价格

```javascript
const oracle = await ethers.getContractAt("PriceOracle", "ORACLE_ADDRESS");
const usdValue = await oracle.getETHUSDPrice(ethers.parseEther("1.0"));
console.log(`1 ETH = $${Number(usdValue) / 1e8}`);
```

## 网络配置

本项目配置了以下网络（在 `hardhat.config.ts` 中）：

| 网络名 | 类型 | 用途 |
|--------|------|------|
| `hardhatMainnet` | EDR 模拟 | 本地 L1 测试 |
| `hardhatOp` | EDR 模拟 | 本地 Optimism 测试 |
| `sepolia` | HTTP | Sepolia 测试网部署 |
