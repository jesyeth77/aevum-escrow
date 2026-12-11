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

Deployed 11 Dec 2026 from the faucet-funded test wallet
`0xD2F9D34bfB88A4a1C2eFf04D14EA7BE61C3eC93c` (1 tQDAY + 5 tUSD8 from the
QDay Discord `/faucet`). Explorer: https://explorer-test.qday.info.

- `Escrow`: `0x02231ddaceffc22f6881a2cb20b55efdeac6d987`
  — [explorer](https://explorer-test.qday.info/address/0x02231ddaceffc22f6881a2cb20b55efdeac6d987)
  — deploy tx [`0xd1000ca08cb50d8f1ea0009a06585e17ab21c0f165e2da81076d4a51a0fef5d5`](https://explorer-test.qday.info/tx/0xd1000ca08cb50d8f1ea0009a06585e17ab21c0f165e2da81076d4a51a0fef5d5)
- `Checkout`: `0x205a433b7255aa180740a8cb41a6b7d475eca4c3`
  — [explorer](https://explorer-test.qday.info/address/0x205a433b7255aa180740a8cb41a6b7d475eca4c3)
  — deploy tx [`0xd0b9addb90fb3e1fc2f3dadeb0a1c3a80b68572c462cd90d1f9bd7e7a085110b`](https://explorer-test.qday.info/tx/0xd0b9addb90fb3e1fc2f3dadeb0a1c3a80b68572c462cd90d1f9bd7e7a085110b)
- Deploy commit: `4503909123b2696f0ef3709339bc04a4f53e078c`

#### Verified on-chain (live testnet, 11 Dec 2026)

The local fork test could not run — QDay's RPC returns an error for
`eth_getProof`, which Foundry/Anvil need to fork — so the full flow was
verified live on testnet instead, against the real tUSD8 above:

- `createEscrow` → escrow id 1, 2 milestones of 1 tUSD8 each
  ([tx](https://explorer-test.qday.info/tx/0x3e3375eb36abca707585e98aa6e35a6cd9206538a170c37f1b75468957fc4b0a))
- `releaseMilestone(1, 0)` → worker received 1 tUSD8
  ([tx](https://explorer-test.qday.info/tx/0x749f91c5b997b2102f93991e75de019a0f4054acff24fbf207aeafb8a2159f49))
- `refundMilestone(1, 1)` → payer got 1 tUSD8 back
  ([tx](https://explorer-test.qday.info/tx/0x9f9f9abb37c60f60b51445fa3102630e8ea4310d9e6f0849895311673bdb25c3))
- `claimMilestone(2, 0)` after the deadline → worker received 1 tUSD8
  ([tx](https://explorer-test.qday.info/tx/0x0fa404d3d999dbff94bf71716caca628baec0e16db28f8352608924ea49dba9f))
- `Checkout.pay` for `order-1` (1 tUSD8) → `isPaid` is `true`
  ([tx](https://explorer-test.qday.info/tx/0x0ceca97b3ecf200347c0804f216be271c471060ec9ff6c26bad941710fab53d7))

Final tUSD8 accounting: payer 3, worker 2, escrow 0 — total 5, matching the
faucet grant exactly. (One early `createEscrow` attempt ran out of gas at a
300k limit and was retried with a higher limit; nothing was lost.)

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
- [x] Contract addresses + exact deploy commit listed above
- [ ] MIT license, starter kit credited (below)

## Credits

Built on the [Aevum Starter Kit](https://github.com/qday-io/aevum-starter-kit)
(MIT) by QDay — `Checkout.sol`, the web app shell, and the test helpers come from the
kit. `Escrow.sol` and its tests are original work for this challenge.

## License

MIT. See [LICENSE](LICENSE).
