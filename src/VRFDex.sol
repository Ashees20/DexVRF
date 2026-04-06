// SPDX-License-Identifier: MIT

pragma solidity ^0.8.24;

import {
    Math
} from "../lib/openzeppelin-contracts/contracts/utils/math/Math.sol";
import {
    ERC20
} from "../lib/openzeppelin-contracts/contracts/token/ERC20/ERC20.sol";
import {console} from "../lib/forge-std/src/console.sol";

/// @title Supra VRF router contract Interface
/// @author Ashees Kumar
/// @notice this is the interface of the router contract of the Supra VRF for fetching random numbers
interface ISupraRouterContract {
    function generateRequest(
        string memory _functionSig,
        uint8 _rngCount,
        uint256 _numConfirmations,
        uint256 _clientSeed,
        address _clientWalletAddress
    ) external returns (uint256);
    function generateRequest(
        string memory _functionSig,
        uint8 _rngCount,
        uint256 _numConfirmations,
        address _clientWalletAddress
    ) external returns (uint256);
}

/// @title Supra VRF deposit contract Interface
/// @author Ashees Kumar
/// @notice It will be used for adding the contract to whitelist and maintaing balance for fetching random number
interface ISupraDepositContract {
    function addClientToWhitelist(
        uint128 _maxGasPrice,
        uint128 _maxGasLimit
    ) external;
    function addContractToWhitelist(
        address _contractAddress,
        uint128 _callbackGasPrice,
        uint128 _callbackGasLimit
    ) external;
    function depositFundClient() external payable;
    function getMinBalanceLimit(
        uint128 _maxGasPrice,
        uint128 _maxGasLimit
    ) external view returns (uint128);

    function withdrawFundClient(uint128 _amount) external;
}

/// @title MockEthToken Contract to mint, deposit and transfer mock eth.
/// @author Ashees Kumar
/// @dev contract to mint and transfer mock eth tokens
contract MockEthTokenContract is ERC20 {
    constructor() ERC20("mockEth", "METH") {}

    function mint(address _address, uint256 _amount) public {
        _mint(_address, _amount);
    }

    function provideApprove(
        address _from,
        address _address,
        uint256 _amount
    ) public {
        _approve(_from, _address, _amount);
    }

    function provideAllowance(
        address _ownerAddress,
        address _spenderAddress
    ) public view returns (uint256) {
        return allowance(_ownerAddress, _spenderAddress);
    }

    function viewBalance() public view returns (uint256) {
        return balanceOf(msg.sender);
    }
}

/// @title MockUsdtToken Contract to mint, deposit and transfer mock usdt.
/// @author Ashees Kumar
/// @dev contract to mint and transfer mock usdt tokens
contract MockUsdtTokenContract is ERC20 {
    constructor() ERC20("mockUsdt", "MUSDT") {}

    function mint(address _address, uint256 _amount) public {
        _mint(_address, _amount);
    }
    function provideApprove(
        address _from,
        address _address,
        uint256 _amount
    ) public {
        _approve(_from, _address, _amount);
    }

    function provideAllowance(
        address _ownerAddress,
        address _spenderAddress
    ) public view returns (uint256) {
        return allowance(_ownerAddress, _spenderAddress);
    }

    function viewBalance() public view returns (uint256) {
        return balanceOf(msg.sender);
    }
}

/// @title DEX contract
/// @author Ashees Kumar
/// @notice Designed a decentralized exchange implementing frequent batch auctions with VRF-based order randomization to mitigate MEV
/// @notice and front-running. Built uniform clearing price mechanism, invariant-tested settlement engine, and simulated adversarial
/// @notice sandwich attacks. Optimized gas usage and ensured pool solvency via fuzz testing.

