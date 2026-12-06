// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import { Test, console2 } from "forge-std/Test.sol";
import { ShariahYieldVault } from "../src/ShariahYieldVault.sol";
import { HalalAssetRegistry } from "../src/HalalAssetRegistry.sol";
import { IShariahYieldVault } from "../src/interfaces/IShariahYieldVault.sol";
import { IShariahRegistry } from "../src/interfaces/IShariahRegistry.sol";
import { MockERC20 } from "./mocks/MockERC20.sol";
import { MockHalalLiquidityManager } from "./mocks/MockHalalLiquidityManager.sol";
import { MockSwapRouter } from "./mocks/MockSwapRouter.sol";
import { Pausable } from "@openzeppelin/contracts/utils/Pausable.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";

contract ShariahYieldVaultTest is Test {
    ShariahYieldVault public vault;
    HalalAssetRegistry public registry;
    MockHalalLiquidityManager public liquidityManager;
    MockSwapRouter public swapRouter;

    MockERC20 public usdc;
    MockERC20 public paxg; // Gold-backed token
    MockERC20 public weth;
    MockERC20 public haramToken; // Non-screened / lending token
    MockERC20 public randomToken;

    address public owner = address(0xAA);
    address public alice = address(0xB1);
    address public bob = address(0xB2);
    address public charlie = address(0xB3);

    uint256 public constant INITIAL_USDC = 100_000 * 1e6;
    uint256 public constant INITIAL_PAXG = 100 * 1e18;

    event MusyarakahDeposited(
        address indexed partner, address indexed asset, uint256 amount, uint256 musyarakahShares
    );
    event MusyarakahWithdrawn(
        address indexed partner,
        address indexed asset,
        address indexed recipient,
        uint256 amount,
        uint256 sharesBurned
    );
    event ShariahSpotSwapAndDeposit(
        address indexed partner,
        address indexed tokenIn,
        address indexed tokenOut,
        uint256 amountIn,
        uint256 amountOut,
        uint256 shares
    );

    function setUp() public {
        // Deploy Screening Registry
        registry = new HalalAssetRegistry(owner);

        // Deploy DEX Strategy & Swap Infrastructure
        liquidityManager = new MockHalalLiquidityManager();
        swapRouter = new MockSwapRouter();

        // Deploy Tokens
        usdc = new MockERC20("USD Coin (Fiat-Backed)", "USDC", 6);
        paxg = new MockERC20("PAX Gold (Physical Commodity)", "PAXG", 18);
        weth = new MockERC20("Wrapped Ether", "WETH", 18);
        haramToken = new MockERC20("Interest-Bearing Token", "cUSDC", 8);
        randomToken = new MockERC20("Unrelated Airdrop", "RND", 18);

        // Shariah Screening Whitelist (Fatwa References)
        vm.startPrank(owner);
        registry.setAssetScreening(
            address(usdc),
            "USDC",
            true,
            "Fatwa DSN-MUI No. 116/DSN-MUI/IX/2017 & AAOIFI Standard No. 57 (Gold/Currency)"
        );
        registry.setAssetScreening(
            address(paxg),
            "PAXG",
            true,
            "AAOIFI Shariah Standard No. 57 on Gold and its Trading Controls"
        );
        registry.setAssetScreening(
            address(weth), "WETH", true, "Permissible Utility Token for Computational Gas"
        );
        registry.setAssetScreening(
            address(haramToken),
            "cUSDC",
            false,
            "Prohibited: Involves Riba al-Qardh (Interest-bearing lending pool debt)"
        );

        // Deploy Shariah Yield Vault
        vault = new ShariahYieldVault(
            address(registry), address(swapRouter), address(liquidityManager), owner
        );

        // Configure supported vault assets
        vault.setVaultAssetConfiguration(address(usdc), true);
        vault.setVaultAssetConfiguration(address(weth), true);
        vm.stopPrank();

        // Fund test users
        usdc.mint(alice, INITIAL_USDC);
        usdc.mint(bob, INITIAL_USDC);
        paxg.mint(alice, INITIAL_PAXG);
        randomToken.mint(address(vault), 1000 * 1e18); // Stuck tokens for rescue test

        // Fund liquidity manager & swap router with reserves
        usdc.mint(address(liquidityManager), 1_000_000 * 1e6);
        usdc.mint(address(swapRouter), 1_000_000 * 1e6);

        // Approvals
        vm.prank(alice);
        usdc.approve(address(vault), type(uint256).max);
        vm.prank(alice);
        paxg.approve(address(vault), type(uint256).max);

        vm.prank(bob);
        usdc.approve(address(vault), type(uint256).max);
    }

    /*//////////////////////////////////////////////////////////////
                           INITIALIZATION TESTS
    //////////////////////////////////////////////////////////////*/

    function test_InitialState() public view {
        assertEq(address(vault.shariahRegistry()), address(registry));
        assertEq(address(vault.swapRouter()), address(swapRouter));
        assertEq(address(vault.liquidityManager()), address(liquidityManager));
        assertEq(vault.keeper(), owner);
        assertEq(vault.compoundCooldown(), 6 hours);
        assertTrue(vault.supportedVaultAssets(address(usdc)));
        assertFalse(vault.supportedVaultAssets(address(haramToken)));
    }

    function test_ShariahRegistryScreening() public view {
        assertTrue(registry.isHalal(address(usdc)));
        assertTrue(registry.isHalal(address(paxg)));
        assertFalse(registry.isHalal(address(haramToken)));
    }

    /*//////////////////////////////////////////////////////////////
                     SHARIAH SCREENING & DEPOSIT TESTS
    //////////////////////////////////////////////////////////////*/

    function test_RevertIf_DepositNonHalalToken() public {
        haramToken.mint(alice, 1000 * 1e8);
        vm.prank(alice);
        haramToken.approve(address(vault), type(uint256).max);

        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(
                IShariahYieldVault.TokenNotShariahCompliant.selector, address(haramToken)
            )
        );
        vault.deposit(address(haramToken), 100 * 1e8);
    }

    function test_MusyarakahDeposit_Success() public {
        uint256 depositAmount = 2_000 * 1e6; // 2,000 USDC
        uint256 expectedShares = depositAmount * vault.VIRTUAL_SHARES();

        vm.expectEmit(true, true, false, true);
        emit MusyarakahDeposited(alice, address(usdc), depositAmount, expectedShares);

        vm.prank(alice);
        uint256 shares = vault.deposit(address(usdc), depositAmount);

        assertEq(shares, expectedShares);
        assertEq(vault.userShares(address(usdc), alice), expectedShares);
        assertEq(vault.totalShares(address(usdc)), expectedShares);
        assertEq(vault.getPartnerBalance(alice, address(usdc)), depositAmount);
        assertEq(vault.getPartnerTradingYield(alice, address(usdc)), 0);
        assertEq(usdc.balanceOf(alice), INITIAL_USDC - depositAmount);
    }

    function test_DepositMultiplePartners() public {
        uint256 aliceAmount = 1_000 * 1e6;
        uint256 bobAmount = 3_000 * 1e6;

        vm.prank(alice);
        vault.deposit(address(usdc), aliceAmount);

        vm.prank(bob);
        vault.deposit(address(usdc), bobAmount);

        assertEq(
            vault.totalShares(address(usdc)), (aliceAmount + bobAmount) * vault.VIRTUAL_SHARES()
        );
        assertEq(vault.getPartnerBalance(alice, address(usdc)), aliceAmount);
        assertEq(vault.getPartnerBalance(bob, address(usdc)), bobAmount);
    }

    /*//////////////////////////////////////////////////////////////
              ZERO-RIBA TRADING FEE YIELD & ACCRUAL (UJRAH)
    //////////////////////////////////////////////////////////////*/

    function test_TradingFeeAccrualAndProRataDistribution() public {
        uint256 aliceAmount = 1_000 * 1e6; // 25% of pool
        uint256 bobAmount = 3_000 * 1e6; // 75% of pool

        vm.prank(alice);
        vault.deposit(address(usdc), aliceAmount);

        vm.prank(bob);
        vault.deposit(address(usdc), bobAmount);

        // Real DEX trading volume generates 400 USDC in trading fees (Ujrah)
        uint256 tradingFeesEarned = 400 * 1e6;
        liquidityManager.simulateTradingFees(address(usdc), tradingFeesEarned);

        // Total managed assets now 4,400 USDC
        assertEq(vault.totalAssetBalance(address(usdc)), 4_400 * 1e6);

        // Alice owns 25% -> ~1,100 USDC (yield ~100 USDC, within 2 wei virtual offset rounding)
        // Bob owns 75%   -> ~3,300 USDC (yield ~300 USDC, within 2 wei virtual offset rounding)
        assertApproxEqAbs(vault.getPartnerBalance(alice, address(usdc)), 1_100 * 1e6, 2);
        assertApproxEqAbs(vault.getPartnerTradingYield(alice, address(usdc)), 100 * 1e6, 2);

        assertApproxEqAbs(vault.getPartnerBalance(bob, address(usdc)), 3_300 * 1e6, 2);
        assertApproxEqAbs(vault.getPartnerTradingYield(bob, address(usdc)), 300 * 1e6, 2);

        // Alice withdraws all
        vm.prank(alice);
        (uint256 aliceOut,) = vault.withdrawAll(address(usdc), alice);
        assertApproxEqAbs(aliceOut, 1_100 * 1e6, 2);
        assertEq(usdc.balanceOf(alice), INITIAL_USDC - aliceAmount + aliceOut);

        // Bob withdraws all
        vm.prank(bob);
        (uint256 bobOut,) = vault.withdrawAll(address(usdc), bob);
        assertApproxEqAbs(bobOut, 3_300 * 1e6, 2);
        assertEq(usdc.balanceOf(bob), INITIAL_USDC - bobAmount + bobOut);

        // Strict vault solvency invariant
        assertLe(aliceOut + bobOut, 4_400 * 1e6);
    }

    /*//////////////////////////////////////////////////////////////
                             WITHDRAW TESTS
    //////////////////////////////////////////////////////////////*/

    function test_PartialWithdrawal() public {
        uint256 depositAmount = 2_000 * 1e6;
        uint256 withdrawAmount = 750 * 1e6;

        vm.prank(alice);
        vault.deposit(address(usdc), depositAmount);

        vm.prank(alice);
        uint256 sharesBurned = vault.withdraw(address(usdc), withdrawAmount, alice);

        assertEq(sharesBurned, withdrawAmount * vault.VIRTUAL_SHARES());
        assertEq(vault.getPartnerBalance(alice, address(usdc)), 1_250 * 1e6);
        assertEq(usdc.balanceOf(alice), INITIAL_USDC - 1_250 * 1e6);
    }

    function test_RevertIf_WithdrawExceedsBalance() public {
        vm.prank(alice);
        vault.deposit(address(usdc), 500 * 1e6);

        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(
                IShariahYieldVault.InsufficientPartnerBalance.selector, 600 * 1e6, 500 * 1e6
            )
        );
        vault.withdraw(address(usdc), 600 * 1e6, alice);
    }

    /*//////////////////////////////////////////////////////////////
                 HALAL SPOT SWAP & DEPOSIT (BAY' AL-SARF)
    //////////////////////////////////////////////////////////////*/

    function test_ShariahSpotSwapAndDeposit_Success() public {
        // Alice swaps screened PAXG Gold (18 decimals) into USDC (6 decimals) and deposits
        uint256 amountIn = 1 * 1e18; // 1 PAXG
        // Exchange rate: 1 PAXG = 2,500 USDC (in basis points: 2,500 * 10,000 = 25,000,000)
        swapRouter.setExchangeRate(address(paxg), address(usdc), 25_000_000);

        uint256 expectedOut = 2_500 * 1e6; // 2,500 USDC

        vm.prank(alice);
        (uint256 amountOut, uint256 shares) = vault.swapAndDeposit(
            address(paxg), address(usdc), 500, amountIn, expectedOut, block.timestamp + 15 minutes
        );

        assertEq(amountOut, expectedOut);
        assertEq(shares, expectedOut * vault.VIRTUAL_SHARES());
        assertEq(vault.getPartnerBalance(alice, address(usdc)), expectedOut);
        assertEq(paxg.balanceOf(alice), INITIAL_PAXG - amountIn);
    }

    function test_RevertIf_SwapNonHalalToken() public {
        haramToken.mint(alice, 100 * 1e8);
        vm.prank(alice);
        haramToken.approve(address(vault), type(uint256).max);

        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(
                IShariahYieldVault.TokenNotShariahCompliant.selector, address(haramToken)
            )
        );
        vault.swapAndDeposit(
            address(haramToken),
            address(usdc),
            500,
            10 * 1e8,
            10 * 1e6,
            block.timestamp + 15 minutes
        );
    }

    /*//////////////////////////////////////////////////////////////
                        CIRCUIT BREAKER & RESCUE
    //////////////////////////////////////////////////////////////*/

    function test_PauseBlocksDeposits() public {
        vm.prank(owner);
        vault.pause();

        vm.prank(alice);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vault.deposit(address(usdc), 100 * 1e6);

        vm.prank(owner);
        vault.unpause();

        vm.prank(alice);
        vault.deposit(address(usdc), 100 * 1e6);
        assertEq(vault.getPartnerBalance(alice, address(usdc)), 100 * 1e6);
    }

    function test_EmergencyTokenRescue() public {
        uint256 rescueAmount = 1000 * 1e18;
        address recipient = address(0x777);

        vm.expectEmit(true, true, false, true);
        emit IShariahYieldVault.EmergencyTokenRescued(address(randomToken), recipient, rescueAmount);

        vm.prank(owner);
        vault.emergencyTokenRescue(address(randomToken), rescueAmount, recipient);

        assertEq(randomToken.balanceOf(recipient), rescueAmount);
        assertEq(randomToken.balanceOf(address(vault)), 0);
    }

    function test_WithdrawAll_Success() public {
        uint256 depositAmount = 3_000 * 1e6;

        vm.prank(alice);
        vault.deposit(address(usdc), depositAmount);

        vm.prank(alice);
        (uint256 totalAmount, uint256 sharesBurned) = vault.withdrawAll(address(usdc), alice);

        assertEq(totalAmount, depositAmount);
        assertEq(sharesBurned, depositAmount * vault.VIRTUAL_SHARES());
        assertEq(vault.getPartnerBalance(alice, address(usdc)), 0);
        assertEq(usdc.balanceOf(alice), INITIAL_USDC);
    }

    function test_RevertIf_DepositZeroAmount() public {
        vm.prank(alice);
        vm.expectRevert(IShariahYieldVault.ZeroAmount.selector);
        vault.deposit(address(usdc), 0);
    }

    function test_RevertIf_ConstructorZeroAddress() public {
        vm.expectRevert(IShariahYieldVault.ZeroAddress.selector);
        new ShariahYieldVault(address(0), address(swapRouter), address(liquidityManager), owner);

        vm.expectRevert(IShariahYieldVault.ZeroAddress.selector);
        new ShariahYieldVault(address(registry), address(0), address(liquidityManager), owner);

        vm.expectRevert(IShariahYieldVault.ZeroAddress.selector);
        new ShariahYieldVault(address(registry), address(swapRouter), address(0), owner);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
        new ShariahYieldVault(
            address(registry), address(swapRouter), address(liquidityManager), address(0)
        );
    }

    function test_RevertIf_NonOwnerConfiguresRegistry() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        registry.setAssetScreening(address(usdc), "USDC", true, "Unauthorized");
    }

    function test_RevertIf_RescueActiveLiquidity() public {
        vm.prank(alice);
        vault.deposit(address(usdc), 1_000 * 1e6);

        vm.prank(owner);
        vm.expectRevert(IShariahYieldVault.CannotRescueActiveLiquidity.selector);
        vault.emergencyTokenRescue(address(usdc), 500 * 1e6, owner);
    }

    function test_RevertIf_SwapIdenticalTokens() public {
        vm.prank(alice);
        vm.expectRevert(IShariahYieldVault.IdenticalTokens.selector);
        vault.swapAndDeposit(
            address(usdc), address(usdc), 500, 100 * 1e6, 95 * 1e6, block.timestamp + 15 minutes
        );
    }

    function test_CompoundTradingFees() public {
        vm.prank(alice);
        vault.deposit(address(usdc), 1_000 * 1e6);

        liquidityManager.simulateTradingFees(address(usdc), 100 * 1e6);

        vm.expectEmit(true, false, false, true);
        emit IShariahYieldVault.TradingFeesCompounded(address(usdc), 100 * 1e6, 1_100 * 1e6);

        vm.prank(owner);
        vault.compoundTradingFees(address(usdc));
    }

    /*//////////////////////////////////////////////////////////////
                  SECURITY AUDIT REMEDIATION TESTS
    //////////////////////////////////////////////////////////////*/

    function test_RevertIf_SwapDeadlineExpired() public {
        vm.warp(1_000_000);
        uint256 expiredDeadline = block.timestamp - 1;

        swapRouter.setExchangeRate(address(paxg), address(usdc), 25_000_000);

        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(
                IShariahYieldVault.DeadlineExpired.selector, expiredDeadline, block.timestamp
            )
        );
        vault.swapAndDeposit(address(paxg), address(usdc), 500, 1e18, 2_500 * 1e6, expiredDeadline);
    }

    function test_SwapAndDeposit_ExactDeadlineSucceeds() public {
        vm.warp(1_000_000);
        uint256 exactDeadline = block.timestamp;
        swapRouter.setExchangeRate(address(paxg), address(usdc), 25_000_000);

        vm.prank(alice);
        (uint256 amountOut, uint256 shares) = vault.swapAndDeposit(
            address(paxg), address(usdc), 500, 1e18, 2_500 * 1e6, exactDeadline
        );

        assertEq(amountOut, 2_500 * 1e6);
        assertEq(shares, 2_500 * 1e6 * vault.VIRTUAL_SHARES());
    }

    function test_RevertIf_SwapSlippageExceeded() public {
        swapRouter.setExchangeRate(address(paxg), address(usdc), 25_000_000);

        vm.prank(alice);
        vm.expectRevert("Slippage exceeded");
        vault.swapAndDeposit(
            address(paxg), address(usdc), 500, 1e18, 2_600 * 1e6, block.timestamp + 15 minutes
        );
    }

    function test_VaultAssetsList_DisableRemovesAndReenableNoDuplicates() public {
        // Initially [usdc, weth] from setUp
        address[] memory list = vault.getVaultAssetsList();
        assertEq(list.length, 2);
        assertEq(list[0], address(usdc));
        assertEq(list[1], address(weth));

        // Add paxg -> [usdc, weth, paxg]
        vm.startPrank(owner);
        vault.setVaultAssetConfiguration(address(paxg), true);
        list = vault.getVaultAssetsList();
        assertEq(list.length, 3);

        // Idempotent re-enable should not duplicate
        vault.setVaultAssetConfiguration(address(paxg), true);
        assertEq(vault.getVaultAssetsList().length, 3);

        // Disable middle element (weth) -> swap-and-pop leaves [usdc, paxg]
        vault.setVaultAssetConfiguration(address(weth), false);
        assertFalse(vault.supportedVaultAssets(address(weth)));
        list = vault.getVaultAssetsList();
        assertEq(list.length, 2);
        assertEq(list[0], address(usdc));
        assertEq(list[1], address(paxg));

        // Idempotent re-disable should be safe
        vault.setVaultAssetConfiguration(address(weth), false);
        assertEq(vault.getVaultAssetsList().length, 2);

        // Disable first element (usdc) -> leaves [paxg]
        vault.setVaultAssetConfiguration(address(usdc), false);
        list = vault.getVaultAssetsList();
        assertEq(list.length, 1);
        assertEq(list[0], address(paxg));

        // Re-enable usdc & weth -> [paxg, usdc, weth], no duplicates
        vault.setVaultAssetConfiguration(address(usdc), true);
        vault.setVaultAssetConfiguration(address(weth), true);
        vm.stopPrank();

        list = vault.getVaultAssetsList();
        assertEq(list.length, 3);
        assertEq(list[0], address(paxg));
        assertEq(list[1], address(usdc));
        assertEq(list[2], address(weth));
    }

    function test_RevertIf_ConfigureNonHalalVaultAsset() public {
        vm.prank(owner);
        vm.expectRevert(
            abi.encodeWithSelector(
                IShariahYieldVault.TokenNotShariahCompliant.selector, address(haramToken)
            )
        );
        vault.setVaultAssetConfiguration(address(haramToken), true);
    }

    function test_DelistedAsset_AllowsWithdrawAndWithdrawAll_BlocksNewDeposits() public {
        vm.prank(alice);
        vault.deposit(address(usdc), 2_000 * 1e6);

        vm.prank(bob);
        vault.deposit(address(usdc), 1_000 * 1e6);

        // Owner delists USDC from vault
        vm.prank(owner);
        vault.setVaultAssetConfiguration(address(usdc), false);

        // New deposits must be blocked
        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(
                IShariahYieldVault.TokenNotShariahCompliant.selector, address(usdc)
            )
        );
        vault.deposit(address(usdc), 100 * 1e6);

        // Existing partners can still withdraw partially and completely
        vm.prank(alice);
        vault.withdraw(address(usdc), 500 * 1e6, alice);
        assertEq(vault.getPartnerBalance(alice, address(usdc)), 1_500 * 1e6);

        vm.prank(bob);
        (uint256 bobOut,) = vault.withdrawAll(address(usdc), bob);
        assertEq(bobOut, 1_000 * 1e6);
    }

    function test_RevertIf_RescueDelistedAssetWithActiveShares() public {
        vm.prank(alice);
        vault.deposit(address(usdc), 1_000 * 1e6);

        // Even after delisting USDC, active shares remain so rescue must revert
        vm.prank(owner);
        vault.setVaultAssetConfiguration(address(usdc), false);

        usdc.mint(address(vault), 200 * 1e6);

        vm.prank(owner);
        vm.expectRevert(IShariahYieldVault.CannotRescueActiveLiquidity.selector);
        vault.emergencyTokenRescue(address(usdc), 200 * 1e6, owner);

        // Once all shares are redeemed, rescue succeeds
        vm.prank(alice);
        vault.withdrawAll(address(usdc), alice);
        assertEq(vault.totalShares(address(usdc)), 0);

        vm.prank(owner);
        vault.emergencyTokenRescue(address(usdc), 200 * 1e6, owner);
        assertEq(usdc.balanceOf(owner), 200 * 1e6);
    }

    function test_MitigatesFirstDepositorShareInflation_FrontRunDonation() public {
        address attacker = address(0xDEAD);
        uint256 donation = 10_000 * 1e6;
        uint256 victimDeposit = 5_000 * 1e6;

        usdc.mint(attacker, 1 + donation);
        vm.startPrank(attacker);
        usdc.approve(address(vault), type(uint256).max);
        usdc.approve(address(liquidityManager), type(uint256).max);

        // Step 1: Attacker deposits 1 wei
        vault.deposit(address(usdc), 1);
        // Step 2: Attacker donates directly to liquidityManager to inflate share price
        liquidityManager.supplyLiquidity(address(usdc), donation);
        vm.stopPrank();

        // Step 3: Victim deposits 5,000 USDC and still receives meaningful shares
        vm.prank(alice);
        uint256 victimShares = vault.deposit(address(usdc), victimDeposit);
        assertGt(victimShares, 0);

        // Step 4: Both redeem - attacker loses capital (~50%), victim retains >99.9% of deposit
        vm.prank(attacker);
        (uint256 attackerOut,) = vault.withdrawAll(address(usdc), attacker);
        assertLt(attackerOut, 1 + donation);

        vm.prank(alice);
        (uint256 victimOut,) = vault.withdrawAll(address(usdc), alice);
        assertGt(victimOut, (victimDeposit * 999) / 1000);
    }

    function test_MitigatesPreDepositDonation_AndRevertsOnZeroShares() public {
        address attacker = address(0xDEAD);
        uint256 hugeDonation = 100_000 * 1e6;

        usdc.mint(attacker, hugeDonation);
        vm.startPrank(attacker);
        usdc.approve(address(liquidityManager), hugeDonation);
        liquidityManager.supplyLiquidity(address(usdc), hugeDonation);
        vm.stopPrank();

        // Tiny deposit (1 wei) rounds to 0 shares and reverts cleanly rather than losing funds
        vm.prank(alice);
        vm.expectRevert(IShariahYieldVault.ZeroShares.selector);
        vault.deposit(address(usdc), 1);

        // Normal deposit (1,000 USDC) succeeds without losing precision
        vm.prank(alice);
        uint256 shares = vault.deposit(address(usdc), 1_000 * 1e6);
        assertGt(shares, 0);
    }

    function test_RevertIf_UnauthorizedCallsCompound() public {
        vm.prank(alice);
        vault.deposit(address(usdc), 1_000 * 1e6);
        liquidityManager.simulateTradingFees(address(usdc), 50 * 1e6);

        vm.prank(alice);
        vm.expectRevert(
            abi.encodeWithSelector(IShariahYieldVault.UnauthorizedKeeper.selector, alice)
        );
        vault.compoundTradingFees(address(usdc));
    }

    function test_KeeperCanCompoundAndRespectsCooldown() public {
        vm.warp(1_000_000);
        vm.prank(owner);
        vault.setKeeper(charlie);
        assertEq(vault.keeper(), charlie);

        vm.prank(alice);
        vault.deposit(address(usdc), 1_000 * 1e6);

        weth.mint(alice, 10 * 1e18);
        vm.startPrank(alice);
        weth.approve(address(vault), type(uint256).max);
        vault.deposit(address(weth), 5 * 1e18);
        vm.stopPrank();

        liquidityManager.simulateTradingFees(address(usdc), 50 * 1e6);
        liquidityManager.simulateTradingFees(address(weth), 1 * 1e18);

        // First compound for USDC succeeds
        vm.prank(charlie);
        vault.compoundTradingFees(address(usdc));

        // Immediate second compound for USDC reverts due to cooldown
        uint256 nextAllowed = block.timestamp + vault.compoundCooldown();
        vm.prank(charlie);
        vm.expectRevert(
            abi.encodeWithSelector(
                IShariahYieldVault.CompoundCooldownActive.selector, address(usdc), nextAllowed
            )
        );
        vault.compoundTradingFees(address(usdc));

        // WETH has an independent per-asset cooldown and can still compound immediately
        vm.prank(charlie);
        vault.compoundTradingFees(address(weth));

        // After cooldown elapses, USDC can compound again
        vm.warp(block.timestamp + 6 hours);
        liquidityManager.simulateTradingFees(address(usdc), 25 * 1e6);
        vm.prank(charlie);
        vault.compoundTradingFees(address(usdc));
        assertEq(vault.totalAssetBalance(address(usdc)), 1_075 * 1e6);
    }

    function test_SetCompoundCooldown_AndValidation() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        vault.setCompoundCooldown(1 hours);

        uint256 maxAllowed = vault.MAX_COMPOUND_COOLDOWN();
        vm.prank(owner);
        vm.expectRevert(
            abi.encodeWithSelector(
                IShariahYieldVault.InvalidCooldown.selector, maxAllowed + 1, maxAllowed
            )
        );
        vault.setCompoundCooldown(maxAllowed + 1);

        vm.prank(owner);
        vault.setCompoundCooldown(2 hours);
        assertEq(vault.compoundCooldown(), 2 hours);
    }

    function test_SetKeeper_RevertIfZeroAddress() public {
        vm.prank(owner);
        vm.expectRevert(IShariahYieldVault.ZeroAddress.selector);
        vault.setKeeper(address(0));
    }

    function test_PartialWithdrawal_ProportionalPrincipalAndYield() public {
        uint256 depositAmount = 1_000 * 1e6;
        vm.prank(alice);
        vault.deposit(address(usdc), depositAmount);

        // Accrue 1,000 USDC yield (total balance = 2,000 USDC; 50% principal, 50% yield)
        liquidityManager.simulateTradingFees(address(usdc), 1_000 * 1e6);

        // Alice withdraws 1,000 USDC (50% of her shares)
        vm.prank(alice);
        vault.withdraw(address(usdc), 1_000 * 1e6, alice);

        // Principal should be reduced proportionally (~500 USDC remaining, ~500 USDC yield remaining)
        assertApproxEqAbs(vault.userPrincipal(address(usdc), alice), 500 * 1e6, 2);
        assertApproxEqAbs(vault.getPartnerBalance(alice, address(usdc)), 1_000 * 1e6, 2);
        assertApproxEqAbs(vault.getPartnerTradingYield(alice, address(usdc)), 500 * 1e6, 2);
    }

    function test_HalalRegistry_ValidationStatusAndNoDuplicateRegistration() public {
        assertEq(
            uint256(registry.getScreeningStatus(address(randomToken))),
            uint256(IShariahRegistry.ScreeningStatus.Unreviewed)
        );
        assertEq(
            uint256(registry.getScreeningStatus(address(usdc))),
            uint256(IShariahRegistry.ScreeningStatus.Halal)
        );
        assertEq(
            uint256(registry.getScreeningStatus(address(haramToken))),
            uint256(IShariahRegistry.ScreeningStatus.Haram)
        );

        vm.startPrank(owner);
        vm.expectRevert(HalalAssetRegistry.EmptySymbol.selector);
        registry.setAssetScreening(address(randomToken), "", true, "Fatwa Ref");

        vm.expectRevert(HalalAssetRegistry.EmptyFatwaReference.selector);
        registry.setAssetScreening(address(randomToken), "RND", true, "");

        uint256 countBefore = registry.getRegisteredAssets().length;
        // Re-screening must not push a duplicate entry into registeredAssets
        registry.setAssetScreening(address(usdc), "USDC", true, "Updated Fatwa Ref");
        assertEq(registry.getRegisteredAssets().length, countBefore);
        vm.stopPrank();
    }

    /*//////////////////////////////////////////////////////////////
                             FUZZ TESTING
    //////////////////////////////////////////////////////////////*/

    function testFuzz_DepositAndWithdraw(uint256 amount) public {
        amount = bound(amount, 1 * 1e6, 50_000 * 1e6);

        usdc.mint(alice, amount);
        vm.prank(alice);
        usdc.approve(address(vault), amount);

        vm.prank(alice);
        uint256 shares = vault.deposit(address(usdc), amount);
        assertEq(shares, amount * vault.VIRTUAL_SHARES());

        vm.prank(alice);
        (uint256 withdrawn, uint256 burned) = vault.withdrawAll(address(usdc), alice);
        assertEq(withdrawn, amount);
        assertEq(burned, shares);
        assertEq(vault.getPartnerBalance(alice, address(usdc)), 0);
    }

    function testFuzz_MultiPartnerDepositFeeAndWithdraw(
        uint256 depositA,
        uint256 depositB,
        uint256 feeAmt
    ) public {
        depositA = bound(depositA, 1 * 1e6, 100_000 * 1e6);
        depositB = bound(depositB, 1 * 1e6, 100_000 * 1e6);
        feeAmt = bound(feeAmt, 0, 50_000 * 1e6);

        usdc.mint(alice, depositA);
        usdc.mint(bob, depositB);
        usdc.mint(address(liquidityManager), feeAmt);

        vm.prank(alice);
        vault.deposit(address(usdc), depositA);

        vm.prank(bob);
        vault.deposit(address(usdc), depositB);

        if (feeAmt > 0) {
            liquidityManager.simulateTradingFees(address(usdc), feeAmt);
            vm.prank(owner);
            vault.compoundTradingFees(address(usdc));
        }

        assertEq(vault.totalAssetBalance(address(usdc)), depositA + depositB + feeAmt);

        vm.prank(alice);
        (uint256 outA,) = vault.withdrawAll(address(usdc), alice);

        vm.prank(bob);
        (uint256 outB,) = vault.withdrawAll(address(usdc), bob);

        assertLe(outA + outB, depositA + depositB + feeAmt);
        assertGe(outA, depositA);
        assertGe(outB, depositB);
    }

    function testFuzz_InflationAttackAlwaysUnprofitable(uint256 donation, uint256 victimDeposit)
        public
    {
        donation = bound(donation, 100 * 1e6, 1_000_000 * 1e6);
        victimDeposit = bound(victimDeposit, 1 * 1e6, 100_000 * 1e6);

        address attacker = address(0xDEAD);
        usdc.mint(attacker, 1 + donation);
        usdc.mint(alice, victimDeposit);

        vm.startPrank(attacker);
        usdc.approve(address(vault), type(uint256).max);
        usdc.approve(address(liquidityManager), type(uint256).max);
        vault.deposit(address(usdc), 1);
        liquidityManager.supplyLiquidity(address(usdc), donation);
        vm.stopPrank();

        uint256 expectedVictimShares = vault.convertToShares(address(usdc), victimDeposit);
        if (expectedVictimShares == 0) {
            vm.prank(alice);
            vm.expectRevert(IShariahYieldVault.ZeroShares.selector);
            vault.deposit(address(usdc), victimDeposit);
        } else {
            vm.prank(alice);
            vault.deposit(address(usdc), victimDeposit);

            vm.prank(alice);
            (uint256 victimOut,) = vault.withdrawAll(address(usdc), alice);
            assertGt(victimOut, 0);
        }

        vm.prank(attacker);
        (uint256 attackerOut,) = vault.withdrawAll(address(usdc), attacker);
        assertLt(attackerOut, 1 + donation);
    }
}
