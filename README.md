# VRF-Enabled Batch Auction DEX · `VRFDex`

> A decentralized exchange implementing **frequent batch auctions with VRF-based order randomization** to mitigate **MEV, front-running, and transaction-ordering attacks** — powered by Supra VRF.

---

## Table of Contents

- [Overview](#overview)
- [How It Works](#how-it-works)
- [Architecture](#architecture)
- [Contract Breakdown](#contract-breakdown)
  - [MockEthTokenContract](#mockethtoken-contract)
  - [MockUsdtTokenContract](#mockusdttoken-contract)
  - [VRFDex](#vrfdex-contract)
- [Key Mechanisms](#key-mechanisms)
  - [Batch Auction System](#batch-auction-system)
  - [VRF-Based Order Randomization](#vrf-based-order-randomization)
  - [Fisher-Yates Shuffle](#fisher-yates-shuffle)
  - [Uniform Clearing Price (AMM)](#uniform-clearing-price-amm)
- [Security Design](#security-design)
- [Liquidity Pool](#liquidity-pool)
  - [Create Pool](#create-pool)
  - [Add Liquidity](#add-liquidity)
  - [Remove Liquidity](#remove-liquidity)
- [Swap Mechanics](#swap-mechanics)
  - [ETH → USDT](#eth--usdt)
  - [USDT → ETH](#usdt--eth)
- [Function Reference](#function-reference)
- [Events](#events)
- [Constants & Configuration](#constants--configuration)
- [Dependencies](#dependencies)
- [Deployment](#deployment)
- [Testing](#testing)
- [Limitations & Future Work](#limitations--future-work)
- [License](#license)

---

## Overview

`VRFDex` is a **research-grade decentralized exchange** that replaces the conventional mempool-based transaction ordering with a **cryptographically fair, batch-settled trading model**. Instead of processing swaps one by one (which opens the door to sandwich attacks and miner-extractable value), `VRFDex`:

1. **Collects orders** into fixed time-window batches (every `N` blocks).
2. **Randomizes** the execution order of those orders using a **Verifiable Random Function (VRF)** provided by Supra.
3. **Settles all orders** in a single batch execution at a uniform clearing price.

This design makes it **statistically impossible** to predict or manipulate the order of execution, removing the economic incentive for front-running and MEV extraction.

---

## How It Works

```
┌──────────────────────────────────────────────────────┐
│                   BATCH LIFECYCLE                    │
│                                                      │
│  [Block N]          [Block N+10]      [Block N+20]   │
│     │                    │                 │         │
│     ▼                    ▼                 ▼         │
│  Orders          VRF Randomness      Next Batch      │
│  Collected  ──►  Received      ──►   Opens           │
│  (Batch 1)       Shuffle + Settle    (Batch 2)       │
└──────────────────────────────────────────────────────┘
```

| Phase                | Description                                                         |
| -------------------- | ------------------------------------------------------------------- |
| **Order Submission** | Traders call `submitOrder()` during an open batch window            |
| **VRF Request**      | A Supra VRF random number is requested at batch open                |
| **Shuffle**          | Fisher-Yates shuffle reorders the batch using the VRF seed          |
| **Settlement**       | All orders execute at the AMM price; slippage is enforced per-order |
| **Rollover**         | Batch closes, cycle increments, new window opens                    |

---

## Architecture

```
contracts/
├── VRFDex.sol
│   ├── MockEthTokenContract      (ERC-20: METH)
│   ├── MockUsdtTokenContract     (ERC-20: MUSDT)
│   └── VRFDex
│       ├── Liquidity Pool        (x*y=k AMM)
│       ├── Batch Order Manager   (batchOrderIds[], tradeDetails[][])
│       ├── VRF Integration       (Supra Router + Deposit)
│       └── Settlement Engine     (shuffle → executeOrder → swap)
│
└── Interfaces
    ├── ISupraRouterContract      (generateRequest)
    └── ISupraDepositContract     (whitelist + fund management)
```

---

## Contract Breakdown

### MockEthToken Contract

A minimal ERC-20 token simulating ETH for testnet use.

| Function                                | Description                                            |
| --------------------------------------- | ------------------------------------------------------ |
| `mint(address, uint256)`                | Mints tokens to any address (unrestricted — test only) |
| `provideApprove(from, spender, amount)` | Sets allowance on behalf of `from`                     |
| `provideAllowance(owner, spender)`      | Returns allowance between two addresses                |
| `viewBalance()`                         | Returns `msg.sender`'s balance                         |

---

### MockUsdtToken Contract

Identical to `MockEthTokenContract` but represents USDT. Deployed separately and passed into `VRFDex` constructor.

---

### VRFDex Contract

The core DEX logic. Manages the liquidity pool, batch order lifecycle, VRF integration, and swap settlement.

---

## Key Mechanisms

### Batch Auction System

Orders are not executed immediately. They are collected into a **batch** during a window of `INTERVAL = 10` blocks. Once the window closes:

- The batch is **frozen** (no new orders accepted for the current cycle).
- The order sequence is **randomized** using the VRF seed.
- Orders are **executed sequentially** through the AMM.

Up to `MAXORDERS = 50` orders are processed per batch execution to cap gas costs.

```solidity
uint256 public constant INTERVAL = 10;
uint256 internal constant MAXORDERS = 50;
```

**Batch state machine:**

```
cycle == 0, record == 0  ──►  First order triggers cycle start + VRF request
cycle > 0, block <= deadline ──►  Orders accumulate
cycle > 0, block > deadline  ──►  closeBatch() → shuffle → executeOrder → cycle++
```

---

### VRF-Based Order Randomization

`VRFDex` integrates with **Supra VRF** to obtain a cryptographically unpredictable random number for each batch:

```solidity
function fetchRandomNumber() internal {
    uint256 nonce = ISupraRouterContract(routerAddress).generateRequest(
        "getCallback(uint256,uint256[])",
        1,   // 1 random number
        1,   // 1 confirmation
        address(this)
    );
}
```

The VRF callback `getCallback(uint256 _nonce, uint256[] calldata _rngList)` stores the random number in `currentBatchRandomNumber`. The contract is protected against unauthorized callers:

```solidity
require(msg.sender == routerAddress, "Only router allowed");
```

If the VRF callback has not arrived by the time the batch closes, the contract **falls back to a pseudo-random seed** derived from the previous block hash and the order count — ensuring liveness at the cost of weaker randomness:

```solidity
randomSeed = uint256(keccak256(abi.encode(blockhash(block.number - 1), record)));
```

---

### Fisher-Yates Shuffle

Once the random seed is available, the order array is shuffled in-place using the **Fisher-Yates algorithm** — a provably uniform permutation:

```solidity
function shuffle(uint256 randomSeed) internal {
    for (uint256 i = record - 1; i > 0; i--) {
        uint256 j = uint256(keccak256(abi.encode(randomSeed, i))) % (i + 1);
        // swap batchOrderIds[i] ↔ batchOrderIds[j]
    }
}
```

Each index `j` is derived deterministically from the VRF seed and position `i`, making the shuffle **reproducible and verifiable** off-chain.

---

### Uniform Clearing Price (AMM)

Swaps follow the **constant product formula** `x * y = k` with a **0.3% trading fee** (997/1000 multiplier):

**ETH → USDT:**

```
newUsdtBalance = (k × 1000) / (reserveEth × 1000 + amountIn × 997)
usdtOut        = reserveUsdt - newUsdtBalance
```

**USDT → ETH:**

```
amountInFee = amountIn × 997 / 1000
newEthBalance = k / (reserveUsdt + amountInFee)
ethOut        = reserveEth - newEthBalance
```

Slippage is enforced per-order via `_amountMinOut`. Orders that would produce less than the minimum are reverted, protecting traders from price impact.

---

## Security Design

| Attack Vector                  | Mitigation                                                                                |
| ------------------------------ | ----------------------------------------------------------------------------------------- |
| **Front-running**              | Orders are hidden in a batch; execution order is unknown until after VRF resolution       |
| **Sandwich attacks**           | Randomized ordering makes inserting orders around a target trade statistically infeasible |
| **MEV extraction**             | No single actor (miner/validator) can predict or control batch execution sequence         |
| **Reentrancy**                 | `nonReentrant` modifier on `getCallback` using a `bool locked` guard                      |
| **Unauthorized VRF callbacks** | `require(msg.sender == routerAddress)` enforces callback origin                           |
| **VRF liveness failure**       | Pseudo-random fallback (blockhash-based) ensures batches always settle                    |
| **Gas limit attacks**          | `MAXORDERS = 50` cap bounds execution gas per batch                                       |

> **Note:** `provideApprove` in the mock token contracts bypasses standard ERC-20 approve flows and is **for testing only**. Do not deploy mock tokens in production.

---

## Liquidity Pool

`VRFDex` maintains a single **ETH/USDT liquidity pool** using the constant product invariant.

### Create Pool

```solidity
function createLiquidityPool(uint256 mockEthAmount, uint256 mockUsdtAmount) public
```

- Initializes reserves and mints `sqrt(eth × usdt)` LP tokens to the creator.
- Tokens are minted and transferred atomically.

### Add Liquidity

```solidity
function addLiquidity(uint256 mockEthAmount, uint256 mockUsdtAmount) public
```

- Requires deposit amounts to maintain the **current pool ratio** (`ethReserve / usdtReserve`).
- LP tokens minted proportionally to contribution.

### Remove Liquidity

```solidity
function removeLiquidity(uint256 lpToWithdraw) public
```

- Burns LP tokens and returns a proportional share of both reserves.
- LP share is computed as `(lpBalance / totalLP) × 100`.

---

## Swap Mechanics

### ETH → USDT

Trader sends mock ETH, receives mock USDT. Code: `1`.

```
reserveEth  ──► increases by amountIn
reserveUsdt ──► decreases by usdtOut (with 0.3% fee applied)
```

### USDT → ETH

Trader sends mock USDT, receives mock ETH. Code: `2`.

```
reserveUsdt ──► increases by amountIn
reserveEth  ──► decreases by ethOut (with 0.3% fee applied)
```

Both directions enforce `_amountMinOut` as a slippage guard. Trades that breach the minimum revert cleanly.

---

## Function Reference

### Core Trading

| Function                                    | Visibility | Description                                              |
| ------------------------------------------- | ---------- | -------------------------------------------------------- |
| `submitOrder(code, amountIn, amountMinOut)` | `public`   | Submit a swap order to the current batch                 |
| `closeBatch()`                              | `public`   | Close the current batch, shuffle, and execute all orders |
| `executeOrder(batchId)`                     | `public`   | Execute up to `MAXORDERS` orders from a batch            |
| `getCallback(nonce, rngList)`               | `external` | Supra VRF callback — stores random number                |

### Liquidity Management

| Function                         | Visibility | Description                             |
| -------------------------------- | ---------- | --------------------------------------- |
| `createLiquidityPool(eth, usdt)` | `public`   | Initialize the pool with seed liquidity |
| `addLiquidity(eth, usdt)`        | `public`   | Add proportional liquidity              |
| `removeLiquidity(lpAmount)`      | `public`   | Withdraw proportional share of reserves |

### VRF & Whitelist

| Function                                | Visibility       | Description                              |
| --------------------------------------- | ---------------- | ---------------------------------------- |
| `whiteListingContract(...)`             | `public`         | Register DEX with Supra deposit contract |
| `addFundWhitelist()`                    | `public payable` | Fund the Supra whitelist account         |
| `getMinimumBalance(gasPrice, gasLimit)` | `public view`    | Query min balance for VRF funding        |

### View Functions

| Function                          | Returns   | Description                       |
| --------------------------------- | --------- | --------------------------------- |
| `constantProduct()`               | `uint256` | Current `k = eth × usdt`          |
| `getEthBalance()`                 | `uint256` | Pool ETH reserve                  |
| `getUsdtBalance()`                | `uint256` | Pool USDT reserve                 |
| `getTotalLP()`                    | `uint256` | Total LP tokens outstanding       |
| `liquidityProviderShare(address)` | `uint256` | LP share as percentage (0–100)    |
| `getAmountOut(amountIn)`          | `uint256` | Preview ETH→USDT output           |
| `getCycle()`                      | `uint256` | Current batch cycle number        |
| `getRecord()`                     | `uint256` | Number of orders in current batch |
| `getRng()`                        | `uint256` | Current VRF random number         |

---

## Events

| Event                  | Parameters                                                     | Emitted When                    |
| ---------------------- | -------------------------------------------------------------- | ------------------------------- |
| `CreateLiquidityPool`  | `mockEthTokens, mockUsdtTokens, constantProduct`               | Pool initialized                |
| `AddLiquidity`         | `mockEthTokens, mockUsdtTokens, ProviderLPTokens`              | Liquidity added                 |
| `RemoveLiquidity`      | `mockEthTokens, mockUsdtTokens, ProviderLPTokens`              | Liquidity removed               |
| `WhiteListingContract` | `maxGasPrice, maxGasLimit, callBackGasPrice, callBackGasLimit` | Contract whitelisted with Supra |

---

## Constants & Configuration

| Constant / Variable | Value   | Description                                    |
| ------------------- | ------- | ---------------------------------------------- |
| `INTERVAL`          | `10`    | Batch window duration in blocks                |
| `MAXORDERS`         | `50`    | Max orders executed per batch                  |
| `DECIMAL`           | `6`     | Decimal precision constant                     |
| `batchInterval`     | `10`    | Alias for interval (mutable)                   |
| `netBlockExecution` | dynamic | Block number when current batch expires        |
| `cycle`             | dynamic | Monotonically increasing batch counter         |
| `record`            | dynamic | Order count in current batch                   |
| `randomnessReady`   | `bool`  | Whether VRF seed has arrived for current batch |

---

## Dependencies

```toml
# foundry.toml / remappings
openzeppelin-contracts = "lib/openzeppelin-contracts"
forge-std              = "lib/forge-std"
```

| Package              | Usage                                                     |
| -------------------- | --------------------------------------------------------- |
| `OpenZeppelin ERC20` | Base token implementation                                 |
| `OpenZeppelin Math`  | `Math.sqrt` for initial LP calculation                    |
| `forge-std console`  | Debug logging (remove for production)                     |
| `Supra VRF Router`   | On-chain randomness via `ISupraRouterContract`            |
| `Supra Deposit`      | Whitelist and fund management via `ISupraDepositContract` |

---

## Deployment

```solidity
constructor(
    address _mockEthTokens,    // MockEthTokenContract address
    address _mockUsdtTokens,   // MockUsdtTokenContract address
    address _routerAddress,    // Supra VRF Router address
    address _depositAddress    // Supra Deposit Contract address
)
```

**Deployment steps:**

1. Deploy `MockEthTokenContract` and `MockUsdtTokenContract`.
2. Deploy `VRFDex` with both token addresses and Supra VRF addresses.
3. Call `whiteListingContract(maxGasPrice, maxGasLimit, cbGasPrice, cbGasLimit)`.
4. Call `addFundWhitelist{ value: X }()` to fund VRF callbacks.
5. Call `createLiquidityPool(ethAmount, usdtAmount)` to seed the pool.

---

## Testing

```bash
# Run all tests
forge test

# Run with verbosity for event and call traces
forge test -vvvv

# Fuzz test pool solvency
forge test --match-test testFuzz_poolSolvency

# Gas snapshot
forge snapshot
```

**Recommended test coverage:**

- Pool invariant: `k` never decreases post-swap
- LP proportionality: `addLiquidity` / `removeLiquidity` symmetry
- Batch ordering: VRF shuffle produces valid permutation
- Slippage guard: Orders below `_amountMinOut` revert
- Reentrancy: `getCallback` cannot be re-entered
- Adversarial: Simulated sandwich attack produces no profit

---

## Limitations & Future Work

- **Single pool pair** — Currently supports only ETH/USDT. Multi-pair routing is not implemented.
- **Mock tokens** — `provideApprove` bypasses standard ERC-20 approve; real deployment requires standard approval flows.
- **No fee distribution** — The 0.3% fee accrues to the pool but is not distributed separately to LPs.
- **Fallback randomness** — Blockhash-based fallback is miner-influenceable; production deployments should enforce VRF readiness.
- **Gas optimization** — Storage patterns (nested mappings, dynamic arrays) could be optimized with packed structs or bitmap indexing.
- **Access control** — `createLiquidityPool`, `closeBatch`, and `executeOrder` are unrestricted; production contracts should gate these behind `Ownable` or governance.

---

## License

```
SPDX-License-Identifier: MIT
```
