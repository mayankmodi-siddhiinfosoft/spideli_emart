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

Last run (24 Dec 2026, after F84's savings commission around a goal's deadline): **620 tests, 620 pass**. `test/savings_deadline_commission.test.js` covers F84 (a goal created with a deadline copies the region's `commissionBeforeDeadlinePercent` / `commissionAfterDeadlinePercent`, a blank one left out, a goal without a deadline has neither; a solo withdrawal or cancellation takes the "before" rate until the deadline and the "after" rate from it, else the single `commissionPercent`; the deadline and the rates never change afterwards; the withdrawal record's `commissionPercent` / `commissionRule` only on such goals, never on a group request). To make room, `fGoalUpdateOk` reads the region's savings settings once (a refused savings batch is evaluated to the end, near the 1000-expression limit). Before that (23 Dec 2026 evening, after F73's loan durations and interest types): 612 tests, 612 pass (an earlier run's one failure was the F73 copy test's own set-up, fixed in the test). Before that (after store plans became the server's): 610 tests, 610 pass. `test/advert_payment.test.js` covers client point 113 (stores pay for their adverts: `advertisements` public to read, written by a store user only for its own stores (owner or employee) and never `paymentStatus`, `payment`, `priority` or the cancel note, created `pending` / `N/A` / unpaid, an edit back to the admin (`updated`; a waiting one stays `pending`), pause / resume by `isPaused`, `pauseNote`, `updatedAt` only, a paid advert keeps its store; `advertisement_prices` read signed in, written by the admin; `advertisement_checkouts` written by the website's server only since 23 Dec 2026 (no app create, not even the Store app's former exact request; the admin creates, updates and lists), read by its payer and the store's users, a missing one reads as missing). `test/travel.test.js` covers Spideli Travel (APP-SPEC-TR-TRAVEL section 4: the routes and departures read by signed-in users as the app queries them, the tickets by their customer only with `customerId == me`, no client write of any `tr_*` document, `tr_companies` / `tr_checkouts` / `tr_settings` / `tr_withdrawals` closed to the apps, the server's notices read by their owner). `test/statements.test.js` covers F22, client point 74 (paid account statements: a month of older history bought from the customer's own wallet to `platform_{CUR}` with its `statement_unlocks/{uid}_{CUR}_{YYYY-MM}` record, in one batch, at exactly the region's `statements.pricePerMonth` in the shapes the app reads; refused with the switches off, a restriction, another id, month, region, amount, field or payee, without its posting or record, twice, updated or deleted; read and listed by its owner only; the heaviest purchase about 400 expressions under the 1000 limit). `test/carpool.test.js` covers Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE-2-BOOKING-AND-MONEY section 4 with the phase 1 fields of APP-SPEC-CARPOOL-PEOPLE.md: the rides a customer publishes, approved when the section asks for it, with their legs, a copy of one of the driver's cars, seats, luggage and women only; the statuses the driver and the passenger change; the bookings, checkouts and wallet lines only the server writes; `users.carpoolDocumentVerify`, the admin's; the customer's cars; the reviews and the rating they add, once per booking and person; the carpool profile, the account's own; a ride with 5 stop-overs stays under the 1000-expression limit; parcels on rides by item type (`parcelOffers`, only each line's price checked), the admin's item types, shipping requests and offers (APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5 section 4)). `test/company_routes.test.js` covers routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4 section 4: the routes an approved delivery company publishes in a region where they are on, never `bookedKg`, cancelled or completed by it; the handover of one of a company's parcel orders to another company's route with the room, requested, with no money field; the carrying company's answer and its choice of one of its own drivers; the collection by that company or its driver, in one write with the order; on `parcel_orders`, `companyHandoverId` and `handedOverToOwnerId` only the server's, and while they are set only the carrying company, its drivers, the customer and the admin change the delivery fields; the handover's wallet lines only the server's). `test/real_estate.test.js` covers Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 6: the owner's properties and their status rule, the private proof of ownership, the client's requests and the owner's answers, and on `users` the property owner's sign-up, its sections and services, and `agencyId`; APP-SPEC-RE3-PAID-ESTIMATE section 4: a paid estimate read by its client and the agency, never created, cancelled or changed by an app, `re_estimate_checkouts` closed to the apps). `test/invitation_region.test.js` covers the tontine invitation's `regionId` (F36 review: the invitation may carry its tontine's region, nothing else adds or changes it). `test/borrower_terms.test.js` covers F38 (the borrower chooses the loan's terms where the region allows it: the rate, the number of installments and the last date checked against the region's limits, never changed afterwards, the agreement and the schedule of such a loan, the offer copy) and client point 73 / F73 (`interestType`: the rate charged over the duration or once on the amount, within that type's limits; `durationChoice`: a duration the region lists, or a day on the calendar unless `durationsOnly`). `test/services_on_off.test.js` covers F36 (each Finance service switched on or off per region: new use refused while off, what already runs carries on, a deposit never refused). `test/guarantor_pays.test.js` covers F35 (the guarantor pays when the borrower does not: the borrower pays the guarantor back, the `guarantor_paid` restriction lifted, what stays the admin's, the guarantor's reads). `test/tontine_pot.test.js` covers F31 (a tontine's pot, duration and restart; several beneficiaries per cycle) and client point 69 (fewer places than cycles: whole rounds, each member paid in turn); `test/tontine_modify.test.js` F32 (modify or delete a forming tontine, client point 69's places across the duration too). `test/account_deletion.test.js` covers F30 (no client
deletes a profile, a store, an order, a wallet row or a payout; who owns an account is locked). `test/tontine_autopay.test.js` covers F29 (the automatic
payment of a tontine contribution). `test/f27_transactions.test.js` covers F27 (lost
connection: the app writes of the five apps that became one transaction, the reads each makes, the
missing proof document included, and `company_cash_ledger`). `test/loan_centre.test.js` covers F25 (Loan Centre
loans published by the panel, without a vote). `test/tontine_penalty.test.js` covers F23 (a tontine's
late penalty and its several administrators). `test/event_tickets.test.js` covers Spideli F5
(event tickets: the catalogue, the buyer's orders and tickets, the Customer app's checkout request). `test/main_wallet.test.js` covers F6
(the main wallet <-> the Finance wallet), `test/topups.test.js` F14 (website top-ups) and
`test/pockets.test.js` F17 (wallet pockets, with pocket payments in the loans, products, groups
and cards files). `test/task_jobs.test.js` covers the
On Demand task jobs' block and `test/driver_bonus.test.js` the driver bonuses' one,
beside the Finance one. `test/verified_badge_documents.test.js` and
`test/verified_badge_accounts.test.js` cover client point 111 (the verified badge):
documents_verify, the worker flag, vendors.isDocumentVerify and the users flags.
`test/provider_subscriptions.test.js` covers client point 114 (provider subscriptions: plans, subscriptions, payments; since 23 Dec 2026 no app creates a `provider_subscription_checkouts` document, the server's API writes them, `.qa/specs/APP-PAYMENT-API-PROPOSAL.md`) and
`test/rental_days.test.js` client point 112 (rental by the day, the booking note) on rental_orders.
`test/store_plans.test.js` covers APP-SPEC-STORE-PLANS-STORE-PAID (23 Dec 2026: a store plan's purchase, `vendor_subscriptions`
and `vendor_subscription_payments`, is created by the server only; the customer pauses, resumes, skips, unskips and cancels
their own subscription and changes nothing else; a cancelled one stays cancelled; the Store app only reads).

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
| `test/tontine_penalty.test.js` | F23: the penalty terms (create, invitation, never changed), the admin-only fields, paying a penalty (`tontine_penalty`), reads of `tontine_penalties`, the creator's administrators batch |
| `test/tontine_autopay.test.js` | F29: `tontine_autopay` (authorize, change, stop, reads, the job's fields, pockets, the region's switch), contributions and payouts beside the job |
| `test/salaries.test.js` | professional tontine salaries, tontine blacklist |
| `test/pockets.test.js` | F17 wallet pockets: create, moves, limits and switch, closing, paying from a pocket, reads |
| `test/loans.test.js` | member loans |
| `test/loan_centre.test.js` | F25: the Loan Centre list (`loan_offers`), the app's copy and loan never published by a client, lending (not the borrower nor the guarantor), no vote; group loans unchanged |
| `test/verified_badge_documents.test.js` | #111: documents_verify (a holder never approves itself, reviewers, reads, admin-only lists), the worker flag |
| `test/verified_badge_accounts.test.js` | #111: vendors.isDocumentVerify, users.isDocumentVerify at sign-up / by staff managers / by fleet owners, other accounts' KYC fields |
| `test/kyc_cards.test.js` | KYC, users' finance fields, virtual cards |
| `test/products.test.js` | chat, catalogs, investments, insurance, financing, intelligence, restriction scopes |
| `test/region.test.js` | Finance per region: the caller's region offering Finance, its currencies, its settings (never `platform_settings`), a record's own region |
| `test/flows.test.js` | the app's other write shapes (must be accepted) and their misuse |
| `test/task_jobs.test.js` | #88: tasks and comments of an On Demand job over several days |
| `test/driver_bonus.test.js` | #104: driver bonus progress and results (read own, never written by a driver) |
| `test/main_wallet.test.js` | F6: moves between the main wallet and the Finance wallet |
| `test/statements.test.js` | F22 (client point 74): paid statements, `statement_fee` + `statement_unlocks` (price and shapes, switches, restriction, id / month / region, posting and record together, once, no update or delete, own reads) |
| `test/topups.test.js` | F14: website top-ups |
| `test/provider_subscriptions.test.js` | #114: provider plans (create, mergeFields edit, enable / disable, delete, guests' list of enabled plans), subscriptions and payments (read only), the Customer app's checkout request |
| `test/event_tickets.test.js` | F5: events (published: anyone, guests too; the app's sectionId / categoryId + isPublished queries), categories and organizers (public), orders and tickets (the buyer's own, never written by a client), organizer payouts (admin), the Customer app's event_checkouts request (allowed shape, maxPerOrder, refused shapes, reads) |
| `test/account_deletion.test.js` | F30: no client delete of users, providers_workers, vendors, orders, wallet, payouts; role / isOwner / ownerId / vendorID / providerId / author locked, with the flows that keep writing them; ownerDeleted; Finance deletes; missing profiles |
| `test/rental_days.test.js` | #112: rental_orders by the day and the booking note (creates: the caller's own new booking, status `Order Placed`, no driver; delete by the admin only; what the customer may change afterwards, the counter-offer acceptance, the Driver app's writes) |
| `test/services_on_off.test.js` | F36: each Finance service switched off per region (`enabled == false` only; the message irrelevant): the new requests refused per module, in the record's or its parent's region, allowed when on / without the field / off elsewhere / a parent without region or settings; what runs carries on with every service off (deposits, withdrawals, `pocket_out`, repayments, the guarantor paid back, contributions, penalties, payouts, collecting, votes, the agreement, redemptions, card withdrawals and terminations, claims, premiums, cancellations); the heaviest changed writes under the expression limit |
| `test/guarantor_pays.test.js` | F35: the borrower pays the guarantor back (`guarantor_reimbursement` + `loan_guarantor_debts`, in part or whole, the guarantor's wallet opened), the `guarantor_paid` restriction lifted with the last of it, every refusal (above owed, not the borrower, repaid, wrong status, no posting, another wallet / source / type / currency, the guarantor's or a client's debt writes), `guarantorPaidAmount` and guarantor payments admin-only, the reads (debt, schedule, the guarantor's payments) |
| `test/borrower_terms.test.js` | F38: a request with the borrower's terms (inside the region's limits and at each limit; refused: the setting off, missing or without a highest rate, lending off, a rate / count / last date / frequency / `durationMonths` outside them or of the wrong type; the defaults), any other request as before and without the three fields; the terms never changed afterwards (the borrower, a voter, a lender, the guarantor, a stranger; alone or inside an allowed write); the agreement (the loan's rate, `custom`, its count, the total's bound, the dates spaced from now when the funding took long, the setting off or removed later; other loans as before); the schedule's count; the offer copy (the loan's terms, a published copy as before); the heaviest request (a guarantor, a credit score, a restriction for another scope) under the expression limit; F73 (23 Dec 2026, in place of the 22 Dec `interestMode`): `interestType` (`one_time` only where the region's `interestTypes` lists it, within `minOneTimePercent` (missing = 0) and `maxOneTimePercent`; anything else a yearly rate within the yearly limits; never with the region's terms) and `durationChoice` (a whole number the region lists in `durationMonths`, `durationMonths` equal to it and the last day within that many months, or `custom` with F38's bounds; a once-only region's yearly rate, a calendar day with `durationsOnly` and a listed duration beyond `maxMonths` allowed, the app's checks); the spec's example (250 000 XAF, 6 months, 3 installments, 20 % once); `interestMode` refused on a request and on an agreement; neither changed afterwards (the borrower, voters, a stranger, the lender, the guarantor); the agreement's type the loan's (a 22 Dec loan's `interestMode` `one_time` read as `one_time`), a one-time total bounded by the rate of the principal; the copy's type and duration the loan's |
| `test/invitation_region.test.js` | F36 review: a tontine invitation's `regionId` — the invitation, invited again after a decline, F32's invitation again (an active member and an invited one): the tontine's allowed, none allowed (older apps), another region's / `''` / `null` refused, a regionId on a tontine without one refused (`''` or none allowed); never added, changed or removed by the invitee accepting or declining, a role change, a payout position, the removal at a cancellation or the creator's own membership |
| `test/commodities.test.js` | Spideli Commodities (APP-SPEC-CO-COMMODITIES section 4, 21 Dec 2026; 10 tests): the catalogue and region settings (`com_categories`, `com_products`, `com_settings`: signed-in read, never signed out, admin writes); `com_items` (a published post read by every signed-in user, past its `validUntil` too; any status by its poster only, not by the buyer of its deal; a missing post reads as missing; lists only with `status == 'open'` or `ownerId == me`; the known gap: someone's published posts by their uid; no client writes a post or `counters/com_items`); `com_interests` (its author only, never the poster; a missing one refused, not 404; no client writes); `com_deals` (buyer and seller, two queries; a missing one refused; no client writes a deal or a `com_checkouts`); `users.commoditiesDocumentVerify` (the account writes only `false`: true, a text, a number, `null` or a delete refused, a roleless sign-up stub too; nobody else changes it, `false` vs absent included: another customer, a paying account, a store owner on its employee, a company on its driver; never at sign-up or by a staff creation); the Customer app's document send (`documents_verify` type `customer` with the flag lowered in one write, the carpool entry kept); the commodities wallet lines (`com_*`, `refund_com_*`, `serviceType 'commodities-service'`, an `order_id` `cmdd_*`) only the admin's. Each rule line was checked by a scratch mutant of the draft (20 mutants, each failing a test) |
| `test/travel.test.js` | Spideli Travel (APP-SPEC-TR-TRAVEL section 4, 22 Dec 2026; 6 tests): `tr_routes` and `tr_departures` read by signed-in users exactly as the app queries them (`sectionId == S`, + `date == D`; gets; a missing departure reads as missing), never signed out, written by no client; `tr_bookings` got and listed by its customer only (`customerId == me`; refused: a list without that filter, by departure, company, channel or another customer, someone else's ticket, a counter ticket, a missing one, the company's owner, a guest), written by no client (book, cancel, rebook, board, a passenger, a delete); `tr_companies`, `tr_checkouts`, `tr_settings`, `tr_withdrawals` closed to every app (the company's owner too), the admin's; the server's `tr_*` notices read by their owner under the existing `users/{uid}/notifications` rule |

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

**Tontine penalty and administrators (F23).** `penaltyAmount` (a whole number, 0 or
missing = none) only where the region offers it, at most its `penalty.max`
(2,500 / 2,001 of 2,000, a double, text, null, negative: refused), with the
region's days of grace; nobody changes the terms, `createdBy`, `resumedAt`,
`penaltiesClosedAt` or a cycle's `penalty*` fields, alone or with an allowed
write; an invitation carries the tontine's terms. A penalty is paid once by its
member, whole, from their wallet to the beneficiary's (opened when missing):
another amount, payee or payer, a commission line, a pocket, a gateway, a
missing leg, another record field, a waived or paid one, an old or shared
posting: refused; never created, deleted or waived by a client; read by the
member, the beneficiary and the administrators. The creator alone adds or
removes one active member at a time in `adminIds` with the member's `role` in
the same batch, and always stays one (a designated administrator, a non-active
member, the list or the role alone, two at once: refused).

**Loans.** Apply (a user restricted for `loans`, a non-member, chosen voters,
above the maximum, a skipped review: refused); votes are +1, once, by an
eligible voter (twice, +2, a no counted as yes, a count without its vote, the
borrower: refused) and only before `votingEndsAt`; closing follows quorum and
approval; funding never beyond the amount, never by the borrower, with
`fundedAmount` equal to the postings and the agreement capped by the
configured interest; a group's request is funded by its voters only, a Loan
Centre request by any member but the borrower and (F25) the guarantor, who may read it only
while it is in `funding` (listed from its published copy, `loan_offers`, never from `loan_applications`);
supporting documents are added by the borrower one at a time from `guarantor_pending` to `voting`; a guarantor answers once, while the request waits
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
else; F35's one exception: the `guarantor_paid` restriction, deleted by the
borrower once the debt it names is repaid); `financeNotificationPrefs` written by the account only, bools only;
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
(refused at creation since F30, seeded in the test) on a driver, store owner, provider or worker reads and reviews nothing. Lists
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

**Tontine penalty (F23).** Expression cost, measured 2 Dec 2026 with the same padding
probe (a bare rule passes 196 terms): the penalty's posting about 860 of 1000 (the heaviest
write of F23), a tontine create with a penalty about 730, the beneficiary's wallet opened
about 265, the `adminIds` update about 245, the penalty record about 200, a wallet update
about 200, the role about 120. The heaviest wallet posting before F23, the 3-line internal
transfer, is at about 920, and the older loans' 3-line pay-out at about 950 (`loans.test.js` passes
with 8 terms and fails with 12, before F23 and after it). A
3-line `tontine_penalty` (a commission) reaches the limit in the posting's rule while being
refused; the penalty's own rule refuses it too.

**Loan Centre (F25).** A published copy is read and listed by every signed-in account, another
one by its borrower (get) and the admin; the app's copy never sets `funding`, `publishedAt`,
`approvedBy`, `approvedAt`, another status than the loan's, another visibility or another `regionId`; once
published, the app's updates (`{fundedAmount, updatedAt}`, `{status, fundedAmount, updatedAt}`, with or without
`regionId`) follow the loan, every other field or amount is refused, and a missing copy is not made again; no client sets
them on the loan, alone or with an allowed write; a stranger lends, the borrower, the guarantor and
more than what is left are refused; no vote, count or close. Expression cost, measured 2 Dec 2026
with the same padding probe (a bare rule passes 196 terms): a funding of the whole amount by a
gateway about 440 of 1000, its loan update about 375, its agreement about 440, the copy created
about 155, merged before publication about 190, updated once published about 165 (the amount funded) to 195
(status, amount and `regionId`), a document added while waiting for the guarantor about 100, a group's vote about 280 and its count about 285.

