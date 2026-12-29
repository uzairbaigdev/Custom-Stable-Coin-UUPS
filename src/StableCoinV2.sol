// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import { StableCoinV1 } from "./StableCoinV1.sol";

/// @title StableCoinV2
/// @author Uzair Baig
/// @notice Version 2 of the Custom USD stablecoin: adds a hard max-supply cap.
/// @dev This is the UUPS upgrade story in action. V2 inherits every V1
///      variable and function untouched and only *appends* new storage
///      (`maxSupply`) after V1's layout, so upgrading the proxy from V1 to V2
///      preserves all balances, the total supply, the owner, the pause flag,
///      and the blacklist exactly as they were.
///
///      The upgrade is performed atomically:
///      `upgradeToAndCall(v2Implementation, abi.encodeCall(initializeV2, (cap)))`
///      so the cap is set in the same transaction that swaps the logic.
///      Until `initializeV2` has run, `maxSupply` is 0 and minting is blocked,
///      which fails safe if an upgrade ever forgets the setup call.
contract StableCoinV2 is StableCoinV1 {
    // ---------------------------------------------------------------------
    // New V2 storage — appended after V1's layout, never inserted into it
    // ---------------------------------------------------------------------

    /// @notice Hard cap on total supply, in base units (6 decimals).
    uint256 public maxSupply;

    /// @dev Reserved slots for future V2-level variables.
    uint256[49] private __gapV2;

    event MaxSupplyUpdated(uint256 previousMaxSupply, uint256 newMaxSupply);

    error MaxSupplyExceeded();
    error CapBelowSupply();

    /// @dev Locks the bare V2 implementation, same as V1.
    constructor() {
        _disableInitializers();
    }

    /// @notice One-time V2 setup, run as part of the upgrade transaction.
    /// @param maxSupply_ Initial supply cap. Must not be below the supply
    ///        that already exists, or existing holders would be over the cap.
    function initializeV2(uint256 maxSupply_) external reinitializer(2) onlyOwner {
        if (maxSupply_ < totalSupply) revert CapBelowSupply();
        maxSupply = maxSupply_;
        emit MaxSupplyUpdated(0, maxSupply_);
    }

    /// @notice Adjust the supply cap. Owner only; never below current supply.
    function setMaxSupply(uint256 newMaxSupply) external onlyOwner {
        if (newMaxSupply < totalSupply) revert CapBelowSupply();
        emit MaxSupplyUpdated(maxSupply, newMaxSupply);
        maxSupply = newMaxSupply;
    }

    /// @notice Implementation version: 2.
    function version() public pure override returns (uint256) {
        return 2;
    }

    /// @dev V2 minting rule: total supply may never exceed the cap.
    function _beforeMint(uint256 value) internal view override {
        if (totalSupply + value > maxSupply) revert MaxSupplyExceeded();
    }
}
