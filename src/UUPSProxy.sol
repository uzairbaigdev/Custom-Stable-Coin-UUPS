// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @title UUPSProxy
/// @author Uzair Baig
/// @notice A minimal ERC-1967 proxy for UUPS-upgradeable contracts.
/// @dev The proxy holds all state (balances, owner, ...) and delegatecalls
///      every incoming call to the current implementation contract. The
///      implementation address lives in the ERC-1967 storage slot, so it can
///      never collide with the implementation's own storage layout. Upgrading
///      means pointing that slot at a new implementation — the proxy address
///      and all of its state stay exactly the same. The upgrade function
///      itself lives in the implementation (see {UUPSUpgradeable}), which is
///      what makes this UUPS rather than a transparent proxy.
contract UUPSProxy {
    /// @dev ERC-1967 implementation slot:
    ///      keccak256("eip1967.proxy.implementation") - 1.
    bytes32 internal constant IMPLEMENTATION_SLOT = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;

    /// @notice Emitted when the implementation is set (ERC-1967).
    event Upgraded(address indexed implementation);

    error InvalidImplementation();
    error InitializationFailed();

    /// @param implementation_ The first implementation contract (e.g. StableCoinV1).
    /// @param data Optional initialization call, delegatecalled into the
    ///        implementation so the proxy's storage is initialized atomically
    ///        at deployment (e.g. `initialize(name, symbol, owner)`).
    constructor(address implementation_, bytes memory data) payable {
        if (implementation_ == address(0) || implementation_.code.length == 0) {
            revert InvalidImplementation();
        }
        assembly {
            sstore(IMPLEMENTATION_SLOT, implementation_)
        }
        emit Upgraded(implementation_);

        if (data.length > 0) {
            (bool success, bytes memory returndata) = implementation_.delegatecall(data);
            if (!success) {
                // Bubble up the initializer's revert reason if there is one.
                if (returndata.length > 0) {
                    assembly {
                        revert(add(returndata, 0x20), mload(returndata))
                    }
                }
                revert InitializationFailed();
            }
        }
    }

    /// @notice The current implementation contract address.
    function implementation() external view returns (address impl) {
        assembly {
            impl := sload(IMPLEMENTATION_SLOT)
        }
    }

    /// @dev Delegates every call to the implementation, bubbling up both
    ///      return data and revert reasons unchanged.
    fallback() external payable {
        address impl;
        assembly {
            impl := sload(IMPLEMENTATION_SLOT)
        }
        assembly {
            // Copy calldata to memory and delegatecall the implementation.
            calldatacopy(0, 0, calldatasize())
            let result := delegatecall(gas(), impl, 0, calldatasize(), 0, 0)
            // Copy whatever came back and return/revert with it verbatim.
            returndatacopy(0, 0, returndatasize())
            switch result
            case 0 { revert(0, returndatasize()) }
            default { return(0, returndatasize()) }
        }
    }

    /// @dev Plain ETH transfers are delegated too (the implementation decides
    ///      whether to accept them; StableCoin does not).
    receive() external payable {
        address impl;
        assembly {
            impl := sload(IMPLEMENTATION_SLOT)
        }
        assembly {
            calldatacopy(0, 0, calldatasize())
            let result := delegatecall(gas(), impl, 0, calldatasize(), 0, 0)
            returndatacopy(0, 0, returndatasize())
            switch result
            case 0 { revert(0, returndatasize()) }
            default { return(0, returndatasize()) }
        }
    }
}
