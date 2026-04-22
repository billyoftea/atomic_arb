# Intro to Atomic Arb - 本地复现

这个目录复现了 PKUBA Colearn `01-intro-to-atomic-arb` 的主任务：分析并重放一笔真实 atomic arbitrage 交易。

原始课程页：
https://github.com/qingoba/PKUBA-Colearn-25-Fall/blob/main/01-intro-to-atomic-arb.md

目标交易：
`0x9edea0b66aece76f0bc7e185f9ce5cac81ce41bdd1ec4d3cf1907274bc8aa730`

## 你需要做什么

1. 理解 atomic arbitrage：所有操作在同一笔交易里完成，任一环节失败则整笔回滚。
2. 从 transaction logs 还原资金路径，区分 swap、bond、redeem、transfer tax。
3. 确认套利路径：`WETH -> EMP -> pEMP -> pfWETH -> WETH`。
4. 用合约按相同路径调用 Uniswap V3、Peapods、Uniswap V2、ERC4626 redeem。
5. 在 Foundry fork 中从原交易前状态重放，验证最终 WETH 输出和 gross profit。

## 本项目已复现的内容

| 文件 | 用途 |
| --- | --- |
| `src/ArbBot.sol` | 可执行套利路径的 Solidity 合约 |
| `test/ArbBot.t.sol` | 按 tx hash fork 主网并重放路径的测试 |
| `docs/task-checklist.md` | 完成课程任务的检查清单 |
| `docs/transaction-analysis.md` | 本交易的地址、路径、金额和注意点 |
| `.env.example` | RPC 环境变量模板 |

## 关键路径

| Step | Token 变化 | 协议/动作 | 合约地址 |
| --- | --- | --- | --- |
| 1 | WETH -> EMP | Uniswap V3 exact-output / flash-swap | `0xe092769bc1fa5262D4f48353f90890Dcc339BF80` |
| 2 | EMP -> pEMP | Peapods `bond(address,uint256,uint256)` | `0x4343A06B930Cf7Ca0459153C62CC5a47582099E1` |
| 3 | pEMP -> pfWETH | Uniswap V2 exact input swap | `0x9FF3226906eB460E11d88f4780C84457A2f96C3e` |
| 4 | pfWETH -> WETH | ERC4626 `redeem(uint256,address,address)` | `0x395dA89bDb9431621A75DF4e2E3B993Acc2CaB3D` |

## 输出目标

本项目只保留更贴近真实 receipt 的测试目标：第一跳使用 Uniswap V3 exact-output / flash-swap 语义，匹配链上 Transfer logs。

| 项 | wei |
| --- | ---: |
| amountIn | `562611020353505727` |
| first-hop EMP out | `17975419691953642945` |
| amountOut | `569640303749166945` |
| gross profit | `7029283395661218` |

说明：如果把第一跳简化成“固定 WETH 输入、计算 EMP 输出”的 exact-input swap，最后结果可能和 receipt 差几个最小单位。原因通常是 Uniswap V3 exact-input 与 exact-output 的整数取整方向不同，再叠加后续 bond、transfer tax、V2 swap 和 redeem 的取整传播。

## 运行

前置条件：

1. 安装 Foundry：`forge` 需要可用。
2. 准备 Ethereum mainnet Archive RPC。普通 full node 不能稳定读取历史状态。本目录已经提供一个验证可用的公共 RPC：`https://rpc.eth.gateway.fm`。
3. 从 `.env.example` 创建 `.env`，填入 `RPC_URL`。

PowerShell 示例：

```powershell
forge test --match-test test_arb -vvvv
```

也可以临时传环境变量：

```powershell
$env:RPC_URL="https://eth-mainnet.g.alchemy.com/v2/YOUR_ARCHIVE_NODE_KEY"
forge test --match-test test_arb -vvvv
```

## 实现要点

`ArbBot.execute()` 用 `Path[]` 描述每一跳，并根据 `Protocol` 分发：

| Protocol | 合约行为 |
| --- | --- |
| `UniswapV3ExactOutput` | 用负数 `amountSpecified` 复刻真实 flash swap/exact-output 第一跳 |
| `PeapodsBond` | approve 后调用 pEMP 的 `bond()` |
| `UniswapV2ExactInput` | 先转 token 到 pair，再按 reserve 和实际入账金额计算 `amountOut`，兼容 pEMP 转账税 |
| `ERC4626Redeem` | 调 pfWETH 的 `redeem()`，把 shares 换回 WETH |

真实 MEV bot 通过 V3 callback 在同一笔交易中完成资金周转；本测试为了聚焦路径复现，先给 bot 合约准备最多可支付的 WETH，再按 receipt 语义执行同样的协议路径。
