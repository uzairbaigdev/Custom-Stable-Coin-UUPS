// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import { StableCoinV1 } from "../src/StableCoinV1.sol";
import { StableCoinV2 } from "../src/StableCoinV2.sol";
import { UUPSProxy } from "../src/UUPSProxy.sol";
import { UUPSUpgradeable } from "../src/UUPSUpgradeable.sol";

/// @dev Minimal subset of Foundry's cheatcode interface, declared locally so
///      this project has zero external dependencies.
interface Vm {
    function prank(address msgSender) external;
    function expectRevert(bytes4 revertData) external;
    function expectRevert(bytes calldata revertData) external;
}

/// @dev A contract that is not UUPS-compatible, for the invalid-upgrade test.
contract NotUUPS {
    function hello() external pure returns (string memory) {
        return "not upgradeable";
    }
}

/// @title StableCoinUUPSTest
/// @notice Tests for V1 stablecoin behavior (mint/burn/pause/blacklist),
///         initializer locking, and the V1 -> V2 UUPS upgrade: state
///         preservation, the new max-supply cap, and upgrade authorization.
contract StableCoinUUPSTest {
    Vm internal constant vm = Vm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    StableCoinV1 internal implementationV1;
    UUPSProxy internal proxy;
    StableCoinV1 internal token; // V1 view of the proxy

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    // The test contract deploys and owns the token, so owner calls are direct.

    uint256 internal constant AMOUNT = 1_000 * 10 ** 6; // 1,000 cUSD
    uint256 internal constant CAP = 10_000 * 10 ** 6; // 10,000 cUSD

    function setUp() public {
        implementationV1 = new StableCoinV1();
        bytes memory initData = abi.encodeCall(StableCoinV1.initialize, ("Custom USD", "cUSD", address(this)));
        proxy = new UUPSProxy(address(implementationV1), initData);
        token = StableCoinV1(address(proxy));
    }

    // ---------------------------------------------------------------------
    // Helpers
    // ---------------------------------------------------------------------

    function _upgradeToV2(uint256 cap) internal returns (StableCoinV2 tokenV2) {
        StableCoinV2 implementationV2 = new StableCoinV2();
        token.upgradeToAndCall(address(implementationV2), abi.encodeCall(StableCoinV2.initializeV2, (cap)));
        return StableCoinV2(address(proxy));
    }

    function _assertEq(uint256 a, uint256 b, string memory message) internal pure {
        require(a == b, message);
    }

    function _assertEq(address a, address b, string memory message) internal pure {
        require(a == b, message);
    }

    function _assertEq(string memory a, string memory b, string memory message) internal pure {
        require(keccak256(bytes(a)) == keccak256(bytes(b)), message);
    }

    function _assertTrue(bool condition, string memory message) internal pure {
        require(condition, message);
    }

    // ---------------------------------------------------------------------
    // Initialization
    // ---------------------------------------------------------------------

    function test_InitializeViaProxy_SetsNameSymbolDecimalsOwner() public view {
        _assertEq(token.name(), "Custom USD", "name");
        _assertEq(token.symbol(), "cUSD", "symbol");
        _assertEq(token.decimals(), 6, "decimals");
        _assertEq(token.owner(), address(this), "owner");
        _assertEq(token.version(), 1, "version 1");
        _assertEq(token.totalSupply(), 0, "no initial supply");
        _assertEq(proxy.implementation(), address(implementationV1), "proxy points at V1");
    }

    function test_ImplementationCannotInitializeDirectly() public {
        vm.expectRevert(UUPSUpgradeable.AlreadyInitialized.selector);
        implementationV1.initialize("Hijacked USD", "hUSD", alice);

        StableCoinV2 implementationV2 = new StableCoinV2();
        vm.expectRevert(UUPSUpgradeable.AlreadyInitialized.selector);
        implementationV2.initialize("Hijacked USD", "hUSD", alice);
        vm.expectRevert(UUPSUpgradeable.AlreadyInitialized.selector);
        implementationV2.initializeV2(CAP);
    }

    function test_ProxyCannotInitializeTwice() public {
        vm.expectRevert(UUPSUpgradeable.AlreadyInitialized.selector);
        token.initialize("Custom USD", "cUSD", alice);
    }

    function test_ProxiableUUID_OnlyOnImplementation() public {
        bytes32 expected = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;
        _assertTrue(implementationV1.proxiableUUID() == expected, "ERC-1967 slot");

        vm.expectRevert(UUPSUpgradeable.NotProxy.selector);
        token.proxiableUUID();
    }

    // ---------------------------------------------------------------------
    // V1: mint / transfer / burn
    // ---------------------------------------------------------------------

    function test_MintTransferBurn() public {
        token.mint(alice, AMOUNT);
        _assertEq(token.balanceOf(alice), AMOUNT, "alice minted");
        _assertEq(token.totalSupply(), AMOUNT, "supply after mint");

        vm.prank(alice);
        token.transfer(bob, AMOUNT / 4);
        _assertEq(token.balanceOf(alice), AMOUNT - AMOUNT / 4, "alice after transfer");
        _assertEq(token.balanceOf(bob), AMOUNT / 4, "bob after transfer");

        vm.prank(bob);
        token.burn(AMOUNT / 4);
        _assertEq(token.balanceOf(bob), 0, "bob burned all");
        _assertEq(token.totalSupply(), AMOUNT - AMOUNT / 4, "supply after burn");
    }

    function test_TransferFromWithAllowance() public {
        token.mint(alice, AMOUNT);
        vm.prank(alice);
        token.approve(bob, AMOUNT / 2);

        vm.prank(bob);
        token.transferFrom(alice, bob, AMOUNT / 2);
        _assertEq(token.balanceOf(bob), AMOUNT / 2, "bob received via allowance");
        _assertEq(token.allowance(alice, bob), 0, "allowance spent");
    }

    function test_OnlyOwnerCanMintPauseBlacklist() public {
        vm.prank(alice);
        vm.expectRevert(StableCoinV1.NotOwner.selector);
        token.mint(alice, AMOUNT);

        vm.prank(alice);
        vm.expectRevert(StableCoinV1.NotOwner.selector);
        token.pause();

        vm.prank(alice);
        vm.expectRevert(StableCoinV1.NotOwner.selector);
        token.blacklist(bob);
    }

    // ---------------------------------------------------------------------
    // V1: pause and blacklist
    // ---------------------------------------------------------------------

    function test_PauseBlocksTransferMintBurn_UnpauseRestores() public {
        token.mint(alice, AMOUNT);
        token.pause();
        _assertTrue(token.paused(), "paused");

        vm.prank(alice);
        vm.expectRevert(StableCoinV1.TokenPaused.selector);
        token.transfer(bob, 1);

        vm.expectRevert(StableCoinV1.TokenPaused.selector);
        token.mint(alice, 1);

        vm.prank(alice);
        vm.expectRevert(StableCoinV1.TokenPaused.selector);
        token.burn(1);

        token.unpause();
        vm.prank(alice);
        token.transfer(bob, AMOUNT / 2);
        _assertEq(token.balanceOf(bob), AMOUNT / 2, "transfer works after unpause");
    }

    function test_BlacklistBlocksSendAndReceive_UnblacklistRestores() public {
        token.mint(alice, AMOUNT);
        token.mint(bob, AMOUNT);
        token.blacklist(alice);
        _assertTrue(token.blacklisted(alice), "alice blacklisted");

        // Cannot send.
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(StableCoinV1.AccountBlacklisted.selector, alice));
        token.transfer(bob, 1);

        // Cannot receive.
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(StableCoinV1.AccountBlacklisted.selector, alice));
        token.transfer(alice, 1);

        // Cannot be minted to.
        vm.expectRevert(abi.encodeWithSelector(StableCoinV1.AccountBlacklisted.selector, alice));
        token.mint(alice, 1);

        token.unblacklist(alice);
        vm.prank(alice);
        token.transfer(bob, AMOUNT / 2);
        _assertEq(token.balanceOf(bob), AMOUNT + AMOUNT / 2, "transfer works after unblacklist");
    }

    // ---------------------------------------------------------------------
    // Upgrade V1 -> V2
    // ---------------------------------------------------------------------

    function test_UpgradePreservesStateAndBumpsVersion() public {
        token.mint(alice, AMOUNT);
        token.mint(bob, AMOUNT * 2);
        token.blacklist(bob);
        token.pause();

        StableCoinV2 tokenV2 = _upgradeToV2(CAP);

        _assertEq(tokenV2.version(), 2, "version 2 after upgrade");
        _assertEq(tokenV2.name(), "Custom USD", "name preserved");
        _assertEq(tokenV2.symbol(), "cUSD", "symbol preserved");
        _assertEq(tokenV2.owner(), address(this), "owner preserved");
        _assertEq(tokenV2.balanceOf(alice), AMOUNT, "alice balance preserved");
        _assertEq(tokenV2.balanceOf(bob), AMOUNT * 2, "bob balance preserved");
        _assertEq(tokenV2.totalSupply(), AMOUNT * 3, "supply preserved");
        _assertTrue(tokenV2.paused(), "paused state preserved");
        _assertTrue(tokenV2.blacklisted(bob), "blacklist preserved");
        _assertEq(tokenV2.maxSupply(), CAP, "cap set by initializeV2");
        _assertEq(tokenV2.initializedVersion(), 2, "reinitializer consumed");
    }

    function test_InitializeV2CannotRunTwice() public {
        StableCoinV2 tokenV2 = _upgradeToV2(CAP);

        vm.expectRevert(UUPSUpgradeable.AlreadyInitialized.selector);
        tokenV2.initializeV2(CAP * 2);
    }

    function test_InitializeV2CapBelowSupplyReverts() public {
        token.mint(alice, AMOUNT);
        StableCoinV2 implementationV2 = new StableCoinV2();

        vm.expectRevert(StableCoinV2.CapBelowSupply.selector);
        token.upgradeToAndCall(address(implementationV2), abi.encodeCall(StableCoinV2.initializeV2, (AMOUNT - 1)));
        // The whole upgrade reverted: still on V1.
        _assertEq(token.version(), 1, "still version 1");
        _assertEq(proxy.implementation(), address(implementationV1), "still V1 implementation");
    }

    function test_MintAboveCapRevertsAfterUpgrade() public {
        token.mint(alice, AMOUNT);
        StableCoinV2 tokenV2 = _upgradeToV2(CAP);

        // Minting right up to the cap works.
        tokenV2.mint(alice, CAP - AMOUNT);
        _assertEq(tokenV2.totalSupply(), CAP, "supply at cap");

        // One base unit more reverts.
        vm.expectRevert(StableCoinV2.MaxSupplyExceeded.selector);
        tokenV2.mint(alice, 1);
    }

    function test_SetMaxSupply_OnlyOwnerAndNeverBelowSupply() public {
        token.mint(alice, AMOUNT);
        StableCoinV2 tokenV2 = _upgradeToV2(CAP);

        vm.prank(alice);
        vm.expectRevert(StableCoinV1.NotOwner.selector);
        tokenV2.setMaxSupply(CAP * 2);

        vm.expectRevert(StableCoinV2.CapBelowSupply.selector);
        tokenV2.setMaxSupply(AMOUNT - 1);

        // Raising the cap lets the owner mint beyond the old cap.
        tokenV2.setMaxSupply(CAP * 2);
        tokenV2.mint(alice, CAP);
        _assertEq(tokenV2.totalSupply(), AMOUNT + CAP, "minted beyond old cap");
    }

    function test_UnauthorizedUpgradeReverts() public {
        StableCoinV2 implementationV2 = new StableCoinV2();

        vm.prank(alice);
        vm.expectRevert(StableCoinV1.NotOwner.selector);
        token.upgradeToAndCall(address(implementationV2), abi.encodeCall(StableCoinV2.initializeV2, (CAP)));
        _assertEq(token.version(), 1, "still version 1");
    }

    function test_UpgradeToNonUUPSReverts() public {
        NotUUPS notUUPS = new NotUUPS();

        vm.expectRevert(UUPSUpgradeable.InvalidImplementation.selector);
        token.upgradeToAndCall(address(notUUPS), "");
        _assertEq(proxy.implementation(), address(implementationV1), "still V1 implementation");
    }

    function test_UpgradeDirectlyOnImplementationReverts() public {
        StableCoinV2 implementationV2 = new StableCoinV2();

        vm.expectRevert(UUPSUpgradeable.NotProxy.selector);
        implementationV1.upgradeToAndCall(address(implementationV2), "");
    }
}
