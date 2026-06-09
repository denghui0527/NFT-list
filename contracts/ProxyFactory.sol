// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";

/**
 * @title ProxyFactory
 * @notice 辅助合约，用于在测试和部署脚本中创建 UUPS 代理
 *
 * 这个合约也确保 ERC1967Proxy 的 artifact 被 Hardhat 编译，
 * 从而可以在 TypeScript 测试中使用。
 */
contract ProxyFactory {
    /**
     * @notice 创建新的 ERC1967 代理
     * @param implementation 实现合约地址
     * @param data 初始化数据（abi-encoded initialize call）
     * @return proxy 新部署的代理合约地址
     */
    function createProxy(address implementation, bytes memory data) external returns (address proxy) {
        ERC1967Proxy p = new ERC1967Proxy(implementation, data);
        return address(p);
    }
}