**The guarantor pays (F35).** What the admin writes when it takes a late instalment from the
accepted guarantor (`loan_repayments` with funding `guarantor` and `payerId`,
`guarantorPaidAmount`, `loan_guarantor_debts/{loanId}`, the borrower's `guarantor_paid`
restriction) is never written by a client: a debt created, deleted, changed by the guarantor or
marked repaid by the borrower, `guarantorPaidAmount` alone / with a repayment / on a new request,
a repayment with funding `guarantor` or any `payerId`, the guarantor's charge itself: refused.
The borrower pays the guarantor back in one transaction: a `guarantor_reimbursement` posting (2
lines, their own wallet to the guarantor's in the debt's currency, opened by the credit if
missing; `userIds` exactly `[borrower, guarantor]`; funding `wallet`, never a gateway or a fee
line), the debt (`repaidAmount` an int up by exactly the posting, never above `amount`; `status`
`repaid` exactly when it reaches it; `updatedAt` now; `lastReimbursementTxId` naming the posting)
and, with the last of it, `financeRestriction` deleted. Refused: above what is owed, nothing, once
repaid, a wrong status, a phone time, a counter without its posting or not equal to it, anyone but
the borrower, another wallet, the platform, another source / debt / currency / type (`transfer`,
`tontine_penalty`, `loan_repayment`). The restriction: only the `guarantor_paid` one, only
deleted (changed or set to null: refused), only by its account, only when the debt its `loanId`
names is the caller's and repaid after the write; an admin restriction stays (the pay-back itself
is never blocked by a restriction). Reads: the debt by its borrower and guarantor (lists where
`borrowerId` / `guarantorId` == uid); the schedule and the guarantor's own payments (lists where
`loanId` ==, `funding` == `guarantor` and `payerId` == uid) by the accepted guarantor only.
Expression cost, measured 4 Dec 2026 with the same padding probe (a bare rule passes 195 terms):
the pay-back posting about 836 of 1000 (it skips `fRecordOk`: through it, about 928), the
guarantor's wallet opened by it about 262, the debt update about 215, the restriction deleted
about 215, a wallet update about 195; the other types' postings are unchanged (a wallet
repayment's posting about 779 before and after).

