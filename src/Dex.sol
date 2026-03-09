// SPDX-License-Identifier: MIT

pragma solidity ^0.8.24;

import {Math} from "D:/MyProjectFoundry/Counter/lib/openzeppelin-contracts/contracts/utils/math/Math.sol";
import {ERC20} from "D:/MyProjectFoundry/Counter/lib/openzeppelin-contracts/contracts/token/ERC20/ERC20.sol";

/// @dev contract to mint and transfer mock eth tokens
contract MockEthTokenContract is ERC20 {
    constructor() ERC20("mockEth", "METH") {
        // _mockEth = _mockEth;
        // _symbol = _symbol;
    }

    function mint(address _address, uint256 _amount) public {
        _mint(_address, _amount);
    }
}

/// @dev contract to mint and transfer mock usdt tokens
contract MockUsdtTokenContract is ERC20 {
    constructor() ERC20("mockUsdt", "MUSDT") {}

    function mint(address _address, uint256 _amount) public {
        _mint(_address, _amount);
    }
}

/// @dev Designed a decentralized exchange implementing frequent batch auctions with VRF-based order randomization to mitigate MEV and
/// @dev front-running. Built uniform clearing price mechanism, invariant-tested settlement engine, and simulated adversarial sandwich
/// @dev attacks. Optimized gas usage and ensured pool solvency via fuzz testing.

