// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import { IERC721 } from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import { IERC721Receiver } from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { OwnableUpgradeable } from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import { UUPSUpgradeable } from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { Initializable } from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";

/**
 * @title Auction
 * @notice NFT 拍卖市场合约，支持 ETH 和 ERC20 出价，集成 Chainlink 价格转换
 *
 * ## 业务逻辑详解
 *
 * ### 拍卖生命周期
 * ```
 * 创建拍卖 → 接受出价 → 拍卖结束 → 结算
 *                ↓
 *              取消（无出价时）
 * ```
 *
 * ### 1. 创建拍卖（Create Auction）
 * - 卖家指定 NFT 合约地址、tokenId、最小出价、持续时间、支付方式
 * - 卖家需要先 approve 本合约转移 NFT
 * - 创建时 NFT 转移到本合约托管
 *
 * ### 2. 出价（Bid）
 * - 出价必须 > 当前最高出价 且 >= 最小出价
 * - 被超过的出价者可以提取退款
 * - 支持 ETH（直接随交易发送）和 ERC20（需要先 approve）
 *
 * ### 3. 结束拍卖（End Auction）
 * - 拍卖时间到期后任何人可以触发结束
 * - 有出价：NFT 转移给最高出价者，资金转移给卖家（扣除手续费）
 * - 无出价：NFT 归还卖家
 *
 * ### 4. 取消拍卖（Cancel Auction）
 * - 卖家可以在无人出价时取消
 * - NFT 归还卖家
 *
 * ### 5. 退款提取（Withdraw）
 * - 被超过的出价者主动提取退款（Pull-over-Push 模式）
 *
 * ## 安全设计
 *
 * ### 拉取而非推送（Pull over Push）
 * 退款时不给出价者主动转账，而是记录可提取金额，
 * 由用户自己提取。这防止了：
 * - 恶意合约接收者导致交易回滚
 * - Gas 耗尽攻击
 *
 * ### 检查-效果-交互（Checks-Effects-Interactions）
 * 先修改状态，再执行外部调用，防止重入攻击。
 *
 * ### 重入保护（ReentrancyGuard）
 * 关键函数标记 nonReentrant，防止在同一交易中重复调用。
 *
 * ### NFT 托管
 * 拍卖期间 NFT 由合约持有，防止卖家双重交易。
 */