**Services on or off (F36).** The admin switches a service off in a region with `enabled ==
false` in `finance_settings/{regionId}_{module}` (the boolean only: missing, `true` or anything
else is on; `disabledMessage` is the app's, never read by the rules). Off closes the service to
new use, in the record's region or its parent's (the loan of a funding or of a guarantor's answer,
the tontine of an invitation or a join, the goal of a join, the quote of a policy, the pocket a
move goes into). Refused while off: a conversion, a move between the main wallet and Finance (F6, both
directions), a move into a pocket (`pocket_in`) and a new pocket, a website top-up (F14); a new
transfer (any channel); a bill payment; a new card and a card top-up; a new goal and joining one;
a new tontine, a restart included (F31; checked by the creator's own admin membership, as the pot),
an invitation (again after a decline too) and joining; a loan request, lending in a loan (wallet
or gateway) and accepting to be its guarantor; a subscription; a quote and a policy; a financing
application; a new verification and a draft's documents. Never refused: a deposit (also the first
step of every gateway-paid request and the end of a gateway payment already taken, kept in the
wallet; the app checks the switch before it opens a gateway), withdrawals, `pocket_out`,
repayments, the guarantor paid back (F35), contributions, penalties, collecting, payouts, votes,
the agreement and its pay-out, redemptions, taking money off a card and terminating it, claims,
premiums, cancellations, money received, declining (a goal, a tontine, a guarantee), and the
documents a reviewer asked for with their submit. A parent without `regionId`, or no settings
document, adds no refusal. Intelligence has no client record with a region: the app closes it.
Expression cost, measured 4 Dec 2026 with the same padding probe (a bare rule passes 196 terms),
before → after: a move into a pocket's posting 954 → 964 (the heaviest changed write; `pocket_out`
954 before and after), a conversion 857 → 867, moves to Finance / to main 816 → 827 / 811 → 821,
a new pocket 372 → 383, a top-up 526 → 541; a group loan request 837 → 847, a funding 449 → 490,
the guarantor accepting 265 → 306; a new tontine 653 (unchanged), its creator's membership 321 →
332 (a restart 531 → 541), an invitation 551 → 612, invited again after a decline 434 → 474,
joining 240 → 291; a new goal 546 → 551, joining one 230 → 265; a card 515 → 526, a card top-up
638 → 648; a subscription 673 → 684; a quote 413 → 429, a policy 250 → 291; a financing application
403 → 439; a verification 418 → 434, a draft's document 240 → 255. The transfer rule now reads the
channel's limits and the posting once each, the bill rule its settings and the posting: an internal transfer 944 → 867, Mobile Money
918 → 781, a bill 852 → 740; paid by a gateway by a sender signed in more than 5 minutes ago
(`reauthAbove`'s second branch, the usual case), the internal transfer was over the limit before
(now 949), Mobile Money at it (1000 → 862) and the bill 934 → 827; an internal transfer from a
pocket, signed in long ago, 980 → 903. `services_on_off.test.js` runs those heaviest four.

**The invitation's region (F36 review).** The invitee cannot read the tontine, so the app reads the
switch of the invitation's `regionId`: an invitation (`tontine_members`, status `invited`) may carry
it, written by the admin who invites, the invitation again after a decline or F32's invitation
again, and then only the tontine's own (`fRegionCopyOk`: missing allowed for older apps; a tontine
without `regionId` accepts none or `''`). No other member write lists it (the answer, the role,
the payout position, the removal at a cancellation, the creator's membership), and joining still
follows the tontine's switch, never the invitation's copy. Cost, measured 5 Dec 2026 with the
padding probe, before → after (with or without the field alike): an invitation 577 → 597, invited
again after a decline 464 → 485, F32's member invited again 429 → 449 (its tontine update 388,
unchanged). A tontine without `regionId` cannot be modified (F32) at all, with or without it.

