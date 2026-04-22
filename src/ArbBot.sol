// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IERC20 {
    function balanceOf(address account) external view returns (uint256);
    function allowance(address owner, address spender) external view returns (uint256);
    function approve(address spender, uint256 amount) external returns (bool);
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

interface IUniswapV2Pair {
    function token0() external view returns (address);
    function token1() external view returns (address);
    function getReserves() external view returns (uint112 reserve0, uint112 reserve1, uint32 blockTimestampLast);
    function swap(uint256 amount0Out, uint256 amount1Out, address to, bytes calldata data) external;
}

interface IUniswapV3Pool {
    function token0() external view returns (address);
    function token1() external view returns (address);

    function swap(
        address recipient,
        bool zeroForOne,
        int256 amountSpecified,
        uint160 sqrtPriceLimitX96,
        bytes calldata data
    ) external returns (int256 amount0, int256 amount1);
}

interface IUniswapV3SwapCallback {
    function uniswapV3SwapCallback(int256 amount0Delta, int256 amount1Delta, bytes calldata data) external;
}

interface IPeapodsIndex {
    function bond(address token, uint256 amount, uint256 amountMintMin) external;
}

interface IERC4626Redeem {
    function redeem(uint256 shares, address receiver, address owner) external returns (uint256 assets);
}

