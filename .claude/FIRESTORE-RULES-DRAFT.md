# Firestore security rules: draft, inventory and test plan

**Status (3 Oct 2026, updated 7 Oct 2026):** `firestore.rules.draft` (repo
root) compiles. It is **not deployed**, and nothing in this repo can deploy it:
`firebase.json` has no `firestore` section on purpose. It must be **merged with
the rules that are live today** before anyone publishes it (section 5).

**22 Dec 2026 changes (Spideli Travel, section 1.18):** `tr_routes` and `tr_departures` read by
signed-in users, `tr_bookings` read by its customer only (`customerId == me`); no client writes a
`tr_*` document; `tr_companies`, `tr_checkouts`, `tr_settings` and `tr_withdrawals` have no match
(the admin's wildcard). Storage `travel/{companyId}/` read by signed-in users, `travel_private/`
the admin's, neither written by an app (`storage.rules.draft`; not yet in
`finance/qa-env/storage.rules`). Tests in `finance/rules-test/test/travel.test.js`.

**22 Dec 2026 changes:** Spideli Finance F22, client point 74 (paid account statements):
`statement_fee` (the customer's wallet -> `platform_{CUR}`) joins `fClientTxTypes`, `fCreditKind`
(`platform`) and `fRecordOf` (`statement_unlocks`); new `match /statement_unlocks/{uid}_{CUR}_{YYYY-MM}`
(`fStatementUnlockOk`, `fStatementPostingOk`): created only by its owner, in the batch of its own posting,
for exactly the region's `finance_settings/{regionId}_wallet.statements.pricePerMonth` (a `{CUR: n}` map, or a
plain int for the region's currency) with `statements.enabled == true` and `freeDays` an int, the wallet
switched on (F36) and the customer not restricted for `wallet`; read and listed by its owner; never updated or
deleted by a client (a refund is the admin's reversal). Tests in `finance/rules-test/test/statements.test.js`;
the heaviest purchase has about 400 expressions to spare (padding probe: 400 extra list elements pass, 450 hit
the limit). **Publish it with or before the app release that sells months**: until then the app's read of
`statement_unlocks` is refused (permission denied), so nothing can be bought and the app stays free, as before
(FinanceStatementService.access, reviewed 22 Dec 2026); the paywall starts once these rules are live. The ledger still
lets a customer read every posting of theirs: the paywall is the app's and the website's, not the rules'.

**21 Dec 2026 changes:** Spideli Commodities (section 1.16): `com_categories`, `com_products`,
`com_settings` (signed-in read), `com_items`, `com_interests`, `com_deals` (reads only: the admin
and the website's server write them); `users.commoditiesDocumentVerify` the admin's (an account
writes only `false` on its own document); the commodities wallet lines the server's; Storage
`commodities_items/{uid}/` and `commodities_documents/{uid}/` (`storage.rules.draft`,
`finance/qa-env/storage.rules`). Tests in `finance/rules-test/test/commodities.test.js`. **Known
gap: the rules cannot keep posters, interested customers and deal parties anonymous (spec C6 /
C7)** while any signed-in account reads `users/{uid}` (section 1.16).

**16 Dec 2026 changes:** client point 69 (sections 1.12 and 1.13): a pot tontine may
have fewer places than cycles when `durationCycles` is a whole multiple of `membersLimit`
(`fPotShareOk`): the contribution is `potAmount / membersLimit`, every place is taken at
the start, each cycle has one beneficiary, and each member receives the pot
`durationCycles / membersLimit` times (the client's 3 members, 1,000 FCFA a month, a pot of
3,000 over 12 cycles: 4 times each). With at least one place per cycle F31 is unchanged.
**Not provable by the rules: that cycle k pays `order[(k - 1) mod membersLimit]`; the
admin's audit must show it.** Tests in `finance/rules-test/test/tontine_pot.test.js` and
`tontine_modify.test.js`. Expression cost, measured 17 Dec 2026 with the padding probe
(`finance/rules-test/README.md`): the heaviest changed write 536 of 1000 (F32 changing an
F31 tontine's pot, 531 before); the client's tontine 622, its creator's membership 393 (a
restart 526), its start 337, each cycle 281.

**4 Dec 2026 changes:** Spideli Finance F32 (section 1.13): the creator modifies
(`tontine_changes`, `termsVersion`, members invited again) or cancels a forming
tontine; tests in `finance/rules-test/test/tontine_modify.test.js`.
Spideli Finance F31 (section 1.12): a tontine's pot,
duration and restart (`potAmount`, `durationCycles`, `previousTontineId`,
`round`; cycles with `beneficiaryUserIds`; one payout per beneficiary;
shared penalties), with its tests in `finance/rules-test/test/tontine_pot.test.js`.
F30 account deletion (section 1.11): no client deletes a
profile, a store, an order, a wallet row or a payout; the fields that say who
owns an account are locked; `ownerDeleted` is the server's. Tests in
`finance/rules-test/test/account_deletion.test.js`. **Publishing order: the
profile and store deletes must go live ONLY WITH OR AFTER the app release that
deletes through `POST /api/delete-user`** (older versions delete the profile
themselves and would fail; section 1.11).

**2 Dec 2026 changes:** Spideli Finance F23 (section 1.8): a tontine's late
penalty (`penaltyAmount`, `penaltyGraceDays`, `tontine_penalties`, ledger type
`tontine_penalty`) and several administrators (`adminIds` and the member's
`role`, by the creator only), with their emulator tests in
`finance/rules-test/test/tontine_penalty.test.js`.
Spideli Finance F25 (section 1.9): Loan Centre loans are published by the panel
without a group vote (`loan_offers`, `loan_fundings`, `loan_votes`), with their
tests in `finance/rules-test/test/loan_centre.test.js`.
Spideli Finance F29 (section 1.10): the automatic payment of a tontine contribution
(`tontine_autopay`), with its tests in `finance/rules-test/test/tontine_autopay.test.js`.

**File size (checked 22 Dec 2026, client point 69 and Spideli Commodities).** Firestore takes at most 256 KB
(262,144 bytes) of rules text; the emulator does not check this. The draft is 406,329
bytes, and still 265,619 without its whole-line comments (too big). Publish a copy
without whole-line comments, blank lines and leading spaces (no string in the draft
spans two lines and it has no `/* */` comment, so nothing else changes). This command,
run at the repository root, writes that copy to `/tmp/firestore.rules` and checks its size:

```sh
grep -v '^[[:space:]]*//' firestore.rules.draft | sed -e 's/^[[:space:]]*//' -e '/^$/d' > /tmp/firestore.rules && wc -c < /tmp/firestore.rules | awk '{ print $1 " bytes, limit 262144: " ($1 <= 262144 ? "fits" : "TOO BIG") }'
```

On 22 Dec 2026 it printed `238642 bytes, limit 262144: fits` (about 23,500 bytes to spare); after F22
(client point 74, the same day) `240415 bytes` (about 21,700 to spare; the draft 409,601 bytes, 267,603 without
its whole-line comments).
Spideli Travel (section 1.18, 22 Dec 2026) adds 300: `241138 bytes` (about 21,000 to spare; the draft
412,718 bytes, 268,414 without its whole-line comments).
Client point 113 (store adverts and their payment, 23 Dec 2026: `advertisements`, `advertisement_prices`,
`advertisement_checkouts`, below `event_checkouts`) adds about 2,850: `243987 bytes` with the other changes of the
day (about 18,150 to spare; the draft 418,099 bytes, 271,022 without its whole-line comments).
Client point 114 (23 Dec 2026: the app's create of `provider_subscription_checkouts` removed, the server writes them)
takes off about 1,000: `242965 bytes` (about 19,180 to spare; the draft 416,530 bytes, 270,441 without its whole-line comments).
Store plans paid by the server (23 Dec 2026, `vendor_subscriptions` / `vendor_subscription_payments`: creates the
admin's only, the customer's own pause / skip / cancel) adds about 850: `242389 bytes` with the other changes of the day
(about 19,750 to spare; the draft 415,846 bytes, 269,851 without its whole-line comments).
F73 (23 Dec 2026, section 1.17: `interestType` and `durationChoice` in place of `interestMode`, the region's
listed durations and one-time limits) adds 519: `242908 bytes` (about 19,240 to spare; the draft 418,154 bytes,
270,445 without its whole-line comments).
Client point 113 the same way (23 Dec 2026: the app's create of `advertisement_checkouts` removed, the server writes
them) takes off about 1,430: `241538 bytes` (about 20,600 to spare; the draft 414,270 bytes, 268,880 without its
whole-line comments).
Spideli Commodities (section 1.16, 21 Dec 2026) accounts for 1,615 of them: the copy was 237,027
bytes before it (the `com_*` block, the six `commoditiesDocumentVerify` guards and `comWalletLine`).
Firebase also limits the compiled ruleset (from memory of its limits page, not checked here: no
network); neither the emulator nor this command measures it, so the console's publish is the first
place an over-limit ruleset would show.

**1 Dec 2026 changes:** Spideli F5 event tickets (section 1.7): `events`,
`event_categories`, `event_organizers` (public read of what is published,
admin writes), `event_orders` / `event_tickets` (the buyer reads its own; no
client writes), `event_organizer_payouts` (admin) and the Customer app's
`event_checkouts` request, with their emulator tests in
`finance/rules-test/test/event_tickets.test.js`.

**20 Nov 2026 changes:** rental by the day and the booking note on
`rental_orders` (client point 112, section 1.5; delete by the admin only, a
non-admin create the caller's own `Order Placed` booking with no driver) and the provider subscriptions
collections (client point 114, section 1.6), with their emulator tests in
`finance/rules-test`.

**7 Oct 2026 changes:** driver-dispatch guards on `vendor_orders`, `rides`,
`parcel_orders` and `rental_orders` (section 1.4,
`.claude/DRIVER-DISPATCH-CONTRACT.md`); the server-owned parcel SMS fields
(`.claude/PARCEL-SMS-CONTRACT.md`); `parcel_sms_outbox` closed to clients (the
outbox is retired) and `sms_log` server only; `regionPricing` allowed on the
company's own carrier (`.claude/COMPANY-CARRIER-LINK.md`). The 3 Oct emulator
suite (`functions/rules-test`, 39 cases) went with the `functions/` folder,
which its owner removed from the repository; the 7 Oct rules were checked
against the local emulator with the cases of section 6.1.

Files:

| File | What |
|---|---|
| `firestore.rules.draft` | the draft rules |
| `.claude/SERVER-PUSH-CONTRACT.md` | why `push_rate_limits` exists and why `settings` must be admin-only |
| `.claude/POD-OTP-CONTRACT.md` | the delivery code that `order_pod` holds |
| `.claude/DRIVER-DISPATCH-CONTRACT.md` | the accept / reject / timeout writes the dispatch guards allow |
| `.claude/PARCEL-SMS-CONTRACT.md` | the parcel SMS fields and who owns them |
| `.claude/COMPANY-CARRIER-LINK.md` | `users.carrierId` and the company's carrier edits |

---

## 1. What the draft enforces

### 1.1 `users/{uid}` (customers, drivers, store owners and employees, providers)

Updates are checked by **which keys the write changes**
(`request.resource.data.diff(resource.data).affectedKeys()`), so the apps'
whole-profile write-backs pass as long as the guarded values are unchanged.
"Same" compares normalised: absent, `null`, `''` and `false` are equal, because
the apps' `fromJson` defaults write them back that way.

| Field | The account itself | Someone else | Brand-new account (self sign-up) |
|---|---|---|---|
| `role` | never changes it | never (store manager / fleet owner neither) | `''`, `customer`, `user`, `driver`, `vendor`, `provider` only. Never `admin` / `employee` |
| `active` | may drop, never raise (legacy provider docs with only `isActive: true` may write `active: true`) | store owner on its own drivers / employees; fleet owner on its drivers; nobody else | `true` only if the app's auto-approve setting is on (`DriverNearBy.auto_approve_driver`, `vendor.auto_approve_vendor`, `provider.auto_approve_provider`; customers always), or for a **property owner** (Spideli Real Estate, section 1.14): role `driver`, `isOwner`, `serviceTypes == ['real-estate-service']` and one `sectionIds` entry that is a Real Estate section |
| `isDocumentVerify` (the green "Verified" badge of drivers, providers and store owners, client point 111) | may drop, never raise | the admin; a fleet owner on its own company drivers (its document review, `owner_verification_service`), true or false; a store owner / employee may only lower it on its staff; nobody else | never `true`, also when verification is off (the apps carry that in `isAutoVerify`) |
| `isAutoVerify` | may drop, never raise | never raised by anyone | `true` only if that verification is switched off in `document_verification_settings` |
| `kycLevel`, `kycStatus`, `financeRestriction` (the customer's badge reads `kycStatus` / `kycLevel`) | never | never (the admin only) | never |
| `isOwner` | never changed: not raised, not dropped (F30) | never changed | `true` only with role `driver` (company sign-up) |
| `ownerId`, `carrierId`, `employeePermissionId` | never changed | `employeePermissionId` by the store owner; `ownerId` / `carrierId` never (the admin links a company to its carrier, COMPANY-CARRIER-LINK.md) | must be empty |
| `agencyId` (Spideli Real Estate: an agency's users read its properties, requests and proofs) | never changed | never (the admin only) | must be empty |
| `sectionIds`, `serviceTypes` of an account with the Real Estate service (before or after the write) | never changed (a property owner starts switched on, so it may not take a delivery service itself; nobody adds Real Estate to their own account) | as any other field | see `active` |
| `vendorID` | role `vendor` only: may point at a store it **authors** (`vendors/{id}.author == uid`), or be cleared once its store is gone. An employee or a delivery man never changes it, whatever store it authors (F30) | never | `''` or a store it authors |
| `subscriptionPlanId`, `subscriptionExpiryDate`, `subscription_plan` | only to an existing, enabled plan of the right kind (`planFor == 'customer'` for customers, anything else for vendor / provider) with an expiry at most one plan period (+1 day) after now, or after the current expiry when renewing early; never-expiring plans (`expiryDay "-1"`) with a null expiry. Customers: the snapshot's `features` / `expiryDay` must equal the plan's | never | no plan |
| `businessProfile` | unchanged, cleared, or (re)submitted as `status: 'pending'` without any review field | never | null or pending |
| `accountType` | free (grants nothing without an approved `businessProfile`) | never | free |
| `wallet_amount` | **any number (KNOWN GAP)**, see section 4 | only accounts that pay others: role `driver`, `vendor`, `employee`, `provider`, or a worker | `0` or absent |
| `email`, `phoneNumber`, `countryCode`, `fcmToken`, `userBankDetails`, `savedPaymentMethods` | free | never, except store owner / fleet owner on their own staff | free |
| everything else (`location`, `rotation`, `isActive`, `inProgressOrderID`, `orderRequestData`, names, photo, `shippingAddress`, `reviewsCount` / `reviewsSum`, `sectionIds`, `zoneId`, `zoneIds`, `companyName`, `companyAddress`, ...) | free | free (order assignment, ratings; see section 4 item 12) | free |

- Create by someone else: a store owner creates `driver` / `employee` accounts
  for a store it manages, a verified active fleet owner creates `driver`
  accounts with `ownerId == uid`; neither may create verified
  (`isDocumentVerify` or `isAutoVerify`), owner, planned, business or funded
  accounts, nor over the uid of a `providers_workers` document (F30).
- Delete: an admin only (F30, section 1.11; the website's endpoint does it).
- Read: any signed-in account (TODO, section 4).

### 1.2 `providers_workers/{uid}` (the worker app's own profile)

| Field | The worker itself | Its provider (`providerId == uid`, role `provider`) | Anyone else (customer rating) |
|---|---|---|---|
| `providerId`, `role` | never changed | never changed | never changed |
| `active`, `isActive` | may drop, never raise (legacy docs with only one of them pass) | free | never changed |
| `salary` | never changed | free | never changed |
| `isDocumentVerify` (the worker's badge) | may drop, never raise (its document submit writes `false`) | true or false (its review of the worker's documents) | never changed |
| `isAutoVerify` | never raised | never raised | never changed |
| `wallet_amount` | any number (KNOWN GAP) | any number | paying accounts only |
| `fcmToken`, `email`, `phoneNumber` | free | free | never changed |
| everything else (`online`, location, `g`, profile, reviews) | free | free | free (the customer's rating writes `reviewsCount` / `reviewsSum` increments only) |

Create: a provider for its own worker (`providerId == uid`, never verified,
no money, never over the uid of a `users` profile: F30), or an admin. Delete:
an admin only (F30, section 1.11).

### 1.3 Other collections

| Path | Rule |
|---|---|
| `settings/*` | public read (splash and sign-up read before login), **admin-only write**. No app writes settings (checked). |
| `push_rate_limits/*` | no client access at all (server only). |
| `order_pod/{orderId}` | `get`: the order's customer, its driver, its store (owner or employee), an admin; a missing document reads as missing for anyone signed in (listeners and transactions read it first). `list`: admin. create / update: the order's driver or store (`vendor_orders/{id}.driverID` / `vendorID`), the generating driver after a release, an admin. Delete: admin. |
| `vendor_orders/{id}` | open to signed-in accounts (TODO), **except** `pod.status` may become `verified` only in the same write that marks `order_pod/{id}` verified (both apps' verification transactions do that), and the dispatch guards of 1.4; delete admin only (F30). |
| `rides/{id}` | read / create signed-in (TODO); delete admin only (F30); update open except the dispatch guards of 1.4. |
| `rental_orders/{id}` | read signed-in; delete the admin only (no app deletes a rental order); create and update as `rides`, plus rental by the day and the create guard (1.5). |
| `parcel_orders/{id}` | read signed-in (TODO); delete admin only (F30); create: `smsSent` absent, `smsOptOut` absent or `false`, `sendReceiverSms` bool, `smsCharge` number >= 0; update: the dispatch guards of 1.4, nobody but the admin changes `smsSent` / `smsOptOut`, and `sendReceiverSms`, `smsCharge`, `receiverName`, `receiverPhone`, `receiverCountryCode` change only by the order's author while it is `Quote Requested` (the quote payment). |
| `wallet/{rowId}` | rows created with their own `id`; customers read / list only their own rows (`where('user_id', '==', uid)`); paying accounts read all and may re-set a row in a retry (same `user_id`); delete admin only. |
| `parcel_sms_outbox/{id}`, `sms_log/{id}` | **no client access** (server only; the admin through the wildcard). The outbox is retired (PARCEL-SMS-OUTBOX.md): no app writes it since 7 Oct. |
| `provider_subscription_plans/{id}`, `provider_subscriptions/{id}`, `provider_subscription_payments/{id}`, `provider_subscription_checkouts/{psc_id}` | client point 114, section 1.6. |
| `events/{id}`, `event_categories/{id}`, `event_organizers/{id}`, `event_orders/{id}`, `event_tickets/{id}`, `event_checkouts/{evc_id}`, `event_organizer_payouts/{id}` | Spideli F5 (event tickets), section 1.7. |
| `subscription_plans/*` | public read, admin write. (`spideli_provider` `FireStoreUtils.setSubscriptionPlan` writes here but is never called.) |
| `subscription_history/*` | create the buyer's own row; read signed-in (TODO). |
| `vendors/{id}` | public read; create with `author == uid`; update keeps `author` and `ownerDeleted` (F30); delete admin only (F30). `isDocumentVerify` (the store's badge) is the admin's: a non-admin create may not set it `true` and a non-admin update must keep it (absent == `false`); no app write carries it. Plan / commission / wallet fields TODO. |
| `documents_verify/{id}` | get: the holder, the worker's provider, the driver's fleet owner, the admin; list queries: admin only. Create / update: the holder, at most 12 entries and never an approved entry it did not already hold (same index and decision fields, or identical); the worker's provider (`type: "worker"`) and the fleet owner (`type: "driver"`) as reviewers, writing only `id` / `type` / `documents` with the stored type kept; the admin. The reviewer link reaches only its holder type (get and review: the provider a stored `worker` record, the fleet owner a `driver` or untyped one, or none yet), so a forged `providers_workers` / `users` link reads nothing. Delete: the holder or the admin. DOCUMENT-VERIFICATION-WORKER.md section 5. |
| `delivery_carriers/{id}` | read signed-in; the linked company account (`users/{me}.carrierId`, or the fallback owner fields) may edit only its commercial fields and `regionPricing`, and in `regionPricing` only the entries of regions in the carrier's `regionIds`; create / delete admin. |
| platform configuration (`sections`, `zone`, `regions`, `currencies`, `on_boarding`, `banner_items`, `tax`, vehicle / rental / parcel catalogues, `gift_cards`, `cashback`, coupons, `documents`, ...) | public read, admin write. `admin_products`, `dynamic_notification`, `email_templates`: signed-in read. |
| `provider_orders/{id}`, `booked_table/{id}`, `payouts/{id}`, `driver_payouts/{id}` | signed-in read, create and update, as today; delete admin only (F30). |
| `providers_services/{id}` | public read; signed-in write as today, except `ownerDeleted` and the delete of a service that carries it (F30). |
| everything listed under "TODO" in the file | signed-in read and write, as today. |
| any other path | **admin only** (the single wildcard). |

`isAdmin()` = Firebase ID token custom claim `admin: true`, or
`users/{uid}.role == 'admin'`. Clients can never write either.

### 1.4 Driver dispatch guards (`vendor_orders`, `rides`, `parcel_orders`, `rental_orders`)

Evaluated only when a write changes `status`, `driverId`, `driverID` or
`rejectedByDrivers` (an ordinary write reads nothing extra); the admin is
checked last and passes everything. Values are compared normalised (absent,
`null` and `''` are all "nobody"). The dispatch Cloud Functions use the Admin
SDK and are not affected.

| Write | Allowed for |
|---|---|
| `status: "Driver Pending"` | nobody (admin only). No app dispatches (D1) |
| `status: "Driver Accepted"` | the caller named in both `driverId` and `driverID`, on an order that named the caller (offer or hand assignment), or that named nobody, was not passed on by the caller, and is `Driver Pending` (all four), `Order Placed` (rides, parcels, rentals) or `Order Accepted` (rides). Never from `Driver Rejected`, `Order Completed`, `Order Cancelled`, `Order Rejected` |
| `status: "Driver Rejected"` | the caller added to `rejectedByDrivers` and both driver fields null, from `Driver Pending`, `Order Placed`, `Order Accepted` or `Driver Accepted` naming the caller (reject, timeout, hand back), or from an unnamed legacy request |
| `rejectedByDrivers` | only grows, and only by the caller's own uid (a pass on an open order writes just this) |
| `driverId` / `driverID` | unchanged (normalised); or the named driver setting them to itself or null; or the caller taking an unnamed order (`Driver Accepted`); or the order's author (`authorID`) clearing them while cancelling (`Order Cancelled` / `Order Rejected`) from `Order Placed`, `Driver Pending`, `Driver Rejected`, `Quote Requested`; or, on `vendor_orders` only, the store's owner / employee naming or clearing **its own** delivery man (`users/{id}.vendorID == the order's vendorID`) |

Store app writes on `vendor_orders` are field updates in transactions (each
re-reads the order): accept `{status: 'Order Accepted', estimatedTimeToPrepare}`
only from `Order Placed`; self delivery `{status: 'In Transit', driverID,
driverId, driver, estimatedTimeToPrepare}` (its own delivery man); courier
`{status: 'Order Shipped', courierCompanyName, courierTrackingId}` only from
`Order Placed`; complete `{status: 'Order Completed'}` while the order is live;
cancel / reject `{status, cancelReason, cancelReasonCode, cancelledBy,
cancelledByName, cancelAction, cancelledAt}` only while the status is unchanged.
The store never writes `rejectedByDrivers`, `driverRejections` or `pod`.

Customer app writes on `rides` / `rental_orders` after creation: `paymentMethod`,
`paymentStatus`, `regionId`, a cancel (status, the reason fields, and the null
driver fields before acceptance), and the rental price-proposal fields
(`priceProposal`, `subTotal`, `listedPrice`; since 20 Nov `subTotal` /
`listedPrice` only in the counter-offer acceptance, section 1.5). Never
`rejectedByDrivers` or a driver's id.

### 1.5 Rental by the day and the booking note (`rental_orders`, client point 112)

APP-SPEC-112 section 5; tested by `finance/rules-test/test/rental_days.test.js`.

| Write | Rule |
|---|---|
| create (non-admin) | the caller's own new booking, as the Customer app writes it (`RentalHomeController.completeOrder` sets `status` `Constant.orderPlaced`; `RentalConformationController.placeOrder`, also behind `proposePrice` / "Propose my price", writes it with `setKnownFields`): `authorID` == the caller, `status` `"Order Placed"`, `driverId` / `driverID` absent or null. `allow create` matches only a document that does not exist; a write over an existing booking is an update (the guards below). The admin creates anything. And: `rentalType` absent (older Customer app versions: by the hour), `"hourly"` (then no `rentalDays` / `returnDateTime`) or `"daily"`: `rentalDays` an integer 1..365, `returnDateTime` a timestamp equal to `bookingDateTime` + `rentalDays` x 24 h (within one second; checked when `bookingDateTime` is a timestamp). `bookingNote` absent / null or a string of at most 500 characters. The price is not checked against `rental_packages` (as for hourly bookings before). |
| delete | the admin only. No app deletes a `rental_orders` document (a booking is cancelled with a status update); before 20 Nov any signed-in account could, so a customer could delete a 3-day booking and re-create it as 1 day. |
| `rentalType`, `rentalDays`, `returnDateTime`, `bookingNote` after creation | never changed (absent == null), except by the admin. No app writes them again (the Driver app's model never writes them back). |
| `subTotal`, `listedPrice`, `rentalPackageModel` after creation | the order's customer (`authorID`) only when accepting the driver's counter-offer (`RentalProposalService.acceptCounter`): `priceProposal.status` `countered` -> `accepted`, the order `Driver Pending` and offered to `priceProposal.counteredBy`, `subTotal` equal (as a number) to the stored `counterAmount`, `listedPrice` set once (from null) to the old `subTotal`, `rentalPackageModel` untouched. Any other account only with role `driver` (the named driver, a driver answering a proposal on an open booking, a company answering for its driver, the trip save that re-sends the order); the admin. |

Measured expression cost (padding probe, 20 Nov 2026): see `finance/rules-test/README.md`, "Rental by the day and provider subscriptions".

### 1.6 Provider subscriptions (client point 114)

APP-SPEC-114 section 5; tested by `finance/rules-test/test/provider_subscriptions.test.js`.

| Path | Read | Write |
|---|---|---|
| `provider_subscription_plans/{id}` | an enabled plan (`isEnable == true`) by anyone, signed out too (the Customer app's `providerId` + `isEnable` query); every plan by its provider (`providerId == me` query) and the admin | create: role `provider`, exactly the 12 keys of spec 3.1, `id` == the document id, `providerId` == uid, `regionId` (non-empty) / `sectionId` equal to the provider's own `users.regionId` / `section_id` (absent section = `''`), `title` 1..300 characters (not blank), `description` <= 5000, `photo` a string <= 2048 (`''` allowed), `price` a positive number as a string (`"20000"`, `"12.5"`), `expiryDay` `"30"` / `"365"`, `plan_points` a list (<= 100), `isEnable` bool, `createdAt` timestamp. Update (the app's mergeFields edit, the `{isEnable}` toggle): its provider, only those 12 keys (a key the panel added is kept but never added by the app), never `id` / `providerId`, `createdAt` kept unless the stored one is not a timestamp, a changed `regionId` / `sectionId` again the provider's current ones, the same value checks. Delete: its provider or the admin. |
| `provider_subscriptions/{id}`, `provider_subscription_payments/{id}` | `customerId == me`, `providerId == me` (queries must filter on one of them), the admin | the website's server (Admin SDK) only; the admin may correct one |
| `provider_subscription_checkouts/{psc_id}` | get: its customer, the admin (a missing one reads as missing); lists: the admin | the website's server (Admin SDK) only; the admin may correct one. 23 Dec 2026 (the client): no app writes a checkout any more, the app will pay through the server's API (`.qa/specs/APP-PAYMENT-API-PROPOSAL.md`); the app's create of 20 Nov (the request for the website's page) was removed from the rules and from the app |

The provider's region change (`ProviderRegion.change`: `{regionId}` on its `providers_services` and `providers_workers`, `users/{uid}` set merge) passes the existing rules (tested). Plans are not moved by a region change; they take the new region at their next edit.

The website's page of a request, `https://spideli.com/provider-subscription/app/{psc_id}`, is **dropped** (23 Dec 2026, the client: opening a spideli.com page is not possible; the web team builds a server API instead, `.qa/specs/APP-PAYMENT-API-PROPOSAL.md`). Until that API is wired the Customer app shows the plans and says paying in the app is coming soon; it writes nothing.

### 1.7 Event tickets (Spideli F5)

APP-SPEC-F5-EVENT-TICKETS sections 2, 3.3 and 4; tested by `finance/rules-test/test/event_tickets.test.js`.
Event Management is its own service, not Spideli Finance. The admin panel writes the catalogue; the
website's server (`App\Services\EventShop`, Admin SDK) prices and carries out every purchase, refund
and check-in, so the rules bind only the apps.

| Path | Read | Write |
|---|---|---|
| `events/{id}` | get: a published event (`isPublished == true`) by anyone, signed out too; a missing event reads as missing; list: queries filtering on `isPublished == true` (the Customer app's `sectionId` (+ `regionId`) and `categoryId` queries); the admin everything | the admin only |
| `event_categories/{id}`, `event_organizers/{id}` | everyone, every document (the app keeps `isActive != false` itself) | the admin only |
| `event_orders/{id}`, `event_tickets/{id}` | the buyer (`userId == me`; lists must filter on it), the admin | the admin only (the server purchase, refunds and Check-in bypass the rules); no client write, so nobody changes a price, `sold` or a ticket's status |
| `event_organizer_payouts/{id}` | the admin | the admin |
| `event_checkouts/{evc_id}` | get: its customer, the admin; a missing request reads as missing (the app's server read after a lost create); lists: the admin | create: the signed-in customer for itself, exactly `{id (== doc id, evc_ + letters / digits), eventId, customerId (== uid), method (wallet, mycoolpay, mypvit, sebpay_cm, sebpay_gn, pispi), items (a list of 1..20 entries), quantity (int 1..100, <= the event's maxPerOrder, 10 when absent or not a number), regionId, sectionId (equal to the event's), source: 'app', status: 'created', createdAt: request.time}`; the event exists, is published and its `status` is not `canceled`; no price or amount. Update / delete: the admin |

Decisions and limits:

- An **unpublished** event is refused to everyone but the admin, its ticket holders included (rules cannot
  find a ticket by event). The app's tickets list must not depend on `events/{eventId}` (the order's
  `eventTitle` is readable) if the admin unpublishes an event that has sold tickets.
- A **postponed** event can still be requested (only `canceled` is refused, as asked); the server decides
  whether it sells (spec 2.3: buying only while Available or Almost sold out). Ended events (`endAt` /
  `startAt` past) are not checked by the rules either.
- **The server must re-check** what the rules cannot loop over: each `items` entry (keys `ticketTypeId`,
  `quantity`, `holderNames`; an active ticket type of this event; an int quantity >= 1; the quantities
  summing to `quantity`; `holderNames` a list of that many strings), the tickets left per type
  (`sold + quantity <= quantity`), the event not Ended / Postponed / sold out, the region's gateways, and
  every price and commission (the request carries none).
- Expression cost of the app's create: about 255 of 1000 (padding probe, `finance/rules-test/README.md`).
- **The website's page of a request, `https://spideli.com/events/app/{checkoutId}`** (decision of 1 Dec 2026;
  `EventCheckouts.page`). Once the request is created, the app opens it in its in-app browser for every method,
  the wallet included, with `Authorization: Bearer <Firebase ID token>` on the first load and on Retry only.
  Android's WebView drops the header on a redirect, so verify the token (`uid == customerId`) on the first answer
  and keep a session. **16 Dec 2026: not deployed, live answers the generic 404** for any id, as an unknown route
  does, so every ticket purchase ends on "Could not open the payment page." (client point 64). The app's request
  and this address stay as they are: once the page is live, purchases work with no app update. For the web team:
  - Accept a request in `paying` when the gateway returns to the page (the return URL comes back here, and Retry
    loads it again in any status). Show the final statuses (paid: `completed`, `paid_not_credited`,
    `refunded_sold_out`; `failed` with its reason; expired; cancelled) as a message instead of refusing.
  - Expire a `created` request after 20 minutes: the app reuses an unfinished request for 15 minutes
    (`WebsiteCheckouts.goesOn`), so it must still be payable then. Write the expiry as `failed` with a
    `failureReason`: the app reads only the statuses above, and an unknown one (`expired`) keeps its browser
    waiting, then reads "Payment not confirmed".
  - Never answer a bare 404 or 5xx on this known route (an unknown or foreign id, an expired or finished
    request): render the site's message page with the reason (200, or 403 / 410 / 422), as `/finance/topup/{id}`
    does. The app turns this page's 404 or 5xx into "Could not open the payment page." with Retry. Since client
    point 64, a 404 before the page was ever shown also says "This payment page is not available right now. You
    were not charged." and Back leaves without asking, so a 404 must never follow a payment taken.
  - Take no money on the page's first load: the wallet pays once the customer confirms on the page shown, a
    gateway only after its own page. The app also lets the customer leave without "Leave the payment?" when the
    page never showed because the load got no answer at all (no connection); it then reads the request once
    more (3 s) and tells its status.
  - (#114's `/provider-subscription/app/{psc_id}` is dropped: 23 Dec 2026, a server API instead, section 1.6.)

### 1.8 Tontine late penalty and administrators (Spideli Finance F23)

APP-SPEC-F23-TONTINE-PENALTY-ADMINS sections 3 to 6; tested by
`finance/rules-test/test/tontine_penalty.test.js`. The admin's daily job (Admin SDK) records the
penalties; the app only pays them.

| Path | Read | Write |
|---|---|---|
| `tontines/{id}` `penaltyAmount`, `penaltyGraceDays` | as the tontine | at creation only. `penaltyAmount` an int >= 0 (absent = 0; a double, text or null is refused); above 0 only when `finance_settings/{regionId}_tontines.penalty.enabled`, at most `penalty.max[currency]` (missing = no limit; `0` is a limit of 0), with `penaltyGraceDays` equal to the region's `penalty.graceDays` (absent = 0). `penaltyGraceDays` an int 0..60. The settings document was read already (no extra read) |
| `tontines/{id}` `adminIds` | | by `createdBy` only, `adminIds` (+ `updatedAt`) alone: exactly one uid added or removed, `createdBy` still in the list, that member's `tontine_members` document `active` before and its `role` `admin` / `member` after the batch; an added one is in `memberIds` |
| `tontines/{id}` `createdBy`, `resumedAt`, `penaltiesClosedAt`; `tontine_cycles/{id}` `penaltyCheckedAt`, `penaltyOutcome`, `penaltyCount` | | the admin only (refused by the key lists of the creates and updates) |
| `tontine_members/{tid}_{uid}` `role` | | by the tontine's `createdBy` only, `role` (+ `updatedAt`) alone, an `active` member other than themself, the value what `adminIds` says after the batch. An invitation carries the tontine's `penaltyAmount` / `penaltyGraceDays` (absent = 0) |
| `tontine_penalties/{cycleId}_{uid}` | `userId`, `beneficiaryUserId`, the tontine's `adminIds` (one get of the tontine), the admin | update by `userId`, `owed` -> `paid`, exactly `status`, `txId`, `reference`, `paidAt` (server time), with its posting in the same request; create, delete, waive: the admin |
| `ledger_transactions/{txId}` type `tontine_penalty` | its `userIds` | 2 lines, the member's own wallet (kind `wallet`, theirs, the currency; any id, an older wallet's too) -> `wallet_{beneficiary}_{currency}`, both the penalty's amount, `source {kind: 'tontine_penalties', id}`; for this type only, the spec's shape: no `funding`, `createdBy` `user:{uid}` (the usual shape passes too; every other type stays strict). Both accounts in the same batch. Never from a pocket or a gateway |

Limits: the rules do not tell a penalty's `regionId` from the posting's; removing a member
(`TontineWrites.removeMember`: `status: 'removed'`, `memberIds`, with F23 `adminIds` / `role`) has no rule in
this draft, before F23 either: it is refused to clients and left to the admin; taking the role back from a
member who is no longer `active` is the admin's too.

### 1.9 Loan Centre loans without a vote (Spideli Finance F25)

APP-SPEC-F25-LOAN-CENTRE-NO-VOTE section 4; tested by `finance/rules-test/test/loan_centre.test.js`.
A Loan Centre loan (`fLoanCentre`): `visibility == 'public'`, or no `groupId` and `visibility` not `'group'`.

| Path | Read | Write |
|---|---|---|
| `loan_offers/{loanId}` | public and `status == 'funding'`: every signed-in account (get, and the list `where visibility == 'public' and status == 'funding'`); another public one: get by the loan's borrower (one get of the loan), get and list by the admin; a group's copy: every signed-in account, as before (lists ask for `visibility == 'group'` or a `groupId`; an unfiltered list is the admin's) | a party to the loan (borrower, lender, voter, guarantor), as `LoanPlans.offerSync` writes it; never `publishedAt`, `approvedBy`, `approvedAt` (nor `borrowerId`). `visibility`, and `regionId` whenever it is written, are the loan's own. A group's copy, and a Loan Centre one before publication (loan `guarantor_pending`, `submitted`, `under_review`, `voting`, `rejected`, `cancelled`): the fields of `LoanPlans.offerCopy` and `regionId` (17); on a Loan Centre loan the copy's `status` is the loan's, never `funding`. A Loan Centre copy once published (any other loan status): an update only (a missing copy is not made again) of `status` (the loan's, never `funding`), `fundedAmount` (always the loan's), `updatedAt` (the request's time) and `regionId` (the loan's, only onto a copy without one); its terms are the panel's |
| `loan_applications/{id}` | get as before (a funding Loan Centre loan is read by every signed-in account, to lend); list: the borrower, the guarantor, a voter, a lender (each by its own filter) and the admin, never the published loans by others (the whole documents name the borrower, the guarantor and the documents): the Loan Centre lists `loan_offers` | a supporting document is added by the borrower in `guarantor_pending` too (before: from `submitted`); `funding`, `approvedBy`, `approvedAt`, `publishedAt` by the admin only (no client update has these keys; `funding` only came from a vote). A vote is never counted nor closed on a Loan Centre loan; cancelling, the guarantor's answer, fundings, the agreement and repayments as before; group loans unchanged |
| `loan_fundings` create, `loan_agreements` create | as before | Loan Centre: any account but `borrowerId` and `guarantor.userId`, no voters read; a group's loan: its `eligibleVoterIds`, as before. `status == 'funding'`, at most what is left (as before) |
| `loan_votes` create | as before | refused on a Loan Centre loan |

Limits: before publication a copy's terms are not compared with the loan's (a party could write a wrong `amount` on it):
the panel must write the copy's terms from the loan, whole, when it publishes; lending reads the loan. A group's copy
is not compared either. `loan_applications` of a funding Loan Centre loan still names its borrower to whoever reads it to lend.
The guarantor's consent before publishing is checked by the panel (Admin SDK), not here.

### 1.10 Automatic payment of a tontine contribution (Spideli Finance F29)

APP-SPEC-F29-TONTINE-AUTOPAY sections 3 and 6; tested by `finance/rules-test/test/tontine_autopay.test.js`.
The app records the authorization; the admin's daily job (Admin SDK) pays.

| Path | Read | Write |
|---|---|---|
| `tontine_autopay/{tontineId}_{uid}` | get (missing too) and list (`where userId == uid`): the member only, not the tontine's administrators | create and change: an `active` `tontine_members` record in `memberIds` (not `restricted`), a `forming` or `active` tontine, not restricted for `tontines`, its amount, currency and region (an old tontine without one: one of the caller's regions offering Finance), `finance_settings/{regionId}_tontines.autopay.enabled`, `daysBefore` 0..`maxDaysBefore` (missing = 7, at most 30), the wallet or the member's own active pocket in that currency, `consentText` 1..2000, every change a new `consentAt`. Stop (`enabled: false`, `updatedAt`): the member, always. `last*`, `id`, `tontineId`, `userId`, `createdAt` never change; never deleted |
| `tontine_contributions`, `tontine_payouts` | as before (missing reads as missing) | as before: create-only, `autopay` refused to a client |

### 1.11 Account deletion (F30)

APP-SPEC-F30-ACCOUNT-DELETION section 6; tested by `finance/rules-test/test/account_deletion.test.js`.
The website's `POST /api/delete-user` (service account, rules do not apply) checks and deletes.

| What | Client | Admin (claim or role) |
|---|---|---|
| `users/{uid}`, `providers_workers/{uid}` delete | nobody: not the account, not its company, store or provider | yes |
| `vendors/{id}` delete (beyond section 6: deleting it and creating the same id again would change `author`, the owner of its staff) | nobody | yes |
| `users` `role`, `isOwner`, `ownerId`, `vendorID` | never changed by the account or anyone else; kept: a store owner (role `vendor`) selecting a store it authors, sign-up, owners creating their staff | yes |
| `users` document without a `role` (legacy stub) | keeps its `ownerId`, `isOwner` and somebody else's `vendorID`; takes no role while it has an `ownerId` or such a `vendorID` | yes |
| `providers_workers.providerId`, `vendors.author` | never changed | yes |
| creating staff over a worker's uid, or a worker over the uid of a `users` profile (an update of an existing profile was already guarded) | refused (the creator could then delete that account as its own) | yes |
| `vendors.ownerDeleted`, `providers_services.ownerDeleted` | never set, changed or cleared (absent = `null` = `false`); a service that has it is not deleted | yes |
| `vendor_orders`, `rides`, `parcel_orders`, `rental_orders`, `provider_orders`, `booked_table`, `event_*`, `wallet`, `payouts`, `driver_payouts` delete | nobody (no app deletes one, checked 4 Dec: section 3) | yes |
| Finance records delete | already closed; kept: the user's own address book, saved bills and a `received` financing document | as before |
| reading a missing profile (`users`, `providers_workers`, `vendors`) | reads as missing, as before (history lines of deleted people) | yes |

`wallet_amount` is unchanged (known gap, section 4 item 1).

**When to publish.**

1. The deletes of `users`, `providers_workers` and `vendors`: **only with or
   after the app release that uses `/api/delete-user`**. Every older version
   deletes the profile (and the store) itself first: its "Delete account", the
   company's "delete driver" and the provider's "delete worker" would fail with
   `permission-denied`. Until the release is out, keep the earlier lines:
   `allow delete: if signedIn() && (userId == uid() || fleetOwnerOf(resource.data) || isAdmin());`
   (`users`), `(workerId == uid() || worksForMe(resource.data) || isAdmin())`
   (`providers_workers`), `(txt(resource.data, 'author') == uid() || isAdmin())`
   (`vendors`). Older versions still installed after that cannot delete accounts:
   force the update first.
2. Everything else here (ownership fields, `ownerDeleted`, orders, payouts) does
   not depend on the release.
3. Check the website and the store / provider panels first (not in this
   repository): none may delete a store, an order or a payout, or clear an
   owner's `vendorID`, from a Firebase client session.

**Spec question 9.3 (may a client delete `users/{uid}` or change `role`, `ownerId`, `vendorID`?)**

| | Live rules today | Draft before 4 Dec (never published) | Draft now |
|---|---|---|---|
| delete `users/{uid}` | yes: the live rules are open | the account itself; a company its driver | no |
| delete `providers_workers/{uid}` | yes | the worker; its provider | no |
| change `role`, `ownerId`, `providerId`, `author` | yes | no (except a legacy `users` document with no role, which could drop `ownerId`) | no |
| change `isOwner` | yes | not raised, but the account could drop it | no |
| change `vendorID` | yes | yes: any account could clear it, or point it at a store it created itself (a delivery man became independent) | only a store owner, among its own stores |
| delete an order, a payout | yes | yes (`rental_orders`, `wallet`, `event_*`: no) | no |

Found while checking, not changed: the Driver app creates a company driver with
`isAutoVerify: true` while driver verification is off in the panel
(`DocumentVerification.initialFlags`); the draft already refused a staff create
with `isAutoVerify: true`. Decide before publishing: send `false` from the app,
or allow it while that verification is off.

Rules cannot close these; the server must: a worker's sign-in may also create a
`users/{uid}` customer profile (the same Firebase account), so the endpoint
should look at `providers_workers/{uid}` first; a sign-in whose profile does not
exist yet can still be claimed as staff by a store, a company or a provider
(rules cannot read Firebase Auth); a deleted account's ID token stays valid for
up to an hour.

### 1.12 Tontine pot, duration and restart (Spideli Finance F31)

APP-SPEC-F31-TONTINE-POT-DURATION-RESTART sections 3 and 6; tested by
`finance/rules-test/test/tontine_pot.test.js`. **A tontine without `potAmount` is
checked exactly as before** (one cycle per member, `tontine_payouts/{cycleId}` of what
was collected, `tontine_penalties/{cycleId}_{uid}`).

| Path | Write |
|---|---|
| `tontines/{id}` `potAmount`, `durationCycles` | at creation only, both or neither: ints > 0 (a double, text or null refused), the pot shared as `fPotShareOk` says: with `membersLimit >= durationCycles`, `contributionAmount * durationCycles == potAmount` (so the contribution is a whole `pot / duration`; 10,000 / 3 is refused); with fewer places than cycles (client point 69), `durationCycles % membersLimit == 0` and `contributionAmount * membersLimit == potAmount`, each member receiving the pot `durationCycles / membersLimit` times (3 places, 12 cycles, a pot of 3,000: 1,000 each, 4 turns each; 5 places for 12 cycles, or a pot of 3,500 for 3 places, refused); `durationCycles <= finance_settings/{regionId}_tontines.pot.maxCycles` when it is a number, only when `pot.enabled`. Checked by the creator's admin membership written in the same batch (`fMemberSelfAdminOk`): one more call in the tontine's own rule made a refused create pass the 1000-expression limit |
| `tontines/{id}` `previousTontineId`, `round` | at creation only, both or neither, only when `restart.enabled`: an existing tontine, not this one, `completed`, its `createdBy` the caller, the same `regionId`, `currency`, `type` (absent = group) and `sponsorId`; `round` an int, the old one's (absent = 1) + 1. **The new id is `{previousTontineId}_r{round}`**, `round` any number above the old one's (F32: after a cancelled restart the app takes the next free round). One restart per round id; that only one restart is not cancelled is the app's and the admin audit's. The old tontine is never written |
| `tontines/{id}` start | as before, plus: with a pot, `memberIds.size() >= durationCycles`, or with fewer places than cycles (client point 69) `memberIds.size() == membersLimit` (every place taken), cycles `{tid}_1` (collecting) and `{tid}_{durationCycles}` exist after the batch |
| `tontine_cycles/{tid}_{k}` create (the start batch) | with a pot: `k <= durationCycles`; `beneficiaryUserIds` a list of 1..6 members of `memberIds`, no duplicate, size `floor(m k / d) - floor(m (k-1) / d)` (`m` = `memberIds.size()`, `d` = `durationCycles`), or 1 when `m < d` (client point 69), `beneficiaryUserId` its first, `expectedAmount = contributionAmount * m` (as before). Without a pot: no `beneficiaryUserIds` |
| `tontine_cycles` update | `beneficiaryUserIds`, `beneficiaryUserId` never change (no branch lists them). `paid`: with `beneficiaryUserIds`, when every `tontine_payouts/{cycleId}_{uid}` of the list is `paid` after the batch (one read each, hence at most 6); without, as before |
| `tontine_payouts/{cycleId}_{uid}` create | with a pot, only in the transaction that completes the cycle (cycle `collecting` -> `payout_pending`), `uid` = `beneficiaryUserId`, in the cycle's `beneficiaryUserIds`, `amount == potAmount`, the other fields as before; **that transaction must create every payout of the list** (the cycle's update reads each, `pending_approval` after the batch), or the pot would stay locked. Without a pot: only `{cycleId}`, as before |
| `tontine_payouts` approve (`paid`) | unchanged rule for both forms: an admin not the beneficiary, the current cycle, the posting `tontine_{tid}` -> beneficiary's wallet of the payout's `amount` (= `potAmount`, never `collectedAmount`), F21's commission on it as the third line; the pot account never below 0 (`fPostingDeltaOk`). The cycle, the next cycle and the tontine (`currentCycle`, `completed` after cycle `durationCycles`) only with the cycle's last payout, and **the last payout must close the cycle in the same transaction** (`fLastPayoutClosesOk`; nothing else could) |
| `tontine_penalties/{cycleId}_{uid}_{beneficiaryUid}` | the admin creates them; the member pays each as F23 (`fPenaltyPaidOk` reads the record, never its id) |
| `tontine_members` invitation | carries `potAmount`, `durationCycles` (and `previousTontineId`, `round`) exactly when the tontine has them, equal to the tontine's: an invitation without them to a pot tontine is refused (spec 5.1.4) |
| `financial_accounts/tontine_{tid}` read | every member and admin of the tontine (already so) |

Limits (not provable here): that a member is in one cycle only across the
plan (each cycle is its own write; the sizes add up to `m`, so a member twice
means another is never paid; the admin's audit shows it); that the plan follows
`payoutPosition`.
With fewer places than cycles (client point 69) each member is the beneficiary
of `d / m` cycles. That cycle k pays `order[(k - 1) mod m]` (the payout order,
the same every round, so each member `d / m` times and once in each round) is
not provable here either: each cycle is its own write and does not read the
others. **The admin's audit must show it** (`docs/SPIDELI_FINANCE_ADMIN_WEB_SPEC.md` 6.8).
A cycle has at most 6 beneficiaries, so `ceil(members / durationCycles) <= 6`
(the app must refuse a larger plan; 18 / 12 and 30 / 6 pass). F32 will define
changes before the first cycle; nothing of F31 changes after creation now.

### 1.13 Modify or delete a tontine before its first cycle (Spideli Finance F32)

APP-SPEC-F32-MODIFY-DELETE-TONTINE sections 3 and 6; tested by
`finance/rules-test/test/tontine_modify.test.js`. Only `createdBy`, only while `forming`
without `startedAt` (another administrator: refused).

| Path | Write |
|---|---|
| `tontines/{id}` modify | only `name`, `description`, the terms (`contributionAmount`, `potAmount`, `durationCycles`, `frequency`, `startDate`, `payoutOrderMethod`, `penaltyAmount`, `rules`, `membersLimit`), `termsVersion`, `memberIds`, `updatedAt` (server time). Name / description only: `termsVersion` and `memberIds` unchanged. A term: `termsVersion` = (old, absent = 1) + 1 (int), `memberIds` = `[createdBy]` if the creator was in it, else `[]` (professional); `adminIds` = `[createdBy]` (F23 administrators are invited again as members). Each changed setting checked as at the creation: frequency, payout order, `minContribution`, `minMembers`..`maxMembers` and not below the members (`memberIds` before), the penalty only when `penaltyAmount` changes (offered and within the region's max; the grace days stay the tontine's own, never compared with the region's current ones), `pot.enabled` / `maxCycles` only when the pot or duration changes; a pot tontine keeps a pot (both fields), one without never gains one; the pot shared as at the creation always (`fPotShareOk`: `contributionAmount * durationCycles == potAmount` with `membersLimit >= durationCycles`; with fewer places than cycles, client point 69, `durationCycles` a multiple of `membersLimit` and `contributionAmount * membersLimit == potAmount`, so 3 places for 12 cycles at 1,000 moved to 4 places come with 750, a change of terms). Never changed: `currency`, `regionId`, `type`, `sponsorId`, `createdBy`, `potAccountId`, `commissionPercent`, `penaltyGraceDays`, `previousTontineId`, `round`, `status` (but cancel), `adminIds` with it |
| `tontines/{id}` cancel | `status: 'cancelled'`, `cancelledAt` (server time), `cancelledBy` = caller, `cancelReason` absent or a string <= 500, `updatedAt`; its pot account `tontine_{id}` missing or balance 0. After it: **no update** of the tontine (F23 administrators included), of its members (accept, decline, invite, role, positions), and no start, so no cycle or contribution. **No client deletes a tontine** (no delete rule) |
| `tontine_members` on a term change | by the creator, not its own, in the batch where `termsVersion` moves: `active`/`invited` -> `invited`, `reinvitedAt` (server time), `termsVersion` = the tontine's new one, out of `memberIds`, `role` `member` (an administrator too); only `status`, `role`, `reinvitedAt`, `termsVersion`, `tontineName`, the copied terms (`contributionAmount`, `currency`, `frequency`, `membersLimit`, `startDate`, `rules`, `payoutOrderMethod`, `commissionPercent`, `penaltyAmount`, `penaltyGraceDays`, `potAmount`, `durationCycles`, `previousTontineId`, `round`), `updatedAt`; each equal to the tontine's (absent where an invitation may omit it) |
| `tontine_members` on cancel | by the creator, in the cancelling batch: `invited` -> `removed` (+ `removedAt`, `updatedAt`, server time) |
| `tontine_members` accept | as before, and the invitation's `termsVersion` (absent = 1) equals the tontine's. A new invitation carries the tontine's `termsVersion` (absent when 1) |
| `tontine_changes/{id}` | create only: `{id, tontineId, changedBy == uid, createdAt == request.time, termsChanged bool, changes (list 1..20)}` by the creator, the tontine `forming` and written in this batch (`updatedAt == request.time`), `termsChanged` == whether `termsVersion` moved. Read (get, and list `where tontineId == id`): the tontine's members and admins, and a person whose `tontine_members/{tid}_{uid}` is `invited`. Never updated or deleted |

Limits: that every member is invited again on a term change, and that the
`tontine_changes` record is written at all (no id to read), are the app's and
the admin audit's; open invitations are not counted against `membersLimit`; the
`changes` entries are not checked one by one. The member rule now picks its
branch with ternaries: as `||` branches, a refused member write passed the
1000-expression limit on the emulator.

### 1.14 Spideli Real Estate

APP-SPEC-RE-REAL-ESTATE-MODULE section 6 and APP-SPEC-RE3-PAID-ESTIMATE section 4; tested by
`finance/rules-test/test/real_estate.test.js` (15 tests). The admin panel writes the types, the region
settings and the agencies and reviews the properties (`status`, `review`, `refusedReason`, `featured`,
`publishedAt`); the agencies' panel and every payment work through the server (Admin SDK, no rules).
Paid estimates (RE3, 9 Dec 2026: `kind 'estimate'`) are created by the website's server at payment,
answered and refunded by the servers (the money moves with the answer) and only read by the apps:
an app's create refuses the kind, the client's cancel refuses an estimate (added 9 Dec), and the
money fields (`price`, `commission`, `agencyEarning`, `commissionRate`, `payment*`, `paidAt`,
`answerBy`, `settledAt`, `refundedAt`, `refundReason`) and the status `expired` are in no app write.
`re_estimate_checkouts` has no match: the server's and the admin's (the final wildcard).

| Path | Read | Write |
|---|---|---|
| `re_property_types/{id}`, `re_settings/{regionId}` | everyone, signed out too | the admin |
| `re_agencies/{id}` | everyone (keep only public fields in it: a subcollection is the admin's alone) | the admin (and the service account) |
| `re_properties/{id}` | a published one (`status == 'published'`): everyone, signed out too (the Customer app's `sectionId` + `status == 'published'` query); any other: its `ownerId`, a user whose `users/{uid}.agencyId` is its `agencyId`, the admin; a missing one reads as missing | create by the owner: exactly the app's fields (`RealEstateRules.ownerPropertyWrite`), `id` = doc id (`rep_<ms>_<1..10 a-z0-9>`), `managedBy 'owner'`, `ownerId` = me, `agencyId` / `agentId` `''`, `featured false`, `createdBy 'owner:<uid>'`, `createdAt` / `updatedAt` server time, a Real Estate section of mine, my `regionId`. Status (spec 2.7): `draft` (new, or a draft saved again); `pending` with 1..`maxPhotos` photos and `private/ownership` there after the write; `published` (+ `publishedAt` = server time) only when the region's `reviewProperties` is off, I am approved (`isDocumentVerify` or `isAutoVerify`) and the proof is there. Update by the owner: an owner-managed property of mine, not `rented` / `sold` / `archived`; only the app's keys; never `id`, `ownerId`, `agencyId`, `agentId`, `managedBy`, `sectionId`, `regionId`; `featured false`; the same status rule (a published or refused property becomes `pending`; never back to `draft`). Never `review`, `refusedReason`, `refused`, `rented`, `sold`, `archived`. Delete: the admin |
| `re_properties/{id}/private/ownership` | the property's owner, its agency's users, the admin; a missing proof reads as missing (the owner's first save reads it in its transaction) | `{type, url, uploadedAt, uploadedBy}` only, by the owner of the owner-managed property as it is after the write (same transaction) with `uploadedBy 'owner:<uid>'`, or by its agency's user with `'agency:<uid>'`; `url` http(s); `uploadedAt` server time unless the url is kept (changing only `type`); never on a rented / sold / archived property. Other `private/*` documents: the admin |
| `re_requests/{id}` | its client, the property's `ownerId`, its agency's users, the admin (lists filter on `clientId`, `ownerId` or `agencyId`); a missing request reads as missing | create by the client: exactly the app's 17 fields (`RealEstateRules.newRequest`), `id` = doc id (`rer_<ms>_<10>`), `clientId` = me, `status 'new'`, `source 'app'`, server times; the property published, not mine (`ownerId`, `agentId`), its `ownerId` / `agencyId` / `agentId` / `sectionId` / `regionId` / `currency` copied; `kind` visit always, rent when its purpose is rent / both, buy when sale / both; message <= 1000; 0..2 preferred dates (1..2 for a visit); `offeredPrice` null, or > 0 on a buy. No answer, no payment field. Cancel by the client while `new`, never a paid estimate: only `status 'cancelled'`, `cancelledAt`, `updatedAt` (server time). Answer by the owner when `agencyId == ''`: only `status`, `answer {text, visitAt?, by 'owner:<uid>'}`, `answeredAt`, `updatedAt` (server time); new -> in_progress / visit_planned / done / refused, in_progress -> visit_planned / done / refused, visit_planned -> done / refused; `visit_planned` needs `visitAt`, `refused` a text; never `cancelled`. Delete: the admin |

Decisions and limits:

- **One open request per client, kind and property** is the app's check: rules cannot query (the ids
  are `rer_<ms>_<random>` as the spec fixes them). The server can enforce it on write if needed.
- **An agency answers** its requests through its panel (server or admin): the rules give its users read
  access only. Add an `agency:<uid>` answer branch if the panel answers from a client session.
- **Proofs in Storage**: `storage.rules.draft` (repo root) - `real_estate/**` public read, new files by
  signed-in users, replaced or deleted in one's own folder; `real_estate_private/{uid}/**` read and
  written by its uploader and the admin only. The live Storage rules are open today: merge with care
  (the file's header says how); `finance/qa-env/storage.rules` has the same two blocks. Checked on
  the Storage emulator (9 Dec 2026): photo upload / read, a PDF as a photo refused, signed-out refused,
  proof read by its uploader only, proof in another's folder refused. The emulator checks every upload
  as a `create`, an overwrite too, so `create` allows an existing file only in one's own folder
  (`resource == null || request.auth.uid == folder`): the same result live, where it is an `update`.
  The website's estimate photos (RE3b) go to `real_estate/estimates/{customerUid}/`: their own match
  (the client writes and removes JPG / PNG / WEBP under 8 MB in their folder, anyone reads with the
  link), and the general `real_estate/{folder}` match leaves the `estimates` folder out, else any
  signed-in user could add files there (its folder name is never a uid).
- **Lister on the property page**: a guest cannot read `users/{ownerId}`, so the Customer app shows
  "Owner" without a name for a signed-out visitor; an `ownerFirstName` on the property (written by the
  owner's app, and by the admin for older ones) would fix it.
- `sectionIds` / `serviceTypes` are locked only for accounts with the Real Estate service, so a delivery
  driver's "Change sections" keeps working; for other companies they stay free as before.

### 1.15 Spideli Carpool for people

APP-SPEC-CARPOOL-PEOPLE-2-BOOKING-AND-MONEY section 4, with the phase 1 fields of APP-SPEC-CARPOOL-PEOPLE.md
(10 Dec 2026); tested by `finance/rules-test/test/carpool.test.js` (13 tests). A customer publishes rides from
the Customer app, approved by the admin when the section asks for it (`carpoolSettings.publishNeedsVerification`,
true when missing): `users/{uid}.carpoolDocumentVerify`
is now a privileged key (nobody raises it on their own document or at sign-up; no other account, store or
fleet owner changes it; dropping it on one's own document is allowed, like `isDocumentVerify`). Passengers book
and pay on the website: its server writes `carpool_checkouts`, `carpool_bookings`, `carpool_rides.bookedSeats`
and the wallet lines (Admin SDK, no rules), and its job `carpool:money` refunds and pays out from the statuses.
The apps write statuses only.

| Path | Read | Write |
|---|---|---|
| `carpool_rides/{id}` | any signed-in user (get); lists: `status == 'published'` (the search) or `driverId == me` (My rides) | create by a customer with a profile, approved when the section asks for it: exactly the app's 22 fields (`CpRules.newRide`): id `cpr_<ms>_<10 chars>`, `driverId` me, `status 'published'`, server times, a section whose `serviceTypeFlag` is `carpool-service`, a departure ahead and within 183 days, points `{name, address, latitude, longitude}`, at most 5 stop-overs and one leg `{from, to, distanceKm, price > 0}` per part, `distanceKm` (> 0 or null), `durationMin` (whole minutes or null), `vehicleId` one of my cars and `vehicle` its copy (the same plate and seats), `totalSeats` 1 to the car's seats - 1, `luggage` 0 to 5, `womenOnly` only by a customer whose `gender` is `female`, notes up to 500; never `bookedSeats`. The driver: published → ongoing from 2 hours before departure; ongoing → completed; published / ongoing → cancelled with `cancelledBy 'driver'`, a reason (1 to 300) and `cancelledAt` the server's time; each with `updatedAt` only. The admin: anything (`completedBy 'admin'`, `completedAt`). |
| `carpool_bookings/{id}` | its `passengerId` and its `driverId` (lists filter on one of them), the admin; a missing booking reads as missing | created by the server only; the driver: requested → accepted before `departureAt` while the ride is published or ongoing, requested → refused; the passenger: requested / accepted → cancelled with `cancelledBy 'passenger'`, a reason and `cancelledAt` the server's time, while the ride is published and before its departure; each with `updatedAt` only: never an amount, `paymentStatus`, `seats` or `refundReason` |
| `carpool_checkouts/{id}` | the admin | the server (no match: the final wildcard) |
| `carpool_vehicles/{id}` | its `userId` (lists filter on it), the admin; a missing car reads as missing | its owner: the app's 15 fields (`CpRules.vehicleWrite`): id `cpv_<ms>_<10 chars>`, a type, make and model, a plate (1 to 20), a colour (1 to 40), the year (1950 to 2100) or null, 2 to 9 seats, up to 4 photo links; `createdAt` set once, `updatedAt` the server's; removed by its owner |
| `carpool_reviews/{bookingId}_{fromId}` | its `fromId` and `toId` (lists filter on one of them), the admin; a missing review reads as missing | created once by the booking's passenger (about its driver) or driver (about its passenger) when the booking is completed, or accepted on a completed ride: 1 to 5 stars, a comment up to 500, in the same write as the rating it adds (below); never changed or removed by an app |
| `users/{id}` carpool keys | as before | `carpoolReviewSum` / `Count` / `Last` are privileged: only a review's writer changes them, in the review's write (the count + 1, the sum + its stars, Last its id, the review new); never on one's own account or at sign-up. `gender` (`male` / `female`), `carpoolBio` (up to 500) and `carpoolPreferences` (the four codes) are the account's own: no other account changes them |
| `wallet/{id}`, carpool lines | as before | no app creates or changes one: `serviceType 'carpool-service'`, ids `refund_carpool_*`, `earning_carpool_*`, `cpb_*_c`, `cpc_*_r`, or an `order_id` `cpb_*` / `cpc_*`; the admin may |

Decisions and limits:

- **The plate** is in the ride, which every signed-in user reads (section 4, item 16): the apps show it only
  once the driver accepts (spec 3.4).
- **The start window** (2 hours before departure) keeps a driver from closing the passengers' free
  cancellation by starting the ride days ahead (a passenger cancels only while the ride is published).
- **A finished ride is the driver's word**: the rules cannot check that it took place; the admin completes or
  cancels forgotten rides.
- **Field names** of the ride are phase 1's (APP-SPEC-CARPOOL-PEOPLE.md 2.5: `totalSeats`, `vehicleId`,
  `vehicle`, `legs [{from, to, distanceKm, price}]`, `luggage`, `womenOnly`); check the website reads the same
  before merging.
- **Not checked by the rules** (the app checks them; the website's server should too): the price against the
  section's suggestion (`priceVariationPercent`), the hours between two rides of a driver
  (`hoursBetweenRides`: a query), a leg's points against the route and its length, and Verify Booking
  (`bookingNeedsVerification`: the website's server creates the bookings).
- **Expression budget**: a ride with 5 stop-overs and 6 legs passes with about 150 of the 1000 expressions a
  request may evaluate to spare (measured 10 Dec 2026 by padding the rule). Each use of a function's argument
  evaluates its path again, so the checks are short: a point is `keys().hasOnly`, a name `> ''` and two
  numbers; a leg its keys and price; the guards test the list's size first (an index past the end is an
  error that still evaluates the rest of the check).
- **The ride's region** (client point 68, 16 Dec 2026; `CpRules.rideRegion`, the Customer app): the live zones
  serve a country region and a city region ("Yaounde": Cameroun + Yaounde-Cameroun), and the app found a
  ride's region only in a zone of one region, so every ride from Yaoundé or Douala was refused with "Spideli
  does not serve the place where the ride starts yet." A ride now takes one of the regions of the zones at
  its start, in the order of the parcel flow and traffic pricing (`ParcelPricing.orderRegionCandidates`: the
  customer's own region first when it is one of them, then the region served by the fewest zones, so
  Yaounde-Cameroun before Cameroun); outside every zone, the customer's region, else the region of their
  shipping requests (their `regionIds` in the section, else the section's region of their `countryISOCode`).
  Only published regions, and only the Carpool section's `regionIds` when it lists any; the region needs a
  currency code. A start that no such region serves is refused, never filed under the customer's region of
  another place; the service checks again with the section as the server has it. Rides therefore carry the
  city regions' ids: the item types' `priceLimits` must be keyed by them (or the section must list Cameroun
  only), and the website's ride search should show the visitor's same-country regions, as the app's does.
  The rules are unchanged (`regionId > ''`). On live, "Worldwide" (a deleted region + India) matches nearly
  every visitor (APP-SPEC-WEB.md 3), so a start outside the city zones (Edéa) is inside a zone. It is refused
  when the section lists Cameroon's regions, and filed under India in INR when the section lists none (the
  old code refused it). The Carpool section should list its regions. 17 Dec 2026: only the regions of the
  customer's phone country (`countryISOCode`) counted, so a customer with an Indian (+91) or Gabonese number
  was refused in Yaoundé (or filed under India in INR where "Worldwide" overlaps the city's zone). 21 Dec
  2026: only Spideli's published regions of the country where the ride STARTS count (`CpRules.homeCountry`,
  `CarpoolService.withCountry`): the start place's own country (Google's place details or the map's address;
  a published ride's place is geocoded by the phone), and a start in a country with no published region is
  refused, never filed under another country's region. Only when the start's country cannot be found, a
  guess: the first country Spideli serves among the customer's location's (`RegionService.customerCountryCode`)
  and their phone number's; no country at all, or no published region naming its `countryCode`: no limit
  (the 16 Dec rule). So Edéa is refused (never INR) whenever its country is found, whoever publishes it, and a
  ride starting in India is India's. (If the phone finds neither the start's country nor the customer's
  location's, the guess is the phone number's: a +91 number is then limited to India, and Edéa inside
  "Worldwide" is India's again.) Outside every zone, the regions not offered are dropped before the request
  rule chooses, so India listed first in the customer's `regionIds` no longer hides Yaounde-Cameroun; and
  since 22 Dec 2026 the request rule's country step takes that same country (the start's, else the guess),
  not the phone number's, which found nothing for a +91 or Gabonese number starting outside every zone in
  Cameroon while a +237 number got Cameroun. The service
  checks again with the country the form found (carried by the draft; never written). Shipping requests are
  unchanged (spec 3.4.2: `regionIds`, else `countryISOCode`), so a customer's requests may sit in another
  region than their rides; an offer only needs the same section.

### 1.16 Spideli Commodities

APP-SPEC-CO-COMMODITIES section 4 (21 Dec 2026); tested by `finance/rules-test/test/commodities.test.js`
(10 tests; each rule line was also checked by a scratch mutant of the draft that makes a test fail). The admin
panel writes the catalogue (`com_categories`, `com_products`) and the region settings (`com_settings`), checks
and publishes the posts, makes, settles and cancels the deals; the website's server (Admin SDK, no rules)
creates, edits, extends and withdraws the posts (their code from `counters/com_items`), records "I'm
interested" (the post's `interestCount` and the poster's notice in the same write) and takes the payments
(`com_checkouts`, the wallet lines). The apps only read: the Customer app writes only the customer's documents
(`documents_verify/{uid}` and `users.commoditiesDocumentVerify: false`, as carpool's: spec 3.5 and 3.6) and
opens the website's pages for every other action.

| Path | Read | Write |
|---|---|---|
| `com_categories/{id}`, `com_products/{id}`, `com_settings/{regionId}` | signed-in users (never signed out) | the admin |
| `com_items/{id}` | `status == 'open'`: every signed-in user (the home lists filter on `sectionId` and `status == 'open'`, with region / centre / kind equalities if wanted); any status: its `ownerId` (My posts filter on `ownerId == me`); a get of a missing post reads as missing; `validUntil` not checked | the admin and the server only: no app creates, edits, extends, withdraws or counts |
| `com_interests/{id}` | its `userId` only (lists filter on `userId == me`; "already interested?" is the query `userId == me, itemId == X`, never a get of the computed id), never the poster; a missing one is refused (403, not 404) | the admin and the server only |
| `com_deals/{id}` | its `buyerId` and its `sellerId` (two queries, `buyerId == me` and `sellerId == me`); a missing one is refused | the admin and the server only (Pay is the website's page) |
| `com_checkouts/{id}`, `counters/com_items` | the admin (no match: the final wildcard) | the admin and the server |
| `users/{id}` `commoditiesDocumentVerify` | as before | a privileged key, in all six guards: the account writes only `false` on its own document (its document send; `true`, a text, a number, `null` or a delete are refused, also for a sign-up stub with no role); nobody else changes it (another customer, a paying account, a store owner on its staff, a company on its driver), `false` and absent being different (absent: not sent; `false`: being checked); absent or `false` at sign-up, absent in a staff creation; the admin sets `true` |
| `documents_verify/{uid}` (type `customer`) | as before (1.3) | as before: the holder's entries `uploaded` / `rejected` or kept as stored; the Customer app writes the entry and lowers the flag in one transaction (`CpRules.docUploadsWith`, every other entry kept) |
| `wallet/{id}`, commodities lines | as before | no app creates or changes one: ids `com_*` (the buyer's `com_{dealId}_b`, the seller's `com_{dealId}_s`), `refund_com_*`, `serviceType 'commodities-service'` or an `order_id` `cmdd_*`; the admin may |
| Storage `commodities_items/{uid}/**` | signed-in users | that customer: JPG / PNG / WEBP under 8 MB, written once (no overwrite); removed by that customer or the admin |
| Storage `commodities_documents/{uid}/**` | that customer and the admin | that customer: JPG / PNG / WEBP under 8 MB, written once (no overwrite); removed by that customer or the admin |

Decisions and limits:

- **KNOWN GAP: these rules cannot keep posters, interested customers and deal parties anonymous (C6 / C7).**
  Spec question 3's answer is yes: every signed-in account reads (and lists) `users/{uid}` (section 4, item 2),
  and rules cannot hide one field of a document. So (a) every published post carries its `ownerId`, which
  anyone who queries Firestore with their own login turns into a name, phone and e-mail, and they can list a
  given uid's published posts (`ownerId == X` with `status == 'open'`; the test records it); (b) every photo
  link names its poster, the folder being `commodities_items/{uid}/` (spec 2.3), so dropping `ownerId` alone
  would not be enough; (c) a deal names its buyer and its seller to both of them; (d) the commodities wallet
  lines carry `user_id` and are read and listed by every paying account (driver, store, provider, worker: the
  `wallet` read rules, unchanged). The Customer app never shows these (it compares `ownerId` with its own uid
  only and never reads `users/{ownerId}` or a deal's other side), but a technical user can. Closing it needs
  the server: the posts read through an API that leaves the owner out, or the owner kept outside the readable
  post (e.g. `com_item_owners/{itemId}` read by its owner), photo paths without the uid and deals without the
  other side's uid; or a public-profile split of `users`. For the client and the website team.
- **The other party cannot read a post once it leaves `open`** (spec section 4: any other status is the
  poster's alone): an interested customer or a buyer loses the post (title, photos, unit) exactly when a deal
  exists. `com_interests` and `com_deals` carry only `itemId` and `itemCode`, so the app shows the code (and
  `itemTitle` when the document has one); we ask the website and the admin to copy `itemTitle`, `kind` and
  `unit` onto them. Widening the get rule to `in_progress` / `settled` / `expired` posts is the other choice,
  but it would show them to every signed-in user, not only the parties.
- **`validUntil` is not checked**: a post past its date stays `open` (and readable) until the admin's hourly
  job marks it `expired`; the app hides it.
- **Guests**: spec section 4 makes everything signed-in only and the app has no anonymous sign-in, so a guest
  is asked to log in. Public read of the open posts and the catalogue (`if true`, as events and real estate)
  would also show `ownerId` to visitors: a question for the client.
- **The flag is strict on the account**, unlike carpool's (`notRaised`): the account may write only `false`,
  so `null`, a deleted field, a text or a number is refused and a loose check on the website (PHP reads the
  text `'false'` as true) cannot be fooled; `true` → `false` stays allowed (an approved customer sending a
  document again). The website server must test approval as `=== true`. Another account may not change it
  at all (`sameVal`: absent and `null` alike, `false` not), so nobody puts a customer into or takes one out
  of the admin's queue.
- **`documents_verify`**: no rule change. The rules cannot tell a Commodities entry from a carpool one (the
  module is `documents/{documentId}.type`), do not force the other entries to be kept (the app merges them in
  a transaction), and allow at most 12 entries for all of a customer's modules together. "An approved
  document is locked" is the app's: the rules let the holder send an approved document again (it goes back
  to `uploaded`).
- **Wallet lines**: the ids follow spec 2.8; `serviceType 'commodities-service'` and an `order_id` naming a
  deal (`cmdd_*`) are guesses at what the website writes, so a line under another id is still caught if it
  carries either. Confirm the website's values before merging. No app uses a `com_` id today.
- **Storage** (`storage.rules.draft`, `finance/qa-env/storage.rules`): the folder must be the customer's uid
  on create and update, JPG / PNG / WEBP strictly under 8 MiB (`image/jpg`, which some web uploaders send,
  is refused), `{rest=**}` so the website may nest folders. Whether the website uploads in the browser as the
  customer (these rules apply) or from its server (they do not) is unknown. Both folders are in the QA file's
  two catch-all exclusion lists and in the draft's header recipe: without them any signed-in user reads and
  writes them. Checked on 22 Dec 2026 on a scratch Storage emulator (other ports, not the QA one), both files,
  24 cases each: the owner's JPG / PNG / WEBP uploads (nested too, 8 MiB less one byte) allowed; 8 MiB, 9 MB,
  `image/jpg`, a PDF, another customer's folder and signed out refused; photos read by any signed-in user,
  documents by their owner only; deleted by their owner only. With the two folders taken out of the QA
  exclusion lists, 13 of the cases failed.
  Written once (security review, 22 Dec 2026): `create` needs `resource == null` and there is no `update`.
  Storage rules count an upload over an existing path as a `create` (`update` is a metadata change), so
  before this the owner could replace a photo or a document the admin had already checked or approved at the
  same link (the scratch emulator showed the overwrite allowed). Now an overwrite and a metadata change
  (e.g. `contentType: text/html`) are refused; a new name, or the same name after a delete, is allowed. The
  app's documents and the QA kit always use a new name; **the website must upload each new or edited photo
  under a new name**. Re-checked on a scratch emulator, both files: 34 and 32 cases pass.
- **Live today** the rules are open (1.11's table), so any signed-in customer can set
  `commoditiesDocumentVerify` (and `carpoolDocumentVerify`) to `true` on itself and skip the document check
  (C1) on the website, whose Commodities pages are live since 16 Dec. It closes only when the merged draft is
  published.

### 1.17 How a borrower's loan rate is charged and the duration picked (Spideli Finance, client point 73, F73)

22 Dec 2026, renamed 23 Dec 2026 to the names the admin panel saves (APP-SPEC-F73-LOAN-DURATION-AND-INTEREST-TYPE).
On the F38 form (the region's `borrowerTerms.enabled`), the Customer app asks a duration from the region's
`borrowerTerms.durationMonths` (those within `maxMonths`), or a day on the calendar unless `durationsOnly`
is `true`, and how the rate is charged, from `borrowerTerms.interestTypes`: `interestType` `'per_duration'`
(a year over the loan's days, as before; a loan without the field means it) or `'one_time'` (the rate once
on the amount, whatever the days, within `minOneTimePercent` (missing: 0) and `maxOneTimePercent`).
`interestType` and `durationChoice` (the months of a listed duration, or `'custom'`) are written, in
English, on `loan_applications` with `termsChosenByBorrower` and on their `loan_offers` copy;
`interestType` also on their `loan_agreements`; never on a loan with the region's terms. A listed duration
ends that many months after the request (`finalRepaymentDate`, the end of that day). The draft:

- `fLoanTermsOk`: `interestType` `'one_time'` only where the region's `interestTypes` lists it, the rate
  within `minOneTimePercent` (missing: 0) / `maxOneTimePercent`; anything else (missing, `'per_duration'`,
  any other value) is a yearly rate within the yearly limits, as the app reads it. `durationChoice`
  (missing: `'custom'`): `'custom'` keeps F38's bounds (at most `maxMonths` x 31 days + 1 day ahead,
  `durationMonths` 1 to `maxMonths` + 1); otherwise a value listed in `durationMonths`, `durationMonths`
  equal to it and the last day at most that many x 31 days (+ 1 day) ahead. Left to the app (expression
  cost, below): a yearly rate in a region whose `interestTypes` leaves it out, a day on the calendar with
  `durationsOnly`, and a listed duration beyond `maxMonths` (the admin's own list).
- `fLoanApplyOk`: `interestType` and `durationChoice` in the request's field list (no more `interestMode`);
  a request with the region's terms may carry neither. No update branch of `loan_applications` lists them:
  nobody (the borrower included) changes them after the request.
- `fRateType(l)`: a loan's type: `'one_time'` when its `interestType` (without one, the `interestMode` of a
  loan made by the 22 Dec 2026 test builds) says so, else `'per_duration'`.
- `fAgreementOk` / `fAgreementTermsOk`: `interestType` in the agreement's field list, only on a loan with the
  borrower's terms; it must equal `fRateType` of the loan (missing on the agreement: `'per_duration'`); a
  `'one_time'` agreement's `totalRepayable` is at most `principal + ceil(principal x annualInterestPercent /
  100) + installments`, a `'per_duration'` one keeps the yearly bound. An agreement may not carry `interestMode`.
- `fOfferWriteOk` / `fOfferTermsOk`: the copy may carry `interestType` and `durationChoice` and then states
  the loan's (`fRateType`, and the same `durationChoice`).

Tested by `finance/rules-test/test/borrower_terms.test.js` (6 F73 tests in place of the 4 of 22 Dec, and the
older ones with the fields). Expression cost, measured 23 Dec 2026 with the padding probe of
`finance/rules-test/README.md` (a bare rule passes 196 terms): the heaviest request (a group's, a guarantor, a
credit score, restricted for another scope) about 974 on 22 Dec → about 985 with a day on the calendar and a
yearly rate, about 990 with a listed duration and a rate charged once (10 to spare); the first F73 draft,
with every admin option checked, went over 1000, hence the checks left to the app above. Any new check on
`loan_applications` creates must be measured again. **Publishing order: these rules first, then the app version that sends
`interestType` and `durationChoice`.** With the older live rules every request carrying them (every new
borrower-terms request of the new app) is refused, and so is its offer copy and its agreement. The new rules
are backward compatible: requests, copies and agreements without the fields pass as `'per_duration'` and
`'custom'`. Requests of the 22 Dec test builds that sent `interestMode` are refused by these rules (that name
is gone); loans already made with it are still read as charged once. One gap stays: an older app (1.0.7 or
earlier) that is the last funder of a `'one_time'` loan writes a yearly agreement without the field, which
the new rules refuse; that lender sees an error until they update (the app has no forced update).
The admin panel must keep `interestType` and `durationChoice` when it publishes a Loan Centre copy (it
merges, never overwrites).

### 1.18 Spideli Travel

APP-SPEC-TR-TRAVEL section 4 (22 Dec 2026); tested by `finance/rules-test/test/travel.test.js` (6 tests;
seven scratch mutants of the draft, each one rule line loosened or removed, each make a test fail). The admin
panel and the Store panel (transport companies) keep the companies, routes, settings and withdrawals; the
server's hourly job (`travel:departures`) makes the departures and marks past ones departed; the website's
server (Admin SDK, no rules) books, cancels, moves and boards the tickets and takes the payments
(`tr_checkouts`, flow `travel_ticket`, and the wallet lines). The Customer app only reads (TRAVEL-DESIGN
T-D1): the search, a departure's page, My bus tickets and a ticket natively; every action is the website's
page in a web view.

| Path | Read | Write |
|---|---|---|
| `tr_routes/{id}` | signed-in users, any query (the app: `sectionId == S`; the cities and the route shortcuts) and gets; never signed out | the admin (the Store panel through its server) |
| `tr_departures/{id}` | signed-in users, any query (the search: `sectionId == S` and `date == D`, equalities only) and gets (a departure's page; a missing one reads as missing); never signed out | the admin and the server's job; no app takes a seat |
| `tr_bookings/{code}` | its customer only: a get when `customerId == uid`, a list whose query filters `customerId == me` (other filters and `orderBy` may be added); a list without that filter, by `departureId`, `companyId`, `channel` or another `customerId` is refused; a counter ticket (no `customerId`, or `null`) and **a missing one are refused (403, not 404)**; the company's owner does not read the tickets (the Store panel reads through its server); never signed out | the admin and the server only: no app books, cancels, moves, rebooks, boards or changes a passenger |
| `tr_companies/{id}`, `tr_checkouts/{id}`, `tr_settings/{id}`, `tr_withdrawals/{id}` | the admin (no match: the final wildcard); no app, the company's own owner neither | the admin and the server |
| `users/{uid}/notifications/{id}`, types `tr_ticket_booked`, `tr_ticket_changed`, `tr_departure_cancelled` | as before: its owner (get and list); no change | as before: the server writes them (Admin SDK); the owner flips only `read` |
| Storage `travel/{companyId}/**` (the logo) | signed-in users | the admin (no app; the panels upload as the admin or through the server) |
| Storage `travel_private/**` (the documents) | the admin | the admin |

Decisions and limits:

- **A missing ticket is refused, not read as missing** (as `com_deals`): the rule reads `customerId`, so a get
  of a code that does not exist answers permission denied. The app must treat permission denied on a ticket's
  get (a notice's `bookingId`, an old link) as "not found", never as an error toast. The ticket code is 6 of 32
  characters (about 1.07 billion codes): a stranger who learns a code still cannot read the ticket.
- **The company is closed** (spec question 2): the app shows `companyName` / `companyLogo` copied onto the
  departure and the ticket, never reads `tr_companies`. **The server must copy `companyName` and `companyLogo`
  (https) onto each departure** (and may add `companyOnSale`), or the app shows no company line on the search
  and the departure's page; the tickets already carry `companyName` (spec 2.5).
- **On sale is not a rule**: a `cancelled` or `departed` departure, or one whose company is off sale, is still
  readable (the app hides it; a ticket's page needs its departure in any state). Nothing on a departure or a
  route is private (spec 4).
- **`regionId` is not filtered by the rules**: the app keeps its region in Dart after the `sectionId` / `date`
  query; any signed-in user can read every region's departures, which carry nothing private.
- **Guests**: everything is signed-in only (spec 4); the app shows a Log in state (T-D3).
- **Notices**: the existing `users/{uid}/notifications` rule already lets the owner read and list the server's
  `tr_*` notices and flip `read`; no change (tested). The pre-existing gap stays: any signed-in account may
  create a notice in someone else's list (the rule checks only `id` and `read: false`), so a fake "Your travel ticket" notice is possible; its
  `bookingId` opens only a ticket the reader owns.
- **Wallet lines not guarded (open)**: unlike `cpWalletLine` / `comWalletLine`, the Travel wallet lines (spec
  2.7: `{trk…}_c`, `{trk…}_s`, `trw_refund_{trk…}`, `{code}_rf`, `{code}_rc`, `{trw…}_w`) are not refused to
  apps yet, because their `serviceType` / `order_id` are not specified. Before merging, add a `trWalletLine`
  (ids `trk_.+_[cs]`, `trw_refund_.+`, `TRV-.+_r[fc]`, `trw.+_w`, and the website's `serviceType`) once the
  website team confirms what it writes.
- **Storage**: no app uploads a Travel file. If the admin panel or the Store panel uploads from the browser as a
  company owner (not the admin), these rules refuse it: they need a branch for the company's `authorId` (a
  `firestore.get` of `tr_companies/{companyId}`) or the upload through their server. The QA file
  (`finance/qa-env/storage.rules`) does not have the Travel folders yet: add them, and add `travel` and
  `travel_private` to its two catch-all exclusion lists, or any signed-in user reads and writes them there.
  Checked on 22 Dec 2026 on a scratch Storage + Firestore emulator (other ports, not the QA one), 18 cases:
  a customer reads a logo (nested too), a guest does not; a customer, a uid equal to the company id and a
  guest neither upload, overwrite nor delete a logo; nobody but the admin reads, writes or deletes a document.
- **Live today** the rules are open (1.11's table): any signed-in account can read the companies (documents'
  links, commission) and everyone's tickets, and write any of them. It closes only when the merged draft is
  published.

---

## 2. What each app writes on its own profile (checked, so no flow breaks)

| App | Own-document writes | Guarded keys it touches, and why it passes |
|---|---|---|
| customer | sign-up stub `{wallet_amount: 0}` then `updateUser` (`setKnownFields`, never `wallet_amount`); `fcmToken`; `savedPaymentMethods`; `accountType` + pending `businessProfile` (`business_account.dart`); plan purchase batch (`customer_plan_service.dart`); wallet debits / credits in transactions; its own `inProgressOrderID` (`arrayRemove` of an ended ride); delete (before the F30 release only, here and below) | role `customer` and `active: true` at sign-up (auto-approved); plan matches the plan document; wallet is the known gap |
| driver | `updateUser` (merge set of the model minus `wallet_amount`; after sign-up also minus `fcmToken`, `isActive`, `isDocumentVerify`, `orderRequestData`, `inProgressOrderID`, `ordercabRequestData`, `location`, `rotation`), location / rotation `update`, `isActive` toggle, `fcmToken`, section change, `_openWallet`, `orderRequestData` / `inProgressOrderID` arrayUnion / arrayRemove (accept, reject, housekeeping), company `zoneIds` / `companyAddress`, delete | `active` / `isDocumentVerify` / `isAutoVerify` / `isOwner` at sign-up follow the settings; write-backs carry unchanged values; `carrierId` is written back unchanged |
| store | `updateUser` (`setKnownFields`, no wallet, no plan once it has a store; `isDocumentVerify` / `isAutoVerify` only on a new document), `vendorID` switch to an owned store (`StoreService.selectStore`), `regionId`, `fcmToken`, plan before the first store, delete | `vendorID` only to an authored store; plan check (`planFor != 'customer'`) |
| provider | `updateCurrentUser` (`setKnownFields(user.toJson())`, includes `wallet_amount`, `active`, plan fields, `adminCommission`, `subscriptionTotalOrders`), `writeUserFields`, `fcmToken`, delete | `active` from `auto_approve_provider`; legacy `isActive` case allowed; plan check |
| worker | `providers_workers/{uid}`: `updateCurrentUser` (whole `User.toJson()`), `fcmToken`; `users/{providerId}.wallet_amount` increments | worker self rules (1.2); provider wallet credit allowed because a worker is a paying account |

Cross-user writes that stay allowed: ratings (`reviewsCount` / `reviewsSum`),
order assignment lists (`inProgressOrderID`, `orderRequestData`,
`ordercabRequestData`; since 7 Oct only the store freeing / assigning its own
delivery men and the admin write another account's lists: the dispatch
functions use the Admin SDK), wallet credits by paying apps, a store managing
its delivery men / employees, a fleet owner managing its drivers.

---

## 3. Inventory: collections each app uses

From `grep -E 'collection(Group)?\('` over each app's `lib/` (constants resolved;
`setKnownFields` counted as a write). R = get / list / snapshots, W = set /
update / add, D = delete, t = a reference built there and used in a
transaction, batch or helper (read and / or write). `thread` subcollections
live under the chat collections. No app uses `collectionGroup`. Web panels and
the website are **not** in this table (check them before merging, section 5).

| Collection | customer | driver | store | provider | worker | Draft rule |
|---|---|---|---|---|---|---|
| `admin_products` |  |  | R |  |  | signed-in read, admin write |
| `advertisements` | R |  | RWD |  |  | public read; the store's owner/employee or admin write; never `paymentStatus`/`payment`/`priority` (#113) |
| `banner_items` | R |  |  |  |  | config |
| `booked_table` | RW |  | RW |  |  | TODO open, no delete (1.11) |
| `brands` | R |  | R |  |  | TODO open |
| `car_make`, `car_model` |  | R |  |  |  | config |
| `carpool_bookings` | RWt |  |  |  |  | passenger / driver; statuses only (1.15) |
| `carpool_reviews` | RWt |  |  |  |  | its two people; once, with the rating (1.15) |
| `carpool_rides` | RWt |  |  |  |  | approved customer; statuses only (1.15) |
| `carpool_vehicles` | RWD |  |  |  |  | its owner (1.15) |
| `cashback` | R |  |  |  |  | config |
| `cashback_redeem` | RW |  | RD |  |  | TODO open |
| `chat` (+ `thread`) | t | t | t | RWDt | RWDt | TODO open |
| `chat_admin` |  |  | Wt |  |  | TODO open |
| `chat_driver` | Wt | Wt |  | t |  | TODO open |
| `chat_provider`, `chat_worker` | Wt |  |  |  |  | TODO open |
| `chat_restaurant` |  | t |  |  |  | TODO open |
| `chat_store` | Wt |  | Wt | t |  | TODO open |
| `com_categories`, `com_products` | R |  |  |  |  | signed-in read, admin write (1.16) |
| `com_settings` |  |  |  |  |  | signed-in read, admin write (1.16; the website reads it) |
| `com_items` | R (`status == 'open'` lists, own posts, gets) |  |  |  |  | reads only: published or own; the server writes (1.16) |
| `com_interests` | R (own) |  |  |  |  | its author only; the server writes (1.16) |
| `com_deals` | R (buyer / seller) |  |  |  |  | its buyer and seller; the server writes (1.16) |
| `com_checkouts`, `counters` |  |  |  |  |  | no match: the admin (the website's server) |
| `complaints` | Rt |  |  |  |  | TODO open |
| `coupons` | R |  | RWD |  |  | TODO open |
| `currencies` | R | R | R | R | R | config |
| `delivery_carriers` | R | RW |  |  |  | linked company: commercial fields + `regionPricing` |
| `documents` | R (carpool and Commodities types) | R | R | R | R | config |
| `documents_verify` | RWt (own, type `customer`: the carpool and Commodities documents, with `carpoolDocumentVerify` / `commoditiesDocumentVerify: false` in the same transaction) | RWt (own; fleet owner review) | RWt | RWt (own; workers' review) | RWt | 1.3 (client point 111), 1.15, 1.16 |
| `driver_payouts` |  | RW |  |  |  | TODO open, no delete (1.11) |
| `dynamic_notification` | R | R | R | R | R | signed-in read, admin write |
| `email_templates` | R | R | R | R |  | signed-in read, admin write |
| `favorite_item` | RWt |  | RD |  |  | TODO open |
| `favorite_provider` |  |  |  | RD |  | TODO open |
| `favorite_service` | RWD |  |  | RD |  | TODO open |
| `favorite_vendor` | RWD |  |  |  |  | TODO open |
| `gift_cards` | R |  |  |  |  | config |
| `gift_purchases` | RW |  |  |  |  | TODO open |
| `items_review` | RWt | RWt | RD | R | R | TODO open |
| `on_boarding` | R | R | R | R | R | config |
| `order_pod` | R | t | Rt |  |  | 1.3 |
| `parcel_categories` | R | R |  |  |  | config |
| `parcel_coupons`, `parcel_weight` | R |  |  |  |  | config |
| `parcel_orders` | RWt | RWt |  |  |  | 1.3 (SMS fields) + 1.4 |
| `parcel_sms_outbox` |  |  |  |  |  | server only (retired; no app since 7 Oct) |
| `payouts` |  |  | RW | RW |  | TODO open, no delete (1.11) |
| `pickup_points` | R | R |  |  |  | config |
| `popular_destinations`, `promos` | R |  |  |  |  | config |
| `provider_categories` | R |  |  | R |  | config |
| `provider_orders` | Rt |  |  | RWt | RWt | TODO open, no delete (1.11) |
| `providers_coupons` | R |  |  | RWDt |  | TODO open |
| `providers_services` | RWt |  |  | RWDt |  | TODO open except `ownerDeleted` (1.11) |
| `providers_workers` | RW |  |  | RWD | RWDt | 1.2 |
| `referral` | RWt | R | RW | R | R | TODO open (section 4, item 7) |
| `regions` | R | R | R | R | R | config |
| `rental_coupons`, `rental_packages` | R |  |  |  |  | config |
| `events`, `event_categories`, `event_organizers` | R (guests too) |  |  |  |  | 1.7 (admin writes) |
| `event_checkouts` | Wt (create), R |  |  |  |  | 1.7 |
| `event_orders`, `event_tickets` | R (own) |  |  |  |  | 1.7 (server writes) |
| `provider_subscription_plans` | R (guests too) |  |  | RWD |  | 1.6 |
| `provider_subscription_checkouts` | R (own) |  |  |  |  | 1.6 (server writes) |
| `provider_subscriptions`, `provider_subscription_payments` | R (`subscriptions`) |  |  | R |  | 1.6 (server writes) |
| `rental_orders` | RWt | RWt |  |  |  | 1.4, 1.5 |
| `rental_vehicle_type`, `vehicle_type` | R | R |  |  |  | config |
| `review_attributes` | R |  | R |  |  | TODO open |
| `rides` | RWt | RWt |  |  |  | 1.4 |
| `sections` | R | R | R | R | R | config |
| `service_groups` | R |  |  |  |  | config |
| `settings` | R | R | R | Rt | Rt | public read, admin write |
| `SOS` | Rt |  |  |  |  | TODO open |
| `story` | R |  | RWD |  |  | TODO open |
| `subscription_history` | Rt |  | RW | RW |  | own row create |
| `subscription_plans` | R |  | R | RW (dead code) |  | public read, admin write |
| `tax` | R | R | R |  |  | config |
| `tr_routes`, `tr_departures` | R (`sectionId` / `date` queries, gets) |  |  |  |  | signed-in read; the admin and the server write (1.18) |
| `tr_bookings` | R (own: `customerId == me`, gets) |  |  |  |  | its customer only; the server writes (1.18) |
| `tr_companies`, `tr_checkouts`, `tr_settings`, `tr_withdrawals` |  |  |  |  |  | no match: the admin (the panels' and the website's server) (1.18) |
| `users` | RWDt | RWDt | RWDt | RWDt | RW | 1.1 |
| `vendor_attributes` | R |  | R |  |  | TODO open |
| `vendor_categories` | R | R | R |  |  | TODO open |
| `vendor_employee_roles` |  |  | RWDt |  |  | TODO open |
| `vendor_orders` | RW | RWt | RWt |  |  | open + POD guard + 1.4 |
| `vendor_products` | RW | R | RWD |  |  | TODO open |
| `vendor_subscription_payments`, `vendor_subscriptions` | R, U (own subscription: pause, skip, cancel) |  | R |  |  | 23 Dec 2026: created by the server only (APP-SPEC-STORE-PLANS-STORE-PAID; `store_plans.test.js`); reads still open to the signed in |
| `vendor_subscription_plans` | R |  | RWD |  |  | TODO open |
| `vendors` | RW (rating increments) | RWt | RWDt |  |  | 1.3 |
| `wallet` | RWt | RWt | RWt | RW | RW | 1.3 |
| `withdraw_method` |  | RW | RW | RW |  | TODO open |
| `zone` | R | R | R | R |  | config |

Server only: `push_rate_limits` (sendPush), `parcel_sms_outbox`, `sms_log`
(the parcel SMS trigger). Panels only (not used by any app):
`order_transactions` (kept open to signed-in, in case the store panel reads it).

---

## 4. Known gaps and TODO markers (in the file as `TODO` / `KNOWN GAP`)

1. **`wallet_amount` on the account's own document accepts any number.**
   Top-ups, refunds, gift cards, earnings and wallet payments all move the
   account's own balance from the phone today. Once credits run server-side,
   allow only decreases from the account itself (the replacement line is in the
   file).
2. **Any signed-in account reads any `users` / `providers_workers` profile**
   (phone, email, bank details, FCM token). The apps need other users' names,
   photos, location and tokens; narrowing needs a public-profile split.
3. **`order_pod` (POD limitation):** the driver app (and the store app for
   self-delivery) generates and verifies the code on the phone, so the code is
   readable by the order's driver and store, not only its customer, and a
   modified driver app could complete without asking. POD-OTP-CONTRACT.md's
   "customer may read, driver may not" needs code generation and verification
   in a Cloud Function; then reduce the rule to customer read and no client
   writes.
4. **`documents_verify`:** closed (client point 111). Rules cannot loop over a
   list, so the holder check is unrolled over at most 12 entries (longer lists
   are refused) and compares each entry with the old entry at the same index
   (DOCUMENT-VERIFICATION-WORKER.md section 5; measured cost in
   finance/rules-test/README.md, "Verified badge (client point 111)"). The
   Store app's upload now keeps every other entry as stored, in a
   transaction (no longer refused on an approved entry with an expiry or a
   `number`). Limits: list queries are the admin's only (the Provider app
   reads its workers' records one by one); an approved entry without
   `backImage` / `expireAt` may gain one; a forged reviewer link (a provider
   claiming a non-worker in `providers_workers`, a fleet owner a worker in
   `users`; refused at creation since F30, so only an old one or one on a uid
   without any profile) reads and reviews nothing but can still create an empty record
   of its type for an account with no record yet. The rules do not
   recompute `isDocumentVerify` from the documents.
5. `subscriptionTotalOrders` (decremented by the provider / store apps, string
   `'-1'` = unlimited) and `adminCommission` (copied by the provider app from its
   section) are not guarded on `users`.
6. `vendors` plan / commission / wallet fields are as open as before (the
   driver app credits `vendors.wallet_amount`; the customer app's rating now
   writes only `reviewsCount` / `reviewsSum` increments). Only `author`,
   `isDocumentVerify` and `ownerDeleted` are guarded.
7. Orders, chats, favourites, reviews, payouts, referral, catalogue
   collections: signed-in read / write, as today (section "TODO" in the file);
   orders and payouts are never deleted by a client (1.11).
   `referral/{uid}`: the customer app writes its own document at sign-up and,
   since 17 Dec 2026 (client point 72), from Refer a Friend when the account
   has none (`id` = uid, a six-digit `referralCode`, `referralBy` `''`, in a
   transaction), or adds only a missing `referralCode`
   (`FireStoreUtils.ensureOwnReferral`). A rule that closes `referral` must
   keep both writes; it should also stop an account from rewriting another
   account's `referralBy` or code, which any signed-in account can do today.
8. A legacy `users` document with no `role` is treated as a sign-up on every
   write; if it holds a plan or an approved `businessProfile`, its saves fail
   until the panel sets the role.
9. A plan with `expiryDay "0"` makes the apps write a null expiry, which the
   draft refuses. None is known; check the plans.
10. Races the rules turn from "silent overwrite" into "refused once": a rating
    whose copy of the driver is older than the driver's new `fcmToken`; a worker
    save whose `salary` is older than the provider's edit. A fresh read fixes it.
11. Dead FCM tokens: the store app clears another user's dead `fcmToken`; the
    draft refuses that cross-user write (logged only). With server push on,
    `sendPush` clears dead tokens itself (SERVER-PUSH-CONTRACT.md section 6).
12. **Another account's dispatch lists** (`orderRequestData`,
    `inProgressOrderID`, `ordercabRequestData`) are still writable by any
    signed-in account. Since D1 no app needs that except the store for its own
    delivery men (`storeManagerOf` already covers them) and the admin; narrow
    it once the panels' writers are checked. Until then a client can clear a
    driver's lists (the functions' `singleOrderReceive` would then treat the
    driver as free) or add ids (harmless: the driver app shows an offer only
    for an order that is `Driver Pending` naming the driver).
13. **Order creation** on the four dispatched collections is unguarded: a
    client could create an order already `Driver Pending` / naming a driver.
    Restrict create to the creation statuses (`Order Placed`,
    `Quote Requested`) with no driver once the website's and the panels'
    create paths are checked.
14. **Driver writes on `parcel_orders`** are guarded only on the dispatch and
    SMS fields. The driver app writes nothing else than `status`, `driverId`,
    `driverID`, `driver`, `rejectedByDrivers`, `driverRejections`,
    `receiverPickupDateTime`, `regionId`, `parcelStatus`, `trackingEvents`,
    `deliveryProof`, `driverCredited` (checked 7 Oct); turn that into an
    allowlist once the pickup points' and panels' writers are known.
15. **The website and the store panel** on orders: if the website writes
    `smsSent` at parcel creation, or the store panel assigns a platform driver
    / writes `Driver Pending` while signed in as a vendor (not the admin),
    the draft refuses it. Check both before merging (section 5).
16. **A carpool car's plate** (`carpool_rides/{id}.vehicle.plateNumber`) is readable by
    every signed-in user; the apps show it to a passenger only once the
    driver accepts (spec 3.4). Hiding it needs the plate out of the ride: a
    private subdocument the server copies onto the accepted bookings.
17. **Spideli Commodities' anonymity (C6 / C7)**: a published `com_items` post
    carries its `ownerId` and photo links under `commodities_items/{uid}/`,
    a deal names both sides to both, and every signed-in account reads
    `users/{uid}` (item 2), so a technical user can name a poster or the
    other side of a deal. Rules cannot hide one field: it needs the server
    (section 1.16).
18. **Spideli Travel's wallet lines** are not yet refused to apps (no
    `trWalletLine`: the website's ids and `serviceType` are to be confirmed),
    and the Travel Storage folders are not yet in `finance/qa-env/storage.rules`
    (section 1.18).

App bugs seen while checking (for the app owners, not rules):

- provider: `updateCurrentUser` writes `wallet_amount` from the in-memory user
  on every profile save (`edit_profile_screen`, bank details, add service), so
  a credit made meanwhile (worker or customer flows increment it) is undone.
- worker: `updateCurrentUser` writes `wallet_amount`, `salary`, `providerId`,
  `active` from the in-memory copy on every save.
- driver: a fleet owner editing a driver runs `_applyCommonFields`, which sets
  `isActive = false`, so every edit takes the driver offline.

---

## 5. Merging with the live rules (before anything is published)

1. Copy the live rules: Firebase console > Firestore Database > Rules (the
   history drop-down keeps earlier versions). Save them as, e.g.,
   `firestore.rules.live` next to the draft.
2. Find **every broad allow** in the live rules, e.g.
   `match /{document=**} { allow read, write: if request.auth != null; }` or
   `if true`. Rules are OR-ed: one such line cancels every restriction in the
   draft. It must go. The draft's only wildcard is the admin one.
3. For every `match` in the live rules:
   - path also in the draft: keep the draft's version unless the live one is
     stricter on purpose; then combine the conditions with `&&`.
   - path not in the draft: it is probably a panel-only or website collection.
     Without a rule it becomes admin-only. Decide: add an explicit `match`
     (copy the live condition), or accept admin-only.
4. Check the web side, which section 3 does not cover:
   - **How the admin panel and the store panel talk to Firestore.** If they
     use the Firebase JS SDK with a Firebase sign-in, the admin account needs
     the `admin: true` custom claim (`getAuth().setCustomUserClaims(uid, {admin: true})`
     from a trusted server or the Admin SDK) or `users/{uid}.role == 'admin'`.
     If they use the Admin SDK on the server, rules do not apply to them. If
     they use the JS SDK **without** signing in, every write restricted here
     breaks for them: find out first.
   - The customer website (`APP-SPEC-WEB.md`): which collections it reads
     signed out (the draft gives public read to settings, plans, config,
     stores and catalogue) and what it writes (plan purchase snapshot, business
     request: both match the customer rules; a parcel order must not carry
     `smsSent` or `smsOptOut: true`; a cancel may clear the driver fields only
     before a driver accepted).
   - The store panel: every order write it makes as a vendor must fit 1.4
     (no `Driver Pending`, no platform driver named; its own delivery men
     only).
5. Keep `rules_version = '2'` and one `service cloud.firestore` block.
6. Run the emulator tests against the merged file (section 6), add a case for
   each rule the merge brought in, and fix until green.
7. Publish in a quiet hour from the console, keep the previous version at hand
   (console > Rules > history), and watch (section 6.3). Roll back by
   re-publishing the previous version.

---

## 6. Testing with the emulator before deploying

### 6.1 Automated checks

The 3 Oct suite (`functions/rules-test`, 39 cases: sign-up per role and
setting, self-escalation, business approval, plan purchase, cross-user edits,
admin by claim and by role, workers, settings, `push_rate_limits`,
subscriptions, unknown collections, `order_pod`, the POD transition, the
wallet ledger) was removed from the repository with `functions/`. Recreate it
outside the repo with `@firebase/rules-unit-testing` and
`firebase emulators:exec --only firestore --project demo-spideli` (a `demo-`
project id never reaches a real project; Java 11+ and the Firebase CLI, no
login).

The 7 Oct changes were checked that way against the local emulator (all
passed). Seed: drivers A and B, customer C, store owner S of store v1 with its
delivery man D, company Co (`isOwner`, `carrierId: c1`), carrier c1
(`regionIds: [r1]`). Cases:

| Allowed | Refused |
|---|---|
| A accepts a parcel offered to A (`Driver Accepted`, both fields A, `driver`, `receiverPickupDateTime`) | B accepts or rejects the offer to A |
| A times out / rejects its offer (`Driver Rejected`, arrayUnion A, both null) | A rejects while adding B to `rejectedByDrivers` |
| A passes an open parcel (`rejectedByDrivers`, `driverRejections` only) | A accepts after its own reject (`Driver Rejected`, A in the list) |
| B accepts an open `Order Placed` parcel | B takes a `Driver Rejected` order |
| C cancels a parcel while it is offered (`Order Cancelled`, both null) | B clears the driver of C's order |
| C pays a priced quote with the SMS option (merge, `driverId: null` unchanged) | C writes `status: "Driver Pending"` |
| C creates a parcel (`sendReceiverSms`, `smsCharge`, `smsOptOut: false`, flat receiver fields) | C creates a parcel with `smsSent`, or `smsOptOut: true` |
| S self-delivers with D (`In Transit`, both fields D) | A writes `smsSent`; C writes `smsOptOut`; A writes `sendReceiverSms` |
| S updates its order (preparation time) | S names platform driver B |
| A accepts the admin's hand assignment (`Order Accepted`, `driverID: A`) | B accepts a delivery offered to A |
| A times out a delivery offer; A hands back an accepted ride (`driver` deleted, `afterAccept`); A times out a rental | C creates a `parcel_sms_outbox` document |
| C pays a ride; C cancels a ride (`Order Rejected`, both null) | Co changes `regionPricing.r2` (not in `regionIds`) or `isVerified` |
| Co changes `regionPricing.r1.baseCharge` and the flat `baseCharge` | Co changes its own `carrierId` |
| A updates its own `orderRequestData` / `inProgressOrderID`; Co writes `companyAddress`, `zoneIds`, `zoneId` | |

Re-run them, with the 3 Oct cases, against the merged file you will publish.

The current suite is `finance/rules-test` (Node `node:test` against the
emulator, no dependencies; its README). Client point 111 (the verified badge)
is covered by `test/verified_badge_documents.test.js` (documents_verify,
providers_workers.isDocumentVerify) and `test/verified_badge_accounts.test.js`
(users isDocumentVerify / kycStatus / kycLevel, vendors.isDocumentVerify);
Spideli F5 (event tickets) by `test/event_tickets.test.js`; F23 (tontine late
penalty, several administrators) by `test/tontine_penalty.test.js`; F25 (Loan
Centre loans without a vote) by `test/loan_centre.test.js`; F29 (automatic
tontine contribution) by `test/tontine_autopay.test.js`; F30 (account deletion)
by `test/account_deletion.test.js`; F31 (tontine pot, duration and restart) by
`test/tontine_pot.test.js`; F32 (modify or delete a tontine) by `test/tontine_modify.test.js`;
Spideli Commodities (section 1.16) by `test/commodities.test.js`; Spideli Travel (section 1.18) by
`test/travel.test.js`.

### 6.2 By hand

- Firebase console > Firestore > Rules > **Rules Playground**: paste the
  merged rules (do not publish), simulate a few real documents with real uids,
  e.g. a driver updating `location` on its own doc (allowed), the same driver
  setting `isDocumentVerify: true` (denied), a customer reading another
  customer's `order_pod` (denied), a worker writing `status: "approved"` on
  its own `documents_verify` entry (denied), its provider doing the same
  (allowed), a store owner setting `isDocumentVerify: true` on its own
  `vendors` document (denied).
- Or run an app against the emulator (`FirebaseFirestore.instance.useFirestoreEmulator('10.0.2.2', 8080)`
  in a debug build, data seeded from an export) and walk sign-up, order, POD,
  wallet and chat.

### 6.3 After publishing

- Firebase console > Firestore > Usage: watch denied requests. Every app logs
  `permission-denied` from its Firestore helpers; ask testers for the screen
  and action.
- Anything unexpected: re-publish the previous version first, investigate
  second.