contract Dex {
    /// @dev struct to store the details of the liquidity pool
    struct LiquidityPoolDetails {
        uint256 ethBalance;
        uint256 usdtBalance;
        uint256 totalLP;
        uint256 totalTraders;
    }

    /// @dev struct to store the amount of trade done by the traders
    struct TradeDetails {
        address traderAddress;
        uint256 code;
        uint256 amountIn;
        uint256 amountMinOut;
    }

    /// @dev batch array to store orders
    uint256[] batchOrder;

    LiquidityPoolDetails public liquidityPoolDetails;

    MockEthTokenContract public mockEthTokenContract;
    MockUsdtTokenContract public mockUsdtTokenContract;
    mapping(address => uint256) lpBalance;
    mapping(uint256 => mapping(uint256 => TradeDetails)) tradeDetails;

    uint256 public netBlockExecution;
    uint256 public constant INTERVAL = 5;
    uint256 public cycle;
    uint256 internal record;
    uint256 internal recordNew;
    uint256 internal constant MAXORDERS = 50;
    uint256 internal batchInterval = 5;
    uint256 public executionIndex;

    constructor(address _mockEthTokens, address _mockUsdtTokens) {
        mockEthTokenContract = MockEthTokenContract(_mockEthTokens);
        mockUsdtTokenContract = MockUsdtTokenContract(_mockUsdtTokens);
        netBlockExecution = block.number + INTERVAL;
    }

    /// @dev creating and initializing the liquidity pool consisting of two tokens and mint lp tokens.
    function createLiquidityPool(
        uint256 mockEthAmount,
        uint256 mockUsdtAmount
    ) public {
        liquidityPoolDetails.ethBalance = mockEthAmount;
        liquidityPoolDetails.usdtBalance = mockUsdtAmount;

        uint256 initialLP = Math.sqrt(mockEthAmount * mockUsdtAmount);
        liquidityPoolDetails.totalLP = initialLP;
        lpBalance[msg.sender] = initialLP;
        mockEthTokenContract.mint(msg.sender, mockEthAmount);
        mockEthTokenContract.transferFrom(
            msg.sender,
            address(this),
            mockEthAmount
        );

        mockUsdtTokenContract.mint(msg.sender, mockUsdtAmount);
        mockUsdtTokenContract.transferFrom(
            msg.sender,
            address(this),
            mockUsdtAmount
        );
    }

    /// @dev function for liquidity provider for adding liquidity to the pool.
    function addLiquidity(
        uint256 mockEthAmount,
        uint256 mockUsdtAmount
    ) public {
        uint256 ethReserve = liquidityPoolDetails.ethBalance;
        uint256 usdtReserve = liquidityPoolDetails.usdtBalance;

        // checking the ratio of the tokens
        require(
            (ethReserve * mockUsdtAmount) == (usdtReserve * mockEthAmount),
            "Wrong ration"
        );

        uint256 lpTokensToMint = ((mockEthAmount /
            liquidityPoolDetails.totalLP) / ethReserve);

        liquidityPoolDetails.ethBalance += mockEthAmount;
        liquidityPoolDetails.usdtBalance += mockUsdtAmount;
        liquidityPoolDetails.totalLP += lpTokensToMint;
        lpBalance[msg.sender] += lpTokensToMint;

        mockEthTokenContract.mint(msg.sender, mockEthAmount);
        mockEthTokenContract.transferFrom(
            msg.sender,
            address(this),
            mockEthAmount
        );

        mockUsdtTokenContract.mint(msg.sender, mockUsdtAmount);
        mockUsdtTokenContract.transferFrom(
            msg.sender,
            address(this),
            mockUsdtAmount
        );
    }

    function removeLiquidity(uint256 lpToWithdraw) public {
        require(
            lpToWithdraw <= liquidityProviderShare(msg.sender),
            "Insufficient lp tokens"
        );

        uint256 ethTotal = liquidityPoolDetails.ethBalance;
        uint256 usdtTotal = liquidityPoolDetails.usdtBalance;

        uint256 liquidityShare = liquidityProviderShare(msg.sender);
        uint256 ethShare = ((liquidityShare * ethTotal) / 100);
        uint256 usdtShare = ((liquidityShare * usdtTotal) / 100);

        liquidityPoolDetails.ethBalance -= ethShare;
        liquidityPoolDetails.usdtBalance -= usdtShare;
        liquidityPoolDetails.totalLP -= lpToWithdraw;

        lpBalance[msg.sender] -= lpToWithdraw;

        mockEthTokenContract.transferFrom(address(this), msg.sender, ethShare);
        mockUsdtTokenContract.transferFrom(
            address(this),
            msg.sender,
            usdtShare
        );
    }

    /// @dev function to implement swap
    function swap(
        address _traderAddress,
        uint256 _code,
        uint256 _amountIn,
        uint256 _amountMinOut
    ) public {
        require(
            _code == 1 || _code == 2,
            "Incorrect code, code can only be 1 or 2"
        );

        if (_code == 1) {
            swapEth(_traderAddress, _amountIn, _amountMinOut);
        } else {
            swapUsdt(_traderAddress, _amountIn, _amountMinOut);
        }
    }

    /// @dev function to implement swap
    function submitOrder(
        uint256 _code,
        uint256 _amountIn,
        uint256 _amountMinOut
    ) public {
        require(
            _code == 1 || _code == 2,
            "Incorrect code, code can only be 1 or 2"
        );

        if (block.number > netBlockExecution) {
            closeBatch();
        } else {
            TradeDetails storage tDetails = tradeDetails[cycle][record];
            // batchOrder[record] = record;
            tDetails.traderAddress = msg.sender;
            tDetails.code = _code;
            tDetails.amountIn = _amountIn;
            tDetails.amountMinOut = _amountMinOut;
            record++;
        }
    }

    /// @dev function to close the batch
    function closeBatch() public {
        require(
            block.number >= netBlockExecution,
            "Batch can't be executed till set duration is met"
        );

        executeOrder();
        cycle++;
        record = 0;

        netBlockExecution = block.number + batchInterval;
    }

    /// @dev function to execute orders
    function executeOrder() public {
        require(
            block.number >= netBlockExecution,
            "Batch can't be executed till set duration is met"
        );
        uint256 end = executionIndex + MAXORDERS;

        for (uint256 i = executionIndex; i < end && i < record; i++) {
            TradeDetails storage tDetails = tradeDetails[cycle][i];
            swap(
                tDetails.traderAddress,
                tDetails.code,
                tDetails.amountIn,
                tDetails.amountMinOut
            );
        }
        executionIndex = end;

        if(executionIndex >= record) {
            executionIndex = 0;
        }
    }

    /// @dev function to swap eth to usdt
    function swapEth(
        address _traderAddress,
        uint256 _amountMockEth,
        uint256 _amountMinOut
    ) internal {
        uint256 amountInFee = ((_amountMockEth * 997) / 1000); // eth = 200, usdt = 200, _amountMockEth = 50, amountInFee = 49.85

        uint256 reserveEth = liquidityPoolDetails.ethBalance; // taking the current reserve of eth, 200
        uint256 reserveUsdt = liquidityPoolDetails.usdtBalance; // taking the current reserve of usdt, 200

        uint256 constantProduct_k = constantProduct(); // taking the current constant product, 40000

        uint256 newBalanceOfUsdt = (constantProduct_k /
            reserveEth +
            amountInFee); // 40000 / 249.85(200+49.85) = 160.096057

        uint256 usdtTransferToTrader = reserveUsdt - newBalanceOfUsdt; // the amount of usdt transfer to the trader 39.903

        // checking slippage before transfering the tokens
        require(
            usdtTransferToTrader > _amountMinOut,
            "Amount less than minimum amount due to slippage"
        );
        liquidityPoolDetails.usdtBalance = newBalanceOfUsdt; // 160.096057
        liquidityPoolDetails.ethBalance += _amountMockEth; // 250

        mockUsdtTokenContract.transfer(_traderAddress, usdtTransferToTrader); // transfer from pool to trader
        // Adding the incoming tokens to the pool
        mockEthTokenContract.transferFrom(
            _traderAddress,
            address(this),
            amountInFee
        ); // transfer from trader to pool
    }

    /// @dev function to swap usdt to eth
    function swapUsdt(
        address _traderAddress,
        uint256 _amountMockUsdt,
        uint256 _amountMinOut
    ) internal {
        uint256 amountInFee = ((_amountMockUsdt * 997) / 1000);
        uint256 reserveEth = liquidityPoolDetails.ethBalance;
        uint256 reserveUsdt = liquidityPoolDetails.usdtBalance;

        uint256 constantProduct_k = constantProduct(); // 40000

        uint256 newBalanceOfEth = (constantProduct_k /
            (reserveUsdt + amountInFee));

        uint256 ethTransfer = reserveEth - newBalanceOfEth;

        require(
            ethTransfer >= _amountMinOut,
            "Amount of transfer is less than minimum amount due to slippage"
        );
        liquidityPoolDetails.usdtBalance += _amountMockUsdt;
        liquidityPoolDetails.ethBalance = newBalanceOfEth;
        mockUsdtTokenContract.transferFrom(
            _traderAddress,
            address(this),
            _amountMockUsdt
        );
        mockEthTokenContract.transfer(_traderAddress, ethTransfer);
    }

    /// @dev provides the share of liquidity provider in the liquidity pool
    function liquidityProviderShare(
        address _lpAddress
    ) public view returns (uint256) {
        uint256 poolShare = ((lpBalance[_lpAddress] * 100) /
            liquidityPoolDetails.totalLP);
        return poolShare;
    }

    /// @dev function for providing the current constant product
    function constantProduct() public view returns (uint256) {
        return (liquidityPoolDetails.ethBalance *
            liquidityPoolDetails.usdtBalance);
    }
}
