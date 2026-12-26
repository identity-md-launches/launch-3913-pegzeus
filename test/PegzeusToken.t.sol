// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, Vm} from "forge-std/Test.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {PegzeusToken} from "../src/PegzeusToken.sol";

/// @notice Behaviour of the token itself: metadata, the single mint, transfers and allowances,
/// each with its failure paths.
contract PegzeusTokenTest is Test {
    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    uint256 constant SUPPLY = 1_000_000_000 ether;

    PegzeusToken token;
    address deployer = makeAddr("deployer");
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address carol = makeAddr("carol");

    function setUp() public {
        vm.prank(deployer);
        token = new PegzeusToken();
    }

    // ------------------------------------------------------------------ metadata and supply

    function test_metadata() public view {
        assertEq(token.name(), "Pegzeus");
        assertEq(token.symbol(), "PEGZEUS");
        assertEq(token.decimals(), 18);
    }

    function test_supplyIsOneBillionWith18Decimals() public view {
        assertEq(token.TOTAL_SUPPLY(), SUPPLY);
        assertEq(token.TOTAL_SUPPLY(), 1_000_000_000 * 10 ** uint256(token.decimals()));
        assertEq(token.totalSupply(), SUPPLY);
        assertEq(token.totalSupply(), 1_000_000_000_000_000_000_000_000_000);
    }

    function test_wholeSupplyIsMintedToTheDeployer() public view {
        assertEq(token.balanceOf(deployer), SUPPLY);
        assertEq(token.balanceOf(address(this)), 0);
        assertEq(token.balanceOf(address(token)), 0);
    }

    function test_constructorEmitsTheSingleMint() public {
        address predicted = vm.computeCreateAddress(alice, vm.getNonce(alice));
        vm.expectEmit(true, true, true, true, predicted);
        emit Transfer(address(0), alice, SUPPLY);
        vm.recordLogs();
        vm.prank(alice);
        PegzeusToken fresh = new PegzeusToken();
        // expectEmit checks that the mint occurred, but would also accept additional mints.
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 mints;
        for (uint256 i = 0; i < logs.length; i++) {
            bytes32[] memory topics = logs[i].topics;
            if (logs[i].emitter == predicted && topics.length == 3 && topics[0] == Transfer.selector && topics[1] == 0)
            {
                mints++;
            }
        }
        assertEq(mints, 1);
        assertEq(address(fresh), predicted);
        assertEq(fresh.balanceOf(alice), SUPPLY);
        assertEq(fresh.totalSupply(), SUPPLY);
    }

    function test_supplyGoesToWhoeverDeploys_notToTxOrigin() public {
        // tx.origin and msg.sender differ: the supply follows msg.sender, the deployer.
        vm.prank(bob, carol);
        PegzeusToken fresh = new PegzeusToken();
        assertEq(fresh.balanceOf(bob), SUPPLY);
        assertEq(fresh.balanceOf(carol), 0);
    }

    // ------------------------------------------------------------------ transfer

    function test_transferMovesExactlyTheAmount() public {
        vm.expectEmit(true, true, true, true, address(token));
        emit Transfer(deployer, alice, 123 ether);
        vm.prank(deployer);
        assertTrue(token.transfer(alice, 123 ether));
        assertEq(token.balanceOf(alice), 123 ether);
        assertEq(token.balanceOf(deployer), SUPPLY - 123 ether);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_transferOfTheWholeSupply() public {
        vm.prank(deployer);
        assertTrue(token.transfer(alice, SUPPLY));
        assertEq(token.balanceOf(alice), SUPPLY);
        assertEq(token.balanceOf(deployer), 0);
    }

    function test_transferOfZeroSucceeds() public {
        vm.expectEmit(address(token));
        emit Transfer(alice, bob, 0);
        vm.prank(alice);
        assertTrue(token.transfer(bob, 0));
        assertEq(token.balanceOf(alice), 0);
        assertEq(token.balanceOf(bob), 0);
    }

    function test_transferToSelfChangesNothing() public {
        vm.expectEmit(address(token));
        emit Transfer(deployer, deployer, 5 ether);
        vm.prank(deployer);
        assertTrue(token.transfer(deployer, 5 ether));
        assertEq(token.balanceOf(deployer), SUPPLY);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_transfer_revertsWhenBalanceIsShort() public {
        vm.prank(deployer);
        token.transfer(alice, 10 ether);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, alice, 10 ether, 11 ether)
        );
        vm.prank(alice);
        token.transfer(bob, 11 ether);
        assertEq(token.balanceOf(alice), 10 ether);
        assertEq(token.balanceOf(bob), 0);
    }

    function test_transfer_revertsFromAnEmptyAccount() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, bob, 0, 1));
        vm.prank(bob);
        token.transfer(alice, 1);
    }

    function test_transfer_revertsToTheZeroAddress() public {
        // No burn by transfer: the supply cannot be reduced this way.
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        vm.prank(deployer);
        token.transfer(address(0), 1 ether);
        assertEq(token.totalSupply(), SUPPLY);
        assertEq(token.balanceOf(deployer), SUPPLY);
    }

    function test_transfer_revertsAboveTheWholeSupply() public {
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, deployer, SUPPLY, SUPPLY + 1)
        );
        vm.prank(deployer);
        token.transfer(alice, SUPPLY + 1);
    }

    // ------------------------------------------------------------------ approve and transferFrom

    function test_approveSetsAndOverwritesTheAllowance() public {
        vm.expectEmit(true, true, true, true, address(token));
        emit Approval(deployer, alice, 50 ether);
        vm.prank(deployer);
        assertTrue(token.approve(alice, 50 ether));
        assertEq(token.allowance(deployer, alice), 50 ether);

        vm.prank(deployer);
        token.approve(alice, 7 ether);
        assertEq(token.allowance(deployer, alice), 7 ether);

        vm.prank(deployer);
        token.approve(alice, 0);
        assertEq(token.allowance(deployer, alice), 0);
    }

    function test_approve_revertsForTheZeroSpender() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidSpender.selector, address(0)));
        vm.prank(deployer);
        token.approve(address(0), 1 ether);
    }

    function test_transferFromSpendsTheAllowance() public {
        vm.prank(deployer);
        token.approve(alice, 50 ether);

        vm.expectEmit(true, true, true, true, address(token));
        emit Transfer(deployer, bob, 20 ether);
        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, bob, 20 ether));

        assertEq(token.balanceOf(bob), 20 ether);
        assertEq(token.balanceOf(alice), 0);
        assertEq(token.balanceOf(deployer), SUPPLY - 20 ether);
        assertEq(token.allowance(deployer, alice), 30 ether);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_transferFromLeavesAnUnlimitedAllowanceUntouched() public {
        vm.prank(deployer);
        token.approve(alice, type(uint256).max);
        vm.prank(alice);
        token.transferFrom(deployer, bob, 20 ether);
        assertEq(token.allowance(deployer, alice), type(uint256).max);
    }

    function test_transferFrom_revertsWithoutAnAllowance() public {
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, alice, 0, 1));
        vm.prank(alice);
        token.transferFrom(deployer, alice, 1);
        assertEq(token.balanceOf(deployer), SUPPLY);
    }

    function test_transferFrom_revertsAboveTheAllowance() public {
        vm.prank(deployer);
        token.approve(alice, 50 ether);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, alice, 50 ether, 50 ether + 1)
        );
        vm.prank(alice);
        token.transferFrom(deployer, bob, 50 ether + 1);
        assertEq(token.allowance(deployer, alice), 50 ether);
    }

    function test_transferFrom_revertsWhenTheOwnersBalanceIsShort() public {
        vm.prank(deployer);
        token.transfer(alice, 10 ether);
        vm.prank(alice);
        token.approve(bob, 100 ether);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, alice, 10 ether, 11 ether)
        );
        vm.prank(bob);
        token.transferFrom(alice, carol, 11 ether);
        assertEq(token.allowance(alice, bob), 100 ether);
    }

    function test_transferFrom_revertsToTheZeroAddress() public {
        vm.prank(deployer);
        token.approve(alice, 50 ether);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        vm.prank(alice);
        token.transferFrom(deployer, address(0), 1 ether);
        assertEq(token.allowance(deployer, alice), 50 ether);
        assertEq(token.balanceOf(deployer), SUPPLY);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function test_anAllowanceIsOnlyTheSpenders() public {
        vm.prank(deployer);
        token.approve(alice, 50 ether);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, bob, 0, 1 ether));
        vm.prank(bob);
        token.transferFrom(deployer, bob, 1 ether);
    }

    // ------------------------------------------------------------------ what the token does not have

    function test_tokenAcceptsNoEther() public {
        vm.deal(alice, 1 ether);
        vm.prank(alice);
        (bool ok,) = address(token).call{value: 1 ether}("");
        assertFalse(ok, "the token has no receive or fallback");
        assertEq(address(token).balance, 0);
    }

    function test_unknownSelectorsRevert() public {
        (bool ok,) = address(token).call(abi.encodeWithSignature("owner()"));
        assertFalse(ok, "the token has no owner");
        (ok,) = address(token).call(abi.encodeWithSignature("burn(uint256)", 1));
        assertFalse(ok, "the token has no burn");
    }

    // ------------------------------------------------------------------ fuzz

    function testFuzz_transferConservesBalances(address to, uint256 amount) public {
        vm.assume(to != address(0));
        amount = bound(amount, 0, SUPPLY);
        uint256 toBefore = token.balanceOf(to);

        vm.prank(deployer);
        assertTrue(token.transfer(to, amount));

        if (to == deployer) {
            assertEq(token.balanceOf(deployer), SUPPLY);
        } else {
            assertEq(token.balanceOf(to), toBefore + amount);
            assertEq(token.balanceOf(deployer), SUPPLY - amount);
        }
        assertEq(token.totalSupply(), SUPPLY);
    }

    function testFuzz_transfer_revertsAboveBalance(uint256 held, uint256 amount) public {
        held = bound(held, 0, SUPPLY - 1);
        amount = bound(amount, held + 1, type(uint256).max);
        vm.prank(deployer);
        token.transfer(alice, held);

        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, alice, held, amount));
        vm.prank(alice);
        token.transfer(bob, amount);
    }

    function testFuzz_transferFromSpendsExactly(uint256 allowed, uint256 amount) public {
        allowed = bound(allowed, 0, type(uint256).max - 1);
        amount = bound(amount, 0, allowed < SUPPLY ? allowed : SUPPLY);
        vm.prank(deployer);
        token.approve(alice, allowed);

        vm.prank(alice);
        assertTrue(token.transferFrom(deployer, bob, amount));

        assertEq(token.balanceOf(bob), amount);
        assertEq(token.balanceOf(deployer), SUPPLY - amount);
        assertEq(token.allowance(deployer, alice), allowed - amount);
        assertEq(token.totalSupply(), SUPPLY);
    }

    function testFuzz_transferFrom_revertsAboveAllowance(uint256 allowed, uint256 amount) public {
        allowed = bound(allowed, 0, SUPPLY - 1);
        amount = bound(amount, allowed + 1, SUPPLY);
        vm.prank(deployer);
        token.approve(alice, allowed);

        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, alice, allowed, amount)
        );
        vm.prank(alice);
        token.transferFrom(deployer, bob, amount);
    }
}
