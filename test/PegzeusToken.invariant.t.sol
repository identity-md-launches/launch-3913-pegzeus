// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {PegzeusToken} from "../src/PegzeusToken.sol";

/// @notice Drives transfers, approvals and transferFroms between a closed set of holders, with
/// amounts both within and beyond what the caller may move.
contract PegzeusHandler is Test {
    PegzeusToken public immutable token;
    address[] public actors;
    uint256 public calls;
    uint256 public refused;

    // Account for requested movements independently of the token's reported balances.
    mapping(address => uint256) public received;
    mapping(address => uint256) public sent;
    mapping(address => mapping(address => uint256)) public expectedAllowance;
    address private lastOwner;
    address private lastSpender;

    constructor(PegzeusToken token_, address[] memory actors_, uint256[] memory openingBalances) {
        token = token_;
        actors = actors_;
        for (uint256 i = 0; i < actors_.length; i++) {
            received[actors_[i]] = openingBalances[i];
        }
    }

    function actorCount() external view returns (uint256) {
        return actors.length;
    }

    function _expectedBalance(address holder) private view returns (uint256) {
        return received[holder] - sent[holder];
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 amount) external {
        address from = actors[fromSeed % actors.length];
        address to = actors[toSeed % actors.length];
        uint256 balance = _expectedBalance(from);
        // Up to twice the balance, so about half the calls ask for more than is held.
        amount = bound(amount, 0, balance * 2 + 1);
        calls++;
        vm.prank(from);
        try token.transfer(to, amount) returns (bool ok) {
            require(ok, "transfer returned false");
            require(amount <= balance, "transfer exceeded balance");
            sent[from] += amount;
            received[to] += amount;
        } catch (bytes memory reason) {
            refused++;
            require(amount > balance, "a transfer within balance was refused");
            assertEq(
                reason, abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, from, balance, amount)
            );
        }
    }

    function approve(uint256 ownerSeed, uint256 spenderSeed, uint256 amount) external {
        address owner = actors[ownerSeed % actors.length];
        address spender = actors[spenderSeed % actors.length];
        calls++;
        vm.prank(owner);
        require(token.approve(spender, amount), "approve returned false");
        expectedAllowance[owner][spender] = amount;
        lastOwner = owner;
        lastSpender = spender;
    }

    function transferFrom(uint256 spenderSeed, uint256 fromSeed, uint256 toSeed, uint256 amount) external {
        address spender = actors[spenderSeed % actors.length];
        address from = actors[fromSeed % actors.length];
        address to = actors[toSeed % actors.length];
        _transferFrom(spender, from, to, bound(amount, 0, _expectedBalance(from) * 2 + 1));
    }

    // Revisit a known pair even after intervening transfers or a prior spend.
    function spendLatestApproval(uint256 toSeed, bool exceed) external {
        uint256 balance = _expectedBalance(lastOwner);
        uint256 allowed = expectedAllowance[lastOwner][lastSpender];
        uint256 limit = balance < allowed ? balance : allowed;
        _transferFrom(lastSpender, lastOwner, actors[toSeed % actors.length], exceed ? limit + 1 : limit);
    }

    function _transferFrom(address spender, address from, address to, uint256 amount) private {
        uint256 balance = _expectedBalance(from);
        uint256 allowed = expectedAllowance[from][spender];
        calls++;
        vm.prank(spender);
        try token.transferFrom(from, to, amount) returns (bool ok) {
            require(ok, "transferFrom returned false");
            require(amount <= balance && amount <= allowed, "transferFrom moved more than it may");
            sent[from] += amount;
            received[to] += amount;
            if (allowed != type(uint256).max) expectedAllowance[from][spender] = allowed - amount;
        } catch (bytes memory reason) {
            refused++;
            require(amount > balance || amount > allowed, "a permitted transferFrom was refused");
            if (amount > allowed) {
                assertEq(
                    reason,
                    abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, allowed, amount)
                );
            } else {
                assertEq(
                    reason,
                    abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, from, balance, amount)
                );
            }
        }
    }
}

/// forge-config: default.invariant.runs = 256
contract PegzeusTokenInvariantTest is Test {
    uint256 constant SUPPLY = 1_000_000_000 ether;

    PegzeusToken token;
    PegzeusHandler handler;
    address[] actors;

    function setUp() public {
        token = new PegzeusToken();
        for (uint256 i = 0; i < 5; i++) {
            actors.push(address(uint160(0xA11CE00 + i)));
        }
        // Spread the supply unevenly over the holders; the last one starts with nothing.
        uint256[] memory openingBalances = new uint256[](actors.length);
        openingBalances[0] = SUPPLY / 2;
        openingBalances[1] = SUPPLY / 4;
        openingBalances[2] = SUPPLY / 8;
        openingBalances[3] = SUPPLY - openingBalances[0] - openingBalances[1] - openingBalances[2];
        for (uint256 i = 0; i < actors.length; i++) {
            assertTrue(token.transfer(actors[i], openingBalances[i]));
        }
        handler = new PegzeusHandler(token, actors, openingBalances);
        handler.approve(0, 1, type(uint256).max);
        handler.approve(1, 2, SUPPLY / 8);
        targetContract(address(handler));
    }

    /// @dev Nothing mints and nothing burns.
    function invariant_totalSupplyNeverChanges() public view {
        assertEq(token.totalSupply(), SUPPLY);
        assertEq(token.totalSupply(), token.TOTAL_SUPPLY());
    }

    /// @dev Every token is in a holder's balance: no transfer loses, taxes or creates any.
    function invariant_balancesSumToTheSupply() public view {
        uint256 sum;
        for (uint256 i = 0; i < actors.length; i++) {
            sum += token.balanceOf(actors[i]);
        }
        assertEq(sum, SUPPLY);
        assertEq(token.balanceOf(address(0)), 0);
        assertEq(token.balanceOf(address(token)), 0);
        assertEq(token.balanceOf(address(handler)), 0);
        assertEq(token.balanceOf(address(this)), 0);
    }

    /// @dev A transfer to the wrong holder could still conserve the total supply.
    function invariant_eachHolderAccountsForEveryTransfer() public view {
        for (uint256 i = 0; i < actors.length; i++) {
            address holder = actors[i];
            assertEq(token.balanceOf(holder) + handler.sent(holder), handler.received(holder));
        }
    }

    /// @dev Check unrelated pairs too, including self-approvals and pairs that never approved.
    function invariant_allowancesMatchApprovalsAndSpending() public view {
        for (uint256 i = 0; i < actors.length; i++) {
            address owner = actors[i];
            for (uint256 j = 0; j < actors.length; j++) {
                address spender = actors[j];
                assertEq(token.allowance(owner, spender), handler.expectedAllowance(owner, spender));
            }
        }
    }

    /// @dev Every holder must still be able to move their full balance after any sequence.
    function afterInvariant() public {
        for (uint256 i = 0; i < actors.length; i++) {
            uint256 next = (i + 1) % actors.length;
            handler.transfer(i, next, token.balanceOf(actors[i]));
            assertEq(token.balanceOf(actors[i]), 0);
        }
        assertEq(token.balanceOf(actors[0]), SUPPLY);
        invariant_totalSupplyNeverChanges();
        invariant_eachHolderAccountsForEveryTransfer();
        invariant_allowancesMatchApprovalsAndSpending();
    }
}
