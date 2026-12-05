# Tavern Tab

Invoices with milestone escrow, written in Gno and settled in GNOT.

A freelancer writes an invoice split into milestones. The client funds the whole thing once. The realm holds the money and pays each milestone out when the client approves it. If the client goes quiet after delivery, the freelancer can collect after seven days. If the freelancer never delivers, the client can take the money back after the deadline. Nobody has to trust a platform, because there is no platform: no owner, no admin key, no fee, no upgrade path.

Every invoice is also a web page. Open the realm in gnoweb and you see the totals, the milestone table, a payment progress bar, the full history, and the exact `gnokey` command for whatever should happen next.

![Tavern Tab home page in gnoweb](docs/home.png)

> The screenshots show the realm on the Onyx testnet. The live link and transaction hashes are in [DEPLOYMENT.md](DEPLOYMENT.md).

## Why this exists

Small invoices between people who have never met are awkward. Paying upfront risks the money. Paying afterwards risks the work. Escrow services fix that by being the trusted third party, and then they charge for it.

Gno makes a different answer cheap: a few hundred lines of Go-like code that anyone can read, holding the funds under rules nobody can change. The realm's source is shown on its own gnoweb page, so the client can check the rules before sending a coin.

## How an invoice moves

```mermaid
stateDiagram-v2
    [*] --> AwaitingPayment: payee CreateInvoice
    AwaitingPayment --> Cancelled: payee or payer Cancel
    AwaitingPayment --> InEscrow: payer Fund (exact total)
    state InEscrow {
        [*] --> Pending
        Pending --> Delivered: payee Deliver
        Delivered --> Released: payer Approve
        Delivered --> Pending: payer Reject (max 3, inside 7 days)
        Delivered --> Released: payee Claim (after 7 days of silence)
        Pending --> Refunded: payer Refund (after deadline)
    }
    InEscrow --> Cancelled: payee Cancel (refunds what is left)
```

Each milestone follows the inner path on its own, so an invoice can be half paid and half open.

## Functions

All amounts are in `ugnot`. 1 GNOT is 1000000 ugnot.

| Function | Who calls it | What it does |
|---|---|---|
| `CreateInvoice(payer, title, note, milestones, termDays)` | payee | Opens an invoice. `milestones` is written as `Title:amount\|Title:amount`. Returns the invoice id. |
| `Fund(id)` | payer | Escrows the whole invoice. The coins sent with the call must equal the total exactly. Starts the deadline clock. |
| `Deliver(id, milestone, note)` | payee | Marks a milestone as delivered. Starts the 7 day review window. |
| `Approve(id, milestone)` | payer | Pays that milestone to the payee straight away. |
| `Reject(id, milestone, reason)` | payer | Sends a delivered milestone back for rework. Only inside the review window, at most 3 times per milestone. |
| `Claim(id, milestone)` | payee | Collects a delivered milestone once 7 days have passed without an answer. |
| `Refund(id)` | payer | After the deadline, returns every milestone that was never delivered. |
| `Cancel(id)` | payee or payer | Before funding, either side can close the invoice. After funding only the payee can, and what is left goes back to the payer. |
| `Render(path)` | anyone | gnoweb pages: `""` for the home page, `invoice/<id>`, `party/<address>`. |

Events are emitted for every state change (`InvoiceCreated`, `InvoiceFunded`, `MilestoneDelivered`, `MilestoneRejected`, `MilestoneReleased`, `InvoiceRefunded`, `InvoiceCancelled`) so an indexer can follow along.

## Rules the code enforces

- The payer and payee must be different addresses, and only the named payer can fund or approve.
- `Fund` only accepts exactly the invoice total, in `ugnot`, and only from a direct user call. Short, long or foreign-denom payments abort.
- Money moves after state changes, never before. A milestone is marked released before the coins are sent, so it can not be paid twice.
- The payer can reject only while the review window is open. Once it closes the payee's claim can not be raced.
- A refund only covers milestones that were never delivered. Delivered work stays on the review clock.
- Every user-typed string is escaped before it reaches the rendered page, so a title like `[click](https://example.com)` shows up as text and not as a link.
- Tests check the realm's coin balance against what the invoices say is escrowed, after funding, payouts, refunds and cancels.

