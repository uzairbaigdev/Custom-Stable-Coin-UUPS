// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import { StableCoinV1 } from "../src/StableCoinV1.sol";
import { UUPSProxy } from "../src/UUPSProxy.sol";

/// @dev Minimal subset of Foundry's cheatcode interface, declared locally so
///      this project has zero external dependencies.
interface Vm {
    function startBroadcast() external;
    function stopBroadcast() external;
    function envOr(string calldata name, address defaultValue) external returns (address);
}

/// @title DeployStableCoin
/// @notice Deploys StableCoinV1 behind a UUPSProxy and initializes it as
///         "Custom USD" (cUSD) in the same transaction.
/// @dev The proxy address is the stablecoin's permanent address — users and
///      integrations should only ever interact with the proxy, never with an
///      implementation directly.
///
///      Usage (local Anvil):
///        anvil
///        OWNER=<DEPLOYER_ADDRESS> forge script \
///          script/DeployStableCoin.s.sol:DeployStableCoin \
///          --rpc-url http://127.0.0.1:8545 \
///          --private-key <ANVIL_PRIVATE_KEY> --broadcast
///
///      Usage (Sepolia): set OWNER and your RPC URL, then
///        forge script script/DeployStableCoin.s.sol:DeployStableCoin \
///          --rpc-url <SEPOLIA_RPC_URL> --private-key $PRIVATE_KEY --broadcast
///
///      OWNER defaults to the script sender; set it explicitly to the issuer
///      address that will mint, pause, blacklist, and authorize upgrades.
///      After deployment the owner mints the initial supply, e.g.
///        cast send <PROXY> "mint(address,uint256)" <OWNER> 1000000000000 \
///          --private-key $PRIVATE_KEY --rpc-url <RPC_URL>
contract DeployStableCoin {
    Vm internal constant vm = Vm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    function run() external returns (UUPSProxy proxy, StableCoinV1 implementation) {
        address owner = vm.envOr("OWNER", msg.sender);

        vm.startBroadcast();
        implementation = new StableCoinV1();
        bytes memory initData = abi.encodeCall(StableCoinV1.initialize, ("Custom USD", "cUSD", owner));
        proxy = new UUPSProxy(address(implementation), initData);
        vm.stopBroadcast();
    }
}
