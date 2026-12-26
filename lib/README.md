# Vendored dependencies

Both libraries are committed as ordinary files (no git submodules), so the project builds with no
network access. Nothing here was modified after copying.

| Library | Version | Upstream commit | What is vendored |
| --- | --- | --- | --- |
| [forge-std](https://github.com/foundry-rs/forge-std) | v1.9.7 | `77041d2ce690e692d6e03cc812b57d1ddaa4d505` | `src/`, licences, `package.json`. Used by tests only. |
| [OpenZeppelin Contracts](https://github.com/OpenZeppelin/openzeppelin-contracts) | v5.4.0 | `c64a1edb67b6e3f4a15cca8909c9482ad33a02b0` | Only the five files `PegzeusToken` compiles: `ERC20.sol`, `IERC20.sol`, `IERC20Metadata.sol`, `Context.sol`, `draft-IERC6093.sol`, plus `LICENSE`. |

To audit the copy, diff each file against the upstream tag at the commit above.
