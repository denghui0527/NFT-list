/**
 * @title NFT Auction Market — Deploy Script
 * @notice 在本地测试网络或 Sepolia 测试网上部署 NFT 拍卖市场合约
 *
 * ## 使用方法
 *
 * 本地部署（Hardhat 内置网络）：
 * ```
 * npx hardhat run scripts/deploy.ts
 * ```
 *
 * Sepolia 测试网部署：
 * ```
 * # 先设置环境变量
 * export SEPOLIA_RPC_URL="https://sepolia.infura.io/v3/YOUR_KEY"
 * export SEPOLIA_PRIVATE_KEY="your_private_key"
 *
 * npx hardhat run scripts/deploy.ts --network sepolia
 * ```
 *
 * ## Sepolia 上的 Chainlink 价格馈送地址
 *
 * 以下是 Sepolia 测试网上常用的 Chainlink 价格馈送：
 * - ETH/USD: 0x694AA1769357215DE4FAC081bf1f309aDC325306
 * - BTC/USD: 0x1b44F3514812d835EB1BDB0acB33d3fA3351Ee43
 * - LINK/USD: 0xc59E3633BAAC79493d908e63626716e204A45EdF
 * - USDC/USD: 0xA2F78ab2355fe2f984D808B5CeE7FD0A93D5270E
 *
 * 完整列表：https://docs.chain.link/data-feeds/price-feeds/addresses?network=ethereum
 */
import { network } from "hardhat";

