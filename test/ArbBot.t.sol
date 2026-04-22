// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ArbBot} from "../src/ArbBot.sol";

interface Vm {
    function createFork(string calldata urlOrAlias, bytes32 txHash) external returns (uint256 forkId);
    function selectFork(uint256 forkId) external;
    function envString(string calldata name) external returns (string memory value);
    function deal(address account, uint256 newBalance) external;
}

interface IERC20Test {
    function balanceOf(address account) external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
}

interface IWETH is IERC20Test {
    function deposit() external payable;
}

contract ArbBotForkTest {
    address private constant HEVM_ADDRESS = address(uint160(uint256(keccak256("hevm cheat code"))));
    Vm private constant vm = Vm(HEVM_ADDRESS);

    bytes32 private constant TX_HASH = 0x9edea0b66aece76f0bc7e185f9ce5cac81ce41bdd1ec4d3cf1907274bc8aa730;

    address private constant WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    address private constant EMP = 0x39D5313C3750140E5042887413bA8AA6145a9bd2;
    address private constant PEMP = 0x4343A06B930Cf7Ca0459153C62CC5a47582099E1;
    address private constant PFWETH = 0x395dA89bDb9431621A75DF4e2E3B993Acc2CaB3D;

    address private constant EMP_WETH_V3_POOL = 0xe092769bc1fa5262D4f48353f90890Dcc339BF80;
    address private constant PFWETH_PEMP_V2_PAIR = 0x9FF3226906eB460E11d88f4780C84457A2f96C3e;

    uint256 private constant AMOUNT_IN = 562611020353505727;
    uint256 private constant RECEIPT_EMP_OUT = 17975419691953642945;
    uint256 private constant RECEIPT_AMOUNT_OUT = 569640303749166945;
    uint256 private constant RECEIPT_GROSS_PROFIT = 7029283395661218;

    ArbBot private bot;
    uint256 private forkId;

    error AssertionFailed(string label, uint256 actual, uint256 expected);

    function setUp() public {
        forkId = vm.createFork(vm.envString("RPC_URL"), TX_HASH);
        vm.selectFork(forkId);
        bot = new ArbBot();
    }

    function test_arb() public {
        vm.selectFork(forkId);
        _fundBotWithWETH(AMOUNT_IN);

        ArbBot.Path[] memory paths = _buildPaths();
        uint256 amountOut = bot.execute(paths, AMOUNT_IN);
        _assertEq(amountOut, RECEIPT_AMOUNT_OUT, "amountOut");
        _assertEq(amountOut - AMOUNT_IN, RECEIPT_GROSS_PROFIT, "grossProfit");
    }

    function _buildPaths() private pure returns (ArbBot.Path[] memory paths) {
        paths = new ArbBot.Path[](4);
        paths[0] = ArbBot.Path({
            protocol: ArbBot.Protocol.UniswapV3ExactOutput,
            edge: EMP_WETH_V3_POOL,
            tokenIn: WETH,
            tokenOut: EMP,
            minAmountOut: RECEIPT_EMP_OUT,
            sqrtPriceLimitX96: 0
        });
        paths[1] = ArbBot.Path({
            protocol: ArbBot.Protocol.PeapodsBond,
            edge: PEMP,
            tokenIn: EMP,
            tokenOut: PEMP,
            minAmountOut: 0,
            sqrtPriceLimitX96: 0
        });
        paths[2] = ArbBot.Path({
            protocol: ArbBot.Protocol.UniswapV2ExactInput,
            edge: PFWETH_PEMP_V2_PAIR,
            tokenIn: PEMP,
            tokenOut: PFWETH,
            minAmountOut: 0,
            sqrtPriceLimitX96: 0
        });
        paths[3] = ArbBot.Path({
            protocol: ArbBot.Protocol.ERC4626Redeem,
            edge: PFWETH,
            tokenIn: PFWETH,
            tokenOut: WETH,
            minAmountOut: 0,
            sqrtPriceLimitX96: 0
        });
    }

    function _fundBotWithWETH(uint256 amount) private {
        vm.deal(address(this), amount);
        IWETH(WETH).deposit{value: amount}();
        IERC20Test(WETH).transfer(address(bot), amount);
    }

    function _assertEq(uint256 actual, uint256 expected, string memory label) private pure {
        if (actual != expected) revert AssertionFailed(label, actual, expected);
    }

    receive() external payable {}
}
