# B20 Instant Launcher

**Instant B20 token launches on Base, with Uniswap v4 liquidity seeded in one transaction.**

Website: [twentypad.com](https://twentypad.com)  
X: [@twentypad](https://x.com/twentypad)  
Telegram: [t.me/twentypad](https://t.me/twentypad)

B20 Instant Launcher creates a fixed-supply B20 token, opens a Uniswap v4 pool against ETH or USDC, and locks the full supply in a hook-owned position. Trading can start in the same transaction as creation.

This repository is the smart-contract suite. It is unaudited. Use at your own risk.

---

## What it does

- Mints **1,000,000,000** tokens (18 decimals) via the Base B20 factory
- Opens a Uniswap v4 pool (`fee = 0`, `tickSpacing = 200`) with a custom launch hook
- Seeds **single-sided** liquidity (the launch token only) at a target opening FDV of about **$4,000**
- Locks that position in the hook (no LP withdraw, no extra LP from others)
- Charges a **1%** swap fee in the paired asset
- Splits that 1% **70% creator / 30% platform**
- Optional opening **anti-snipe**: total fee starts at 99% and decays to 1% over 20 seconds (extra above 1% goes to the platform)
- Enforces a vanity B20 suffix on new tokens (currently **`ca7`**, owner-changeable)
- Stores optional token metadata (image, site, socials) on the factory

ETH and USDC opens use a stored **tick frame** so you do not pass raw ticks from the UI.

---

## Live contracts (Base)

| Contract | Address |
| --- | --- |
| Factory | [`0x15a3f3ABb733868d193b511dd5b91f82ebF888A3`](https://basescan.org/address/0x15a3f3abb733868d193b511dd5b91f82ebf888a3#code) |
| Launch hook | [`0x8c0986c564025903B0f1C7c87cBA1760cB4FAAcc`](https://basescan.org/address/0x8c0986c564025903b0f1c7c87cba1760cb4faacc#code) |
| Fee escrow | [`0xD43586103c760Bd5e139a2De2655413dE441B150`](https://basescan.org/address/0xd43586103c760bd5e139a2de2655413de441b150#code) |
| B20 factory (protocol) | `0xB20f000000000000000000000000000000000000` |
| Uniswap v4 PoolManager | `0x498581fF718922c3f8e6A244956aF099B2652b2b` |
| USDC | `0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913` |

Source is verified on Basescan.

Example launch (USDC pair, suffix `ca7`):  
[`0xb2000000000000000000001E9FA9190D91Aa5ca7`](https://basescan.org/token/0xb2000000000000000000001E9FA9190D91Aa5ca7)

---

## How a launch works

1. Off-chain, pick a `salt` so `predictToken(salt)` ends in the current suffix (`ca7`).
2. Call `createLaunch` on the factory with name, symbol, salt, quote (`address(0)` = ETH, or USDC), and optional profile.
3. Factory:
   - rejects used salts and wrong suffixes
   - creates the B20 via the protocol factory
   - mints the full supply to the hook
   - renounces mint / admin (admin granted to `0xdead` first)
   - sorts the pool currencies
   - applies the quote’s **tick frame** (and flips the sign if the launch token is token0)
   - initializes the v4 pool and seeds the locked position
   - stores metadata

After that, anyone can swap in the pool. Fees accrue in the escrow and can be claimed by the creator and the platform.

---

## Pairs and opening price

| Quote | Address | Frame (token0) | Typical open |
| --- | --- | --- | --- |
| ETH | `0x000…000` | `199200` | ~$4k FDV if ETH is near the assumed USD price |
| USDC | `0x8335…2913` | `401600` | ~$4k FDV (6-decimal USDC) |

USD market cap tracks the quote’s USD price. An ETH open aimed at $4k with ETH at ~$2,500 prints closer to **$5.5k**. Dust buys also move the printed cap.

Stock / other ERC-20 quotes can be added by the owner with `registerQuote(token, frame)` after you compute a frame for that asset’s price and decimals.

---

## Fees

Defaults on this deploy (owner can change **future** launches with `setFeeDefaults`):

| Setting | Value |
| --- | --- |
| Base swap fee | 100 bps (1%) of the quote notional |
| Creator share of the 1% | 70% |
| Platform share of the 1% | 30% |
| Anti-snipe start | 9900 bps (99%) |
| Anti-snipe window | 20 seconds |
| Anti-snipe surplus | 100% to platform |

Exact-output swaps are blocked while the total fee is above the base 1%.

Claim from the escrow (`claim` / `claimTo`) in the pool’s quote asset.

---

## Token address suffix

New tokens must satisfy:

```text
uint160(token) & 0xFFF == tokenSuffix
```

Current suffix: **`0xca7`**. Owner can call `setTokenSuffix`.

Salts are `bytes32(uint256)`. The factory stores `lastSaltUint`. Off-chain miners start at `lastSaltUint + 1` and call `predictToken(salt)` until the address matches. Do not grind salts inside the user’s transaction.

---

## Repository layout

```text
src/
  B20LaunchpadFactory.sol
  LaunchHook.sol
  FeeEscrow.sol
  MinimalHook.sol
  LiquidityAmountsMini.sol
script/
  DeployPad.s.sol
  CreateLaunch.s.sol
  MineHookSalt.s.sol
  MineCA7.s.sol          # rename in docs: suffix miner (reads tokenSuffix)
  SetFees.s.sol
  GenTicks.s.sol
```

Requires Foundry and Base’s `base-forge` (or a toolchain that understands the B20 precompile) to simulate launches.

---

## Quick start (Foundry)

```bash
git clone <this-repo>
cd b20-instant-launcher
forge install   # if libs are not vendored

cp .env.example .env
# set RPC_URL, PRIVATE_KEY, FACTORY, QUOTE, TOKEN_NAME, TOKEN_SYMBOL

# next unused salt on this factory
cast call $FACTORY "lastSaltUint()(uint256)" --rpc-url $RPC_URL

# mine until predictToken ends in ca7, then:
base-forge script script/CreateLaunch.s.sol --rpc-url $RPC_URL -vvvv
base-forge script script/CreateLaunch.s.sol --rpc-url $RPC_URL --broadcast
```

Do not broadcast until the simulation emits `Launched` with no revert.

---

## Metadata

`createLaunch` accepts a profile:

- `image` — `ipfs://` or `https://`
- `description`
- `website`, `twitter`, `telegram`, `discord`
- `editable` — if true, the creator can call `updateProfile` later

Explorers and Dexscreener will not pick this up unless they index the factory. The website should read `profiles(token)` from the factory.

---

## What this is not

- Not an audit
- Uniswap / aggregator UIs often **do not quote** custom v4 hooks; use a dedicated UI or a quoter that passes the pool key (hook + fee 0 + spacing 200)
- First buys on a full-range token-side book can show high price impact; use small size

---

## License

MIT (unless you choose otherwise).

## Links

- [twentypad.com](https://twentypad.com)
- [X @twentypad](https://x.com/twentypad)
- [Telegram](https://t.me/twentypad)
- [Factory on Basescan](https://basescan.org/address/0x15a3f3abb733868d193b511dd5b91f82ebf888a3#code)