**The borrower chooses the loan's terms (F38).** Where the region's
`finance_settings/{regionId}_lending.borrowerTerms.enabled` is `true`, a request may carry the
borrower's own terms instead of the region's durations and frequencies (`fLoanTermsOk`):
`termsChosenByBorrower: true`, `repaymentFrequency: 'custom'`, `interestPercent` (a year) from
`minInterestPercent` (missing: 0) to `maxInterestPercent` (missing or not a number: refused),
`installmentCount` an int from 1 to `maxInstallments` (missing: 12), `finalRepaymentDate` a
timestamp at most `maxMonths` (missing: 12) × 31 days + 1 day and at least `installmentCount` ×
`minDaysBetween` (missing: 7) days − 1 day after the request (the app writes the end of the chosen
day), and `durationMonths` an int from 1 to `maxMonths` + 1. Any other request carries none of the
three new fields (not even `termsChosenByBorrower: false`), a rate of 0 or more and the region's
durations and frequencies, as before. No client changes the three fields or `interestPercent`
afterwards: no update branch lists them. The last funder's agreement of such a loan states the
loan's rate (not the region's), the region's interest method, `'custom'` and `installmentCount`
installments; its `totalRepayable` is at most flat interest at that rate over the longer of now →
`finalRepaymentDate` and `installmentCount` × the region's current `minDaysBetween` days (missing,
or no `borrowerTerms` any more: 7), + 1 day, + 1 minor unit per installment (a declining balance
is less); other loans keep the months bound. The pay-out's schedule has `installmentCount` lines.
An offer copy that writes the three fields or the rate states the loan's (a loan with the region's
terms: absent, or `false` / `null`, and its rate free as before). Expression cost, measured 5 Dec
2026 with the same padding probe (a bare rule passes 196 terms), before → after (with the
borrower's terms): a group request 847 → 760 (837), with a guarantor and a credit score (a score,
no band) 974 → 862 (934), the same by a borrower restricted for another scope over the limit
before (nobody in that case could send a request) → 883 (954: the heaviest F38 write, 46 to
spare), a Loan Centre request with a guarantor 816 → 740 (811); the agreement by the wallet 444 →
449 (490), by a gateway 434 → 439 (480), the last funding's loan update 378 (378); the schedule
107 → 133 (153), the pay-out's loan update 362 → 367 (367), the 3-line posting of an older loan's
pay-out 959 → 949; a voter's offer copy 168 → 230 (235), merged again 163 → 179 (230). To make
room, the request reads the caller's users document once (`fMe()`, handed to `fFinanceRegionOf`
and `fRestrictedOf`; `fFinanceRegion` and `fRestricted` keep their results for every other rule,
`fRestrictedOf` checks the scopes before the status), each value it uses twice once (`let`), the
fees' six keys by count, the credit score with one `get()`. Document reads are unchanged (F38
reads no document the rules did not read already): the heaviest request reads 5 of its 10 (the
lending settings, the caller's users document, the region, the group, the credit score: 5 more
pass, a 6th is refused by the read limit; with the borrower's terms the probe meets the expression
limit first), the agreement leaves 8 (the loan, the settings), the funding's loan update 10, the
schedule 10, the pay-out's loan update 9.

