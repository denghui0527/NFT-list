// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/**
 * @title MockERC20
 * @notice 模拟 ERC20 代币，用于测试拍卖中的 ERC20 出价功能
 *
 * 在本地测试中，我们需要一个 ERC20 代币来验证拍卖合约的 ERC20 出价功能。
 * 这个合约提供了 mint 函数，方便测试时为任意地址铸造代币。
 *
 * 使用场景：
 * - 测试用户使用 USDC/DAI 等 ERC20 代币参与拍卖
 * - 验证 ERC20 代币的授权和转账流程
 */
contract MockERC20 is ERC20 {
    /// @notice 小数位数（模拟 USDC 的 6 位精度）
    uint8 private immutable _customDecimals;

    /**
     * @param name 代币名称
     * @param symbol 代币符号
     * @param decimals_ 小数位数
     */
    constructor(string memory name, string memory symbol, uint8 decimals_) ERC20(name, symbol) {
        _customDecimals = decimals_;
    }

    /**
     * @notice 返回代币的小数位数
     */
    function decimals() public view override returns (uint8) {
        return _customDecimals;
    }

    /**
     * @notice 铸造代币（公开函数，仅用于测试）
     * @param to 接收地址
     * @param amount 铸造数量
     */
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}
