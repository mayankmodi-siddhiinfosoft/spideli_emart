# Spideli Finance - Firestore rules tests

Emulator tests of the **Spideli Finance** block of `firestore.rules.draft`
(repo root), the rules of `.claude/FINANCE-DIRECT-FIRESTORE.md`. Nothing is
deployed and no real project is touched: the emulator runs the `demo-spideli`
project (a `demo-` id never reaches Firebase).

## Run

```sh
cd finance/rules-test
firebase emulators:exec --only firestore --project demo-spideli "node --test --test-concurrency=1 test/"
```

Needs the Firebase CLI (it starts the cached Firestore emulator, Java 11+) and
Node 20+. There are **no npm dependencies**: the tests use Node's `node:test`
and a small client for the emulator's REST API (`lib/firestore-rest.js`),
because `finance/functions/node_modules` is an empty skeleton and nothing may
be downloaded. Each test file loads `../../firestore.rules.draft` into the
emulator through its rules API (`firebase.json` cannot point at a file outside
this folder) and re-seeds the data before every test.

Last run (20 Nov 2026): **225 tests, 225 pass**. `test/main_wallet.test.js` covers F6
(the main wallet <-> the Finance wallet), `test/topups.test.js` F14 (website top-ups) and
`test/pockets.test.js` F17 (wallet pockets, with pocket payments in the loans, products, groups
and cards files). `test/task_jobs.test.js` covers the
On Demand task jobs' block and `test/driver_bonus.test.js` the driver bonuses' one,
beside the Finance one. `test/verified_badge_documents.test.js` and
`test/verified_badge_accounts.test.js` cover client point 111 (the verified badge):
documents_verify, the worker flag, vendors.isDocumentVerify and the users flags.
`test/provider_subscriptions.test.js` covers client point 114 (provider subscriptions) and
`test/rental_days.test.js` client point 112 (rental by the day, the booking note) on rental_orders.

The Firebase CLI puts its own Node first on the PATH; when `node --test` is
refused there, give the system Node's full path (`$(which node) --test ...`).

**Regions.** The settings are `finance_settings/{regionId}_{module}` and every
request names its `regionId` (APP-SPEC-FINANCE-REGION-SETTINGS). The fixtures
seed a Finance region (`REGION`), one without Finance and one that is nobody's;
`batchOf` and `seed` add `REGION` to regional documents as the app does
(`FinanceRegionRules.stamp`); `rawBatchOf` sends a batch exactly as written.

## Layout

| File | What |
|---|---|
| `lib/firestore-rest.js` | emulator client: unsigned ID tokens (with `auth_time`), `Bearer owner` seeding, batches written like the Flutter SDK (`set`, `update` with dotted paths, `set(merge)` with leaf paths, `serverTimestamp`, `increment`, `arrayUnion`, `delete`) |
| `lib/fixtures.js` | seed data (users, `platform_settings/*`, platform and user accounts) and `plan()`, a port of the app's `FinanceLedger.plan`, so each test builds the batch the app builds and then breaks one thing |
| `test/ledger.test.js` | ledger core, deposits, transfers, withdrawals, bills, conversions, replay, reads |
| `test/groups.test.js` | savings goals and tontines |
| `test/salaries.test.js` | professional tontine salaries, tontine blacklist |
| `test/pockets.test.js` | F17 wallet pockets: create, moves, limits and switch, closing, paying from a pocket, reads |
| `test/loans.test.js` | member loans |
| `test/verified_badge_documents.test.js` | #111: documents_verify (a holder never approves itself, reviewers, reads, admin-only lists), the worker flag |
| `test/verified_badge_accounts.test.js` | #111: vendors.isDocumentVerify, users.isDocumentVerify at sign-up / by staff managers / by fleet owners, other accounts' KYC fields |
| `test/kyc_cards.test.js` | KYC, users' finance fields, virtual cards |
| `test/products.test.js` | chat, catalogs, investments, insurance, financing, intelligence, restriction scopes |
| `test/region.test.js` | Finance per region: the caller's region offering Finance, its currencies, its settings (never `platform_settings`), a record's own region |
| `test/flows.test.js` | the app's other write shapes (must be accepted) and their misuse |
| `test/task_jobs.test.js` | #88: tasks and comments of an On Demand job over several days |
| `test/driver_bonus.test.js` | #104: driver bonus progress and results (read own, never written by a driver) |
| `test/main_wallet.test.js` | F6: moves between the main wallet and the Finance wallet |
| `test/topups.test.js` | F14: website top-ups |
| `test/provider_subscriptions.test.js` | #114: provider plans (create, mergeFields edit, enable / disable, delete, guests' list of enabled plans), subscriptions and payments (read only), the Customer app's checkout request |
| `test/event_tickets.test.js` | F5: events (published: anyone, guests too; the app's sectionId / categoryId + isPublished queries), categories and organizers (public), orders and tickets (the buyer's own, never written by a client), organizer payouts (admin), the Customer app's event_checkouts request (allowed shape, maxPerOrder, refused shapes, reads) |
| `test/rental_days.test.js` | #112: rental_orders by the day and the booking note (creates: the caller's own new booking, status `Order Placed`, no driver; delete by the admin only; what the customer may change afterwards, the counter-offer acceptance, the Driver app's writes) |

