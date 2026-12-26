// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {PegzeusToken} from "../src/PegzeusToken.sol";
import {WalletGas} from "./WalletGas.sol";

/// @notice ERC-20 boundaries and sequences in which the balance and the approval change independently.
/// forge-config: default.fuzz.runs = 1000
contract PegzeusTokenEdgesTest is WalletGas {
    uint256 constant SUPPLY = 1_000_000_000 ether;
    uint256 constant MAX = type(uint256).max;

    PegzeusToken token;
    address holder = makeAddr("holder");
    address spender = makeAddr("spender");
    address recipient = makeAddr("recipient");

    function setUp() public {
        token = new PegzeusToken();
    }

    function test_constructorRejectsZeroMintRecipient() public {
        // Simulate the otherwise unreachable zero deployer to exercise the mint guard.
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        vm.prank(address(0));
        new PegzeusToken();
    }

    function test_tokenOperationsAtWalletGas() public {
        assertTrue(token.transfer(holder, 2 ether));
        assertSameAtWalletGas(holder, address(token), abi.encodeCall(token.transfer, (recipient, 1 ether)));
        assertSameAtWalletGas(holder, address(token), abi.encodeCall(token.approve, (spender, 2 ether)));

        // The helper restores the original state, so explicitly grant the allowance for transferFrom.
        vm.prank(holder);
        assertTrue(token.approve(spender, 2 ether));
        assertSameAtWalletGas(spender, address(token), abi.encodeCall(token.transferFrom, (holder, recipient, 1 ether)));
    }

    function test_zeroTransferFromEmitsEvenWithoutBalanceOrApproval() public {
        vm.expectEmit(address(token));
        emit IERC20.Transfer(holder, recipient, 0);
        vm.prank(spender);
        assertTrue(token.transferFrom(holder, recipient, 0));

        assertEq(token.balanceOf(holder), 0);
        assertEq(token.balanceOf(recipient), 0);
        assertEq(token.allowance(holder, spender), 0);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_zeroValueStillRequiresValidAddresses() public {
        bytes memory invalidReceiver = abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0));
        vm.expectRevert(invalidReceiver);
        token.transfer(address(0), 0);

        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSpender.selector, address(0)));
        token.approve(address(0), 0);

        vm.expectRevert(invalidReceiver);
        vm.prank(spender);
        token.transferFrom(holder, address(0), 0);

        // Even a zero spend goes through the finite allowance update, which rejects a zero owner.
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidApprover.selector, address(0)));
        vm.prank(spender);
        token.transferFrom(address(0), recipient, 0);
        assertEq(token.balanceOf(address(0)), 0);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_zeroSenderCannotMintByTransferOrCreateAnApproval() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSender.selector, address(0)));
        vm.prank(address(0));
        token.transfer(recipient, 1);

        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidApprover.selector, address(0)));
        vm.prank(address(0));
        token.approve(spender, MAX);

        assertEq(token.allowance(address(0), spender), 0);
        assertEq(token.balanceOf(recipient), 0);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_delegatedSelfTransferRequiresBalanceAndConsumesAllowance() public {
        assertTrue(token.transfer(holder, 1));
        vm.prank(holder);
        assertTrue(token.approve(spender, 2));

        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, holder, 1, 2));
        vm.prank(spender);
        token.transferFrom(holder, holder, 2);
        assertEq(token.allowance(holder, spender), 2);

        vm.expectEmit(address(token));
        emit IERC20.Transfer(holder, holder, 1);
        vm.prank(spender);
        assertTrue(token.transferFrom(holder, holder, 1));
        assertEq(token.balanceOf(holder), 1);
        assertEq(token.balanceOf(spender), 0);
        assertEq(token.allowance(holder, spender), 1);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_ownerCallingTransferFromMustUseItsOwnAllowance() public {
        assertTrue(token.approve(spender, MAX));
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, address(this), 0, 1));
        token.transferFrom(address(this), recipient, 1);

        assertTrue(token.approve(address(this), 1));
        assertTrue(token.transferFrom(address(this), recipient, 1));
        assertEq(token.allowance(address(this), address(this)), 0);
        assertEq(token.allowance(address(this), spender), MAX);
        assertEq(token.balanceOf(recipient), 1);
        assertEq(token.balanceOf(address(this)), SUPPLY - 1);
    }

    function test_unlimitedApprovalCannotOverdrawAndCanBeRevoked() public {
        assertTrue(token.approve(spender, MAX));
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, address(this), SUPPLY, MAX)
        );
        vm.prank(spender);
        token.transferFrom(address(this), recipient, MAX);
        assertEq(token.allowance(address(this), spender), MAX);

        vm.prank(spender);
        assertTrue(token.transferFrom(address(this), recipient, 1));
        assertEq(token.allowance(address(this), spender), MAX);

        vm.expectEmit(address(token));
        emit IERC20.Approval(address(this), spender, 0);
        assertTrue(token.approve(spender, 0));
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, 0, 1));
        vm.prank(spender);
        token.transferFrom(address(this), recipient, 1);
        assertEq(token.allowance(address(this), spender), 0);
        assertEq(token.balanceOf(address(this)), SUPPLY - 1);
        assertEq(token.balanceOf(recipient), 1);
    }

    function test_oneBelowMaximumIsFiniteEvenWhenMovingTheWholeSupply() public {
        assertTrue(token.approve(spender, MAX - 1));
        vm.prank(spender);
        assertTrue(token.transferFrom(address(this), spender, SUPPLY));
        assertEq(token.allowance(address(this), spender), MAX - 1 - SUPPLY);
        assertEq(token.balanceOf(address(this)), 0);
        assertEq(token.balanceOf(spender), SUPPLY);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function testFuzz_failedSpendCanBeRetriedAfterExactTopUp(uint256 held, uint256 requested) public {
        held = bound(held, 0, SUPPLY - 1);
        requested = bound(requested, held + 1, SUPPLY);
        assertTrue(token.transfer(holder, held));
        vm.prank(holder);
        assertTrue(token.approve(spender, requested));

        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, holder, held, requested));
        vm.prank(spender);
        token.transferFrom(holder, recipient, requested);
        assertEq(token.allowance(holder, spender), requested);
        assertEq(token.balanceOf(holder), held);
        assertEq(token.balanceOf(recipient), 0);

        assertTrue(token.transfer(holder, requested - held));
        vm.prank(spender);
        assertTrue(token.transferFrom(holder, recipient, requested));
        assertEq(token.allowance(holder, spender), 0);
        assertEq(token.balanceOf(holder), 0);
        assertEq(token.balanceOf(recipient), requested);
        assertEq(token.balanceOf(address(this)), SUPPLY - requested);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function testFuzz_returningSplitPaymentsDoesNotRestoreAllowance(uint256 approved, uint256 first) public {
        approved = bound(approved, 2, SUPPLY);
        first = bound(first, 1, approved - 1);
        uint256 second = approved - first;
        assertTrue(token.approve(spender, approved));

        vm.startPrank(spender);
        assertTrue(token.transferFrom(address(this), holder, first));
        assertEq(token.allowance(address(this), spender), second);
        assertTrue(token.transferFrom(address(this), recipient, second));
        vm.stopPrank();
        assertEq(token.balanceOf(holder), first);
        assertEq(token.balanceOf(recipient), second);
        assertEq(token.balanceOf(address(this)), SUPPLY - approved);
        assertEq(token.allowance(address(this), spender), 0);

        vm.prank(holder);
        assertTrue(token.transfer(address(this), first));
        vm.prank(recipient);
        assertTrue(token.transfer(address(this), second));

        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, 0, 1));
        vm.prank(spender);
        token.transferFrom(address(this), spender, 1);
        assertEq(token.allowance(address(this), spender), 0);
        assertEq(token.balanceOf(address(this)), SUPPLY);
        assertEq(token.balanceOf(holder), 0);
        assertEq(token.balanceOf(recipient), 0);
        assertEq(token.balanceOf(spender), 0);
        assertEq(token.totalSupply(), SUPPLY);
    }
}
