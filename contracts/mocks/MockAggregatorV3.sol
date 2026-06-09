// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/**
 * @title MockAggregatorV3
 * @notice 模拟 Chainlink AggregatorV3Interface，用于本地测试
 *
 * 在本地测试网络上没有真实的 Chainlink 预言机，这个合约模拟了
 * AggregatorV3Interface 的行为，允许我们设置任意价格进行测试。
 *
 * 实际使用场景：
 * - 本地 Hardhat 网络测试
 * - CI/CD 流水线中的自动化测试
 * - 无需依赖外部服务即可验证价格转换逻辑
 */
contract MockAggregatorV3 {
    /// @notice 价格精度（如 ETH/USD 通常为 8 位小数）
    uint8 private _decimals;

    /// @notice 当前轮次 ID
    uint80 private _roundId;

    /// @notice 当前价格（以 _decimals 精度表示）
    int256 private _answer;

    /// @notice 本轮次开始时间
    uint256 private _startedAt;

    /// @notice 本轮次更新时间
    uint256 private _updatedAt;

    /// @notice 本轮次中回答的预言机数量
    uint80 private _answeredInRound;

    /**
     * @param decimals_ 价格精度，例如 ETH/USD 为 8
     * @param initialAnswer_ 初始价格
     */
    constructor(uint8 decimals_, int256 initialAnswer_) {
        _decimals = decimals_;
        _answer = initialAnswer_;
        _roundId = 1;
        _startedAt = block.timestamp;
        _updatedAt = block.timestamp;
        _answeredInRound = 1;
    }

    /**
     * @notice 设置新的价格（模拟价格变化）
     * @param newAnswer 新价格
     */
    function setPrice(int256 newAnswer) external {
        _answer = newAnswer;
        _roundId += 1;
        _updatedAt = block.timestamp;
        _answeredInRound = 1;
    }

    /**
     * @notice 设置价格并指定更新时间（用于测试过期场景）
     * @param newAnswer 新价格
     * @param updatedAt 指定的更新时间
     */
    function setPriceWithTimestamp(int256 newAnswer, uint256 updatedAt) external {
        _answer = newAnswer;
        _roundId += 1;
        _updatedAt = updatedAt;
        _answeredInRound = 1;
    }

    /**
     * @notice 获取最新一轮的数据
     * @return roundId 轮次 ID
     * @return answer 价格数据
     * @return startedAt 开始时间
     * @return updatedAt 更新时间
     * @return answeredInRound 本轮回答数量
     */
    function latestRoundData()
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound)
    {
        return (_roundId, _answer, _startedAt, _updatedAt, _answeredInRound);
    }

    /// @notice 返回价格精度
    function decimals() external view returns (uint8) {
        return _decimals;
    }

    /// @notice 返回版本号
    function version() external pure returns (uint256) {
        return 1;
    }

    /// @notice 返回描述
    function description() external pure returns (string memory) {
        return "Mock Aggregator V3";
    }

    /**
     * @notice 获取指定轮次的数据（模拟实现）
     */
    function getRoundData(
        uint80 /* _roundId_ */
    )
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound)
    {
        return (_roundId, _answer, _startedAt, _updatedAt, _answeredInRound);
    }
}