## What the tests prove

**Reads.** Own wallet readable, someone else's refused, a missing account
reads as missing (the app's "does the recipient's wallet exist?"); account
lists only `where userId == me`; postings only for their `userIds`;
transfers for their participants; receipts for their payer; goals for
members and invitees; tontines and their records for active members, an
invitation for its invitee only; loans for borrower, voters and lenders; the
credit assessment for the borrower only (a voter is refused); catalogs only
`published == true`, and a list query without that filter is refused.

**Gateway deposit.** Allowed with its `payment_receipts/{method}_{ref}` and
moves exactly the amount (`platform -amount`, wallet `+amount`); refused when
the receipt is reused (same user or another), missing, names another
posting, or a lower amount; refused when crediting someone else's wallet;
above the deposit maximum (a plain deposit); the wallet is created by its
first credit.

**Internal transfer.** Allowed (sender `-amount-fee`, recipient `+amount`,
platform `+fee`), also creating the recipient's wallet; refused as an
overdraft, debiting someone else's wallet (only the debit authorization
differs from an allowed batch), crediting oneself from another wallet, with
unbalanced lines, an account changed by more / less than its line, a line's
account not written, zero / negative amounts, a fee below the configured fee,
a record naming another recipient, a posting without its request; above
`reauthAbove` only with a sign-in under 5 minutes; a gateway payment is a
deposit first (a direct `platform -> recipient` posting is refused).

**Replay and direct edits.** An old posting cannot be applied to an account
again; no balance change without a posting of the same request; no kind /
status change; no account delete; postings are never updated or deleted; a
frozen account (status not `active`) cannot move; admin-only types
(`reversal`) are refused.

**Withdrawal, external transfer, bill, conversion.** Withdrawal debits amount
+ fee, refused with a low fee, a method not offered, or stale auth above the
threshold; external transfer posts the total and its cancel request is the
sender's, once; a receipt that names no posting is refused; bill with the
biller's fee (skipping it refused); conversion at the published rate (inverse
pair, minor-unit exponents) allowed, a better rate or a missing rate snapshot
refused.

**Savings.** Owner creates a goal with an empty account (money in it, or for
someone else, refused); invitee joins (a stranger cannot); a contribution's
`savedAmount` must move by exactly the posting (other delta, no counter, a
counter without posting, a stranger: refused); gateway contribution with its
receipt; solo withdrawal to the owner's own wallet only and within the
saved amount; group goals only request; solo cancel returns the whole
balance (a partial counter refused).

**Tontines.** The app's create / invite / accept / start batches (non-admin
invite, changed terms, joining without an accepted invitation, a cycle with
another pot, inviting after the start: refused); one contribution per member
and cycle (create-only id), `collectedAmount` by exactly the posting, never a
stranger, never another amount, never an upcoming cycle; the contribution
that completes the pot (paid by a gateway: the heaviest batch) opens the
payout, and refusing to move to `payout_pending` is refused; the payout is
approved by an admin who is not the beneficiary, to the beneficiary's wallet,
once (self-approval, a non-admin, redirecting the pot: refused).