contract ArbBot is IUniswapV3SwapCallback {
    enum Protocol {
        PeapodsBond,
        UniswapV2ExactInput,
        ERC4626Redeem,
        UniswapV3ExactOutput
    }

    struct Path {
        Protocol protocol;
        address edge;
        address tokenIn;
        address tokenOut;
        uint256 minAmountOut;
        uint160 sqrtPriceLimitX96;
    }

    uint160 private constant MIN_SQRT_RATIO = 4295128739;
    uint160 private constant MAX_SQRT_RATIO = 1461446703485210103287273052203988822378723970342;

    address public immutable owner;

    error EmptyPath();
    error AmountTooLarge();
    error ExactOutputNotSet();
    error InsufficientStartBalance(address token, uint256 available, uint256 required);
    error InvalidPoolTokens(address edge, address tokenIn, address tokenOut);
    error InvalidProtocol(uint8 protocol);
    error MaxInputExceeded(uint256 amountSpent, uint256 maxAmountIn);
    error MinOutputNotMet(uint256 amountOut, uint256 minAmountOut);
    error NoCallbackDebt();
    error NotOwner(address caller);
    error PathTokenMismatch(uint256 index, address expected, address actual);
    error TokenCallFailed(address token);
    error UnauthorizedCallback(address caller, address expectedPool);
    error UniswapV2InsufficientInput();
    error UniswapV2InsufficientLiquidity();

    constructor() {
        owner = msg.sender;
    }

    function execute(Path[] calldata paths, uint256 amountIn) external returns (uint256 amountOut) {
        if (paths.length == 0) revert EmptyPath();

        uint256 startBalance = IERC20(paths[0].tokenIn).balanceOf(address(this));
        if (startBalance < amountIn) {
            revert InsufficientStartBalance(paths[0].tokenIn, startBalance, amountIn);
        }

        amountOut = amountIn;
        address currentToken = paths[0].tokenIn;

        for (uint256 i = 0; i < paths.length; ++i) {
            Path calldata path = paths[i];
            if (path.tokenIn != currentToken) revert PathTokenMismatch(i, currentToken, path.tokenIn);

            if (path.protocol == Protocol.UniswapV3ExactOutput) {
                amountOut = _swapUniswapV3ExactOutput(path, amountOut);
            } else if (path.protocol == Protocol.PeapodsBond) {
                amountOut = _bondPeapods(path, amountOut);
            } else if (path.protocol == Protocol.UniswapV2ExactInput) {
                amountOut = _swapUniswapV2ExactInput(path, amountOut);
            } else if (path.protocol == Protocol.ERC4626Redeem) {
                amountOut = _redeemERC4626(path, amountOut);
            } else {
                revert InvalidProtocol(uint8(path.protocol));
            }

            currentToken = path.tokenOut;
        }
    }

    function uniswapV3SwapCallback(int256 amount0Delta, int256 amount1Delta, bytes calldata data) external {
        (address expectedPool, address tokenIn) = abi.decode(data, (address, address));
        if (msg.sender != expectedPool) revert UnauthorizedCallback(msg.sender, expectedPool);

        address token0 = IUniswapV3Pool(msg.sender).token0();
        address token1 = IUniswapV3Pool(msg.sender).token1();

        if (amount0Delta > 0) {
            if (tokenIn != token0) revert InvalidPoolTokens(msg.sender, tokenIn, token1);
            _safeTransfer(tokenIn, msg.sender, uint256(amount0Delta));
        } else if (amount1Delta > 0) {
            if (tokenIn != token1) revert InvalidPoolTokens(msg.sender, tokenIn, token0);
            _safeTransfer(tokenIn, msg.sender, uint256(amount1Delta));
        } else {
            revert NoCallbackDebt();
        }
    }

    function sweep(address token, address to) external returns (uint256 amount) {
        if (msg.sender != owner) revert NotOwner(msg.sender);

        amount = IERC20(token).balanceOf(address(this));
        if (amount != 0) _safeTransfer(token, to, amount);
    }

    function _swapUniswapV3ExactOutput(Path calldata path, uint256 maxAmountIn) private returns (uint256 amountOut) {
        if (path.minAmountOut == 0) revert ExactOutputNotSet();
        if (path.minAmountOut > uint256(type(int256).max)) revert AmountTooLarge();

        bool zeroForOne = _v3ZeroForOne(path.edge, path.tokenIn, path.tokenOut);
        uint160 sqrtPriceLimitX96 = path.sqrtPriceLimitX96;
        if (sqrtPriceLimitX96 == 0) {
            sqrtPriceLimitX96 = zeroForOne ? MIN_SQRT_RATIO + 1 : MAX_SQRT_RATIO - 1;
        }

        uint256 balanceInBefore = IERC20(path.tokenIn).balanceOf(address(this));
        uint256 balanceOutBefore = IERC20(path.tokenOut).balanceOf(address(this));
        IUniswapV3Pool(path.edge).swap(
            address(this),
            zeroForOne,
            -int256(path.minAmountOut),
            sqrtPriceLimitX96,
            abi.encode(path.edge, path.tokenIn)
        );

        uint256 amountSpent = balanceInBefore - IERC20(path.tokenIn).balanceOf(address(this));
        if (amountSpent > maxAmountIn) revert MaxInputExceeded(amountSpent, maxAmountIn);

        amountOut = IERC20(path.tokenOut).balanceOf(address(this)) - balanceOutBefore;
        _checkMinOutput(amountOut, path.minAmountOut);
    }

    function _v3ZeroForOne(address edge, address tokenIn, address tokenOut) private view returns (bool) {
        address token0 = IUniswapV3Pool(edge).token0();
        address token1 = IUniswapV3Pool(edge).token1();

        if (tokenIn == token0 && tokenOut == token1) return true;
        if (tokenIn == token1 && tokenOut == token0) return false;
        revert InvalidPoolTokens(edge, tokenIn, tokenOut);
    }

    function _bondPeapods(Path calldata path, uint256 amountIn) private returns (uint256 amountOut) {
        _approveIfNeeded(path.tokenIn, path.edge, amountIn);

        uint256 balanceBefore = IERC20(path.tokenOut).balanceOf(address(this));
        IPeapodsIndex(path.edge).bond(path.tokenIn, amountIn, path.minAmountOut);

        amountOut = IERC20(path.tokenOut).balanceOf(address(this)) - balanceBefore;
        _checkMinOutput(amountOut, path.minAmountOut);
    }

    function _swapUniswapV2ExactInput(Path calldata path, uint256 amountIn) private returns (uint256 amountOut) {
        uint256 balanceOutBefore = IERC20(path.tokenOut).balanceOf(address(this));
        (uint256 quotedOut, bool tokenInIsToken0) =
            _sendUniswapV2InputAndQuote(path.edge, path.tokenIn, path.tokenOut, amountIn);

        (uint256 amount0Out, uint256 amount1Out) =
            tokenInIsToken0 ? (uint256(0), quotedOut) : (quotedOut, uint256(0));
        IUniswapV2Pair(path.edge).swap(amount0Out, amount1Out, address(this), "");

        amountOut = IERC20(path.tokenOut).balanceOf(address(this)) - balanceOutBefore;
        _checkMinOutput(amountOut, path.minAmountOut);
    }

    function _sendUniswapV2InputAndQuote(address edge, address tokenIn, address tokenOut, uint256 amountIn)
        private
        returns (uint256 amountOut, bool tokenInIsToken0)
    {
        uint256 reserveIn;
        uint256 reserveOut;
        (reserveIn, reserveOut, tokenInIsToken0) = _v2Reserves(edge, tokenIn, tokenOut);

        _safeTransfer(tokenIn, edge, amountIn);

        uint256 amountInput = IERC20(tokenIn).balanceOf(edge) - reserveIn;
        amountOut = _getUniswapV2AmountOut(amountInput, reserveIn, reserveOut);
    }

    function _v2Reserves(address edge, address tokenIn, address tokenOut)
        private
        view
        returns (uint256 reserveIn, uint256 reserveOut, bool tokenInIsToken0)
    {
        IUniswapV2Pair pair = IUniswapV2Pair(edge);
        address token0 = pair.token0();
        address token1 = pair.token1();
        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();

        if (tokenIn == token0 && tokenOut == token1) {
            return (reserve0, reserve1, true);
        }
        if (tokenIn == token1 && tokenOut == token0) {
            return (reserve1, reserve0, false);
        }
        revert InvalidPoolTokens(edge, tokenIn, tokenOut);
    }

    function _redeemERC4626(Path calldata path, uint256 amountIn) private returns (uint256 amountOut) {
        uint256 balanceBefore = IERC20(path.tokenOut).balanceOf(address(this));
        bytes memory callData = abi.encodeWithSelector(IERC4626Redeem.redeem.selector, amountIn, address(this), address(this));

        (bool success, bytes memory returnData) = path.edge.call(callData);
        if (!success) _revertWithReturnData(path.edge, returnData);

        amountOut = IERC20(path.tokenOut).balanceOf(address(this)) - balanceBefore;
        _checkMinOutput(amountOut, path.minAmountOut);
    }

    function _getUniswapV2AmountOut(uint256 amountIn, uint256 reserveIn, uint256 reserveOut)
        private
        pure
        returns (uint256)
    {
        if (amountIn == 0) revert UniswapV2InsufficientInput();
        if (reserveIn == 0 || reserveOut == 0) revert UniswapV2InsufficientLiquidity();

        uint256 amountInWithFee = amountIn * 997;
        return (amountInWithFee * reserveOut) / (reserveIn * 1000 + amountInWithFee);
    }

    function _approveIfNeeded(address token, address spender, uint256 amount) private {
        if (IERC20(token).allowance(address(this), spender) >= amount) return;

        _callOptionalReturn(token, abi.encodeWithSelector(IERC20.approve.selector, spender, 0));
        _callOptionalReturn(token, abi.encodeWithSelector(IERC20.approve.selector, spender, type(uint256).max));
    }

    function _safeTransfer(address token, address to, uint256 amount) private {
        _callOptionalReturn(token, abi.encodeWithSelector(IERC20.transfer.selector, to, amount));
    }

    function _checkMinOutput(uint256 amountOut, uint256 minAmountOut) private pure {
        if (amountOut < minAmountOut) revert MinOutputNotMet(amountOut, minAmountOut);
    }

    function _callOptionalReturn(address token, bytes memory data) private {
        (bool success, bytes memory returnData) = token.call(data);
        if (!success) _revertWithReturnData(token, returnData);

        if (returnData.length != 0 && !abi.decode(returnData, (bool))) {
            revert TokenCallFailed(token);
        }
    }

    function _revertWithReturnData(address token, bytes memory returnData) private pure {
        if (returnData.length == 0) revert TokenCallFailed(token);

        assembly {
            revert(add(returnData, 32), mload(returnData))
        }
    }
}
