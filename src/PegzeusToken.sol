// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title Pegzeus (PEGZEUS)
/// @notice A fixed-supply ERC-20. The whole supply of 1,000,000,000 PEGZEUS (18 decimals) is minted
/// once, in the constructor, to the address that deploys the contract.
/// @dev There is deliberately nothing else here:
/// - no owner, no roles and no privileged function of any kind;
/// - no mint after construction and no burn, so `totalSupply()` equals `TOTAL_SUPPLY` forever;
/// - no pause, blocklist, fee, tax or transfer hook, so every transfer moves exactly the amount asked;
/// - no proxy, no `delegatecall`, no `selfdestruct` and no external call.
/// The constructor takes no arguments, so the deployer is the only deployment parameter: whoever
/// deploys receives the supply. On the IMD launch that is the launch factory, which pays all of it out.
contract PegzeusToken is ERC20 {
    /// @notice The entire supply, in base units: 1,000,000,000 tokens with 18 decimals.
    uint256 public constant TOTAL_SUPPLY = 1_000_000_000 * 10 ** 18;

    /// @notice Mints `TOTAL_SUPPLY` to the deployer (`msg.sender`). This is the only mint there is.
    constructor() ERC20("Pegzeus", "PEGZEUS") {
        _mint(msg.sender, TOTAL_SUPPLY);
    }
}