**Loans.** Apply (a user restricted for `loans`, a non-member, chosen voters,
above the maximum, a skipped review: refused); votes are +1, once, by an
eligible voter (twice, +2, a no counted as yes, a count without its vote, the
borrower: refused) and only before `votingEndsAt`; closing follows quorum and
approval; funding never beyond the amount, never by the borrower, with
`fundedAmount` equal to the postings and the agreement capped by the
configured interest; a group's request is funded by its voters only, a Loan
Centre request by any member but the borrower, who may read and list it only
while it is in `funding`; a guarantor answers once, while the request waits
for them, and the borrower may withdraw it meanwhile; the pay-out is the borrower's, the whole funded amount,
once; repayments lower `outstandingAmount` exactly; lenders collect at most
`floor(repaid x lent / amount) - collected` per funding (6001 of a 6000
share refused; 4000 + 2000 allowed, then +1 refused).

**KYC.** Drafts only (approved status, unknown level, another user:
refused); details while draft, 200 characters max; documents only under
`kyc/{uid}/{app}/`, never self-accepted; submit with its `submit` history
entry (an `approve` entry refused); the customer never moves a submitted
application to `under_review` / `approved` / `rejected` /
`additional_info_required`; reopen after a rejection with revision + 1 only.

**Users.** `kycLevel`, `kycStatus`, `financeRestriction` never written by the
user (nor at sign-up, nor lifted by the restricted user, nor set on someone
else); `financeNotificationPrefs` written by the account only, bools only;
ordinary sign-up and `savedPaymentMethods` still work.

**Cards.** A request pays its issuance fee (active, funded, free, outdated
terms: refused); freeze is instant; unfreeze only the user's own freeze and
re-authenticated (an admin freeze refused); termination and limits
re-authenticated, limits within the ceilings and in order; top-up posts
amount + fee (fee below `fundingFeePercent` refused); card withdrawal /
card-to-card re-authenticated and within the card balance; renewal once.

**Chat.** Direct: the two members of `dm_{sorted uids}` only, own read time
only, members never changed; messages by their sender, 1..1000 characters,
never edited or deleted; a tontine group: its active members only (the first
message creates the conversation).

**Restriction scopes** (`users.financeRestriction`, admin only; no scopes =
all): `savings` (create / join a goal), `tontines` (create / join), `loans`
(apply, vote, fund, accept), `transfers`, `payments` (bills), `wallet` (add
money, withdraw, convert). Declining an invitation, receiving money and the
gateway step of an obligation stay allowed.

**Products.** Investment subscription paid by its posting, under the current
terms and above the minimum (`minAdditional` for a holder), never completed
by the client; redemptions by holders, partial only when the fund allows it,
cancelled only while submitted. Insurance: quote request (a self-priced quote
refused), acceptance only with the first premium paid in the batch, never an
active policy; premium payment, renewal at `renewalPremium`, auto-renew,
cancellation request, claim on an active policy, answer and withdrawal.
Financing: own project / application / documents under the owner's Storage
folder, submit with the declaration, never an approval; a document removed
only while the application is editable. Intelligence: own profile,
watchlist and opportunity interest only.

**Verified badge (client point 111).** `documents_verify`: a holder never
writes an approved entry its old record did not hold (new records, flipped
statuses, re-serialised entries with another decision field: refused; the
Worker, Provider, Driver and Store apps' upload shapes: allowed, the Store
app's transaction keeping the other entries raw). Reviewers: the worker's
provider only on a `worker` record, the fleet owner only on a `driver` or
untyped record (or none yet), so a forged `providers_workers` / `users` link
on a driver, store owner, provider or worker reads and reviews nothing. Lists
are the admin's. Expression cost, measured (18 Nov 2026, a probe with the
unroll raised to 24 entries): the worst case, every entry approved and
re-serialised by the Driver app (legacy `expiry_date`, no `backImage`), fits
17 entries and is refused at 18 for the 1000-expression limit (about 55 per
entry); approved entries moved to another index (the `hasAny` path) fit 20.
The cap of 12 entries leaves about 5 entries of margin; the test "at most 12
entries" checks that 12 worst-case entries pass.