## Limits you should know about

- Native GNOT only. GRC20 tokens are not supported yet.
- There is no dispute arbiter. If a payer rejects good work three times, the payee still has the 7 day claim after the last delivery, but a human argument is outside the contract.
- Time comes from block time, so deadlines are accurate to a few seconds, not to the minute.
- This is a testnet project. It has not been audited and nobody is using it for real invoices. Do not put money in it that you can not afford to lose.

## Try it

Install the toolchain, then follow the commands. The realm path is shown on the home page of the deployed realm.

```sh
# create an invoice (you are the payee)
gnokey maketx call -pkgpath "gno.land/r/<deployer>/tavernescrow" -func CreateInvoice \
  -args "<payer g1... address>" -args "Logo design" -args "Two rounds of revisions" \
  -args "Concept:1000000|Final files:2000000" -args 14 \
  -gas-fee 10000ugnot -gas-wanted 10000000 -chainid onyx-1 \
  -remote https://rpc.onyx.testnets.gno.land:443 <your key name>

# the payer funds it with the exact total
gnokey maketx call -pkgpath "gno.land/r/<deployer>/tavernescrow" -func Fund -args 1 -send 3000000ugnot \
  -gas-fee 10000ugnot -gas-wanted 10000000 -chainid onyx-1 \
  -remote https://rpc.onyx.testnets.gno.land:443 <payer key name>
```

A call costs about 7 million gas, which is 7000 ugnot at the network's minimum gas price. The first call into a fresh realm costs a little more because it also locks a storage deposit.

Reading is free. Anyone can ask the node for a page without a key:

```sh
gnokey query vm/qrender -data "gno.land/r/<deployer>/tavernescrow:invoice/1" \
  -remote https://rpc.onyx.testnets.gno.land:443
```

## Deployment

Live on the Onyx testnet (`onyx-1`):

- Realm: `gno.land/r/g1yjtsmyjdnj0hfnmp5hzdfn3n6y5qc8dndrj3s6/tavernescrow`
- gnoweb: https://onyx.testnets.gno.land/r/g1yjtsmyjdnj0hfnmp5hzdfn3n6y5qc8dndrj3s6/tavernescrow
- Deploy transaction: `Owpemtm8yMRIFx9OWXXTmZvUSqAHBMvA4xdtopzEMd4=` (block 1648429)

Transaction hashes for the sample invoice and more network detail are in [DEPLOYMENT.md](DEPLOYMENT.md).

## Develop

The toolchain is `gno` v1.8.1.

```sh
curl -fsSL https://raw.githubusercontent.com/gnolang/gno/master/misc/install.sh | sh -s -- --version v1.8.1
git clone --depth 1 --branch v1.8.1 https://github.com/gnolang/gno.git ~/gno
export GNOROOT=~/gno            # the prebuilt binary needs a checkout for its standard library

cd realm
gno fmt -w .
gno lint .
gno test -v .
```

To see the pages on your machine, run a local chain with the realm loaded and open http://localhost:8888:

```sh
cd realm && gnodev local .
```

### Layout

```
realm/
  gnomod.toml        module path (replaced with the deployer's path on deploy)
  types.gno          invoice and milestone types, limits, realm state
  escrow.gno         the crossing functions
  render.gno         the gnoweb pages
  util.gno           parsing, GNOT formatting, Markdown escaping
  escrow_test.gno    17 tests
docs/                screenshots
scripts/deploy.sh    stages the realm under a deployer address and publishes it
```

The tests cover the happy path, every permission check, exact-amount funding, rework and the rejection limit, claiming after silence, refunds after the deadline, cancelling, balance accounting across several invoices, Markdown injection, and the rendered pages.

## Credits

Built with the `gno` toolchain and two packages from the Gno standard examples: `gno.land/p/nt/avl/v0` for the invoice index, and `gno.land/p/nt/uassert/v0` in the tests. Both are used under their own licenses.

## License

MIT. See [LICENSE](LICENSE).
