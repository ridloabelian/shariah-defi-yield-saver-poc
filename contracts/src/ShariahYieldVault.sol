// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { Pausable } from "@openzeppelin/contracts/utils/Pausable.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";

import { IShariahYieldVault } from "./interfaces/IShariahYieldVault.sol";
import { IShariahRegistry } from "./interfaces/IShariahRegistry.sol";
import { IHalalLiquidityManager } from "./interfaces/IHalalLiquidityManager.sol";
import { ISwapRouter } from "./interfaces/ISwapRouter.sol";

/**
 * @title ShariahYieldVault
 * @notice Production-grade Shariah-Compliant Yield Vault & Liquidity Aggregator.
 * @dev Governed strictly by Islamic Finance Principles (Fiqh al-Muamalat):
 *
 * 1. Zero Riba (No Interest / No Lending):
 *    All returns are generated exclusively from genuine trading fees (Ujrah) paid by DEX
 *    market participants on halal asset pools. No lending, borrowing, or interest-bearing debt.
 *
 * 2. Akad Musyarakah / Mudharabah (Partnership):
 *    Depositors act as capital partners pooling funds to share profits and risks
 *    (Al-Ghunmu bil-Ghurmi). Vault shares represent proportional ownership of pooled assets.
 *
 * 3. Akad Bay' al-Sarf (Halal Spot Exchange):
 *    Token conversions settle atomically in the same transaction block (Taqabudh fi al-hal).
 *
 * 4. Shariah Token Screening:
 *    Strict gatekeeping via HalalAssetRegistry prevents any non-compliant or interest-bearing
 *    assets (e.g., aTokens, cTokens, sDAI) from entering the vault.
 */
