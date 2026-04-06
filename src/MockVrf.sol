// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {VRFDex} from "../src/Dex.sol";

/// @dev Mock Supra VRF Router for testing purposes
/// @dev Simulates the Supra VRF router contract without needing real network
contract MockSupraRouter {

    uint256 internal nonce;
    address internal dexAddress;

    /// @dev just increments nonce and returns it, exactly like real Supra would
    function generateRequest(
        string memory _functionSig,
        uint8 _rngCount,
        uint256 _numConfirmations,
        address _clientWalletAddress
    ) external returns (uint256) {
        nonce++;
        dexAddress = msg.sender; // store the dex address that called us
        return nonce;
    }

    /// @dev call this manually in your test to simulate Supra sending
    /// @dev the random number back to your contract
    /// @param _randomNumber the random number you want to simulate
    function fulfillRandomness(uint256 _randomNumber) external {
        uint256[] memory rngList = new uint256[](1);
        rngList[0] = _randomNumber;

        // calls getCallback on the dex contract, simulating what Supra does
        VRFDex(dexAddress).getCallback(nonce, rngList);
    }

    function getCurrentNonce() external view returns (uint256) {
        return nonce;
    }
}