contract VRFDex {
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
    uint256[] batchOrderIds;

    LiquidityPoolDetails public liquidityPoolDetails;

    MockEthTokenContract public mockEthTokenContract;

    MockUsdtTokenContract public mockUsdtTokenContract;

    mapping(address => uint256) lpBalance;

    mapping(uint256 => mapping(uint256 => TradeDetails)) tradeDetails;

    bool internal locked;

    event CreateLiquidityPool(
        uint256 indexed mockEthTokens,
        uint256 indexed mockUsdtTokens,
        uint256 indexed constantProduct
    );

    event WhiteListingContract(
        uint128 maxGasPrice,
        uint128 maxGasLimit,
        uint128 callBackGasPrice,
        uint128 callBackGasLimit
    );

    event AddLiquidity(
        uint256 indexed mockEthTokens,
        uint256 indexed mockUsdtTokens,
        uint256 indexed ProviderLPTokens
    );

    event RemoveLiquidity(
        uint256 indexed mockEthTokens,
        uint256 indexed mockUsdtTokens,
        uint256 indexed ProviderLPTokens
    );

    // modifier for preventing reentrancy
    modifier nonReentrant() {
        require(!locked, "Reentrancy");
        locked = true;
        _;
        locked = false;
    }

    uint256 public netBlockExecution;

    uint256 public constant INTERVAL = 10;

    uint256 public cycle;

    uint256 internal record;

    uint256 internal recordNew;

    uint256 internal constant MAXORDERS = 50;

    uint256 internal batchInterval = 10;

    uint256 internal currentNonce;

    uint256 public executionIndex;

    address routerAddress;

    address depositAddress;

    uint256 internal currentBatchRandomNumber;

    uint256 public constant DECIMAL = 6;

    bool public randomnessReady;

    /// @dev constructor to initialize the values during deployment
    /// @param _mockEthTokens address of the mock eth contract.
    /// @param _mockUsdtTokens address of mock usdt contract
    /// @param _routerAddress address of router contract of supra vrf for generating random number
    constructor(
        address _mockEthTokens,
        address _mockUsdtTokens,
        address _routerAddress,
        address _depositAddress
    ) {
        mockEthTokenContract = MockEthTokenContract(_mockEthTokens);
        mockUsdtTokenContract = MockUsdtTokenContract(_mockUsdtTokens);
        netBlockExecution = block.number + INTERVAL;
        routerAddress = _routerAddress;
        depositAddress = _depositAddress;
    }

    /*
        #####################################################################################
                ::::::::::::::::: SETTING LIQUIDITY POOL FUNCIONS :::::::::::::::::::::::
        #####################################################################################
    */

    /// @dev creating and initializing the liquidity pool consisting of two tokens and mint lp tokens.
    /// @param mockEthAmount amount of mock eth provided in the pool as liquidity
    /// @param mockUsdtAmount amount of mock usdt provided in the pool as liquidity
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
        mockEthTokenContract.provideApprove(
            msg.sender,
            address(this),
            mockEthAmount
        );
        mockEthTokenContract.transferFrom(
            msg.sender,
            address(this),
            mockEthAmount
        );

        mockUsdtTokenContract.mint(msg.sender, mockUsdtAmount);
        mockUsdtTokenContract.provideApprove(
            msg.sender,
            address(this),
            mockUsdtAmount
        );
        mockUsdtTokenContract.transferFrom(
            msg.sender,
            address(this),
            mockUsdtAmount
        );

        emit CreateLiquidityPool(
            mockEthAmount,
            mockUsdtAmount,
            constantProduct()
        );
    }

    /// @dev function to whitelist the dex contract
    function whiteListingContract(
        uint128 _maxGasPrice,
        uint128 _maxGasLimit,
        uint128 _callBackGasPrice,
        uint128 _callBackGasLimit
    ) public {
        ISupraDepositContract(depositAddress).addClientToWhitelist(
            _maxGasPrice,
            _maxGasLimit
        );

        ISupraDepositContract(depositAddress).addContractToWhitelist(
            address(this),
            _callBackGasPrice,
            _callBackGasLimit
        );

        emit WhiteListingContract(
            _maxGasPrice,
            _maxGasLimit,
            _callBackGasPrice,
            _callBackGasLimit
        );
    }

    /// @dev function to add funds in the whitelisted dex contract
    function addFundWhitelist() public payable {
        ISupraDepositContract(depositAddress).depositFundClient{
            value: msg.value
        }();
    }

    /*
        #####################################################################################
                ::::::::::::::::: SETTING LIQUIDITY POOL FUNCIONS :::::::::::::::::::::::
        #####################################################################################
    */

    /*
        #####################################################################################
                ::::::::::::::::: ADDING/REMOVING LIQUIDITY FUNCIONS :::::::::::::::::::::::
        #####################################################################################
    */

    /// @dev function for liquidity provider for adding liquidity to the pool.
    /// @param mockEthAmount amount of eth mock added as liquidity
    /// @param mockUsdtAmount amount of usdt mock added as liquidity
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
        mockEthTokenContract.provideApprove(
            msg.sender,
            address(this),
            mockEthAmount
        );
        mockEthTokenContract.transferFrom(
            msg.sender,
            address(this),
            mockEthAmount
        );

        mockUsdtTokenContract.mint(msg.sender, mockUsdtAmount);
        mockUsdtTokenContract.provideApprove(
            msg.sender,
            address(this),
            mockUsdtAmount
        );
        mockUsdtTokenContract.transferFrom(
            msg.sender,
            address(this),
            mockUsdtAmount
        );

        emit AddLiquidity(
            liquidityPoolDetails.ethBalance,
            liquidityPoolDetails.usdtBalance,
            lpBalance[msg.sender]
        );
    }

    /// @dev function for liquidity providers to remove liquidity
    /// @param lpToWithdraw amount of lp tokens the liquidity provider wants to withdraw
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

        uint256 withdrawEthShare = (ethShare * lpToWithdraw) / 100;
        uint256 withdrawUsdtShare = (usdtShare * lpToWithdraw) / 100;
        liquidityPoolDetails.ethBalance -= withdrawEthShare;
        liquidityPoolDetails.usdtBalance -= withdrawUsdtShare;
        liquidityPoolDetails.totalLP -= lpToWithdraw;

        lpBalance[msg.sender] -= lpToWithdraw;

        mockEthTokenContract.transfer(msg.sender, ethShare);
        mockUsdtTokenContract.transfer(msg.sender, usdtShare);

        emit RemoveLiquidity(
            liquidityPoolDetails.ethBalance,
            liquidityPoolDetails.usdtBalance,
            lpBalance[msg.sender]
        );
    }

    /*
        #####################################################################################
                ::::::::::::::::: ADDING/REMOVING LIQUIDITY FUNCIONS :::::::::::::::::::::::
        #####################################################################################
    */

    /*
        #####################################################################################
                ::::::::::::::::::::::::: SWAPING FUNCIONS:::::::::::::::::::::::
        #####################################################################################
    */

    /// @dev function to implement swap
    /// @param _traderAddress address of the trader who wants to swap the tokens
    /// @param _code it decides wether the trader wants to swap eth-to-usdt or usdt-to-eth
    /// @param _amountIn the amount of tokens the trader adds in the pool to perform the swap
    /// @param _amountMinOut the least amount of tokens the trader expects to get from the swap
    function swap(
        address _traderAddress,
        uint256 _code,
        uint256 _amountIn,
        uint256 _amountMinOut
    ) internal {
        if (_code == 1) {
            swapEth(_traderAddress, _amountIn, _amountMinOut);
        } else {
            swapUsdt(_traderAddress, _amountIn, _amountMinOut);
        }
    }

    /// @dev function to implement swap, it's the function with which the trader connects
    /// @param _code decides wether the trader wants to swap eth-to-usdt or usdt-to-eth
    /// @param _amountIn the amount trader wants to trade or swap
    /// @param _amountMinOut the minimum amount the trader expects to get after the swap
    function submitOrder(
        uint256 _code,
        uint256 _amountIn,
        uint256 _amountMinOut
    ) public {
        require(
            _code == 1 || _code == 2,
            "Incorrect code, code can only be 1 or 2"
        );

        if (block.number > netBlockExecution && cycle != 0) {
            closeBatch();

            // Initializing first element of the next cycle with the values of the order
            uint256 tempNxtCycle = cycle + 1;
            TradeDetails storage tDetails = tradeDetails[tempNxtCycle][0];
            tDetails.traderAddress = msg.sender;
            tDetails.code = _code;
            tDetails.amountIn = _amountIn;
            tDetails.amountMinOut = _amountMinOut;

            // generating request for fetching random number
            fetchRandomNumber();
        } else if (
            block.number > netBlockExecution && cycle == 0 && record == 0
        ) {
            cycle += 1;
            TradeDetails storage tDetails = tradeDetails[cycle][record];
            tDetails.traderAddress = msg.sender;
            tDetails.code = _code;
            tDetails.amountIn = _amountIn;
            tDetails.amountMinOut = _amountMinOut;
            batchOrderIds.push(record);

            // generating random number
            fetchRandomNumber();
            record++;
        } else {
            TradeDetails storage tDetails = tradeDetails[cycle][record];
            tDetails.traderAddress = msg.sender;
            tDetails.code = _code;
            tDetails.amountIn = _amountIn;
            tDetails.amountMinOut = _amountMinOut;
            batchOrderIds.push(record);
            record++;
        }
    }

    /// @dev function to close the batch after the 5 blocks
    function closeBatch() public {
        require(
            block.number >= netBlockExecution,
            "Batch can't be executed till set duration is met"
        );

        // request to generate random number for adding randomness
        uint256 randomSeed;

        if (!randomnessReady) {
            // fallback pseudo randomness
            randomSeed = uint256(
                keccak256(abi.encode(blockhash(block.number - 1), record))
            );
        } else {
            randomSeed = currentBatchRandomNumber;
        }
        shuffle(randomSeed);

        // storing batch cycle in temporary variable to avoid overriding
        uint256 batchId = cycle;
        executeOrder(batchId);
        cycle++; // 2, 3, 4 ...
        delete batchOrderIds;

        record = 1; // as the first position in map is already initialized

        // first pushing the value at the 0 position as the first element has been initialized there
        batchOrderIds.push(0);
        batchOrderIds.push(record);
        netBlockExecution = block.number + batchInterval;
    }

    /// @dev function to execute orders, i.e. to execute the swaps in the batch.
    /// @param _batchId is the cycle or batch whose orders has to be swaped
    function executeOrder(uint256 _batchId) public {
        require(
            block.number >= netBlockExecution,
            "Batch can't be executed till set duration is met"
        );
        // require(randomnessReady, "Randomness not ready");
        uint256 end = executionIndex + MAXORDERS;

        for (uint256 i = executionIndex; i < end && i < record; i++) {
            uint256 orderIndex = batchOrderIds[i];
            TradeDetails storage tDetails = tradeDetails[_batchId][orderIndex];
            swap(
                tDetails.traderAddress,
                tDetails.code,
                tDetails.amountIn,
                tDetails.amountMinOut
            );
        }
        executionIndex = end;

        if (executionIndex >= record) {
            executionIndex = 0;
            randomnessReady = false;
            currentBatchRandomNumber = 0;
        }
    }

    /// @dev function to generate random number for batch
    function fetchRandomNumber() internal {
        uint256 nonce = ISupraRouterContract(routerAddress).generateRequest(
            "getCallback(uint256,uint256[])",
            1,
            1,
            address(this)
        );
        console.log("rng requested for nonce: %s", nonce);
        currentNonce = nonce;
    }

    /// @dev function to recieve the callback to get the random number
    /// @param _nonce the nonce for which the random number has been produced
    /// @param _rngList is an array that store the random numbers produced for the nonce
    function getCallback(
        uint256 _nonce,
        uint256[] calldata _rngList
    ) external nonReentrant {
        require(msg.sender == routerAddress, "Only router allowed");
        uint256 i = 0;
        console.log("The nonce is ", _nonce);

        for (i = 0; i < _rngList.length; i++) {
            console.log(_rngList[i]);
            currentBatchRandomNumber = _rngList[i];

            // shuffle(currentBatchRandomNumber);

            randomnessReady = true;
        }
    }

    /// @dev function to shuffle the order of transactions by using Fisher-Yates shuffle
    /// @param randomSeed is the random number that we will be using for performing shuffle
    function shuffle(uint256 randomSeed) internal {
        if (record <= 1) return;

        for (uint256 i = record - 1; i > 0; i--) {
            uint256 j = uint256(keccak256(abi.encode(randomSeed, i))) % (i + 1);

            uint256 temp = batchOrderIds[i];
            batchOrderIds[i] = batchOrderIds[j];
            batchOrderIds[j] = temp;
        }
    }

    /// @dev function to swap eth to usdt
    /// @param _traderAddress address of the trader
    /// @param _amountMockEth amount of eth that the trader wants to swap with usdt
    /// @param _amountMinOut mininum amount of tokens the trader expects to get after the swap
    function swapEth(
        address _traderAddress,
        uint256 _amountMockEth,
        uint256 _amountMinOut
    ) internal {
        // uint256 amountInFee = ((_amountMockEth * 997) / 1000); // eth = 200, usdt = 200, _amountMockEth = 50, amountInFee = 49.85

        uint256 reserveEth = liquidityPoolDetails.ethBalance; // taking the current reserve of eth, 100
        uint256 reserveUsdt = liquidityPoolDetails.usdtBalance; // taking the current reserve of usdt, 200000

        uint256 constantProduct_k = constantProduct(); // taking the current constant product, 20000000

        uint256 numerator = constantProduct_k * 1000;
        uint256 denominator = ((reserveEth * 1000) + (_amountMockEth * 997));
        uint256 newBalanceOfUsdt = (numerator) / (denominator); // 40000 / 249.85(200+49.85) = 160.096057

        uint256 usdtTransferToTrader = reserveUsdt - newBalanceOfUsdt; // the amount of usdt transfer to the trader 39.903

        // checking slippage before transfering the tokens
        require(
            usdtTransferToTrader > _amountMinOut,
            "Amount less than minimum amount due to slippage"
        );
        liquidityPoolDetails.usdtBalance = newBalanceOfUsdt; // 160.096057
        liquidityPoolDetails.ethBalance += _amountMockEth; // 250

        mockUsdtTokenContract.transfer(_traderAddress, usdtTransferToTrader); // transfer from pool to trader

        mockEthTokenContract.provideApprove(
            _traderAddress,
            address(this),
            _amountMockEth
        );
        // Adding the incoming tokens to the pool
        mockEthTokenContract.transferFrom(
            _traderAddress,
            address(this),
            _amountMockEth
        ); // transfer from trader to pool
    }

    /// @dev function to swap usdt to eth
    /// @param _traderAddress address of the trader
    /// @param _amountMockUsdt amount of usdt that the trader wants to swap with for eth
    /// @param _amountMinOut minimum amount of tokens trader expect to get in return after the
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

    /*
        #####################################################################################
                ::::::::::::::::::::::::: SWAPING FUNCIONS:::::::::::::::::::::::
        #####################################################################################
    */

    /*
        #####################################################################################
                ::::::::::::::::::::::::: VIEW FUNCIONS:::::::::::::::::::::::
        #####################################################################################
    */

    /// @dev function to check the minimum balance required of whitelisted contract
    function getMinimumBalance(
        uint128 _maxGasPrice,
        uint128 _maxGasLimit
    ) public view returns (uint128) {
        return
            ISupraDepositContract(depositAddress).getMinBalanceLimit(
                _maxGasPrice,
                _maxGasLimit
            );
    }

    /// @dev provides the share of liquidity provider in the liquidity pool
    /// @param _lpAddress address of the liquidity provider whose share we have to get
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

    /// @dev function to get mock eth balance in the pool
    function getEthBalance() public view returns (uint256) {
        return liquidityPoolDetails.ethBalance;
    }

    /// @dev function to get mock usdt balance in the pool
    function getUsdtBalance() public view returns (uint256) {
        return liquidityPoolDetails.usdtBalance;
    }

    /// @dev function to get the total lp tokens present in the pool
    function getTotalLP() public view returns (uint256) {
        return liquidityPoolDetails.totalLP;
    }

    /// @dev function to get the current cycle
    function getCycle() public view returns (uint256) {
        return cycle;
    }

    /// @dev function to get the current record
    function getRecord() public view returns (uint256) {
        return record;
    }

    /// @dev function to get current random number
    function getRng() public view returns (uint256) {
        return currentBatchRandomNumber;
    }

    /// @dev function to get amount out
    function getAmountOut(
        uint256 _amountMockEth
    ) public view returns (uint256) {
        uint256 reserveEth = liquidityPoolDetails.ethBalance;
        uint256 reserveUsdt = liquidityPoolDetails.usdtBalance;

        uint256 numerator = constantProduct() * 1000;
        uint256 denominator = ((reserveEth * 1000) + (_amountMockEth * 997));

        uint256 amountOut = (numerator) / (denominator);

        uint256 ethOut = reserveUsdt - amountOut;
        return ethOut;
    }
}
