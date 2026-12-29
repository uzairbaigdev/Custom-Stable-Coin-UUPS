// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import { UUPSUpgradeable } from "./UUPSUpgradeable.sol";

/// @title StableCoinV1
/// @author Uzair Baig
/// @notice Version 1 of a fiat-backed, UUPS-upgradeable stablecoin:
///         "Custom USD" (cUSD), 6 decimals like USDC.
/// @dev Deployed behind {UUPSProxy}; all state lives in the proxy, so this
///      implementation can later be swapped for {StableCoinV2} without moving
///      a single balance. The owner (the issuer) mints against off-chain fiat
///      reserves, can pause the token in an emergency, and can blacklist
///      sanctioned/compromised addresses — the standard controls of a
///      centralized stablecoin. Holders can burn their own tokens (redeem).
///
///      Storage layout rule for future versions: existing variables must never
///      be reordered, renamed in type, or removed. New variables may only be
///      appended (V2 does exactly that), and the `__gap` at the end reserves
///      room for this contract's own future additions.
contract StableCoinV1 is UUPSUpgradeable {
    // ---------------------------------------------------------------------
    // Storage (append-only across versions — see layout rules above)
    // ---------------------------------------------------------------------

    string public name;
    string public symbol;

    /// @notice Token decimals. Constant, so it occupies no storage slot.
    uint8 public constant decimals = 6;

    uint256 public totalSupply;

    /// @notice The issuer: can mint, pause, blacklist, and authorize upgrades.
    address public owner;

    /// @notice Emergency stop: while true, transfers/mints/burns revert.
    bool public paused;

    mapping(address account => uint256) public balanceOf;
    mapping(address account => mapping(address spender => uint256)) public allowance;

    /// @notice Blacklisted addresses can neither send nor receive tokens.
    mapping(address account => bool) public blacklisted;

    /// @dev Reserved slots for future V1-level variables. A future version
    ///      that adds a variable here must shrink this gap by the same amount.
    uint256[40] private __gap;

    // ---------------------------------------------------------------------
    // Events
    // ---------------------------------------------------------------------

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event Paused(address indexed account);
    event Unpaused(address indexed account);
    event Blacklisted(address indexed account);
    event Unblacklisted(address indexed account);

    // ---------------------------------------------------------------------
    // Errors
    // ---------------------------------------------------------------------

    error NotOwner();
    error ZeroAddress();
    error InsufficientBalance();
    error InsufficientAllowance();
    error TokenPaused();
    error TokenNotPaused();
    error AccountBlacklisted(address account);
    error AlreadyBlacklisted();
    error NotBlacklisted();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    modifier whenNotPaused() {
        if (paused) revert TokenPaused();
        _;
    }

    /// @dev Locks the bare implementation so it can never be initialized (and
    ///      taken over) directly. Only the proxy's storage gets initialized.
    constructor() {
        _disableInitializers();
    }

    /// @notice One-time setup, called through the proxy at deployment.
    /// @param name_ Token name (e.g. "Custom USD").
    /// @param symbol_ Token symbol (e.g. "cUSD").
    /// @param owner_ Issuer address that will mint, pause, blacklist, upgrade.
    function initialize(string memory name_, string memory symbol_, address owner_) external initializer {
        if (owner_ == address(0)) revert ZeroAddress();
        name = name_;
        symbol = symbol_;
        owner = owner_;
        emit OwnershipTransferred(address(0), owner_);
    }

    /// @notice Implementation version. V2 overrides this to return 2.
    function version() public pure virtual returns (uint256) {
        return 1;
    }

    /// @dev Only the issuer may upgrade the stablecoin.
    function _authorizeUpgrade(address) internal override onlyOwner { }

    // ---------------------------------------------------------------------
    // ERC-20
    // ---------------------------------------------------------------------

    function transfer(address to, uint256 value) external returns (bool) {
        _transfer(msg.sender, to, value);
        return true;
    }

    function approve(address spender, uint256 value) external returns (bool) {
        if (spender == address(0)) revert ZeroAddress();
        allowance[msg.sender][spender] = value;
        emit Approval(msg.sender, spender, value);
        return true;
    }

    function transferFrom(address from, address to, uint256 value) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        if (allowed != type(uint256).max) {
            if (allowed < value) revert InsufficientAllowance();
            allowance[from][msg.sender] = allowed - value;
        }
        _transfer(from, to, value);
        return true;
    }

    function _transfer(address from, address to, uint256 value) internal whenNotPaused {
        if (to == address(0)) revert ZeroAddress();
        if (blacklisted[from]) revert AccountBlacklisted(from);
        if (blacklisted[to]) revert AccountBlacklisted(to);
        if (balanceOf[from] < value) revert InsufficientBalance();
        balanceOf[from] -= value;
        balanceOf[to] += value;
        emit Transfer(from, to, value);
    }

    // ---------------------------------------------------------------------
    // Issuer controls: mint, burn, pause, blacklist
    // ---------------------------------------------------------------------

    /// @notice Mint new stablecoins against fiat reserves. Owner only.
    function mint(address to, uint256 value) external onlyOwner whenNotPaused {
        _mint(to, value);
    }

    /// @notice Burn (redeem) the caller's own stablecoins.
    function burn(uint256 value) external whenNotPaused {
        if (blacklisted[msg.sender]) revert AccountBlacklisted(msg.sender);
        if (balanceOf[msg.sender] < value) revert InsufficientBalance();
        balanceOf[msg.sender] -= value;
        totalSupply -= value;
        emit Transfer(msg.sender, address(0), value);
    }

    function _mint(address to, uint256 value) internal {
        if (to == address(0)) revert ZeroAddress();
        if (blacklisted[to]) revert AccountBlacklisted(to);
        _beforeMint(value);
        totalSupply += value;
        balanceOf[to] += value;
        emit Transfer(address(0), to, value);
    }

    /// @dev Hook for later versions to add minting rules. V1 has none;
    ///      V2 overrides this to enforce the max-supply cap.
    function _beforeMint(uint256 value) internal virtual { }

    /// @notice Pause all transfers, mints, and burns. Owner only.
    function pause() external onlyOwner {
        if (paused) revert TokenPaused();
        paused = true;
        emit Paused(msg.sender);
    }

    /// @notice Resume normal operation. Owner only.
    function unpause() external onlyOwner {
        if (!paused) revert TokenNotPaused();
        paused = false;
        emit Unpaused(msg.sender);
    }

    /// @notice Freeze an address: it can neither send nor receive. Owner only.
    function blacklist(address account) external onlyOwner {
        if (account == address(0)) revert ZeroAddress();
        if (blacklisted[account]) revert AlreadyBlacklisted();
        blacklisted[account] = true;
        emit Blacklisted(account);
    }

    /// @notice Remove an address from the blacklist. Owner only.
    function unblacklist(address account) external onlyOwner {
        if (!blacklisted[account]) revert NotBlacklisted();
        blacklisted[account] = false;
        emit Unblacklisted(account);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();
        emit OwnershipTransferred(owner, newOwner);
        owner = newOwner;
    }
}