**Rental by the day and provider subscriptions (#112, #114).** Expression cost,
measured 20 Nov 2026 with a padding probe (a `pad()` of `1 == 1` terms put in front of
the rule; the largest padding that still passes, against a bare `allow write: if pad()`
that passes 192 terms, about 5.2 expressions per term, +-26): the driver accepting its
offer while re-sending the whole order (dispatch guards + the package re-sent) about 450
of 1000, the trip save about 400, the customer's cancel while offered about 370, the
counter-offer acceptance about 290, a daily create about 140 (measured before the create's
author / status / driver check, which adds a few terms; not re-measured); a plan create about 400, a
plan mergeFields edit about 190, a checkout create about 245.

**Event tickets (F5).** Expression cost, measured 1 Dec 2026 with the same padding probe
(the pad split into helper functions of 10 terms: one expression of about 200 terms does
not compile; a bare `allow write: if pad()` passes 196 terms, about 5.1 expressions per
term): the app's checkout create (two items, a customer, the event read) leaves 146 terms, so
it costs about 255 of 1000. The rules check only `items.size()` (1..20); the website's server
must re-check each entry (its keys, an active ticket type of the event, an int quantity >= 1,
the quantities summing to `quantity`, `holderNames` a list of that many strings), the tickets
left per type, the event not Ended / Postponed / sold out, the region's gateways and every price.

## Emulator facts the rules rely on (measured, `scratchpad` probes)

- 10 distinct documents read per write, 20 per batch; reads of the same
  document (get, getAfter, exists) are cached across the batch.
- 1000 evaluated expressions per write (not per batch).
- In a batch writing one document twice, `request.resource` is the final
  state for both writes (an account changed twice in one batch shows the sum
  of both deltas, so "each account once per batch" holds).
- A list rule on a defaulted field (`resource.data.get('published', true)`)
  lets an unfiltered query return unpublished documents: catalog list rules
  use `resource.data.published == true`.
- `/` on integers truncates; `math.round` returns an int, `math.floor` a float.

## Required app change found by the tests

- **Conversions** (`WalletRules.convertWrites`): add `rateSnapshotId` (the
  `exchange_rate_snapshots` document id used) to the `wallet_operations`
  document. The rules read the snapshot to bound `receiveAmount`; without it
  the second leg would be an unbounded `platform_B` debit, so a conversion is
  refused until the field is sent.

## Not provable by the rules: the admin's reconciliation

- **Gateway payments are device-reported.** Every gateway-funded posting has
  a create-only receipt (`verified: false`); the PHP panel must check each one
  with the provider (index `payment_receipts (verified, createdAt)`) and
  reverse a fake one. A gateway deposit with a `purpose` skips the wallet
  deposit limits and the `wallet` restriction (it is a step of another
  request).
- Daily / monthly transfer limits, "one open request" per user (KYC, loans),
  `maxCardsPerUser`, tontine `active + invited <= membersLimit` (the join is
  refused when full), uniqueness of payout positions, F17's `maxPockets`
  (the app counts a customer's active pockets before creating one): counts
  across documents.
- List contents: loan schedules and installment statuses (written by the
  borrower; the binding figures are `outstandingAmount` / `repaidAmount`),
  bill packages (amount equal to a package), claim / loan document paths.
- The loan agreement's schedule (the total is bounded by flat interest over
  the duration; the borrower accepts it explicitly).
- Conversion rate freshness within `maxRateAgeHours` (the client may pick any
  published snapshot inside the window).
- `platform_{CUR}` accounts must be created by the admin before go-live; they
  are a write hot spot (every fee and payout touches them).
- Insurance renewals: the admin clears `renewalRequestedAt` when it renews,
  so the next renewal can be paid.