contract ShariahYieldVault is IShariahYieldVault, Ownable, ReentrancyGuard, Pausable {
    using SafeERC20 for IERC20;

    /*//////////////////////////////////////////////////////////////
                            IMMUTABLES & CONSTANTS
    //////////////////////////////////////////////////////////////*/

    /// @notice Shariah Screening Registry
    IShariahRegistry public immutable shariahRegistry;

    /// @notice DEX Spot Swap Router (Uniswap V3)
    ISwapRouter public immutable swapRouter;

    /// @notice Halal Liquidity Strategy Manager (Fee Harvest & Compounding)
    IHalalLiquidityManager public immutable liquidityManager;

    /// @notice Virtual shares offset to mitigate first-depositor share inflation attacks
    uint256 public constant VIRTUAL_SHARES = 1e3;

    /// @notice Virtual assets offset paired with VIRTUAL_SHARES
    uint256 public constant VIRTUAL_ASSETS = 1;

    /// @notice Maximum allowed compound cooldown period
    uint256 public constant MAX_COMPOUND_COOLDOWN = 7 days;

    /*//////////////////////////////////////////////////////////////
                                STORAGE
    //////////////////////////////////////////////////////////////*/

    /// @notice Whitelisted vault assets
    mapping(address => bool) public supportedVaultAssets;

    /// @notice List of all active registered vault assets
    address[] public vaultAssetsList;

    /// @notice 1-based index of asset in vaultAssetsList for O(1) swap-and-pop removal
    mapping(address => uint256) private _vaultAssetIndex;

    /// @notice Total Musyarakah shares per underlying asset
    mapping(address => uint256) public totalShares;

    /// @notice Partner shares: asset => partner => shares
    mapping(address => mapping(address => uint256)) public userShares;

    /// @notice Partner deposited capital (cost basis): asset => partner => amount
    mapping(address => mapping(address => uint256)) public userPrincipal;

    /// @notice Authorized keeper address for triggering trading fee compounding
    address public keeper;

    /// @notice Minimum interval between fee compounding calls per asset
    uint256 public compoundCooldown = 6 hours;

    /// @notice Timestamp of the last compoundTradingFees execution per asset
    mapping(address => uint256) public lastCompoundTimestamp;

    /*//////////////////////////////////////////////////////////////
                              CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/

    constructor(
        address _shariahRegistry,
        address _swapRouter,
        address _liquidityManager,
        address _initialOwner
    ) Ownable(_initialOwner) {
        if (
            _shariahRegistry == address(0) || _swapRouter == address(0)
                || _liquidityManager == address(0) || _initialOwner == address(0)
        ) {
            revert ZeroAddress();
        }

        shariahRegistry = IShariahRegistry(_shariahRegistry);
        swapRouter = ISwapRouter(_swapRouter);
        liquidityManager = IHalalLiquidityManager(_liquidityManager);
        keeper = _initialOwner;

        emit KeeperUpdated(address(0), _initialOwner);
    }

    /*//////////////////////////////////////////////////////////////
                           EXTERNAL WRITE FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /**
     * @notice Deposits a Shariah-compliant asset into the Musyarakah liquidity pool.
     * @param asset The address of the halal token (e.g. USDC, PAXG Gold, WETH)
     * @param amount The amount to contribute to the partnership
     * @return shares The amount of Musyarakah vault shares minted to the partner
     */
    function deposit(address asset, uint256 amount)
        external
        nonReentrant
        whenNotPaused
        returns (uint256 shares)
    {
        shares = _depositFor(msg.sender, asset, amount);
    }

    /**
     * @notice Withdraws underlying asset and earned trading fee profits by burning vault shares.
     * @param asset The address of the underlying asset
     * @param amount The amount of underlying asset requested
     * @param recipient The address receiving the withdrawn funds
     * @return sharesBurned The amount of vault shares burned
     */
    function withdraw(address asset, uint256 amount, address recipient)
        external
        nonReentrant
        whenNotPaused
        returns (uint256 sharesBurned)
    {
        if (asset == address(0) || recipient == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();

        uint256 partnerBal = getPartnerBalance(msg.sender, asset);
        if (amount > partnerBal) revert InsufficientPartnerBalance(amount, partnerBal);

        uint256 prevShares = userShares[asset][msg.sender];

        // Ceiling division on share redemption to protect remaining partners from dilution
        sharesBurned = _convertToShares(asset, amount, Math.Rounding.Ceil);
        if (sharesBurned > prevShares) {
            sharesBurned = prevShares;
        }

        // Checks-Effects
        userShares[asset][msg.sender] = prevShares - sharesBurned;
        totalShares[asset] -= sharesBurned;

        uint256 principal = userPrincipal[asset][msg.sender];
        uint256 principalReduction =
            Math.mulDiv(principal, sharesBurned, prevShares, Math.Rounding.Ceil);
        userPrincipal[asset][msg.sender] =
            principalReduction >= principal ? 0 : principal - principalReduction;

        // Interaction with Halal Liquidity Strategy
        liquidityManager.withdrawLiquidity(asset, amount, recipient);

        emit MusyarakahWithdrawn(msg.sender, asset, recipient, amount, sharesBurned);
    }

    /**
     * @notice Redeems 100% of a partner's position (principal + accumulated trading fee yield).
     * @param asset The address of the underlying asset
     * @param recipient The address receiving the proceeds
     * @return totalAmount Total amount redeemed
     * @return sharesBurned Total shares burned
     */
    function withdrawAll(address asset, address recipient)
        external
        nonReentrant
        whenNotPaused
        returns (uint256 totalAmount, uint256 sharesBurned)
    {
        if (asset == address(0) || recipient == address(0)) revert ZeroAddress();

        sharesBurned = userShares[asset][msg.sender];
        if (sharesBurned == 0) revert ZeroAmount();

        totalAmount = _convertToAssets(asset, sharesBurned, Math.Rounding.Floor);
        if (totalAmount == 0) revert ZeroAmount();

        // Checks-Effects
        delete userShares[asset][msg.sender];
        totalShares[asset] -= sharesBurned;
        delete userPrincipal[asset][msg.sender];

        // Interaction
        liquidityManager.withdrawLiquidity(asset, totalAmount, recipient);

        emit MusyarakahWithdrawn(msg.sender, asset, recipient, totalAmount, sharesBurned);
    }

    /**
     * @notice Halal Spot Swap (Bay' al-Sarf) + Deposit into the Musyarakah pool in 1 atomic tx.
     * @param tokenIn Screened halal token to swap from
     * @param tokenOut Target halal asset of the vault
     * @param poolFee Uniswap V3 fee tier (e.g. 500 = 0.05%)
     * @param amountIn Amount of tokenIn to swap
     * @param amountOutMin Minimum acceptable output (slippage protection)
     * @param deadline Unix timestamp after which the swap expires (MEV protection)
     * @return amountOut The actual amount of tokenOut received and invested
     * @return shares The amount of Musyarakah shares minted
     */
    function swapAndDeposit(
        address tokenIn,
        address tokenOut,
        uint24 poolFee,
        uint256 amountIn,
        uint256 amountOutMin,
        uint256 deadline
    ) external nonReentrant whenNotPaused returns (uint256 amountOut, uint256 shares) {
        if (tokenIn == tokenOut) revert IdenticalTokens();
        if (amountIn == 0) revert ZeroAmount();
        if (block.timestamp > deadline) revert DeadlineExpired(deadline, block.timestamp);

        // Shariah Screen TokenIn & TokenOut
        if (!shariahRegistry.isHalal(tokenIn)) revert TokenNotShariahCompliant(tokenIn);
        if (!shariahRegistry.isHalal(tokenOut)) revert TokenNotShariahCompliant(tokenOut);
        if (!supportedVaultAssets[tokenOut]) revert TokenNotShariahCompliant(tokenOut);

        // Pull tokenIn
        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);

        // Approve Uniswap Router for spot swap
        IERC20(tokenIn).forceApprove(address(swapRouter), amountIn);

        // Execute Bay' al-Sarf (Atomic Spot Swap)
        ISwapRouter.ExactInputSingleParams memory params = ISwapRouter.ExactInputSingleParams({
            tokenIn: tokenIn,
            tokenOut: tokenOut,
            fee: poolFee,
            recipient: address(this),
            deadline: deadline,
            amountIn: amountIn,
            amountOutMinimum: amountOutMin,
            sqrtPriceLimitX96: 0
        });

        uint256 balBefore = IERC20(tokenOut).balanceOf(address(this));
        swapRouter.exactInputSingle(params);
        amountOut = IERC20(tokenOut).balanceOf(address(this)) - balBefore;
        IERC20(tokenIn).forceApprove(address(swapRouter), 0);

        if (amountOut < amountOutMin) revert SlippageExceeded(amountOut, amountOutMin);
        if (amountOut == 0) revert ZeroAmount();

        // Deploy swapped tokenOut into Halal Liquidity Strategy
        shares = _supplyAndMintShares(msg.sender, tokenOut, amountOut);

        emit ShariahSpotSwapAndDeposit(msg.sender, tokenIn, tokenOut, amountIn, amountOut, shares);
    }

    /**
     * @notice Collects accrued DEX trading fees (Ujrah) and compounds them into the vault.
     * @dev Restricted to keeper or owner with per-asset cooldown to mitigate JIT fee sniping.
     * @param asset The underlying token to harvest fees for
     */
    function compoundTradingFees(address asset) external nonReentrant whenNotPaused {
        if (msg.sender != keeper && msg.sender != owner()) {
            revert UnauthorizedKeeper(msg.sender);
        }
        if (!supportedVaultAssets[asset]) revert TokenNotShariahCompliant(asset);

        uint256 lastTime = lastCompoundTimestamp[asset];
        if (lastTime != 0 && block.timestamp < lastTime + compoundCooldown) {
            revert CompoundCooldownActive(asset, lastTime + compoundCooldown);
        }
        lastCompoundTimestamp[asset] = block.timestamp;

        uint256 feesCollected = liquidityManager.collectTradingFees(asset);
        uint256 newTotal = _totalAssetBalance(asset);

        emit TradingFeesCompounded(asset, feesCollected, newTotal);
    }

    /*//////////////////////////////////////////////////////////////
                           INTERNAL LOGIC
    //////////////////////////////////////////////////////////////*/

    function _depositFor(address partner, address asset, uint256 amount)
        internal
        returns (uint256 shares)
    {
        if (!shariahRegistry.isHalal(asset)) revert TokenNotShariahCompliant(asset);
        if (!supportedVaultAssets[asset]) revert TokenNotShariahCompliant(asset);
        if (amount == 0) revert ZeroAmount();

        // Pull token from partner
        IERC20(asset).safeTransferFrom(partner, address(this), amount);

        shares = _supplyAndMintShares(partner, asset, amount);

        emit MusyarakahDeposited(partner, asset, amount, shares);
    }

    function _supplyAndMintShares(address partner, address asset, uint256 amount)
        internal
        returns (uint256 shares)
    {
        shares = _convertToShares(asset, amount, Math.Rounding.Floor);
        if (shares == 0) revert ZeroShares();

        // Checks-Effects before Interaction
        totalShares[asset] += shares;
        userShares[asset][partner] += shares;
        userPrincipal[asset][partner] += amount;

        // Transfer into halal liquidity manager
        IERC20(asset).forceApprove(address(liquidityManager), amount);
        liquidityManager.supplyLiquidity(asset, amount);
    }

    function _convertToShares(address asset, uint256 assets, Math.Rounding rounding)
        internal
        view
        returns (uint256)
    {
        return Math.mulDiv(
            assets,
            totalShares[asset] + VIRTUAL_SHARES,
            _totalAssetBalance(asset) + VIRTUAL_ASSETS,
            rounding
        );
    }

    function _convertToAssets(address asset, uint256 shares, Math.Rounding rounding)
        internal
        view
        returns (uint256)
    {
        return Math.mulDiv(
            shares,
            _totalAssetBalance(asset) + VIRTUAL_ASSETS,
            totalShares[asset] + VIRTUAL_SHARES,
            rounding
        );
    }

    function _totalAssetBalance(address asset) internal view returns (uint256) {
        return liquidityManager.getTotalManagedAssets(asset);
    }

    /*//////////////////////////////////////////////////////////////
                           VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /**
     * @notice Converts an asset amount to equivalent Musyarakah shares (rounded down).
     */
    function convertToShares(address asset, uint256 assets) external view returns (uint256) {
        return _convertToShares(asset, assets, Math.Rounding.Floor);
    }

    /**
     * @notice Converts Musyarakah shares to underlying asset amount (rounded down).
     */
    function convertToAssets(address asset, uint256 shares) external view returns (uint256) {
        return _convertToAssets(asset, shares, Math.Rounding.Floor);
    }

    /**
     * @notice Total underlying balance (principal + earned trading fee share) of a partner.
     */
    function getPartnerBalance(address partner, address asset) public view returns (uint256) {
        uint256 shares = userShares[asset][partner];
        if (shares == 0) return 0;

        return _convertToAssets(asset, shares, Math.Rounding.Floor);
    }

    /**
     * @notice Returns pure trading fee profit (Ujrah) accumulated by a partner.
     */
    function getPartnerTradingYield(address partner, address asset)
        external
        view
        returns (uint256)
    {
        uint256 totalBal = getPartnerBalance(partner, asset);
        uint256 principal = userPrincipal[asset][partner];

        if (totalBal > principal) {
            return totalBal - principal;
        }
        return 0;
    }

    /**
     * @notice Total assets managed across the vault for a given asset.
     */
    function totalAssetBalance(address asset) external view returns (uint256) {
        return _totalAssetBalance(asset);
    }

    /**
     * @notice Returns list of supported vault asset addresses.
     */
    function getVaultAssetsList() external view returns (address[] memory) {
        return vaultAssetsList;
    }

    /*//////////////////////////////////////////////////////////////
                           ADMIN FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /**
     * @notice Configures support for a halal asset in the vault.
     */
    function setVaultAssetConfiguration(address asset, bool isSupported) external onlyOwner {
        if (asset == address(0)) revert ZeroAddress();

        // Must pass Shariah registry screening before being accepted
        if (isSupported && !shariahRegistry.isHalal(asset)) {
            revert TokenNotShariahCompliant(asset);
        }

        if (!supportedVaultAssets[asset] && isSupported) {
            vaultAssetsList.push(asset);
            _vaultAssetIndex[asset] = vaultAssetsList.length;
        } else if (supportedVaultAssets[asset] && !isSupported) {
            uint256 idxPlusOne = _vaultAssetIndex[asset];
            if (idxPlusOne > 0) {
                uint256 indexToRemove = idxPlusOne - 1;
                uint256 lastIndex = vaultAssetsList.length - 1;
                if (indexToRemove != lastIndex) {
                    address lastAsset = vaultAssetsList[lastIndex];
                    vaultAssetsList[indexToRemove] = lastAsset;
                    _vaultAssetIndex[lastAsset] = idxPlusOne;
                }
                vaultAssetsList.pop();
                delete _vaultAssetIndex[asset];
            }
        }

        supportedVaultAssets[asset] = isSupported;
        emit VaultAssetConfigured(asset, isSupported);
    }

    /**
     * @notice Updates the authorized keeper address for fee compounding.
     */
    function setKeeper(address newKeeper) external onlyOwner {
        if (newKeeper == address(0)) revert ZeroAddress();
        address previousKeeper = keeper;
        keeper = newKeeper;
        emit KeeperUpdated(previousKeeper, newKeeper);
    }

    /**
     * @notice Updates the minimum cooldown interval between fee compounding executions per asset.
     */
    function setCompoundCooldown(uint256 newCooldown) external onlyOwner {
        if (newCooldown > MAX_COMPOUND_COOLDOWN) {
            revert InvalidCooldown(newCooldown, MAX_COMPOUND_COOLDOWN);
        }
        uint256 previousCooldown = compoundCooldown;
        compoundCooldown = newCooldown;
        emit CompoundCooldownUpdated(previousCooldown, newCooldown);
    }

    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    /**
     * @notice Rescues accidentally sent tokens. Cannot withdraw active liquidity backing user shares.
     */
    function emergencyTokenRescue(address token, uint256 amount, address recipient)
        external
        onlyOwner
    {
        if (token == address(0) || recipient == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();

        // Cannot rescue active or delisted vault assets while shares exist
        if (totalShares[token] > 0) {
            revert CannotRescueActiveLiquidity();
        }

        IERC20(token).safeTransfer(recipient, amount);
        emit EmergencyTokenRescued(token, recipient, amount);
    }
}