**How the borrower's rate is charged (client point 73, 22 Dec 2026).** A request with the borrower's
terms may carry `interestMode`: `'duration'` (the rate a year over the loan's days, as above; missing
means it) or `'one_time'` (the rate charged once on the amount); anything else is refused, and so is the
field on a request with the region's terms. The same rate limits apply to both. No update branch lists
it. The agreement of such a loan states the loan's `interestMode` (missing on either side:
`'duration'`; an older app that leaves it out of a `'one_time'` loan's agreement is refused), never on a
loan with the region's terms; a `'one_time'` agreement totals at most principal + ceil(principal x rate /
100) + 1 per installment, whatever the days. An offer copy that writes it states the loan's. Expression
cost, measured 22 Dec 2026 with the same padding probe (a bare rule passes 196 terms), before → after
(with `'one_time'`): the heaviest request (a group's, a guarantor, a credit score, restricted for
another scope) about 964 → 974 (with or without the field; 26 to spare; 954 when measured on 5
Dec, before later changes), the same with the region's terms 893 → 893; the agreement by the wallet about
490 → 510 (500); a voter's offer copy about 235 → 250 (250).

**F73 (23 Dec 2026): the names the admin panel saves, the region's durations and one-time limits.**
`interestMode` is renamed `interestType` (`'per_duration'` in place of `'duration'`); a request,
copy or agreement carrying `interestMode` is refused, and a loan made with it by the 22 Dec 2026 test
builds is still read as charged once (`fRateType`). `'one_time'` needs the region's
`borrowerTerms.interestTypes` to list it and a rate within `minOneTimePercent` (missing: 0) and
`maxOneTimePercent`; any other value (missing, `'per_duration'`, anything else) is a yearly rate within
the yearly limits, as the app reads it. `durationChoice` (missing: `'custom'`): `'custom'` keeps F38's
bounds; any other value must be listed in `durationMonths`, with `durationMonths` equal to it and the
last day at most that many x 31 days (+ 1 day) ahead. Neither field is listed by an update branch, so
nobody changes them after the request; an offer copy that writes them states the loan's. Left to the
app: a yearly rate where `interestTypes` leaves it out, a day on the calendar with `durationsOnly`, a
listed duration beyond `maxMonths`. Expression cost, measured 23 Dec 2026 with the same padding probe
(a bare rule passes 196 terms): the heaviest request (a group's, a guarantor, a credit score,
restricted for another scope) about 974 → 985 with a day on the calendar and a yearly rate, 990 with a
listed duration charged once (10 to spare); not restricted, about 969 and 974. A first F73 draft that
also checked those three admin options went over 1000.

