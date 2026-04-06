// SPDX-License-Identifier: MIT

pragma solidity ^0.8.24;

/// @notice Minimal mock of the Supra deposit contract used by `VRFDex` in tests.
interface ISupraDepositContractMock {
    function addClientToWhitelist(uint128 _maxGasPrice, uint128 _maxGasLimit) external;
    function addContractToWhitelist(address _contractAddress, uint128 _callbackGasPrice, uint128 _callbackGasLimit) external;
    function depositFundClient() external payable;
    function getMinBalanceLimit(uint128 _maxGasPrice, uint128 _maxGasLimit) external view returns (uint128);
    function withdrawFundClient(uint128 _amount) external;
}

contract MockDeposit is ISupraDepositContractMock {
    struct ClientInfo {
        uint128 maxGasPrice;
        uint128 maxGasLimit;
        bool whitelisted;
    }

    struct ContractInfo {
        uint128 callbackGasPrice;
        uint128 callbackGasLimit;
        bool whitelisted;
    }

    mapping(address => ClientInfo) public clients;
    mapping(address => ContractInfo) public contracts;
    mapping(address => uint256) public balances;

    event ClientWhitelisted(address indexed client, uint128 maxGasPrice, uint128 maxGasLimit);
    event ContractWhitelisted(address indexed contractAddress, uint128 callbackGasPrice, uint128 callbackGasLimit);
    event Deposited(address indexed from, uint256 amount);
    event Withdrawn(address indexed to, uint256 amount);

    /// @notice Whitelist the caller as a client with gas limits.
    function addClientToWhitelist(uint128 _maxGasPrice, uint128 _maxGasLimit) external override {
        clients[msg.sender] = ClientInfo({
            maxGasPrice: _maxGasPrice,
            maxGasLimit: _maxGasLimit,
            whitelisted: true
        });
        emit ClientWhitelisted(msg.sender, _maxGasPrice, _maxGasLimit);
    }

    /// @notice Whitelist a contract address for callbacks and store its gas config.
    function addContractToWhitelist(address _contractAddress, uint128 _callbackGasPrice, uint128 _callbackGasLimit) external override {
        contracts[_contractAddress] = ContractInfo({
            callbackGasPrice: _callbackGasPrice,
            callbackGasLimit: _callbackGasLimit,
            whitelisted: true
        });
        emit ContractWhitelisted(_contractAddress, _callbackGasPrice, _callbackGasLimit);
    }

    /// @notice Deposit ETH on behalf of msg.sender (Dex will call this).
    function depositFundClient() external payable override {
        require(msg.value > 0, "no value");
        balances[msg.sender] += msg.value;
        emit Deposited(msg.sender, msg.value);
    }

    /// @notice Return a simple minimum balance limit derived from gas params.
    /// For testing this mock returns sum of the params (safe within uint128).
    function getMinBalanceLimit(uint128 _maxGasPrice, uint128 _maxGasLimit) external pure override returns (uint128) {
        // Simple deterministic formula for tests. In production this is different.
        return _maxGasPrice + _maxGasLimit;
    }

    /// @notice Withdraw funds previously deposited by the caller.
    function withdrawFundClient(uint128 _amount) external override {
        uint256 amount = uint256(_amount);
        require(balances[msg.sender] >= amount, "insufficient balance");
        balances[msg.sender] -= amount;
        (bool success, ) = payable(msg.sender).call{value: amount}("");
        require(success, "transfer failed");
        emit Withdrawn(msg.sender, amount);
    }

    // Helper for tests: allow funding the mock deposit directly.
    receive() external payable {
        balances[msg.sender] += msg.value;
        emit Deposited(msg.sender, msg.value);
    }
}
