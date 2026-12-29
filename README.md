# Custom Stable Coin (UUPS Upgradeable)

A clean, dependency-free **Foundry + Solidity** implementation of a
fiat-backed stablecoin — **Custom USD (cUSD)** — that is upgradeable using the
**UUPS pattern** (ERC-1822) behind an ERC-1967 proxy, written entirely from
scratch (no OpenZeppelin).

> **Saylani Bootcamp — Assignment #19 · Custom Stable Coin UUPS**
> Assigned 12/10/2026 · Author: [Uzair Baig](https://github.com/uzairbaigdev)

## Design: a stablecoin that can evolve

A centralized stablecoin (like USDC) needs two things that are in tension:
users want a **permanent token address and balances that never move**, while
the issuer needs to **fix bugs and add features** over time. UUPS upgrades
solve this by splitting the system in two:

- The **proxy** (`UUPSProxy`) is the token's permanent address. It holds *all*
  state — balances, total supply, owner, pause flag, blacklist — and simply
  delegatecalls every request to the current implementation.
- The **implementation** (`StableCoinV1`, later `StableCoinV2`) holds only
  logic. Upgrading means pointing the proxy's ERC-1967 implementation slot at
  a new implementation. Address and state are untouched.

In UUPS the upgrade function lives in the implementation itself
(`UUPSUpgradeable.upgradeToAndCall`), guarded here so **only the owner** can
upgrade, and only to a contract that proves it is UUPS-compatible via
`proxiableUUID()` — so the proxy can never be bricked by a bad upgrade.

```text
                 ┌────────────────────────────────────────────┐
   Users ──────► │ UUPSProxy (permanent address, holds state) │
                 │  balances · supply · owner · paused ·      │
                 │  blacklist · ERC-1967 implementation slot  │
                 └──────────────────┬─────────────────────────┘
                                    │ delegatecall
                          ┌─────────▼──────────┐
                          │ StableCoinV1       │   upgradeToAndCall
                          │ mint · burn ·      │ ─────────────────┐
                          │ pause · blacklist  │                  ▼
                          └────────────────────┘        ┌──────────────────┐
                                                        │ StableCoinV2     │
                                                        │ everything in V1 │
                                                        │ + max-supply cap │
                                                        └──────────────────┘
```

### The V1 → V2 upgrade story

- **V1** launches the stablecoin: ERC-20 (6 decimals), owner minting against
  fiat reserves, holder burn/redemption, emergency pause, and a blacklist.
- **V2** adds a **hard max-supply cap** — a credible commitment that the
  issuer can never mint beyond a published limit. It inherits V1 untouched,
  appends one new storage variable (`maxSupply`), and is activated atomically:

  ```solidity
  token.upgradeToAndCall(
      address(stableCoinV2),
      abi.encodeCall(StableCoinV2.initializeV2, (maxSupplyCap))
  );
  ```

  The logic swap and the cap setup happen in one transaction, so there is no
  window where V2 runs uninitialized. Balances, supply, owner, pause state,
  and the blacklist carry over exactly — the tests prove it.

## Features

### StableCoinV1

- ✅ ERC-20: `transfer`, `approve`, `transferFrom`, `balanceOf`, `allowance`
- ✅ `initialize(name, symbol, owner)` — one-time proxy setup (no constructor)
- ✅ Owner-only `mint` (issue against reserves); anyone can `burn` their own
- ✅ `pause` / `unpause` — emergency stop for transfers, mints, and burns
- ✅ `blacklist` / `unblacklist` — frozen addresses can neither send nor receive
- ✅ `version()` returns `1`
- ✅ Storage gap reserved for future variables

### StableCoinV2 (upgrade)

- ✅ Everything in V1, with state fully preserved across the upgrade
- ✅ `maxSupply` hard cap, set by one-time `initializeV2(cap)` (reinitializer)
- ✅ `mint` reverts with `MaxSupplyExceeded` beyond the cap
- ✅ `setMaxSupply` (owner only, never below the existing supply)
- ✅ `version()` returns `2`

### Upgrade machinery (from scratch)

- ✅ `UUPSProxy` — ERC-1967 proxy, delegatecall fallback with return/revert bubbling
- ✅ `UUPSUpgradeable` — `proxiableUUID`, `upgradeToAndCall` behind `onlyProxy`,
  `_authorizeUpgrade` hook (owner-only here), initializer/reinitializer versioning
- ✅ Implementation contracts lock their own initializers in the constructor,
  so the bare implementation can never be initialized or taken over
- ✅ Custom errors, complete NatSpec, zero external dependencies
- ✅ 17 Foundry tests covering V1 behavior and the full upgrade path

## Storage-layout rules

Upgrade safety depends on never corrupting the proxy's storage. This project
follows the standard rules, and any future version must too:

1. **Never reorder, remove, or retype** an existing state variable.
2. **Only append** new variables after all existing ones (V2 appends
   `maxSupply` after V1's layout).
3. Each contract reserves a **`__gap`** of empty slots; consuming a slot for a
   new variable means shrinking that contract's gap by the same amount.
4. Constants and immutables (like `decimals` and the ERC-1967 slot) occupy no
   storage and are always safe.
5. New one-time setup goes in a **`reinitializer(n)`** with the next version
   number, executed atomically inside `upgradeToAndCall`.

## Project structure

```text
Custom-Stable-Coin-UUPS/
├── src/
│   ├── UUPSProxy.sol          # ERC-1967 proxy (permanent address + state)
│   ├── UUPSUpgradeable.sol    # UUPS upgrade logic + initializer versioning
│   ├── StableCoinV1.sol       # V1: ERC-20, mint/burn, pause, blacklist
│   └── StableCoinV2.sol       # V2: V1 + max-supply cap
├── test/
│   └── StableCoinUUPS.t.sol   # 17 Foundry tests
├── script/
│   └── DeployStableCoin.s.sol # Deploy V1 implementation + proxy, initialized
├── foundry.toml
└── README.md
```

## Security notes

- **Only the owner can upgrade**, pause, blacklist, or mint — this is a
  centralized, issuer-controlled stablecoin by design. In production the
  owner should be a multisig/timelock, not a single key.
- **Initializers are locked** on both implementations, and `initialize` /
  `initializeV2` can each run only once through the proxy.
- **Upgrades are validated**: the new implementation must return the correct
  `proxiableUUID`, and `upgradeToAndCall` reverts if called directly on an
  implementation instead of through the proxy.
- **The cap fails safe**: before `initializeV2` runs, `maxSupply` is 0 and
  minting is blocked; the cap can never be set below the existing supply.
- **Blacklisted funds are frozen, not seized** — balances stay put until the
  owner unblacklists the address.

> ⚠️ This is an educational implementation for a bootcamp assignment. It has
> not been audited — do not use it to custody real funds.

## Quick start

### Prerequisites

- [Foundry](https://book.getfoundry.sh/getting-started/installation)

### Build and test

```bash
git clone https://github.com/uzairbaigdev/Custom-Stable-Coin-UUPS.git
cd Custom-Stable-Coin-UUPS
forge build
forge test -vvv
```

Expected result: **17 tests passed, 0 failed.**

### Deploy V1 locally (Anvil)

```bash
anvil   # in a separate terminal

OWNER=<DEPLOYER_ADDRESS> forge script \
  script/DeployStableCoin.s.sol:DeployStableCoin \
  --rpc-url http://127.0.0.1:8545 \
  --private-key <ANVIL_PRIVATE_KEY> \
  --broadcast
```

This deploys the V1 implementation and a proxy initialized as
**Custom USD (cUSD)**. The **proxy address** is the token's permanent address.
The owner then mints the initial supply:

```bash
cast send <PROXY_ADDRESS> "mint(address,uint256)" <OWNER> 1000000000000 \
  --private-key <ANVIL_PRIVATE_KEY> --rpc-url http://127.0.0.1:8545
```

### Upgrade to V2

Deploy the V2 implementation, then upgrade and initialize the cap atomically
(cap below is 10,000,000 cUSD = `10000000000000` base units):

```bash
# 1. Deploy the V2 implementation
forge create src/StableCoinV2.sol:StableCoinV2 \
  --rpc-url <RPC_URL> --private-key $PRIVATE_KEY

# 2. Encode the initializeV2(cap) setup call
cast calldata "initializeV2(uint256)" 10000000000000

# 3. Upgrade the proxy and run the setup call in one transaction (owner only)
cast send <PROXY_ADDRESS> "upgradeToAndCall(address,bytes)" \
  <V2_IMPLEMENTATION_ADDRESS> <ENCODED_CALLDATA_FROM_STEP_2> \
  --private-key $PRIVATE_KEY --rpc-url <RPC_URL>

# 4. Verify
cast call <PROXY_ADDRESS> "version()(uint256)" --rpc-url <RPC_URL>   # 2
cast call <PROXY_ADDRESS> "maxSupply()(uint256)" --rpc-url <RPC_URL> # cap
```

## Tech stack

- **Solidity** 0.8.26
- **Foundry** (Forge build/test, Anvil, deploy scripts, Cast)
- **ERC-20** (token), **ERC-1967** (proxy storage slots),
  **ERC-1822 / UUPS** (upgradeable proxies)

## License

[MIT](./LICENSE)
