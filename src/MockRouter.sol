// SPDX-License-Identifier: MIT

pragma solidity ^0.8.24;

/// Minimal copy of the Supra router interface used by `VRFDex`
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

/// Minimal interface for the Dex callback
interface IDexCallback {
    function getCallback(uint256 _nonce, uint256[] calldata _rngList) external;
}

/// @title MockRouter
/// @notice Simple mock of the Supra router for local testing.
/// - `generateRequest` returns an incrementing nonce.
/// - `fulfillRequest` / `fulfillSingle` will call back `getCallback` on a Dex contract address.
contract MockRouter is ISupraRouterContract {
    uint256 public nonceCounter;

    event RequestGenerated(uint256 indexed nonce, address indexed requester);

    function generateRequest(
        string memory,
        uint8,
        uint256,
        uint256,
        address _clientWalletAddress
    ) external returns (uint256) {
        nonceCounter += 1;
        emit RequestGenerated(nonceCounter, _clientWalletAddress);
        return nonceCounter;
    }

    function generateRequest(
        string memory,
        uint8,
        uint256,
        address _clientWalletAddress
    ) external returns (uint256) {
        nonceCounter += 1;
        emit RequestGenerated(nonceCounter, _clientWalletAddress);
        return nonceCounter;
    }

    /// @notice Manually trigger the Dex callback for a given nonce with an array of RNGs
    /// @param dexAddress the Dex contract address to callback
    /// @param _nonce the nonce returned earlier by `generateRequest`
    /// @param _rngList an array of random numbers to pass
    function fulfillRequest(
        address dexAddress,
        uint256 _nonce,
        uint256[] calldata _rngList
    ) external {
        IDexCallback(dexAddress).getCallback(_nonce, _rngList);
    }

    /// @notice Convenience helper to fulfill with a single RNG value
    function fulfillSingle(
        address dexAddress,
        uint256 _nonce,
        uint256 _rng
    ) external {
        uint256[] memory arr = new uint256[](1);
        arr[0] = _rng;
        IDexCallback(dexAddress).getCallback(_nonce, arr);
    }
}
