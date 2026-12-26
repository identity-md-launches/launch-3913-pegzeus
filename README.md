# Pegzeus (PEGZEUS)

A fixed-supply ERC-20 token.

| | |
| --- | --- |
| Name | `Pegzeus` |
| Symbol | `PEGZEUS` |
| Decimals | `18` |
| Total supply | 1,000,000,000 PEGZEUS = `1000000000000000000000000000` base units |
| Minting | Once, in the constructor, all of it to the deployer (`msg.sender`) |
| Solidity contract | `PegzeusToken` in `src/PegzeusToken.sol` |
| Constructor arguments | none |

## What the contract does

`PegzeusToken` is OpenZeppelin's `ERC20` (v5.4.0) with one line of its own: the constructor mints
`TOTAL_SUPPLY` to whoever deploys it. It has the standard ERC-20 interface (`transfer`, `approve`,
`transferFrom`, `balanceOf`, `allowance`, `totalSupply`, `name`, `symbol`, `decimals`) and one extra
constant, `TOTAL_SUPPLY`.

What it deliberately does not have:

- **No owner, role or admin.** There is no privileged function, so there is nobody to trust and
  nothing to hand over, renounce or configure.
- **No mint after construction and no burn.** `totalSupply()` is `TOTAL_SUPPLY` forever. A transfer to
  the zero address reverts, so the supply cannot shrink that way either.
- **No fee, tax, reflection, rebase, pause, blocklist or transfer limit.** Every transfer moves exactly
  the amount asked, to and from every address, including the launch factory, the distributor and the
  pool manager. Nothing needs to be exempted because nothing is charged.
- **No proxy, upgrade path, `delegatecall`, `selfdestruct`, external call or library link.** The
  runtime code contains no `CALL`, `STATICCALL`, `DELEGATECALL`, `CALLCODE`, `CREATE`, `CREATE2` or
  `SELFDESTRUCT` (a test walks the bytecode and checks this).
- **No `permit` (EIP-2612)** and no payable function: the token refuses ether.

## Assumptions

- The brief asks for the supply "minted once to the deployer in the constructor". The deployer is taken
  to be `msg.sender` of the deployment, never `tx.origin`. When the token is deployed by a factory
  contract, the factory receives the supply and is responsible for paying it out.
- The brief asks for no transfer rules, burns, taxes, governance or admin powers, so none were added.
- "1,000,000,000 with 18 decimals" is read as one billion whole tokens, i.e. `1_000_000_000 * 10**18`
  base units.
- The token name and symbol are fixed in the bytecode and cannot be changed.

## Deployment parameters

The contract has no constructor arguments and no settings. The only thing a deployment decides is
**who deploys**, because that address receives the entire supply.

Build settings, pinned in `foundry.toml`:

| Setting | Value |
| --- | --- |
| `solc` | `0.8.26` |
| `evm_version` | `cancun` |
| `optimizer` / `optimizer_runs` | `true` / `200` |
| `bytecode_hash` | `none` (so the deployed bytes are reproducible) |

### Launch values

This token is built for an IMD custom-token launch on Ethereum (chain id 1). IMD's deployer performs
the launch through its factory after this work is accepted; nothing in this repository deploys,
broadcasts or signs. The values below are the ones the brief and the launch fix. They are recorded
here for the manifest step, which writes `launch.json` itself. That file is intentionally not in this
repository.

| Manifest field | Value |
| --- | --- |
| `kind` | `custom_token` |
| `token.contract` | `PegzeusToken` |
| `token.name` | `Pegzeus` |
| `token.symbol` | `PEGZEUS` |
| `token.decimals` | `18` |
| `token.constructorArgs` | `[]` |
| `token.totalSupply` | `1000000000000000000000000000` |
| `contracts` | `[]` (no application contracts) |
| `pool.pairedCurrency` | `0xd34a99bc0f67ae1bbd63c660e6d0b0dd03e263b7` (IMD, 18 decimals) |
| `pool.fee` | `12500` (1.25%) |
| `pool.tickSpacing` | `60` |
| `pool.initialPrice` | `79228162514264337593543950336` |
| `economics.poolBps` | `8000` |
| `economics.initialMarketCapWei` | `10300000000000000000000` (10,300 IMD) |
| `economics.remainderTo` | `0xb978a2ebea607db5544e7243d629eabc08a860e2` |

