# 任务清单

## 1. 概念理解

- [ ] 解释 atomic arbitrage 为什么可以在单笔交易中无风险组合多个 DeFi 操作。
- [ ] 说明 gross profit、gas fee、priority fee/bribe、net profit 的区别。
- [ ] 理解为什么同一资产在不同池子、vault、wrapped token 之间会出现临时价差。

## 2. 交易分析

- [ ] 打开目标交易的 ERC-20 Transfer logs。
- [ ] 找出 executor/bot 地址：`0x50bf20318ce9100ac4374ab4bed5fe4b1f8cc6b3`。
- [ ] 标记所有 token 地址和 symbol。
- [ ] 区分四类操作：V3 swap、Peapods bond、V2 swap、ERC4626 redeem。
- [ ] 解释 pEMP 转账税为什么会让发送数量和 pair 实际收到数量不同。

## 3. 套利路径

- [ ] 写出完整路径：`WETH -> EMP -> pEMP -> pfWETH -> WETH`。
- [ ] 确认 V3 pool 的 `token0=EMP`、`token1=WETH`。
- [ ] 确认 V2 pair 的 `token0=pfWETH`、`token1=pEMP`。
- [ ] 记录每一步输入输出金额。

## 4. 合约实现

- [ ] 用 struct 描述每一跳：协议类型、执行合约、输入 token、输出 token、最小输出、V3 price limit。
- [ ] 实现 Uniswap V3 `swap()` 和 `uniswapV3SwapCallback()`。
- [ ] 实现 Peapods `bond(address,uint256,uint256)`。
- [ ] 实现支持 fee-on-transfer token 的 Uniswap V2 swap。
- [ ] 实现 ERC4626 `redeem(uint256,address,address)`。

## 5. Fork Re-simulation

- [ ] 使用 tx hash 创建 fork，而不是只用 block number。
- [ ] 使用 Archive RPC。
- [ ] 在 fork 上给测试合约准备 `amountIn` WETH。
- [ ] 运行 `forge test --match-test test_arb -vvvv`。
- [ ] 验证 `amountOut` 和 `gross profit` 与链上 receipt 一致。

## 6. 调试顺序

- [ ] 先只跑第一跳，确认 EMP 输出。
- [ ] 加入 Peapods bond，确认 pEMP 余额。
- [ ] 加入 V2 swap，确认 pfWETH 输出。
- [ ] 最后加入 redeem，确认 WETH 输出。
- [ ] 如果最终差几个最小单位，优先检查 V3 exact-output 语义、rounding、V2 reserve 读取时机、fee-on-transfer 实际入账金额。
