// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {PegzeusToken} from "../src/PegzeusToken.sol";

/// @notice Stands in for the launch factory: deploys the token's creation code with CREATE2, holds
/// the supply it is minted, and pays it out with plain transfers. It is a local model of the launch,
/// not the factory itself.
contract FactoryStandIn {
    function deploy(bytes memory code, bytes32 salt) external returns (address deployed) {
        assembly ("memory-safe") {
            deployed := create2(0, add(code, 32), mload(code), salt)
        }
        require(deployed != address(0) && deployed.code.length > 0, "constructor failed");
    }

    function move(PegzeusToken token, address to, uint256 amount) external returns (bool) {
        return token.transfer(to, amount);
    }
}

/// @notice What a launch through a factory needs of the token: the whole supply minted to the
/// factory, launch flows that arrive whole, a supply nobody can grow, balances nobody else can move
/// or freeze, and runtime code with no DELEGATECALL, CALLCODE or SELFDESTRUCT.
contract PegzeusLaunchFloorTest is Test {
    uint256 constant SUPPLY = 1_000_000_000 ether;
    uint256 constant SWARM_BPS = 1_000;
    uint256 constant POOL_BPS = 8_000;

    FactoryStandIn factory;
    PegzeusToken token;

    address distributor = makeAddr("distributor");
    address claimant = makeAddr("claimant");
    address pool = makeAddr("pool");
    address requester = makeAddr("requester");
    address holder = makeAddr("holder");
    address other = makeAddr("other");
    address attacker = makeAddr("attacker");

    function setUp() public {
        factory = new FactoryStandIn();
        token = PegzeusToken(factory.deploy(type(PegzeusToken).creationCode, bytes32(uint256(1))));
    }

    function test_creationCodeTakesNoConstructorArguments() public {
        // The bare creation code deploys: nothing is appended to it, so the manifest's constructorArgs are empty.
        address again = factory.deploy(type(PegzeusToken).creationCode, bytes32(uint256(2)));
        assertEq(PegzeusToken(again).totalSupply(), SUPPLY);
        assertEq(again.codehash, address(token).codehash);
    }

    function test_mintsTheWholeSupplyToTheFactory() public view {
        assertEq(token.totalSupply(), SUPPLY);
        assertEq(token.balanceOf(address(factory)), SUPPLY);
        assertEq(token.balanceOf(address(this)), 0, "nothing goes to the caller of the factory");
        assertEq(token.decimals(), 18);
    }

    function test_launchFlowsArriveWholeAndConserveTheSupply() public {
        uint256 swarm = (SUPPLY * SWARM_BPS) / 10_000;
        uint256 seed = (SUPPLY * POOL_BPS) / 10_000;
        uint256 remainder = SUPPLY - swarm - seed;

        assertTrue(factory.move(token, distributor, swarm));
        assertTrue(factory.move(token, pool, seed));
        assertTrue(factory.move(token, requester, remainder));

        assertEq(token.balanceOf(distributor), swarm, "the swarm's share arrived short");
        assertEq(token.balanceOf(pool), seed, "the seed arrived short");
        assertEq(token.balanceOf(requester), remainder, "the remainder arrived short");
        assertEq(token.balanceOf(address(factory)), 0, "the factory kept something");

        // A claim leaves the distributor whole, and a pool pays a buyer whole.
        vm.prank(distributor);
        assertTrue(token.transfer(claimant, swarm));
        assertEq(token.balanceOf(claimant), swarm, "a claim arrived short");
        assertEq(token.balanceOf(distributor), 0);

        vm.prank(pool);
        assertTrue(token.transfer(other, 1_000 ether));
        assertEq(token.balanceOf(other), 1_000 ether, "a buy arrived short");
        vm.prank(other);
        assertTrue(token.transfer(pool, 1_000 ether));
        assertEq(token.balanceOf(pool), seed, "a sell arrived short");

        assertEq(token.totalSupply(), SUPPLY, "the launch flows changed the supply");
    }

    function test_noAdminCallIncreasesTheSupply() public {
        string[12] memory signatures = [
            "mint(address,uint256)",
            "mint(uint256)",
            "mint()",
            "issue(uint256)",
            "setOwner(address)",
            "transferOwnership(address)",
            "upgradeTo(address)",
            "upgradeToAndCall(address,bytes)",
            "initialize(address)",
            "unpause()",
            "setMinter(address)",
            "rebase(uint256)"
        ];
        for (uint256 i = 0; i < signatures.length; i++) {
            bytes memory data = abi.encodeWithSignature(signatures[i], attacker, type(uint128).max);

            vm.prank(attacker);
            (bool ok,) = address(token).call(data);
            assertFalse(ok, signatures[i]);

            // Not even the deployer, the address a token would most plausibly trust.
            vm.prank(address(factory));
            (ok,) = address(token).call(data);
            assertFalse(ok, signatures[i]);

            assertEq(token.totalSupply(), SUPPLY, signatures[i]);
            assertEq(token.balanceOf(attacker), 0, signatures[i]);
            assertEq(token.balanceOf(address(factory)), SUPPLY, signatures[i]);
        }
    }

    function test_noPrivilegedHandMovesOrFreezesAHolder() public {
        factory.move(token, holder, SUPPLY / 1_000);
        uint256 held = token.balanceOf(holder);
        assertEq(held, SUPPLY / 1_000);

        string[12] memory signatures = [
            "pause()",
            "blacklist(address)",
            "blocklist(address)",
            "freeze(address)",
            "freezeAccount(address)",
            "setBlacklist(address,bool)",
            "setBlocked(address,bool)",
            "lock(address)",
            "disableTransfers()",
            "setTransfersEnabled(bool)",
            "burnFrom(address,uint256)",
            "seize(address)"
        ];
        for (uint256 i = 0; i < signatures.length; i++) {
            vm.prank(address(factory));
            (bool ok,) = address(token).call(abi.encodeWithSignature(signatures[i], holder, true));
            assertFalse(ok, signatures[i]);
        }

        // The deployer has no allowance it was not given.
        vm.prank(address(factory));
        (bool moved,) =
            address(token).call(abi.encodeWithSelector(token.transferFrom.selector, holder, address(factory), 1));
        assertFalse(moved, "the deployer moved a holder's balance");
        assertEq(token.balanceOf(holder), held);

        vm.prank(holder);
        assertTrue(token.transfer(other, held / 2));
        assertEq(token.balanceOf(other), held / 2);
        assertEq(token.balanceOf(holder), held - held / 2);
    }

    /// @dev Walks the instructions execution can reach: from the start or a JUMPDEST up to the next
    /// instruction that ends a block. PUSH data is skipped, and the bytes after a terminator are data
    /// until the next JUMPDEST.
    function test_runtimeCodeHasNoDelegatecallCallcodeOrSelfdestruct() public view {
        bytes memory runtime = address(token).code;
        assertGt(runtime.length, 0);
        assertLe(runtime.length, 24_576, "runtime exceeds EIP-170");
        bool reachable = true;
        for (uint256 i = 0; i < runtime.length; i++) {
            uint8 op = uint8(runtime[i]);
            if (op == 0x5B) reachable = true;
            if (op >= 0x60 && op <= 0x7F) {
                i += op - 0x5F;
                continue;
            }
            if (reachable) {
                assertTrue(op != 0xF4, "DELEGATECALL");
                assertTrue(op != 0xF2, "CALLCODE");
                assertTrue(op != 0xFF, "SELFDESTRUCT");
                // Stronger than the launch asks: the token calls and creates nothing at all.
                assertTrue(op != 0xF1, "CALL");
                assertTrue(op != 0xFA, "STATICCALL");
                assertTrue(op != 0xF0, "CREATE");
                assertTrue(op != 0xF5, "CREATE2");
            }
            if (op == 0x00 || op == 0x56 || op == 0xF3 || op == 0xFD || op == 0xFE || op == 0xFF) reachable = false;
        }
    }
}