contract Auction is Initializable, OwnableUpgradeable, UUPSUpgradeable, ReentrancyGuard, IERC721Receiver {
    using SafeERC20 for IERC20;

    // ==================== 枚举 ====================

    /// @notice 支付方式
    enum PaymentToken {
        ETH, // 原生 ETH
        ERC20 // ERC20 代币
    }

    /// @notice 拍卖状态
    enum AuctionStatus {
        ACTIVE, // 进行中
        ENDED, // 已结束（有出价）
        CANCELLED // 已取消（无出价）
    }

    // ==================== 结构体 ====================

    /**
     * @notice 拍卖数据结构
     *
     * 存储优化说明（Storage Packing）：
     * - endTime 和 minBid 使用 uint256
     * - highestBid 使用 uint256
     * - tokenId 使用 uint256
     * - 地址类型各占 20 字节，但占用完整槽位
     * - 枚举和布尔值可以被 packing 优化

     *  在实际项目中，可以用 uint128 等更小类型来打包变量节省 Gas
     */
    struct AuctionDetail {
        address seller; // 卖家地址
        address nftContract; // NFT 合约地址
        uint256 tokenId; // NFT tokenId
        uint256 minBid; // 最小出价（wei 或 token 最小单位）
        uint256 endTime; // 结束时间（Unix 时间戳）
        PaymentToken paymentToken; // 支付方式
        address erc20Token; // ERC20 代币地址（仅 ERC20 支付时有效）
        address highestBidder; // 当前最高出价者
        uint256 highestBid; // 当前最高出价金额
        AuctionStatus status; // 拍卖状态
    }

    // ==================== 状态变量（遵循 UUPS 存储规则：保持顺序，只能追加） ====================

    /// @notice 拍卖 ID 计数器
    uint256 private _nextAuctionId;

    /// @notice 拍卖 ID => 拍卖详情
    mapping(uint256 => AuctionDetail) private _auctions;

    /// @notice 出价者 => 拍卖 ID => 可提取金额（拉取模式退款）
    mapping(address => mapping(uint256 => uint256)) public pendingReturns;

    /// @notice 价格预言机合约地址
    address public priceOracle;

    /// @notice 平台手续费率（基点：basis points，1% = 100）
    /// 默认 250 = 2.5%
    uint256 public platformFeeBps;

    /// @notice 平台手续费接收地址
    address public feeRecipient;

    /// @notice 收取的总手续费
    uint256 public totalFeesCollected;

    /// @notice 存储间隙（预留 50 个存储槽位）
    uint256[45] private __gap;

    // ==================== 事件 ====================

    /// @notice 拍卖创建事件
    event AuctionCreated(
        uint256 indexed auctionId,
        address indexed seller,
        address nftContract,
        uint256 tokenId,
        uint256 minBid,
        uint256 endTime,
        PaymentToken paymentToken,
        address erc20Token
    );

    /// @notice 出价事件
    event BidPlaced(
        uint256 indexed auctionId, address indexed bidder, uint256 amount, PaymentToken paymentToken
    );

    /// @notice 拍卖结束事件
    event AuctionEnded(
        uint256 indexed auctionId, address winner, uint256 winningBid, address seller, uint256 sellerProceeds
    );

    /// @notice 拍卖取消事件
    event AuctionCancelled(uint256 indexed auctionId, address seller);

    /// @notice 退款提取事件
    event Withdrawn(uint256 indexed auctionId, address indexed bidder, uint256 amount);

    /// @notice 平台费用率更新事件
    event PlatformFeeUpdated(uint256 oldFeeBps, uint256 newFeeBps);

    /// @notice 合约升级事件
    event ContractUpgraded(address indexed newImplementation);

    // ==================== 错误 ====================

    error AuctionNotActive();
    error AuctionAlreadyEnded();
    error AuctionNotEnded();
    error BidTooLow(uint256 required, uint256 given);
    error NotSeller();
    error SellerCannotBid();
    error BidsExist();
    error NoBids();
    error NoPendingReturn();
    error TransferFailed();
    error InvalidDuration();

    // ==================== 构造函数 ====================

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    // ==================== 初始化 ====================

    /**
     * @notice 初始化拍卖合约
     * @param _priceOracle 价格预言机地址
     * @param _feeRecipient 手续费接收地址
     * @param initialOwner 初始所有者地址
     *
     * 注意：在 UUPS 代理模式下，此函数通过代理合约调用，而非直接调用
     */
    function initialize(address _priceOracle, address _feeRecipient, address initialOwner) public initializer {
        __Ownable_init(initialOwner);
        // ReentrancyGuard 使用 ERC-7201 命名空间存储，在升级代理中安全使用
        // 初始存储值为 0，first nonReentrant call 可以正常工作

        priceOracle = _priceOracle;
        feeRecipient = _feeRecipient;
        platformFeeBps = 250; // 2.5%
        _nextAuctionId = 1;
    }

    // ==================== 拍卖创建 ====================

    /**
     * @notice 创建新拍卖
     * @param nftContract NFT 合约地址
     * @param tokenId NFT tokenId
     * @param minBid 最小出价
     * @param duration 拍卖持续时间（秒）
     * @param paymentToken 支付方式（ETH 或 ERC20）
     * @param erc20Token ERC20 代币地址（ETH 支付时传 address(0)）
     * @return auctionId 新创建的拍卖 ID
     *
     * 步骤：
     * 1. 验证参数
     * 2. 将 NFT 从卖家转移到本合约（托管）
     * 3. 创建拍卖记录
     * 4. 发出事件
     *
     * 前置条件：卖家需要先调用 NFT 合约的 approve 函数授权本合约
     */
    function createAuction(
        address nftContract,
        uint256 tokenId,
        uint256 minBid,
        uint256 duration,
        PaymentToken paymentToken,
        address erc20Token
    ) external returns (uint256 auctionId) {
        // 验证参数
        require(nftContract != address(0), "Auction: zero NFT address");
        require(minBid > 0, "Auction: minBid must be > 0");
        require(duration >= 1 minutes && duration <= 30 days, "Auction: invalid duration");

        if (paymentToken == PaymentToken.ERC20) {
            require(erc20Token != address(0), "Auction: must specify ERC20 token");
        }

        // ========== 授权检查（在转移前验证，提供清晰的错误信息） ==========
        //
        // ERC721 的 safeTransferFrom(from, to, tokenId) 允许以下调用者：
        //   1. from 自己（owner 转移自己的 token）
        //   2. 被 from approve 的地址（单 token 授权）
        //   3. 被 from setApprovalForAll 的地址（全局授权）
        //
        // 这里 msg.sender 是卖家（owner），但本次调用中执行 safeTransferFrom 的是
        // Auction 合约本身，所以必须检查 Auction 合约是否获得了卖家的授权。
        IERC721 nft = IERC721(nftContract);
        address tokenOwner = nft.ownerOf(tokenId);

        // 验证：NFT 所有者是卖家
        require(tokenOwner == msg.sender, "Auction: you are not the NFT owner");

        // 验证：Auction 合约已获得授权（approve 或 setApprovalForAll）
        // 三种情况任意满足即可：
        // ① getApproved(tokenId) == address(this) → 单 token 授权
        // ② isApprovedForAll(seller, address(this)) → 全局授权
        // ③ msg.sender == tokenOwner && msg.sender == tx.origin → EOA 直接调用
        //    注：第③种情况在合约内部调用时不成立，因为 msg.sender 是 Auction 合约
        require(
            nft.getApproved(tokenId) == address(this) || nft.isApprovedForAll(msg.sender, address(this)),
            "Auction: contract not approved to transfer this NFT. Please call nft.approve() or nft.setApprovalForAll() first"
        );

        auctionId = _nextAuctionId;
        _nextAuctionId++;

        // 将 NFT 从卖家转移到本合约托管
        // 此时已确认授权有效，safeTransferFrom 不会因授权失败 revert
        nft.safeTransferFrom(msg.sender, address(this), tokenId);

        // 存储拍卖信息
        _auctions[auctionId] = AuctionDetail({
            seller: msg.sender,
            nftContract: nftContract,
            tokenId: tokenId,
            minBid: minBid,
            endTime: block.timestamp + duration,
            paymentToken: paymentToken,
            erc20Token: erc20Token,
            highestBidder: address(0),
            highestBid: 0,
            status: AuctionStatus.ACTIVE
        });

        emit AuctionCreated(auctionId, msg.sender, nftContract, tokenId, minBid, block.timestamp + duration, paymentToken, erc20Token);
    }

    // ==================== 出价 ====================

    /**
     * @notice 使用 ETH 出价
     * @param auctionId 拍卖 ID
     *
     * 用户直接发送 ETH 参与拍卖。被超过的前最高出价者的资金
     * 会记录在 pendingReturns 中，由其自行提取。
     */
    function bid(uint256 auctionId) external payable nonReentrant {
        AuctionDetail storage auction = _auctions[auctionId];

        // 先检查支付方式（在验证金额之前，因为不同支付方式的金额单位不同）
        require(auction.paymentToken == PaymentToken.ETH, "Auction: not an ETH auction");
        _validateBid(auction, msg.value);

        // 退款给前一个最高出价者（拉取模式）
        if (auction.highestBidder != address(0)) {
            pendingReturns[auction.highestBidder][auctionId] += auction.highestBid;
        }

        // 更新最高出价
        auction.highestBidder = msg.sender;
        auction.highestBid = msg.value;

        emit BidPlaced(auctionId, msg.sender, msg.value, PaymentToken.ETH);
    }

    /**
     * @notice 使用 ERC20 代币出价
     * @param auctionId 拍卖 ID
     * @param amount 出价金额（以代币最小单位计）
     *
     * 用户需要先 approve 本合约转移 ERC20 代币。
     * 实际划转在本函数内通过 safeTransferFrom 完成。
     */
    function bidERC20(uint256 auctionId, uint256 amount) external nonReentrant {
        AuctionDetail storage auction = _auctions[auctionId];

        // 先检查支付方式（在验证金额之前，因为不同支付方式的金额单位不同）
        require(auction.paymentToken == PaymentToken.ERC20, "Auction: not an ERC20 auction");
        _validateBid(auction, amount);

        // 退款给前一个最高出价者
        if (auction.highestBidder != address(0)) {
            pendingReturns[auction.highestBidder][auctionId] += auction.highestBid;
        }

        // 更新最高出价
        auction.highestBidder = msg.sender;
        auction.highestBid = amount;

        // 从出价者转移代币到本合约
        IERC20(auction.erc20Token).safeTransferFrom(msg.sender, address(this), amount);

        emit BidPlaced(auctionId, msg.sender, amount, PaymentToken.ERC20);
    }

    // ==================== 拍卖结束 ====================

    /**
     * @notice 结束拍卖
     * @param auctionId 拍卖 ID
     *
     * 任何人都可以在拍卖到期后调用此函数来结算拍卖。
     *
     * 结算流程：
     * 1. 验证拍卖已到期
     * 2. 如果有出价：
     *    a. 扣除平台手续费
     *    b. 将资金转给卖家
     *    c. 将 NFT 转给出价最高者
     * 3. 如果无出价：将 NFT 归还卖家
     */
    function endAuction(uint256 auctionId) external nonReentrant {
        AuctionDetail storage auction = _auctions[auctionId];

        // 验证状态
        require(auction.status == AuctionStatus.ACTIVE, "Auction: not active");
        require(block.timestamp >= auction.endTime, "Auction: not yet ended");

        auction.status = AuctionStatus.ENDED;

        if (auction.highestBidder != address(0)) {
            // 有出价：完成交易
            uint256 sellerProceeds = auction.highestBid;

            // 计算并扣除平台手续费
            uint256 fee = (auction.highestBid * platformFeeBps) / 10000;
            if (fee > 0 && feeRecipient != address(0)) {
                sellerProceeds = auction.highestBid - fee;
                totalFeesCollected += fee;

                // 转移手续费（检查-效果-交互：状态已更新，现在进行外部调用）
                _transferFunds(auction, feeRecipient, fee);
            }

            // 转移资金给卖家
            _transferFunds(auction, auction.seller, sellerProceeds);

            // 转移 NFT 给出价最高者
            IERC721(auction.nftContract).safeTransferFrom(address(this), auction.highestBidder, auction.tokenId);

            emit AuctionEnded(auctionId, auction.highestBidder, auction.highestBid, auction.seller, sellerProceeds);
        } else {
            // 无出价：归还 NFT 给卖家
            IERC721(auction.nftContract).safeTransferFrom(address(this), auction.seller, auction.tokenId);

            emit AuctionEnded(auctionId, address(0), 0, auction.seller, 0);
        }
    }

    /**
     * @notice 取消拍卖（仅卖家，仅限无出价时）
     * @param auctionId 拍卖 ID
     */
    function cancelAuction(uint256 auctionId) external nonReentrant {
        AuctionDetail storage auction = _auctions[auctionId];

        require(msg.sender == auction.seller, "Auction: not seller");
        require(auction.status == AuctionStatus.ACTIVE, "Auction: not active");
        require(auction.highestBidder == address(0), "Auction: bids exist");

        auction.status = AuctionStatus.CANCELLED;

        // 归还 NFT
        IERC721(auction.nftContract).safeTransferFrom(address(this), auction.seller, auction.tokenId);

        emit AuctionCancelled(auctionId, msg.sender);
    }

    // ==================== 退款提取 ====================

    /**
     * @notice 提取被超过的出价退款
     * @param auctionId 拍卖 ID
     *
     * 拉取模式（Pull Pattern）：用户自己提取退款，而非合约主动转账。
     * 这防止了恶意合约接收者导致的交易失败。
     *
     * 可以多次调用，每次提取累积的退款。如果拍卖还在进行中，
     * 用户可以提取之前被超过的出价。
     */
    function withdraw(uint256 auctionId) external nonReentrant {
        uint256 amount = pendingReturns[msg.sender][auctionId];

        require(amount > 0, "Auction: no pending returns");

        pendingReturns[msg.sender][auctionId] = 0;

        // 发送 ETH 退款 
        (bool success,) = msg.sender.call{ value: amount }("");
        require(success, "Auction: ETH transfer failed");

        emit Withdrawn(auctionId, msg.sender, amount);
    }

    // ==================== 查询功能 ====================

    /**
     * @notice 获取拍卖详情
     */
    function getAuction(uint256 auctionId) external view returns (AuctionDetail memory) {
        return _auctions[auctionId];
    }

    /**
     * @notice 获取拍卖的 USD 价值（通过 Chainlink 预言机）
     * @param auctionId 拍卖 ID
     * @return usdValue 当前最高出价的 USD 价值（8 位小数）
     *
     * 业务应用场景：
     * - 前端显示拍卖的美元价值
     * - 数据分析（总交易量等）
     * - 风险控制（大额交易监控）
     *
     * 注意：如果 priceOracle 未设置，返回 0
     * 在实际部署中，需要先在 PriceOracle 中注册对应的价格馈送
     */
    function getAuctionUsdValue(uint256 auctionId) external view returns (uint256 usdValue) {
        AuctionDetail storage auction = _auctions[auctionId];
        if (auction.highestBid == 0 || priceOracle == address(0)) {
            return 0;
        }

        // 确定资产地址：ETH 用 address(0)，ERC20 用代币地址
        address asset = auction.paymentToken == PaymentToken.ETH ? address(0) : auction.erc20Token;

        // 调用预言机获取 USD 价格
        (bool success, bytes memory data) =
            priceOracle.staticcall(abi.encodeWithSignature("getUSDPrice(address,uint256)", asset, auction.highestBid));
        if (success && data.length > 0) {
            usdValue = abi.decode(data, (uint256));
        }
    }

    /**
     * @notice 获取当前拍卖总数
     */
    function nextAuctionId() external view returns (uint256) {
        return _nextAuctionId;
    }

    /**
     * @notice 检查拍卖是否活跃
     */
    function isAuctionActive(uint256 auctionId) external view returns (bool) {
        return _auctions[auctionId].status == AuctionStatus.ACTIVE && block.timestamp < _auctions[auctionId].endTime;
    }

    // ==================== 管理功能 ====================

    /**
     * @notice 设置价格预言机地址
     */
    function setPriceOracle(address _priceOracle) external onlyOwner {
        priceOracle = _priceOracle;
    }

    /**
     * @notice 设置平台手续费率
     * @param _feeBps 手续费率（基点，100 = 1%，最大 1000 = 10%）
     */
    function setPlatformFee(uint256 _feeBps) external onlyOwner {
        require(_feeBps <= 1000, "Auction: fee too high (max 10%)");
        uint256 oldFee = platformFeeBps;
        platformFeeBps = _feeBps;
        emit PlatformFeeUpdated(oldFee, _feeBps);
    }

    /**
     * @notice 设置手续费接收地址
     */
    function setFeeRecipient(address _feeRecipient) external onlyOwner {
        feeRecipient = _feeRecipient;
    }

    // ==================== IERC721Receiver ====================

    /**
     * @notice 接收 ERC721 代币的回调函数
     * 拍卖合约需要接收 NFT，因此必须实现此接口
     */
    function onERC721Received(address, address, uint256, bytes calldata) external pure returns (bytes4) {
        return IERC721Receiver.onERC721Received.selector;
    }

    // ==================== UUPS 升级授权 ====================

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {
        emit ContractUpgraded(newImplementation);
    }

    // ==================== 内部函数 ====================

    /**
     * @dev 验证出价的有效性
     */
    function _validateBid(AuctionDetail storage auction, uint256 amount) private view {
        require(auction.status == AuctionStatus.ACTIVE, "Auction: not active");
        require(block.timestamp < auction.endTime, "Auction: already ended");
        require(msg.sender != auction.seller, "Auction: seller cannot bid");
        require(amount >= auction.minBid, "Auction: bid below minimum");
        require(amount > auction.highestBid, "Auction: bid must exceed current highest");
    }

    /**
     * @dev 根据支付方式转移资金
     */
    function _transferFunds(AuctionDetail storage auction, address to, uint256 amount) private {
        if (auction.paymentToken == PaymentToken.ETH) {
            (bool success,) = to.call{ value: amount }("");
            require(success, "Auction: ETH transfer failed");
        } else {
            IERC20(auction.erc20Token).safeTransfer(to, amount);
        }
    }
}
