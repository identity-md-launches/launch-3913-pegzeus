// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {PegzeusToken} from "../src/PegzeusToken.sol";

/// @notice Drives transfers, approvals and transferFroms between a closed set of holders, with
/// amounts both within and beyond what the caller may move.
contract PegzeusHandler is Test {
    PegzeusToken public immutable token;
    address[] public actors;
    uint256 public calls;
    uint256 public refused;

    constructor(PegzeusToken token_, address[] memory actors_) {
        token = token_;
        actors = actors_;
    }

    function actorCount() external view returns (uint256) {
        return actors.length;
    }

    function transfer(uint256 fromSeed, uint256 toSeed, uint256 amount) external {
        address from = actors[fromSeed % actors.length];
        address to = actors[toSeed % actors.length];
        // Up to twice the balance, so about half the calls ask for more than is held.
        amount = bound(amount, 0, token.balanceOf(from) * 2 + 1);
        calls++;
        vm.prank(from);
        try token.transfer(to, amount) returns (bool ok) {
            require(ok, "transfer returned false");
            require(amount <= token.balanceOf(to) || from == to, "transfer delivered short");
        } catch {
            refused++;
            require(amount > token.balanceOf(from), "a transfer within balance was refused");
        }
    }

    function approve(uint256 ownerSeed, uint256 spenderSeed, uint256 amount) external {
        address owner = actors[ownerSeed % actors.length];
        address spender = actors[spenderSeed % actors.length];
        calls++;
        vm.prank(owner);
        require(token.approve(spender, amount), "approve returned false");
    }

    function transferFrom(uint256 spenderSeed, uint256 fromSeed, uint256 toSeed, uint256 amount) external {
        address spender = actors[spenderSeed % actors.length];
        address from = actors[fromSeed % actors.length];
        address to = actors[toSeed % actors.length];
        uint256 balance = token.balanceOf(from);
        uint256 allowed = token.allowance(from, spender);
        amount = bound(amount, 0, balance * 2 + 1);
        calls++;
        vm.prank(spender);
        try token.transferFrom(from, to, amount) returns (bool ok) {
            require(ok, "transferFrom returned false");
            require(amount <= balance && amount <= allowed, "transferFrom moved more than it may");
        } catch {
            refused++;
            require(amount > balance || amount > allowed, "a permitted transferFrom was refused");
        }
    }
}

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
        handler = new PegzeusHandler(token, actors);
        // Spread the supply unevenly over the holders; the last one starts with nothing.
        token.transfer(actors[0], SUPPLY / 2);
        token.transfer(actors[1], SUPPLY / 4);
        token.transfer(actors[2], SUPPLY / 8);
        token.transfer(actors[3], SUPPLY - SUPPLY / 2 - SUPPLY / 4 - SUPPLY / 8);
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
        assertEq(token.balanceOf(address(token)), 0);
        assertEq(token.balanceOf(address(handler)), 0);
        assertEq(token.balanceOf(address(this)), 0);
    }
}
