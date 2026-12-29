// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title UUPSUpgradeable
/// @author Uzair Baig
/// @notice Base contract that makes an implementation UUPS-upgradeable
///         (ERC-1822) behind an ERC-1967 proxy, written from scratch.
/// @dev In UUPS, the upgrade logic lives in the implementation itself, not in
///      the proxy. {upgradeToAndCall} can therefore only run through the
///      proxy ({onlyProxy}), checks that the new implementation really is
///      UUPS-compatible via {proxiableUUID}, asks the derived contract to
///      authorize the upgrade ({_authorizeUpgrade}), then repoints the
///      ERC-1967 slot and optionally runs a migration/initializer call.
///
///      Because a proxy has no constructor of its own, setup happens in an
///      `initialize` function guarded by the {initializer} modifier, and each
///      later version can add a one-time {reinitializer} step. Implementation
///      contracts must call {_disableInitializers} in their constructor so
///      nobody can initialize (and take over) the bare implementation.
abstract contract UUPSUpgradeable {
    /// @dev ERC-1967 implementation slot:
    ///      keccak256("eip1967.proxy.implementation") - 1.
    bytes32 internal constant IMPLEMENTATION_SLOT = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;

    /// @dev The implementation contract's own address, captured at deployment.
    ///      Comparing `address(this)` against it tells whether code is running
    ///      directly on the implementation or delegatecalled through a proxy.
    address private immutable __self = address(this);

    /// @dev Highest initializer version that has run (0 = uninitialized,
    ///      255 = initializers permanently disabled).
    uint8 private _initializedVersion;

    /// @dev True while an initializer/reinitializer is executing, so nested
    ///      initializer calls are rejected.
    bool private _initializing;

    /// @dev Reserved storage so future versions of this base contract can add
    ///      variables without shifting the derived contract's layout.
    uint256[48] private __gap;

    /// @notice Emitted when the proxy is upgraded (ERC-1967).
    event Upgraded(address indexed implementation);

    error AlreadyInitialized();
    error NotProxy();
    error InvalidImplementation();
    error UnsupportedProxiableUUID();
    error UpgradeCallFailed();

    // ---------------------------------------------------------------------
    // Initializer versioning
    // ---------------------------------------------------------------------

    /// @dev Guards the first initializer: it can run exactly once, and only
    ///      as the outermost initializer call.
    modifier initializer() {
        if (_initializing || _initializedVersion >= 1) revert AlreadyInitialized();
        _initializedVersion = 1;
        _initializing = true;
        _;
        _initializing = false;
    }

    /// @dev Guards a later version's one-time setup step (e.g. version 2 after
    ///      an upgrade). Each version number can be consumed only once, and
    ///      versions must run in increasing order.
    modifier reinitializer(uint8 version_) {
        if (_initializing || _initializedVersion >= version_) revert AlreadyInitialized();
        _initializedVersion = version_;
        _initializing = true;
        _;
        _initializing = false;
    }

    /// @notice The highest initializer version that has run on this contract.
    function initializedVersion() public view returns (uint8) {
        return _initializedVersion;
    }

    /// @dev Permanently locks every initializer. Implementation contracts call
    ///      this in their constructor; the proxy's storage is unaffected
    ///      because the constructor never runs in the proxy's context.
    function _disableInitializers() internal {
        if (_initializing) revert AlreadyInitialized();
        _initializedVersion = type(uint8).max;
    }

    // ---------------------------------------------------------------------
    // UUPS upgrade machinery (ERC-1822)
    // ---------------------------------------------------------------------

    /// @dev Reverts unless the call arrived through a proxy that currently
    ///      points at this implementation. This stops anyone from calling
    ///      {upgradeToAndCall} directly on the implementation contract.
    modifier onlyProxy() {
        if (address(this) == __self || _getImplementation() != __self) revert NotProxy();
        _;
    }

    /// @notice ERC-1822 identifier proving this contract is UUPS-upgradeable.
    /// @dev Only callable directly on the implementation (never through the
    ///      proxy), which is how {upgradeToAndCall} validates a candidate.
    /// @return The ERC-1967 implementation slot this contract expects.
    function proxiableUUID() external view virtual returns (bytes32) {
        if (address(this) != __self) revert NotProxy();
        return IMPLEMENTATION_SLOT;
    }

    /// @notice Upgrade the proxy to a new implementation and optionally run a
    ///         setup call (e.g. the new version's reinitializer) atomically.
    /// @param newImplementation The next version's implementation contract.
    /// @param data Optional calldata delegatecalled into the new
    ///        implementation right after the upgrade (empty for none).
    function upgradeToAndCall(address newImplementation, bytes memory data) external payable virtual onlyProxy {
        _authorizeUpgrade(newImplementation);

        if (newImplementation == address(0) || newImplementation.code.length == 0) {
            revert InvalidImplementation();
        }
        // The new implementation must speak UUPS, otherwise the proxy could
        // be bricked with no way to upgrade ever again.
        try UUPSUpgradeable(newImplementation).proxiableUUID() returns (bytes32 uuid) {
            if (uuid != IMPLEMENTATION_SLOT) revert UnsupportedProxiableUUID();
        } catch {
            revert InvalidImplementation();
        }

        assembly {
            sstore(IMPLEMENTATION_SLOT, newImplementation)
        }
        emit Upgraded(newImplementation);

        if (data.length > 0) {
            (bool success, bytes memory returndata) = newImplementation.delegatecall(data);
            if (!success) {
                if (returndata.length > 0) {
                    assembly {
                        revert(add(returndata, 0x20), mload(returndata))
                    }
                }
                revert UpgradeCallFailed();
            }
        } else if (msg.value > 0) {
            // ETH sent with no setup call would be stuck in the proxy.
            revert UpgradeCallFailed();
        }
    }

    /// @dev Hook each version implements to decide who may upgrade
    ///      (StableCoin restricts this to the owner). Must revert if the
    ///      caller is not authorized.
    function _authorizeUpgrade(address newImplementation) internal virtual;

    /// @dev Reads the ERC-1967 implementation slot from the caller's storage
    ///      (the proxy's storage when delegatecalled).
    function _getImplementation() internal view returns (address impl) {
        assembly {
            impl := sload(IMPLEMENTATION_SLOT)
        }
    }
}
