# 🕌 BarakahVault: Shariah-Compliant DeFi Yield Vault (PoC)

[![Foundry](https://img.shields.io/badge/Foundry-1.8.5-orange.svg)](https://book.getfoundry.sh/)
[![Solidity](https://img.shields.io/badge/Solidity-0.8.24-blue.svg)](https://soliditylang.org/)
[![Next.js](https://img.shields.io/badge/Next.js-16.4-black.svg)](https://nextjs.org/)
[![Viem](https://img.shields.io/badge/Viem-2.21-purple.svg)](https://viem.sh/)
[![Shariah Compliance](https://img.shields.io/badge/Shariah_Compliant-AAOIFI_%26_DSN--MUI-emerald.svg)](https://aaoifi.com/)
[![Tests](https://img.shields.io/badge/Foundry_Tests-37%2F37_Passed-brightgreen.svg)](https://github.com/ridloabelian/shariah-defi-yield-saver-poc)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

**BarakahVault** is an institutional-grade, **100% Shariah-Compliant Decentralized Finance (DeFi) Yield Vault** proof-of-concept. Developed using **Foundry** (Solidity 0.8.24) and **Next.js 16 + TypeScript + Tailwind CSS + Wagmi/Viem**, it demonstrates how blockchain yield aggregation can be engineered completely free of **Riba (interest/usury)**, **Gharar (excessive uncertainty)**, and **Maysir (gambling/speculative debt)**.

---

## ⚖️ Islamic Finance (Fiqh al-Muamalat) Framework

Conventional DeFi yield protocols (such as Aave, Compound, and Maker) generate returns through **money market lending pools**. Lenders earn a yield derived from the interest paid by borrowers. Under Islamic jurisprudence (*Fiqh al-Muamalat*), any guaranteed or stipulated increase on a loan is classified as **Riba al-Qardh** (usury on debt), rendering conventional lending vaults non-compliant.

**BarakahVault completely replaces the debt-lending model with a Halal Asset-Backed Liquidity Provision Strategy:**

```
┌────────────────────────────────────────────────────────────────────────┐
│                        CONVENTIONAL VS SHARIAH                         │
├──────────────────────────┬─────────────────────────────────────────────┤
│ Conventional DeFi Vaults │ BarakahVault (Shariah-Compliant)            │
├──────────────────────────┼─────────────────────────────────────────────┤
│ ❌ Riba al-Qardh (Debt)   │ ✅ Akad Ujrah (Trading Fee Commission)       │
│ ❌ Borrowing & Lending   │ ✅ Akad Musyarakah (Capital Co-Partnership) │
│ ❌ Liquidation Cascades  │ ✅ No Debt / No Borrowers / No Liquidations │
│ ❌ Unscreened Tokens     │ ✅ HalalAssetRegistry (AAOIFI Standard 57)  │
│ ❌ Guaranteed Interest   │ ✅ Al-Ghunmu bil-Ghurmi (Profit/Loss Share) │
└──────────────────────────┴─────────────────────────────────────────────┘
```

### 1. Akad Musyarakah (Capital Partnership)
Depositors pool halal capital (e.g., fully-backed USDC, PAXG Gold, WETH) into the vault. In return, they receive ERC-4626 Musyarakah shares representing proportional co-ownership of the pooled assets and accrued trading revenues.

### 2. Akad Ujrah (Service Fee Commission via Uniswap V3)
All yield is generated strictly from **trading transaction fees (Ujrah)** paid by voluntary market participants who swap assets through Uniswap V3 concentrated liquidity pools. Providing exchange liquidity in return for a service fee is universally recognized as permissible (*Mubah/Halal*).

### 3. Principle of Al-Ghunmu bil-Ghurmi (Risk and Return Sharing)
There is no fixed or artificially guaranteed interest rate. Yield reflects real market trading volume. Partners participate in economic upsides and share market fluctuations proportionally.

### 4. Akad Bay' al-Sarf (Atomic Spot Exchange)
The `swapAndDeposit` function enables instantaneous token exchange (e.g., PAX Gold into USDC). Executed atomically within a single block transaction (`exactInputSingle`), it satisfies the critical Shariah requirement of immediate mutual possession (*Taqabudh fi al-hal*).

### 5. On-Chain Screening (`HalalAssetRegistry.sol`)
Every asset deposited or swapped must pass on-chain screening. Interest-bearing tokens (`aTokens`, `cTokens`, `sDAI`), algorithmic debt tokens, or assets associated with illicit activities are permanently rejected.

---

## 🏗️ System Architecture

```
┌────────────────────────────────────────────────────────────────────────┐
│                              USER / WALLET                             │
└──────────────┬──────────────────────────────────────────┬──────────────┘
               │ Deposit USDC                             │ Spot Swap (PAXG Gold)
               ▼                                          ▼
┌────────────────────────────────────────────────────────────────────────┐
│                        ShariahYieldVault.sol                           │
│  - HalalAssetRegistry Check: isHalal(token) == true                    │
│  - Akad Musyarakah Share Accounting (ERC-4626)                         │
│  - ReentrancyGuard & SafeERC20 Protection                              │
└──────────────┬──────────────────────────────────────────┬──────────────┘
               │                                          │
               │ [Direct Musyarakah Deposit]              │ 1. Bay' al-Sarf
               │                                          ▼
               │                          ┌──────────────────────────────┐
               │                          │    Uniswap V3 Spot Router    │
               │                          │    (Atomic Spot Settlement)  │
               │                          └──────────────┬───────────────┘
               │                                         │ 2. Returns USDC
               ▼                                         ▼
┌────────────────────────────────────────────────────────────────────────┐
│                    Halal DEX Liquidity Strategy                        │
│  - Supplies liquidity to Uniswap V3 concentrated fee pools             │
│  - ZERO lending, ZERO debt, ZERO borrowing interest                    │
└──────────────────────────────────┬─────────────────────────────────────┘
                                   │ Generates Real Trading Fees (Ujrah)
                                   ▼
┌────────────────────────────────────────────────────────────────────────┐
│                      Accrued Halal Profit (Ujrah)                      │
│  - Trading commissions are compounded back into the pool               │
│  - Partner redeems shares: burns shares -> receives capital + profit   │
└────────────────────────────────────────────────────────────────────────┘
```

---

## 🛠️ Tech Stack

### Smart Contracts (Foundry)
- **Framework**: Foundry (`forge`, `cast`, `anvil`)
- **Solidity Version**: `^0.8.24` (Cancun EVM)
- **Security & Standards**: OpenZeppelin Contracts v5.0.2 (`SafeERC20`, `Ownable`, `ReentrancyGuard`, `Pausable`)
- **Shariah Governance**: `HalalAssetRegistry` (On-Chain Screening & Fatwa Metadata)
- **DEX Integration**: Uniswap V3 (`ISwapRouter`)
- **Unit & Fuzz Testing**: 37 comprehensive unit & fuzz tests with 100% pass rate

### Frontend (Next.js & Web3)
- **Framework**: Next.js 16 (App Router, Turbopack, React 19)
- **Language**: TypeScript (Strict mode)
- **Styling**: Tailwind CSS (Emerald & Gold luxury palette)
- **Web3 Integration**: Wagmi v2, Viem v2, RainbowKit v2, TanStack Query v5
- **UI Components**: Shariah Framework Modal, Live Accrued Ticker, Faucet, Viem Event Stream

---

## 🔒 Security Architecture & Gas Optimizations

1. **Checks-Effects-Interactions (CEI) & Reentrancy Guard**: State accounting (`totalShares`, `userShares`, `userPrincipal`) updates before external strategy calls, and all state-changing entry points are guarded by OpenZeppelin's `nonReentrant`.
2. **Inflation Attack Mitigation (Virtual Offsets)**: Uses OpenZeppelin-style virtual offsets (`VIRTUAL_SHARES = 1e3`, `VIRTUAL_ASSETS = 1`) via `Math.mulDiv` and reverts with `ZeroShares()` if a deposit would mint zero shares.
3. **Ceiling Division, Proportional Cost-Basis & Safe Exit**: Uses ceiling rounding (`Math.Rounding.Ceil`) on share burning and proportional principal reduction; `withdraw()` and `withdrawAll()` remain accessible even if an asset is delisted, while `emergencyTokenRescue()` protects all assets with `totalShares[token] > 0`.
4. **MEV Deadline & Balance-Delta Slippage Protection**: `swapAndDeposit()` enforces a user-supplied `deadline` (`DeadlineExpired`) and validates actual `tokenOut` balance deltas against `amountOutMin`, resetting residual router approvals afterward.
5. **Keeper-Gated Fee Compounding**: `compoundTradingFees()` is restricted to `keeper` or `owner` (`UnauthorizedKeeper`) with a configurable per-asset cooldown (`6 hours` default, capped at `MAX_COMPOUND_COOLDOWN = 7 days`) to mitigate JIT fee sniping.
6. **O(1) Asset List Management & Gas Optimizations**: Uses 1-based index swap-and-pop removal on `vaultAssetsList` to prevent stale/duplicate entries, custom errors (`TokenNotShariahCompliant`, `ZeroAmount`, `DeadlineExpired`, `ZeroShares`, etc.), and immutable dependency bindings (`shariahRegistry`, `swapRouter`, `liquidityManager`).

---

## 🧪 Comprehensive Foundry Test Suite

All 37 unit and fuzz test cases pass:

```bash
Ran 37 tests for test/ShariahYieldVault.t.sol:ShariahYieldVaultTest
[PASS] testFuzz_DepositAndWithdraw(uint256) (runs: 256, μ: 330012, ~: 330187)
[PASS] testFuzz_InflationAttackAlwaysUnprofitable(uint256,uint256) (runs: 256, μ: 707097, ~: 719190)
[PASS] testFuzz_MultiPartnerDepositFeeAndWithdraw(uint256,uint256,uint256) (runs: 256, μ: 697476, ~: 698780)
[PASS] test_CompoundTradingFees() (gas: 296645)
[PASS] test_DelistedAsset_AllowsWithdrawAndWithdrawAll_BlocksNewDeposits() (gas: 583885)
[PASS] test_DepositMultiplePartners() (gas: 376803)
[PASS] test_EmergencyTokenRescue() (gas: 85402)
[PASS] test_HalalRegistry_ValidationStatusAndNoDuplicateRegistration() (gas: 183538)
[PASS] test_InitialState() (gas: 59883)
[PASS] test_KeeperCanCompoundAndRespectsCooldown() (gas: 923126)
[PASS] test_MitigatesFirstDepositorShareInflation_FrontRunDonation() (gas: 661769)
[PASS] test_MitigatesPreDepositDonation_AndRevertsOnZeroShares() (gas: 416919)
[PASS] test_MusyarakahDeposit_Success() (gas: 258746)
[PASS] test_PartialWithdrawal() (gas: 292947)
[PASS] test_PartialWithdrawal_ProportionalPrincipalAndYield() (gas: 361899)
[PASS] test_PauseBlocksDeposits() (gas: 301401)
[PASS] test_RevertIf_ConfigureNonHalalVaultAsset() (gas: 43309)
[PASS] test_RevertIf_ConstructorZeroAddress() (gas: 1238983)
[PASS] test_RevertIf_DepositNonHalalToken() (gas: 167547)
[PASS] test_RevertIf_DepositZeroAmount() (gas: 49885)
[PASS] test_RevertIf_NonOwnerConfiguresRegistry() (gas: 39205)
[PASS] test_RevertIf_RescueActiveLiquidity() (gas: 210139)
[PASS] test_RevertIf_RescueDelistedAssetWithActiveShares() (gas: 451824)
[PASS] test_RevertIf_SwapDeadlineExpired() (gas: 96551)
[PASS] test_RevertIf_SwapIdenticalTokens() (gas: 43362)
[PASS] test_RevertIf_SwapNonHalalToken() (gas: 170901)
[PASS] test_RevertIf_SwapSlippageExceeded() (gas: 210626)
[PASS] test_RevertIf_UnauthorizedCallsCompound() (gas: 262025)
[PASS] test_RevertIf_WithdrawExceedsBalance() (gas: 224447)
[PASS] test_SetCompoundCooldown_AndValidation() (gas: 104761)
[PASS] test_SetKeeper_RevertIfZeroAddress() (gas: 34530)
[PASS] test_ShariahRegistryScreening() (gas: 29570)
[PASS] test_ShariahSpotSwapAndDeposit_Success() (gas: 351434)
[PASS] test_SwapAndDeposit_ExactDeadlineSucceeds() (gas: 319260)
[PASS] test_TradingFeeAccrualAndProRataDistribution() (gas: 650959)
[PASS] test_VaultAssetsList_DisableRemovesAndReenableNoDuplicates() (gas: 614098)
[PASS] test_WithdrawAll_Success() (gas: 266124)
Suite result: ok. 37 passed; 0 failed; 0 skipped
```

---

## 🚀 Quickstart & Local Setup

### Prerequisites
- [Foundry](https://book.getfoundry.sh/getting-started/installation) (`curl -L https://foundry.paradigm.xyz | bash && foundryup`)
- [Node.js](https://nodejs.org/) v18+ and `npm`

### 1. Clone Repository
```bash
git clone https://github.com/ridloabelian/shariah-defi-yield-saver-poc.git
cd shariah-defi-yield-saver-poc
```

### 2. Smart Contract Testing (Foundry)
```bash
cd contracts

# Run all unit, mock, and fuzz tests
forge test -vvv

# Gas snapshot
forge snapshot
```

### 3. Deploy Locally with Anvil
```bash
# In terminal 1: Start local node
anvil

# In terminal 2: Deploy contracts and mock infrastructure
cd contracts
forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
```

### 4. Run Frontend (Next.js)
```bash
cd ../frontend

# Install dependencies
npm install

# Start development server
npm run dev
```

Open [http://localhost:3000](http://localhost:3000) in your browser.

---

## 📁 Repository Structure

```
shariah-defi-yield-saver-poc/
├── contracts/                        # Foundry Smart Contracts
│   ├── src/
│   │   ├── ShariahYieldVault.sol     # Core Musyarakah Vault contract
│   │   ├── HalalAssetRegistry.sol    # On-Chain Shariah Screening Registry
│   │   └── interfaces/
│   │       ├── IShariahRegistry.sol  # Screening interface
│   │       ├── IHalalLiquidityManager.sol # DEX Fee Strategy interface
│   │       ├── ISwapRouter.sol       # Uniswap V3 spot exchange interface
│   │       └── IShariahYieldVault.sol# Vault interface & events
│   ├── test/
│   │   ├── ShariahYieldVault.t.sol   # 37 Comprehensive Unit & Fuzz tests
│   │   └── mocks/                    # Mock ERC20, Mock LiquidityManager, Mock SwapRouter
│   ├── script/
│   │   └── Deploy.s.sol              # Foundry deployment script
│   └── foundry.toml                  # Solc 0.8.24 & Cancun optimizer settings
│
├── frontend/                         # Next.js 16 Web3 Application
│   ├── src/
│   │   ├── app/                      # Next.js App Router (page.tsx, layout.tsx)
│   │   ├── components/               # Navbar, ShariahModal, StatsCards, VaultActions
│   │   ├── config/                   # Wagmi & RainbowKit multi-chain config
│   │   └── constants/                # Contract ABIs, addresses, token definitions
│   ├── package.json
│   └── tailwind.config.ts
│
├── .gitignore                        # Standard ignore rules for Solidity & Next.js
└── README.md                         # Islamic Finance documentation
```

---

## 📜 License

Distributed under the MIT License. See `LICENSE` for more information.

Developed by [Ridlo Abelian](https://github.com/ridloabelian).