On that launch the factory is the deployer, so it receives the whole supply and pays all of it out:
10% to the launch's MerkleDistributor for the swarm, 80% to seed the pool, and the remaining 10% to
`economics.remainderTo`. The token takes no part in that split and holds no allocation itself.

## Operational responsibilities

### After launch

Nothing. There is no setting to configure, no owner to transfer and no key that controls the token.

### Deployer

- The deployer holds 100% of the supply from the moment of deployment and is solely responsible for
  distributing it. In the IMD launch that is the factory, in the launch transaction.
- A deployment outside the IMD launch (for example `forge create src/PegzeusToken.sol:PegzeusToken`)
  mints the supply to the account that sends the transaction. Deploy from the wallet that should hold
  the supply, or transfer it on immediately.

### Holders and integrators

- Tokens sent to the token contract's own address, or to any address without a key, are lost. There is
  no admin and therefore no rescue function.
- `approve` has the usual ERC-20 allowance race: changing a non-zero allowance to another non-zero
  value lets the spender use both if they front-run. Set the allowance to zero first, or approve only
  what is about to be spent.
- An allowance of `type(uint256).max` is treated as unlimited and is not reduced by `transferFrom`.
- Failures revert with OpenZeppelin's ERC-6093 custom errors (`ERC20InsufficientBalance`,
  `ERC20InsufficientAllowance`, `ERC20InvalidReceiver`, `ERC20InvalidSpender`); successful calls return
  `true`.

## Tests

```sh
forge build
forge test
forge fmt --check
```

| File | What it covers |
| --- | --- |
| `test/PegzeusToken.t.sol` | Name, symbol, decimals and supply; the single mint to the deployer (and not to `tx.origin`) and its event; `transfer`, `approve` and `transferFrom` succeeding with exact balances, allowances and events; every failure path (short balance, empty account, zero receiver, zero spender, missing or short allowance, someone else's allowance, ether sent to the token, unknown selectors); fuzz tests for conservation and for both revert conditions. |
| `test/PegzeusLaunchFloor.t.sol` | A local stand-in for a factory deploys the bare creation code with CREATE2 and receives the whole supply; the 10% / 80% / 10% launch flows, a claim, a buy and a sell each arrive whole and leave the supply unchanged; no mint, ownership, upgrade or initializer call changes the supply, from a stranger or from the deployer; no pause, blocklist, freeze, seize or `burnFrom` call exists and the deployer cannot move a holder's balance; the runtime bytecode has none of the opcodes listed above and fits EIP-170. |
| `test/PegzeusToken.invariant.t.sol` | Under random sequences of transfers, approvals and `transferFrom`s among five holders (including amounts above balance and allowance): the total supply never changes, balances always sum to it, and a call is refused only when it exceeds the balance or the allowance. |

The tests read no environment variables, use no fork, FFI or filesystem access, and do not depend on
order.

The stand-in factory is a local model. It is not IMD's factory, and these tests do not run a real
Uniswap v4 pool; the launch's own protected checks do that against the built bytecode.

## Security notes

- Passing tests are not an audit. The contract adds one constructor to an unmodified, widely used
  OpenZeppelin implementation, which keeps the surface to review small, but no independent review has
  been done as part of this work.
- Only `forge build`, `forge test` and `forge fmt --check` were run here. Slither and other static
  analysers were not.
- Explorer verification of the deployed contract belongs to whoever deploys it.

## Dependencies

Vendored as ordinary files under `lib/` (no submodules, no network needed to build). Versions and
upstream commits are listed in `lib/README.md`.

- OpenZeppelin Contracts v5.4.0: the five files `ERC20` needs (MIT).
- forge-std v1.9.7: tests only (MIT / Apache-2.0).

## Licence

MIT.
