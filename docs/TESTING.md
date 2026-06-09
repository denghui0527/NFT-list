# Testing Guide — NFT Auction Market

## 测试总览

本项目有两层测试：

| 测试层 | 语言 | 框架 | 用途 | 文件 |
|--------|------|------|------|------|
| Solidity 单元测试 | Solidity | forge-std | 合约函数级单元测试 | `contracts/test/*.t.sol` |
| TypeScript 集成测试 | TypeScript | Mocha + Chai + ethers | 端到端业务流程 | `test/NFTMarketplace.ts` |

## 测试覆盖

### NFT 合约 (NFT.t.sol) — 17 测试

- ✅ 初始化（名称、符号、URI、所有者）
- ✅ NFT 铸造（单个、批量、多接收者）
- ✅ Token URI（正确拼接、不存在的 tokenId）
- ✅ 基础 URI 更新（仅所有者）
- ✅ NFT 转移（直接转移、授权转移）
- ✅ 授权管理（approve、setApprovalForAll）
- ✅ 权限控制（非所有者操作被拒绝）
- ✅ UUPS 升级（仅所有者、状态保持）

### 拍卖合约 (Auction.t.sol) — 43 测试

- ✅ 合约初始化（预言机地址、手续费率）
- ✅ 拍卖创建（ETH 和 ERC20 支付方式）
- ✅ ETH 出价（单个、多个、事件）
- ✅ ERC20 出价（单个、多个、授权检查）
- ✅ 拍卖结束（有出价、无出价、ETH/ERC20 结算）
- ✅ 拍卖取消（仅卖家、仅无出价时）
- ✅ 退款提取（超过出价后退款）
- ✅ 平台手续费（设置、最大限制、权限）
- ✅ 错误处理（所有 revert 场景）
- ✅ 时间逻辑（拍卖激活状态）
- ✅ UUPS 升级

### 价格预言机 (PriceOracle.t.sol) — 14 测试

- ✅ 价格馈送管理（注册、批量注册、权限）
- ✅ ETH/USD 价格查询（精度验证）
- ✅ 过期价格检测（心跳检查）
- ✅ 零价格/无效价格处理
- ✅ 不同精度适配
- ✅ 事件触发

### TypeScript 集成测试 — 14 测试

- ✅ 完整 ETH 拍卖流程（创建→出价→结算→验证）
- ✅ 完整 ERC20 拍卖流程
- ✅ 取消拍卖
- ✅ USD 价格查询
- ✅ UUPS 合约升级（NFT 和 Auction、权限检查）
- ✅ 平台手续费管理
- ✅ 错误场景（拍卖结束后出价、卖家自出价、最小出价）

## 运行测试

### 运行所有测试

```bash
npm test
# 或
npx hardhat test
```

### 仅运行 Solidity 测试

```bash
npm run test:solidity
# 或
npx hardhat test solidity
```

### 仅运行 TypeScript 测试

```bash
npm run test:mocha
# 或
npx hardhat test mocha
```

### 带覆盖率

```bash
npm run coverage
# 或
npx hardhat test --coverage
```

### 类型检查

```bash
npm run typecheck
# 或
npx tsc --noEmit
```

## 预期测试结果

```
Running Solidity tests

  contracts/test/NFT.t.sol:NFTTest
    ✔ 17 passing

  contracts/test/Auction.t.sol:AuctionTest
    ✔ 43 passing

  contracts/test/PriceOracle.t.sol:PriceOracleTest
    ✔ 14 passing

Running Mocha tests

  NFT MarketPlace — Integration Tests
    ✔ 14 passing

Total: 88 tests passing
```

## 测试最佳实践

### 1. 使用 fixture 加速测试
```typescript
const { ethers, networkHelpers } = await network.create();
const { ... } = await networkHelpers.loadFixture(deployFixture);
```

### 2. 每条测试保持独立
- Solidity: `setUp()` 在每个 `test_` 前执行
- TypeScript: `beforeEach` + `loadFixture` 确保状态隔离

### 3. 覆盖正常路径和错误路径
- 每个功能的成功场景
- 每个功能的 revert 场景（权限、状态、参数）
- 边界条件（0 值、最大值、时间边界）

### 4. 使用 Chai 匹配器验证链上行为
```typescript
await expect(tx).to.emit(contract, "EventName");
await expect(tx).to.be.revertedWith("error message");
await expect(tx).to.be.revertedWithCustomError(contract, "ErrorName");
```
