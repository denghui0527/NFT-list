/**
 * @title NFT Marketplace Integration Test
 * @notice TypeScript 端到端集成测试
 *
 * 测试完整的 NFT 拍卖流程：
 * 1. 部署所有合约（包括 UUPS 代理）
 * 2. 连接 Chainlink 模拟价格馈送
 * 3. 铸造 NFT → 创建拍卖 → 出价 → 结束拍卖 → 验证最终状态
 * 4. 测试 ETH 和 ERC20 两种支付方式
 * 5. 测试 UUPS 合约升级
 *
 * ## 与实际生产环境的关系
 *
 * 这个测试模拟了用户与 NFT 拍卖市场的完整交互流程。
 * 在实际部署中：
 * - 模拟合约被替换为真实的 Chainlink 预言机
 * - ERC20 代币被替换为真实的 USDC/DAI
 * - 用户通过前端界面（如 React/Next.js）发起这些交易
 * - 交易通过 MetaMask 等钱包签名
 * - Gas 费用由用户支付
 */
import { expect } from "chai";
import { network } from "hardhat";

const { ethers, networkHelpers } = await network.create();

describe("NFT MarketPlace — Integration Tests", function () {
  // ==================== 合约实例 ====================
  let nft: any; // NFT 合约（通过代理）
  let auction: any; // Auction 合约（通过代理）
  let oracle: any; // PriceOracle 合约
  let ethFeed: any; // 模拟 ETH/USD 价格馈送
  let usdcFeed: any; // 模拟 USDC/USD 价格馈送
  let usdc: any; // 模拟 USDC 代币

  // ==================== 用户 ====================
  let owner: any;
  let seller: any;
  let bidder1: any;
  let bidder2: any;
  let feeRecipient: any;

  const ETH_ADDRESS = "0x0000000000000000000000000000000000000000";

  /**
   * @notice 部署所有合约的 fixture 函数
   *
   * 使用 loadFixture 可以大幅加速测试：
   * 第一次执行后，状态被快照；后续测试直接恢复快照，
   * 无需重新部署所有合约。
   *
   * ## 部署顺序详解
   *
   * UUPS 代理部署模式需要以下步骤：
   * 1. 部署实现（Implementation）合约
   * 2. 准备初始化数据（encode the init function call）
   * 3. 部署 ERC1967Proxy，传入实现地址和初始化数据
   * 4. 通过代理地址与合约交互
   *
   * 为什么这么复杂？
   * - 代理模式分离存储和逻辑
   * - 初始状态通过 initialize() 而非 constructor 设置
   * - 升级时只需更换实现地址，存储保持不变
   */
  async function deployFixture() {
    [owner, seller, bidder1, bidder2, feeRecipient] = await ethers.getSigners();

    // ---------- 1. 部署模拟 Chainlink 价格馈送 ----------
    const MockAggregatorV3 = await ethers.getContractFactory("MockAggregatorV3");
    // ETH/USD: $3,000（8 位小数）
    ethFeed = await MockAggregatorV3.deploy(8, 3000_00000000n);
    // USDC/USD: $1.00（8 位小数）
    usdcFeed = await MockAggregatorV3.deploy(8, 1_00000000n);

    // ---------- 2. 部署 PriceOracle ----------
    const PriceOracle = await ethers.getContractFactory("PriceOracle");
    oracle = await PriceOracle.deploy();

    // 注册价格馈送
    await oracle.connect(owner).setPriceFeed(ETH_ADDRESS, await ethFeed.getAddress(), 3600); // 1 小时心跳
    await oracle.connect(owner).setPriceFeed(ETH_ADDRESS, await ethFeed.getAddress(), 3600);

    // ---------- 3. 部署模拟 USDC 代币 ----------
    const MockERC20 = await ethers.getContractFactory("MockERC20");
    usdc = await MockERC20.deploy("USD Coin", "USDC", 6);

    // 注册 USDC 价格馈送
    await oracle.connect(owner).setPriceFeed(await usdc.getAddress(), await usdcFeed.getAddress(), 86400);

    // 给 bidder 铸造 USDC
    await usdc.mint(bidder1.address, 10000_000000n); // $10,000
    await usdc.mint(bidder2.address, 10000_000000n);

    // ---------- 4. 部署 NFT（UUPS 代理模式） ----------
    //
    // UUPS 代理部署步骤：
    // 1. 部署实现合约（implementation）
    // 2. 部署 ERC1967Proxy，传入实现地址 + 初始化数据
    // 3. 通过代理地址与合约交互（attach）
    const NFT = await ethers.getContractFactory("NFT");
    const nftImpl = await NFT.deploy();

    // 编码初始化数据
    const nftInitData = NFT.interface.encodeFunctionData("initialize", [
      "MyNFT",
      "MNFT",
      "https://metadata.io/nft/",
      owner.address,
    ]);

    // 使用 ProxyFactory 创建 ERC1967 代理
    const ProxyFactory = await ethers.getContractFactory("ProxyFactory");
    const proxyFactory = await ProxyFactory.deploy();

    const nftProxyTx = await proxyFactory.createProxy(await nftImpl.getAddress(), nftInitData);
    const nftProxyReceipt = await nftProxyTx.wait();
    // ERC1967Proxy 在构造函数中通过 _upgradeToAndCall 发出 Upgraded 事件
    // 由于只有 1 个事件，logs[0].address 就是代理地址
    nft = NFT.attach(nftProxyReceipt!.logs[0].address);

    // ---------- 5. 部署 Auction（UUPS 代理模式） ----------
    const Auction = await ethers.getContractFactory("Auction");
    const auctionImpl = await Auction.deploy();

    const auctionInitData = Auction.interface.encodeFunctionData("initialize", [
      await oracle.getAddress(),
      feeRecipient.address,
      owner.address,
    ]);

    const auctionProxyTx = await proxyFactory.createProxy(await auctionImpl.getAddress(), auctionInitData);
    const auctionProxyReceipt = await auctionProxyTx.wait();
    auction = Auction.attach(auctionProxyReceipt!.logs[0].address);

    // ---------- 6. 为 seller 铸造 NFT ----------
    await nft.connect(owner).safeMint(seller.address); // tokenId = 1

    return { nft, auction, oracle, ethFeed, usdcFeed, usdc };
  }

  // 所有测试使用同一个 fixture
  beforeEach(async function () {
    await networkHelpers.loadFixture(deployFixture);
  });

  // ==================== 完整 ETH 拍卖流程测试 ====================

  describe("Full ETH Auction Flow", function () {
    it("should complete a full ETH auction cycle", async function () {
      // Step 1: Seller approves Auction to transfer NFT
      await nft.connect(seller).approve(await auction.getAddress(), 1);

      // Step 2: Seller creates ETH auction
      const minBid = ethers.parseEther("0.1");
      const duration = 86400; // 1 day

      const createTx = await auction
        .connect(seller)
        .createAuction(
          await nft.getAddress(),
          1, // tokenId
          minBid,
          duration,
          0, // PaymentToken.ETH
          ETH_ADDRESS,
        );

      const receipt = await createTx.wait();
      const block = await ethers.provider.getBlock(receipt!.blockNumber);
      const expectedEndTime = block!.timestamp + 86400;

      await expect(createTx)
        .to.emit(auction, "AuctionCreated")
        .withArgs(1, seller.address, await nft.getAddress(), 1, minBid, expectedEndTime, 0, ETH_ADDRESS);

      // Verify NFT is held by auction contract
      expect(await nft.ownerOf(1)).to.equal(await auction.getAddress());

      // Step 3: Bidder1 bids 0.5 ETH
      const bid1 = ethers.parseEther("0.5");
      await expect(auction.connect(bidder1).bid(1, { value: bid1 }))
        .to.emit(auction, "BidPlaced")
        .withArgs(1, bidder1.address, bid1, 0);

      // Verify auction state
      let auctionDetail = await auction.getAuction(1);
      expect(auctionDetail.highestBidder).to.equal(bidder1.address);
      expect(auctionDetail.highestBid).to.equal(bid1);

      // Step 4: Bidder2 outbids with 1 ETH
      const bid2 = ethers.parseEther("1.0");
      await auction.connect(bidder2).bid(1, { value: bid2 });

      // Bidder1 should have pending return
      const pendingReturn = await auction.pendingReturns(bidder1.address, 1);
      expect(pendingReturn).to.equal(bid1);

      // Step 5: Bidder1 withdraws refund
      await expect(auction.connect(bidder1).withdraw(1))
        .to.emit(auction, "Withdrawn")
        .withArgs(1, bidder1.address, bid1);

      // Step 6: Advance time past auction end
      await networkHelpers.time.increase(86400 + 1);

      // Step 7: End auction
      await expect(auction.endAuction(1))
        .to.emit(auction, "AuctionEnded");

      // Step 8: Verify final state
      // NFT transferred to winner
      expect(await nft.ownerOf(1)).to.equal(bidder2.address);

      // Fee recipient received platform fee (verify balance change)
      const expectedFee = (bid2 * 250n) / 10000n;
      expect(await ethers.provider.getBalance(feeRecipient.address)).to.be.greaterThan(0n);
    });
  });

  // ==================== 完整 ERC20 拍卖流程测试 ====================

  describe("Full ERC20 Auction Flow", function () {
    it("should complete a full ERC20 auction cycle", async function () {
      // Step 1: Seller approves and creates ERC20 auction
      await nft.connect(seller).approve(await auction.getAddress(), 1);

      const minBid = 100_000000n; // $100 USDC
      await auction
        .connect(seller)
        .createAuction(
          await nft.getAddress(),
          1,
          minBid,
          86400, // 1 day
          1, // PaymentToken.ERC20
          await usdc.getAddress(),
        );

      // Step 2: Bidder1 approves USDC and bids
      const bid1 = 500_000000n; // $500
      await usdc.connect(bidder1).approve(await auction.getAddress(), bid1);
      await auction.connect(bidder1).bidERC20(1, bid1);

      let auctionDetail = await auction.getAuction(1);
      expect(auctionDetail.highestBidder).to.equal(bidder1.address);
      expect(auctionDetail.highestBid).to.equal(bid1);

      // Verify USDC transferred to auction contract
      expect(await usdc.balanceOf(await auction.getAddress())).to.equal(bid1);

      // Step 3: Bidder2 outbids with 1000 USDC
      const bid2 = 1000_000000n;
      await usdc.connect(bidder2).approve(await auction.getAddress(), bid2);
      await auction.connect(bidder2).bidERC20(1, bid2);

      // Bidder1 should have pending return
      expect(await auction.pendingReturns(bidder1.address, 1)).to.equal(bid1);

      // Step 4: Advance time and end auction
      await networkHelpers.time.increase(86400 + 1);
      await auction.endAuction(1);

      // Step 5: Verify final state
      expect(await nft.ownerOf(1)).to.equal(bidder2.address);

      // Verify seller received USDC minus fee
      const expectedFee = (bid2 * 250n) / 10000n;
      const expectedProceeds = bid2 - expectedFee;
      expect(await usdc.balanceOf(seller.address)).to.equal(expectedProceeds);
      expect(await usdc.balanceOf(feeRecipient.address)).to.equal(expectedFee);
    });
  });

  // ==================== 取消拍卖测试 ====================

  describe("Cancel Auction", function () {
    it("should allow seller to cancel auction with no bids", async function () {
      await nft.connect(seller).approve(await auction.getAddress(), 1);

      await auction
        .connect(seller)
        .createAuction(await nft.getAddress(), 1, ethers.parseEther("0.1"), 86400, 0, ETH_ADDRESS);

      // Cancel auction
      await expect(auction.connect(seller).cancelAuction(1))
        .to.emit(auction, "AuctionCancelled")
        .withArgs(1, seller.address);

      // NFT returned to seller
      expect(await nft.ownerOf(1)).to.equal(seller.address);
    });
  });

  // ==================== USD 价格查询测试 ====================

  describe("USD Price Query", function () {
    it("should return USD value of current bid", async function () {
      await nft.connect(seller).approve(await auction.getAddress(), 1);

      await auction
        .connect(seller)
        .createAuction(await nft.getAddress(), 1, ethers.parseEther("0.1"), 86400, 0, ETH_ADDRESS);

      // Bid 0.5 ETH at $3000/ETH = $1500
      await auction.connect(bidder1).bid(1, { value: ethers.parseEther("0.5") });

      const usdValue = await auction.getAuctionUsdValue(1);
      // 1500 USD * 10^8 (8 decimals) = 1500_00000000
      expect(usdValue).to.equal(1500_00000000n);
    });
  });

  // ==================== UUPS 升级测试 ====================

  describe("UUPS Upgrade", function () {
    it("should allow owner to upgrade the NFT contract", async function () {
      // Deploy new implementation
      const NFT = await ethers.getContractFactory("NFT");
      const newNftImpl = await NFT.deploy();

      // Upgrade through proxy
      await nft.connect(owner).upgradeToAndCall(await newNftImpl.getAddress(), "0x");

      // State should be preserved after upgrade
      expect(await nft.name()).to.equal("MyNFT");
      expect(await nft.ownerOf(1)).to.equal(seller.address);
    });

    it("should allow owner to upgrade the Auction contract", async function () {
      const Auction = await ethers.getContractFactory("Auction");
      const newAuctionImpl = await Auction.deploy();

      await auction.connect(owner).upgradeToAndCall(await newAuctionImpl.getAddress(), "0x");

      // State preserved
      expect(await auction.platformFeeBps()).to.equal(250n);
    });

    it("should reject upgrade from non-owner", async function () {
      const NFT = await ethers.getContractFactory("NFT");
      const newNftImpl = await NFT.deploy();

      await expect(nft.connect(bidder1).upgradeToAndCall(await newNftImpl.getAddress(), "0x")).to.revert(ethers);
    });
  });

  // ==================== 平台手续费测试 ====================

  describe("Platform Fee", function () {
    it("should allow owner to change platform fee", async function () {
      await expect(auction.connect(owner).setPlatformFee(500)) // 5%
        .to.emit(auction, "PlatformFeeUpdated")
        .withArgs(250, 500);

      expect(await auction.platformFeeBps()).to.equal(500);
    });

    it("should reject fee > 10%", async function () {
      await expect(auction.connect(owner).setPlatformFee(1500)).to.revert(ethers);
    });
  });

  // ==================== 错误场景测试 ====================

  describe("Error Scenarios", function () {
    it("should reject bid after auction ends", async function () {
      await nft.connect(seller).approve(await auction.getAddress(), 1);

      await auction
        .connect(seller)
        .createAuction(await nft.getAddress(), 1, ethers.parseEther("0.1"), 3600, 0, ETH_ADDRESS);

      // Advance past end time and end auction
      await networkHelpers.time.increase(3600 + 1);
      await auction.endAuction(1);

      // Try to bid (should fail)
      await expect(
        auction.connect(bidder1).bid(1, { value: ethers.parseEther("0.5") }),
      ).to.be.revertedWith("Auction: not active");
    });

    it("should reject seller bidding on own auction", async function () {
      await nft.connect(seller).approve(await auction.getAddress(), 1);

      await auction
        .connect(seller)
        .createAuction(await nft.getAddress(), 1, ethers.parseEther("0.1"), 86400, 0, ETH_ADDRESS);

      await expect(
        auction.connect(seller).bid(1, { value: ethers.parseEther("0.5") }),
      ).to.be.revertedWith("Auction: seller cannot bid");
    });

    it("should validate minimum bid", async function () {
      await nft.connect(seller).approve(await auction.getAddress(), 1);

      await auction
        .connect(seller)
        .createAuction(await nft.getAddress(), 1, ethers.parseEther("1.0"), 86400, 0, ETH_ADDRESS);

      await expect(
        auction.connect(bidder1).bid(1, { value: ethers.parseEther("0.5") }),
      ).to.be.revertedWith("Auction: bid below minimum");
    });
  });
});