**Fewer places than cycles (client point 69).** A pot tontine may have fewer places than cycles
when `durationCycles` is a whole multiple of `membersLimit` (`fPotShareOk`): the contribution is
then `potAmount / membersLimit` (the client's 3 places over 12 cycles with a pot of 3,000: 1,000
each, each member paid 4 times); with at least one place per cycle, F31 as before (`potAmount /
durationCycles`). Such a tontine starts only with every place taken (`memberIds.size() ==
membersLimit`, whatever `minMembers` allows), each of its cycles names one beneficiary
(`fPlanOk`), and F32 checks the same split on every change of a pot tontine (3 places to 4 come
with 750). Not provable: that cycle k pays `order[(k - 1) mod m]` (a plan naming one member in
every cycle passes; the admin's audit shows it). Expression cost, measured 17 Dec 2026 with the
same padding probe (a bare rule passes 196 terms), before → after: an F31 tontine's creator's
membership 383 → 383 (a restart 510 → 515), the tontine 622 → 622, its start 316 → 316 and each
cycle 296 → 301, F32 changing its pot 531 → 536; the client's tontine (refused before): its
creator's membership 393 (a restart 526), the tontine 622, the start 337, each cycle 281, F32 to
4 places at 750 485, to 6 cycles 515.

## Emulator facts the rules rely on (measured, `scratchpad` probes)

- 10 distinct documents read per write, 20 per batch; reads of the same
  document (get, getAfter, exists) are cached across the batch.
- 1000 evaluated expressions per write (not per batch).
- The answer to a REFUSED batch evaluates every rule of its writes, create and
  update alike: a refused batch writing a loan always reports
  `loan_applications`' update rule (then the admin wildcard) out of
  expressions, before F36 too, whatever refused it (a lender restricted, a
  currency the region does not offer). The refusing rule's own `false` is what
  counts (`services_on_off.test.js`'s `refused` skips those two messages).
- In a batch writing one document twice, `request.resource` is the final
  state for both writes (an account changed twice in one batch shows the sum
  of both deltas, so "each account once per batch" holds).
- A list rule on a defaulted field (`resource.data.get('published', true)`)
  lets an unfiltered query return unpublished documents: catalog list rules
  use `resource.data.published == true`.
- `/` on integers truncates; `math.round` returns an int, `math.floor` a float.
- `let` bindings and function arguments are evaluated once, when first used:
  one never used is never evaluated (a missing field in it refuses nothing).
  A function call costs about 4 expressions. `get()` of a missing document is
  `null` (one read, as `exists()`).
- `2.0 == 2` is true, but map and list equality is type-strict
  (`{'a': 2.0} != {'a': 2}`, `[2.0] != [2]`). `<`, `<=`, `>=`, `>` between a
  number and text, `null` or a bool fail (an error: refused), as does
  `toMillis()` of anything but a timestamp.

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
  the duration; the borrower accepts it explicitly). F38: a loan with the
  borrower's terms has `installmentCount` installments in its agreement and
  its schedule, but their amounts and the schedule's dates (from the pay-out
  to `finalRepaymentDate`, at least `minDaysBetween` days apart) are not
  checked.
- Conversion rate freshness within `maxRateAgeHours` (the client may pick any
  published snapshot inside the window).
- `platform_{CUR}` accounts must be created by the admin before go-live; they
  are a write hot spot (every fee and payout touches them).
- Insurance renewals: the admin clears `renewalRequestedAt` when it renews,
  so the next renewal can be paid.
- F35: the borrower's OTHER guarantor debts when they delete the
  `guarantor_paid` restriction. The rules read the one debt the restriction
  names (`loanId`); the app checks every debt of the borrower is repaid first,
  and the admin's daily job should put the restriction back while any
  `loan_guarantor_debts` of the borrower is `owed`.
