# 交易分析

目标交易：
`0x9edea0b66aece76f0bc7e185f9ce5cac81ce41bdd1ec4d3cf1907274bc8aa730`

区块：`23042800`

Executor/bot：
`0x50bf20318ce9100ac4374ab4bed5fe4b1f8cc6b3`

## Token

| Symbol | Name | Address |
| --- | --- | --- |
| WETH | Wrapped Ether | `0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2` |
| EMP | Empyreal | `0x39D5313C3750140E5042887413bA8AA6145a9bd2` |
| pEMP | EMPxETH | `0x4343A06B930Cf7Ca0459153C62CC5a47582099E1` |
| pfWETH | Peapods Interest Bearing WETH - 4 | `0x395dA89bDb9431621A75DF4e2E3B993Acc2CaB3D` |

## Pool / Vault

| 用途 | Address | 关键状态 |
| --- | --- | --- |
| EMP/WETH Uniswap V3 pool | `0xe092769bc1fa5262D4f48353f90890Dcc339BF80` | `token0=EMP`, `token1=WETH` |
| pEMP token / Peapods index | `0x4343A06B930Cf7Ca0459153C62CC5a47582099E1` | `bond(address,uint256,uint256)` |
| pfWETH/pEMP Uniswap V2 pair | `0x9FF3226906eB460E11d88f4780C84457A2f96C3e` | `token0=pfWETH`, `token1=pEMP` |
| pfWETH ERC4626 vault | `0x395dA89bDb9431621A75DF4e2E3B993Acc2CaB3D` | `redeem(uint256,address,address)` |

## 路径和金额

真实 receipt 的 V3 第一跳是 exact-output/flash-swap 语义，对应 `test_arb`：

| Step | 操作 | 输入 | 输出 |
| --- | --- | ---: | ---: |
| 1 | V3 swap: WETH -> EMP | `562611020353505727` WETH | `17975419691953642945` EMP |
| 2 | Peapods bond: EMP -> pEMP | `17975419691953642945` EMP | `17501701793947065621` pEMP minted |
| 3 | V2 swap: pEMP -> pfWETH | pair 实际收到 `17169169459862071375` pEMP | `530916054946304482` pfWETH |
| 4 | ERC4626 redeem: pfWETH -> WETH | `530916054946304482` pfWETH | `569640303749166945` WETH |

Gross profit：

```text
569640303749166945 - 562611020353505727 = 7029283395661218 wei
```

## 为什么 pEMP 的金额会变

pEMP 有转账税/内部费用逻辑。用户在 bond 后拿到 `17501701793947065621` pEMP，但转给 V2 pair 时，pair 实际入账是 `17169169459862071375` pEMP。

所以合约不能直接用“发送前余额”计算 V2 输出。正确做法是：

1. 先读取 pair reserve。
2. 把 pEMP 转给 pair。
3. 再读取 pair 中 pEMP 的实际 balance。
4. 用 `actualBalance - reserveIn` 作为 V2 公式的 `amountIn`。

这也是 `src/ArbBot.sol` 中 `_swapUniswapV2ExactInput()` 的实现方式。

## 为什么模拟可能差几个最小单位

WETH 从 pfWETH vault 转给 bot 的真实 Transfer log data 为：

```text
0x00000000000000000000000000000000000000000000000007e7c4d692b6f761
```

换算为十进制是：

```text
569640303749166945
```

如果把第一跳简化成 V3 exact-input swap，最终输出可能和 receipt 差几个最小单位。主要原因是 exact-input 和 exact-output 的整数取整方向不同，后续 bond、transfer tax、V2 swap、redeem 又会继续传播这些微小差异。本项目只保留匹配真实 receipt 的 exact-output / flash-swap 路径。