async function main() {
  const { ethers } = await network.create();

  const [deployer] = await ethers.getSigners();
  // 检测网络类型：通过 chainId 判断
  const chainId = Number(await ethers.provider.getNetwork().then(n => n.chainId));
  const isLocalNetwork = chainId === 31337; // Hardhat local network chainId

  console.log("=".repeat(60));
  console.log("NFT Auction Market — Deployment");
  console.log("=".repeat(60));
  console.log(`Chain ID: ${chainId}${isLocalNetwork ? " (local)" : " (testnet/mainnet)"}`);
  console.log(`Deployer: ${deployer.address}`);
  console.log(`Balance: ${ethers.formatEther(await ethers.provider.getBalance(deployer.address))} ETH`);
  console.log("");

  // ==================== Step 1: Deploy Mock Contracts (local only) ====================
  let ethFeedAddress: string;
  let usdcFeedAddress: string;

  if (isLocalNetwork) {
    console.log("1. Deploying Mock Chainlink Price Feeds (local network)...");
    const MockAggregatorV3 = await ethers.getContractFactory("MockAggregatorV3");

    const ethFeed = await MockAggregatorV3.deploy(8, 3000_00000000n); // $3,000/ETH
    await ethFeed.waitForDeployment();
    ethFeedAddress = await ethFeed.getAddress();
    console.log(`   ETH/USD Price Feed: ${ethFeedAddress}`);

    const usdcFeed = await MockAggregatorV3.deploy(8, 1_00000000n); // $1.00/USDC
    await usdcFeed.waitForDeployment();
    usdcFeedAddress = await usdcFeed.getAddress();
    console.log(`   USDC/USD Price Feed: ${usdcFeedAddress}`);

    // Deploy Mock USDC
    const MockERC20 = await ethers.getContractFactory("MockERC20");
    const usdc = await MockERC20.deploy("USD Coin", "USDC", 6);
    await usdc.waitForDeployment();
    console.log(`   Mock USDC Token: ${await usdc.getAddress()}`);
  } else {
    // Sepolia real addresses
    console.log("1. Using real Chainlink Price Feeds (testnet)...");
    ethFeedAddress = "0x694AA1769357215DE4FAC081bf1f309aDC325306"; // ETH/USD on Sepolia
    usdcFeedAddress = "0xA2F78ab2355fe2f984D808B5CeE7FD0A93D5270E"; // USDC/USD on Sepolia
    console.log(`   ETH/USD: ${ethFeedAddress}`);
    console.log(`   USDC/USD: ${usdcFeedAddress}`);
  }
  console.log("");

  // ==================== Step 2: Deploy PriceOracle ====================
  console.log("2. Deploying PriceOracle...");
  const PriceOracle = await ethers.getContractFactory("PriceOracle");
  const oracle = await PriceOracle.deploy();
  await oracle.waitForDeployment();
  const oracleAddress = await oracle.getAddress();
  console.log(`   PriceOracle: ${oracleAddress}`);

  // Register price feeds
  const ETH_ADDRESS = "0x0000000000000000000000000000000000000000";
  console.log("   Registering ETH/USD price feed...");
  const tx1 = await oracle.setPriceFeed(ETH_ADDRESS, ethFeedAddress, 3600);
  await tx1.wait();

  if (isLocalNetwork) {
    const MockERC20 = await ethers.getContractFactory("MockERC20");
    // We already deployed USDC above, need to get its address
    // For simplicity, deploy a new one for the USDC feed registration
    // (in production, you'd register the real USDC token address)
  }
  console.log("");

  // ==================== Step 3: Deploy NFT (UUPS Proxy) ====================
  console.log("3. Deploying NFT Contract (UUPS Proxy)...");
  const NFT = await ethers.getContractFactory("NFT");

  // Deploy implementation
  const nftImpl = await NFT.deploy();
  await nftImpl.waitForDeployment();
  console.log(`   NFT Implementation: ${await nftImpl.getAddress()}`);

  // Deploy proxy
  const ProxyFactory = await ethers.getContractFactory("ProxyFactory");
  const proxyFactory = await ProxyFactory.deploy();
  await proxyFactory.waitForDeployment();

  const nftInitData = NFT.interface.encodeFunctionData("initialize", [
    "AuctionNFT",
    "ANFT",
    "https://metadata.example.com/nft/",
    deployer.address, // initialOwner
  ]);

  const nftProxyTx = await proxyFactory.createProxy(await nftImpl.getAddress(), nftInitData);
  const nftProxyReceipt = await nftProxyTx.wait();
  const nftProxyAddress = nftProxyReceipt!.logs[0].address;
  console.log(`   NFT Proxy: ${nftProxyAddress}`);
  console.log("");

  // ==================== Step 4: Deploy Auction (UUPS Proxy) ====================
  console.log("4. Deploying Auction Contract (UUPS Proxy)...");
  const Auction = await ethers.getContractFactory("Auction");

  const auctionImpl = await Auction.deploy();
  await auctionImpl.waitForDeployment();
  console.log(`   Auction Implementation: ${await auctionImpl.getAddress()}`);

  const auctionInitData = Auction.interface.encodeFunctionData("initialize", [
    oracleAddress,
    deployer.address, // feeRecipient (可后续更改)
    deployer.address, // initialOwner
  ]);

  const auctionProxyTx = await proxyFactory.createProxy(await auctionImpl.getAddress(), auctionInitData);
  const auctionProxyReceipt = await auctionProxyTx.wait();
  const auctionProxyAddress = auctionProxyReceipt!.logs[0].address;
  console.log(`   Auction Proxy: ${auctionProxyAddress}`);
  console.log("");

  // ==================== Summary ====================
  console.log("=".repeat(60));
  console.log("DEPLOYMENT SUMMARY");
  console.log("=".repeat(60));
  console.log(`Chain ID:           ${chainId}`);
  console.log(`Deployer:           ${deployer.address}`);
  console.log(`PriceOracle:        ${oracleAddress}`);
  console.log(`NFT Proxy:          ${nftProxyAddress}`);
  console.log(`Auction Proxy:      ${auctionProxyAddress}`);
  console.log(`ProxyFactory:       ${await proxyFactory.getAddress()}`);
  console.log(`ETH/USD Feed:       ${ethFeedAddress}`);
  console.log(`USDC/USD Feed:      ${usdcFeedAddress}`);
  console.log("=".repeat(60));

  console.log("");
  console.log("Next steps:");
  console.log("1. Verify contracts on Etherscan (if on testnet)");
  console.log("2. Fund the deployer account with ETH for gas");
  console.log("3. Mint an NFT through the proxy: nft.connect(owner).safeMint(recipient)");
  console.log("4. Create an auction through the proxy: auction.connect(seller).createAuction(...)");
  console.log("");
  console.log("For Sepolia verification:");
  console.log(`  npx hardhat verify ${oracleAddress}`);
  console.log(`  npx hardhat verify ${nftProxyAddress}`);
  console.log(`  npx hardhat verify ${auctionProxyAddress}`);
}

main().catch((error) => {
  console.error("Deployment failed:", error);
  process.exitCode = 1;
});
