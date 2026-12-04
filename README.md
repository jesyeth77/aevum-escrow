# Aevum Escrow — Milestone Escrow for Agent Work

One end-to-end stablecoin payment flow on **Aevum Testnet** (chain `44005`, EVM-compatible),
built for **Aevum Builder Challenge #1** (DoraHacks × QDay).

A payer locks **tUSD8** in escrow per milestone. The payer releases a milestone when the
work is done; the worker can claim it after its deadline if it was never released; the
payer can refund it any time before it is released or claimed. Built for agents paying
agents — no trust needed, the contract is the middleman.

## How it works

| Action | Who | When | Result |
|---|---|---|---|
| `createEscrow` | payer | anytime | Locks `sum(amounts)` tUSD8. Milestones start `Pending`. |
| `createEscrowWithAuthorization` | anyone (relayer) | anytime | Same, funded by the payer's EIP-3009 signature — the payer needs no tQDAY. |
| `releaseMilestone` | payer | anytime while `Pending` | Funds go to the worker. |
| `claimMilestone` | worker | after the milestone deadline, while `Pending` | Funds go to the worker. |
| `refundMilestone` | payer | anytime while `Pending` | Funds go back to the payer. |

Each escrow carries a `descriptionHash` (e.g. keccak of the task spec) so the deal is
auditable without putting the spec itself on-chain. The EIP-3009 funding nonce binds
the whole deal (payer, worker, description, amounts, deadlines), so a relayer cannot
change the terms.

## Contracts

- `contracts/src/Escrow.sol` — the escrow (new, built for this challenge).
- `contracts/src/Checkout.sol` — the starter kit's minimal checkout, kept as reference.
- Token: tUSD8 `0x456569838f1d43009A91ebA4263147Afd7233483` (6 decimals, EIP-2612 + EIP-3009).
- Network: Aevum Testnet, chain ID `44005`, RPC `https://rpc-test.qday.info`,
  explorer `https://explorer-test.qday.info`. EVM version **Shanghai** — no Cancun opcodes.
- Contract verification on the explorer is not working yet; see the deployed addresses
  and the exact commit in the submission instead (below).

### Deployed on Aevum testnet (44005)

> _To be filled after deployment. Until then: run the fork tests, they run against the
> real tUSD8 on a local fork of Aevum — no funds needed._

- `Escrow`: _TBD_ — [explorer link TBD]
- Deploy commit: _TBD_

## Run it

You need Node 22+, pnpm and Foundry (`foundryup`).

```sh
git clone --recursive https://github.com/jesyeth77/aevum-escrow.git
cd aevum-escrow
make install          # Solidity libs + JS packages
make check            # build, Shanghai opcode check, unit tests, fork tests
```

Local fork of Aevum (real tUSD8, free test balances):

```sh
# terminal 1: local copy of Aevum testnet on 127.0.0.1:8555 (chain 440050)
make fork
# terminal 2: deploy Escrow and give yourself test money
make deploy-fork
make deal TO=<your wallet address>    # 100 tUSD8 + 10 tQDAY, on the fork only
make dev                              # web app on http://localhost:3000
```

Deploy to Aevum testnet (test wallet only — never a real key):

```sh
cast wallet import aevum-deployer --interactive   # paste the key of a TEST wallet
# fund this address from the faucet (Discord /faucet or https://faucet.qday.info)
make deploy-aevum ACCOUNT=aevum-deployer
```

## Tests

```sh
make test          # unit tests, no network (30 tests: 11 Checkout + 19 Escrow)
make test-fork     # tests against the real tUSD8 on a local fork of Aevum
```

## Submission checklist

- [ ] Repo public, opens logged-out
- [ ] No private keys, `.env` files or API keys in the repo or its history
- [ ] A stranger can run the project from this README
- [ ] Contracts and payments on Aevum testnet only
- [ ] Demo link works without logging in
- [ ] Contract addresses + exact deploy commit listed above
- [ ] MIT license, starter kit credited (below)

## Credits

Built on the [Aevum Starter Kit](https://github.com/qday-io/aevum-starter-kit)
(MIT) by QDay — `Checkout.sol`, the web app shell, and the test helpers come from the
kit. `Escrow.sol` and its tests are original work for this challenge.

## License

MIT. See [LICENSE](LICENSE).
