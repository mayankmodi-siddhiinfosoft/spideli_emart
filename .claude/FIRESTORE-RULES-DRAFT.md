# Firestore security rules: draft, inventory and test plan

**Status (3 Oct 2026, updated 7 Oct 2026):** `firestore.rules.draft` (repo
root) compiles. It is **not deployed**, and nothing in this repo can deploy it:
`firebase.json` has no `firestore` section on purpose. It must be **merged with
the rules that are live today** before anyone publishes it (section 5).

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

**File size (checked 4 Dec 2026).** Firestore takes at most 256 KB (262,144
bytes) of rules text. The draft is about 286,500 bytes; it was already
262,910 at the last commit, before F5, F23, F25, F29 and F30. Without its whole-line comments
it is about 206,000 bytes (after F32): publish a copy with them stripped
(`grep -v '^ *//' firestore.rules.draft`). The emulator does not check this.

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
| `provider_subscription_checkouts/{psc_id}` | get: its customer, the admin; a missing request reads as missing (the app's server read after a lost create); lists: the admin | create: the signed-in customer for itself, exactly `{id (== doc id, psc_...), planId, providerId, customerId (== uid), method (wallet, mycoolpay, mypvit, sebpay_cm, sebpay_gn, pispi), regionId, sectionId, source: 'app', status: 'created', createdAt: request.time}`; the plan exists, is enabled, and has the same `providerId`, `regionId` and `sectionId` (`''` when the plan has none); never the plan's own provider; no amount. Update / delete: the admin (the server moves the status) |

The provider's region change (`ProviderRegion.change`: `{regionId}` on its `providers_services` and `providers_workers`, `users/{uid}` set merge) passes the existing rules (tested). Plans are not moved by a region change; they take the new region at their next edit.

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
| `tontines/{id}` `potAmount`, `durationCycles` | at creation only, both or neither: ints > 0 (a double, text or null refused), `contributionAmount * durationCycles == potAmount` (so the contribution is a whole `pot / duration`; 10,000 / 3 is refused), `membersLimit >= durationCycles`, `durationCycles <= finance_settings/{regionId}_tontines.pot.maxCycles` when it is a number, only when `pot.enabled`. Checked by the creator's admin membership written in the same batch (`fMemberSelfAdminOk`): one more call in the tontine's own rule made a refused create pass the 1000-expression limit |
| `tontines/{id}` `previousTontineId`, `round` | at creation only, both or neither, only when `restart.enabled`: an existing tontine, not this one, `completed`, its `createdBy` the caller, the same `regionId`, `currency`, `type` (absent = group) and `sponsorId`; `round` an int, the old one's (absent = 1) + 1. **The new id is `{previousTontineId}_r{round}`**, `round` any number above the old one's (F32: after a cancelled restart the app takes the next free round). One restart per round id; that only one restart is not cancelled is the app's and the admin audit's. The old tontine is never written |
| `tontines/{id}` start | as before, plus: with a pot, `memberIds.size() >= durationCycles`, cycles `{tid}_1` (collecting) and `{tid}_{durationCycles}` exist after the batch |
| `tontine_cycles/{tid}_{k}` create (the start batch) | with a pot: `k <= durationCycles`; `beneficiaryUserIds` a list of 1..6 members of `memberIds`, no duplicate, size `floor(m k / d) - floor(m (k-1) / d)` (`m` = `memberIds.size()`, `d` = `durationCycles`), `beneficiaryUserId` its first, `expectedAmount = contributionAmount * m` (as before). Without a pot: no `beneficiaryUserIds` |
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
A cycle has at most 6 beneficiaries, so `ceil(members / durationCycles) <= 6`
(the app must refuse a larger plan; 18 / 12 and 30 / 6 pass). F32 will define
changes before the first cycle; nothing of F31 changes after creation now.

### 1.13 Modify or delete a tontine before its first cycle (Spideli Finance F32)

APP-SPEC-F32-MODIFY-DELETE-TONTINE sections 3 and 6; tested by
`finance/rules-test/test/tontine_modify.test.js`. Only `createdBy`, only while `forming`
without `startedAt` (another administrator: refused).

| Path | Write |
|---|---|
| `tontines/{id}` modify | only `name`, `description`, the terms (`contributionAmount`, `potAmount`, `durationCycles`, `frequency`, `startDate`, `payoutOrderMethod`, `penaltyAmount`, `rules`, `membersLimit`), `termsVersion`, `memberIds`, `updatedAt` (server time). Name / description only: `termsVersion` and `memberIds` unchanged. A term: `termsVersion` = (old, absent = 1) + 1 (int), `memberIds` = `[createdBy]` if the creator was in it, else `[]` (professional); `adminIds` = `[createdBy]` (F23 administrators are invited again as members). Each changed setting checked as at the creation: frequency, payout order, `minContribution`, `minMembers`..`maxMembers` and not below the members (`memberIds` before), the penalty only when `penaltyAmount` changes (offered and within the region's max; the grace days stay the tontine's own, never compared with the region's current ones), `pot.enabled` / `maxCycles` only when the pot or duration changes; a pot tontine keeps a pot (both fields), one without never gains one; `contributionAmount * durationCycles == potAmount` and `membersLimit >= durationCycles` always. Never changed: `currency`, `regionId`, `type`, `sponsorId`, `createdBy`, `potAccountId`, `commissionPercent`, `penaltyGraceDays`, `previousTontineId`, `round`, `status` (but cancel), `adminIds` with it |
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
| `advertisements` | R |  | RWD |  |  | TODO open |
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
| `complaints` | Rt |  |  |  |  | TODO open |
| `coupons` | R |  | RWD |  |  | TODO open |
| `currencies` | R | R | R | R | R | config |
| `delivery_carriers` | R | RW |  |  |  | linked company: commercial fields + `regionPricing` |
| `documents` |  | R | R | R | R | config |
| `documents_verify` |  | RWt (own; fleet owner review) | RWt | RWt (own; workers' review) | RWt | 1.3 (client point 111) |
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
| `referral` | RW | R | RW | R | R | TODO open |
| `regions` | R | R | R | R | R | config |
| `rental_coupons`, `rental_packages` | R |  |  |  |  | config |
| `events`, `event_categories`, `event_organizers` | R (guests too) |  |  |  |  | 1.7 (admin writes) |
| `event_checkouts` | Wt (create), R |  |  |  |  | 1.7 |
| `event_orders`, `event_tickets` | R (own) |  |  |  |  | 1.7 (server writes) |
| `provider_subscription_plans` | R (guests too) |  |  | RWD |  | 1.6 |
| `provider_subscription_checkouts` | Wt (create), R |  |  |  |  | 1.6 |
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
| `users` | RWDt | RWDt | RWDt | RWDt | RW | 1.1 |
| `vendor_attributes` | R |  | R |  |  | TODO open |
| `vendor_categories` | R | R | R |  |  | TODO open |
| `vendor_employee_roles` |  |  | RWDt |  |  | TODO open |
| `vendor_orders` | RW | RWt | RWt |  |  | open + POD guard + 1.4 |
| `vendor_products` | RW | R | RWD |  |  | TODO open |
| `vendor_subscription_payments`, `vendor_subscriptions` | Rt |  | R |  |  | TODO open |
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
`test/tontine_pot.test.js`; F32 (modify or delete a tontine) by `test/tontine_modify.test.js`.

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
