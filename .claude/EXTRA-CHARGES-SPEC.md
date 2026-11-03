# Several Extra Charges per Booking — Web Panels

**Feature:** Allow the worker (and the provider) to add more than one extra charge to an On Demand booking
**Written:** 30 October 2026
**Apps built in:** branch `feature/restaurant-app-panel-parity`, not yet committed (after `8fa172f0`)

| Side | Codebase | State |
|---|---|---|
| Customer | Customer app (Flutter, `customer/`) | ✅ built (§8) |
| Provider | Provider app (Flutter, `spideli_provider/`) | ✅ built (§8) |
| Worker | Worker app (Flutter, `spideli_worker/`) | ✅ built (§8) |
| Customer | Customer website (`spideli-emart-web`) | ⬜ specified (§6) |
| Admin | Admin panel (`spideli-emart-admin`) | ⬜ specified (§7) |

**This file is the one to edit.** It defines the booking fields once (§2) and
the reading rule once (§3); every section after that says what each side does
with them.

> **Not safe to leave as it is.** Unlike the add-on quantities, the apps write
> **no compatibility value**: a booking's charges are only in
> `extraChargesList`. A panel still reading `extraCharges` sees **nothing** for
> a new booking, and **only the first charge** for an older booking that has
> had more added. Its totals leave the rest out, and the website's extra charge
> payment asks for the wrong amount. Update the website (§6) and the admin
> panel (§7) before the apps ship, or see open question 2 (§10).

---

## Contents

| § | Item |
|---|---|
| 1 | The rule, from the client |
| 2 | The booking fields: `provider_orders.extraChargesList` |
| 3 | Reading the charges: one rule everywhere |
| 4 | Writing: adding a charge, marking charges paid, keeping the list |
| 5 | The money: what the customer pays, what the provider is credited |
| 6 | Customer website ⬜ |
| 7 | Admin panel ⬜ |
| 8 | Apps ✅ (for reference) |
| 9 | Testing, end to end |
| 10 | Open questions |

---

## 1. The rule, from the client

> Allow the worker to add more than one extra charge.

A booking used to hold **one** extra charge: `extraCharges` (amount) and
`extraChargesDescription`. Adding a second one replaced the first. Now:

- the worker, or the provider, adds **as many charges as the job needs**, each
  with its own amount and description;
- each charge is **paid or pending** on its own;
- the customer pays **only what is still pending**, never a charge twice;
- older bookings keep reading as they always did.

### Worked example

A home cleaning booking, in FCFA:

| # | Added by | Description | Amount | State |
|---|---|---|---|---|
| 1 | Worker, 10:05 | Extra cleaning products | 1,500 | Paid at 10:20 |
| 2 | Worker, 11:40 | Second bathroom | 2,000 | Pending |
| | | **Total extra charges** | **3,500** | |
| | | **Still to pay** | **2,000** | |

The customer's **Pay Extra Amount** asks for **2,000**, not 3,500. Once paid,
both charges read *Paid*.

---

## 2. The booking fields: `provider_orders.extraChargesList`

```json
{
  "extraChargesList": [
    { "amount": 1500, "description": "Extra cleaning products", "addedAt": "<Timestamp>", "paid": true },
    { "amount": 2000, "description": "Second bathroom",         "addedAt": "<Timestamp>", "paid": false }
  ],
  "extraPaymentStatus": false,

  "extraCharges": "",
  "extraChargesDescription": ""
}
```

| Field | Type | Meaning |
|---|---|---|
| `extraChargesList` | array | **New.** One entry per charge, oldest first. **Absent** on a booking that never had a charge added since this shipped |
| `extraChargesList[].amount` | number > 0 | The charge, in the booking's currency. Readers also accept a numeric string; a charge of 0 or less is ignored |
| `extraChargesList[].description` | string | What it is for, trimmed. **May be empty**: show *Extra charge* |
| `extraChargesList[].addedAt` | Timestamp, or `null` | When it was added. `null` for the one charge an older booking carried into its list (§3) |
| `extraChargesList[].paid` | bool | Whether the customer has paid **this** charge |
| `extraPaymentStatus` | bool | Kept in step for older readers: `false` as soon as a charge is added, `true` once the customer has paid. **Read `paid` on each charge, not this** |
| `extraCharges` | string | **Older bookings only.** Their one charge's amount. Read only when there is no list. **Never cleared**, so it can still hold a value next to a list: ignore it then, and never add it to the list's total |
| `extraChargesDescription` | string | **Older bookings only.** That charge's description, the same way |

### What does not change

- The booking's own price, discount, tax, `paymentStatus` and status flow.
- Who is notified: event 10 `service_charges` (customer, when a charge is
  added) and event 14c `extra_charges_paid` (provider, and the worker if one is
  assigned, when the customer pays). See `ONDEMAND-NOTIFICATIONS.md`.

---

## 3. Reading the charges: one rule everywhere

**The list when there is one, else the older single charge, else none.** The
apps all read it this way (`ExtraCharge.ofBooking` in
`*/lib/model*/onprovider_order_model.dart`); the panels must give the same
answer.

### Browser (admin panel, website)

```js
// A booking's extra charges: its list when it has one, else its one older
// charge (paid when extraPaymentStatus is true), else none.
function extraChargesOf(booking) {
  const amountOf = (v) => {
    const n = typeof v === 'number' ? v : Number(String(v ?? '').trim());
    return Number.isFinite(n) ? n : 0;
  };
  if (Array.isArray(booking.extraChargesList)) {
    return booking.extraChargesList
      .filter((c) => c && typeof c === 'object')
      .map((c) => ({
        amount: amountOf(c.amount),
        description: String(c.description ?? '').trim(),
        addedAt: c.addedAt ?? null,
        paid: c.paid === true,
      }))
      .filter((c) => c.amount > 0);
  }
  const amount = amountOf(booking.extraCharges);
  if (amount <= 0) return [];
  return [{
    amount,
    description: String(booking.extraChargesDescription ?? '').trim(),
    addedAt: null,
    paid: booking.extraPaymentStatus === true,
  }];
}

const extraChargesTotal = (b) => extraChargesOf(b).reduce((t, c) => t + c.amount, 0);
const unpaidExtraChargesTotal = (b) => extraChargesOf(b).filter((c) => !c.paid).reduce((t, c) => t + c.amount, 0);
const chargeLabel = (c) => c.description || 'Extra charge'; // translated
```

### Rules

| Booking | Reads as |
|---|---|
| `extraChargesList` present (even `[]`) | that list. `extraCharges` is ignored, whatever it holds |
| No list, `extraCharges` = `"1000"`, `extraPaymentStatus` = `true` | one paid charge of 1,000 |
| No list, `extraCharges` = `""`, `"0"` or `"0.0"` | no charges |

The same rule gives the **total** (every charge) and the **amount still to
pay** (charges not `paid`). Never compute either from `extraCharges` when a list
exists.

---

## 4. Writing: adding a charge, marking charges paid, keeping the list

### Adding a charge (the provider and worker apps do this)

Only while the booking is **`Order Ongoing`**. The amount must be **above 0**
(a comma is accepted as the decimal point); the description is optional. In
**one transaction**, so a charge the provider and the worker add at the same
moment are both kept:

1. read the booking;
2. take its charges by §3, so **an older booking's one charge becomes the
   list's first entry** (`addedAt: null`, `paid` from `extraPaymentStatus`);
3. append `{ amount, description, addedAt: now, paid: false }`;
4. write `extraChargesList` and `extraPaymentStatus: false`. Nothing else.

```js
await db.runTransaction(async (tx) => {
  const ref = db.collection('provider_orders').doc(bookingId);
  const snap = await tx.get(ref);
  const charges = extraChargesOf(snap.data());
  charges.push({ amount, description: description.trim(), addedAt: firebase.firestore.Timestamp.now(), paid: false });
  tx.update(ref, { extraChargesList: charges, extraPaymentStatus: false });
});
```

`FieldValue.serverTimestamp()` **cannot** be used inside an array: use
`Timestamp.now()`. Do not use `arrayUnion` either: it cannot carry over an
older booking's charge.

### Marking charges paid (the customer pays them)

Mark **only the charges that were in the amount charged**, and in a
transaction, so a charge added while the customer was paying stays *Pending*:

```js
// `charged`: extraChargesOf(booking) as it was when the customer pressed Pay.
const keyOf = (c) => `${c.addedAt ? c.addedAt.toMillis() : 'older'}|${c.amount}|${c.description}`;
await db.runTransaction(async (tx) => {
  const ref = db.collection('provider_orders').doc(bookingId);
  const snap = await tx.get(ref);
  const paidNow = new Set(charged.filter((c) => !c.paid).map(keyOf));
  const charges = extraChargesOf(snap.data()).map((c) => (paidNow.has(keyOf(c)) ? { ...c, paid: true } : c));
  tx.update(ref, { extraChargesList: charges, extraPaymentStatus: charges.every((c) => c.paid) });
});
```

The customer app does exactly this: `ExtraCharge.paidFields`, read in the
payment's own transaction (for a wallet payment, the same one as the debit).

### Keep the list on every write (all panels, do this first)

| Write to `provider_orders` | Safe? |
|---|---|
| `update({ status: … })`, field paths, `FieldValue.*` | ✅ never touches `extraChargesList` |
| The document written back **exactly as read** | ✅ keeps every key |
| The document **rebuilt** from a model or a list of known keys | ❌ **drops `extraChargesList`**: copy the key across, or write only the fields that change |

A panel that drops the list makes the booking read as its older single charge
again (§3), so charges, and payments marked on them, disappear.

**Writing the list back as it was loaded is just as bad.** A charge added, or a
payment made, since the page loaded is overwritten. The apps write an existing
booking back **without** `extraChargesList` and `extraPaymentStatus`
(`toJsonWithoutCharges()`). Only the add (above) and the payment (above) write
them. A panel should do the same: leave both fields out of any write that is
not one of those two.

---

## 5. The money: what the customer pays, what the provider is credited

| Moment | Amount | Who |
|---|---|---|
| **Pay Extra Amount**: shown while the booking is `Order Ongoing` and something is unpaid | `unpaidExtraChargesTotal` | Customer |
| **Pay Now**: an hourly booking not yet paid (`priceUnit` ≠ `Fixed`, `paymentStatus` false), while `Order Ongoing` | booking total + `unpaidExtraChargesTotal` | Customer |
| Placing a fixed-price booking | booking total (no charges exist yet; any present are paid with it) | Customer |
| Booking completed, payment method not `cod` | (subtotal − discount − special discount) + tax + **`extraChargesTotal`**, to the provider's wallet, note `Booking Amount` | Provider or worker app, whichever completes it |
| Admin commission (note `Admin commission Deducted`) | on (subtotal − discount − special discount) only: **extra charges carry no commission** | The same app |
| Fixed-price booking: credited at Accept, before there are any charges. At completion, not `cod` | the **paid** charges not credited yet, note `Booking Extra charges`, tracked by `provider_orders.extraChargesCredited` (amount) | The same app |

After a payment, every charge in the amount is `paid: true` and
`extraPaymentStatus` is `true`.

**By wallet**, the debit, its `wallet` row (note `Booking Extra charge debited`,
`isTopUp: false`, `order_id`) and the booking's paid charges are written in
**one transaction**. If the payment fails, nothing is marked paid. **By any
other method**, the customer's wallet is not touched; only the booking is
updated. The provider is credited the charges with the booking when it
completes.

---

## 6. Customer website ⬜

`spideli-emart-web`: the on-demand booking details and the **extra charge**
payment screen (one of the nine payment screens, `APP-SPEC-WEB.md`).

### Booking details

- **One row per charge**: `chargeLabel(c)`, the amount, and *Paid* or
  *Pending*; then **Total extra charges**: `extraChargesTotal`. Oldest first, as
  stored.
- **Pay Extra Amount** only while `status` is `Order Ongoing` and
  `unpaidExtraChargesTotal > 0`; it opens the payment with **that** amount.
- **Pay Now** (hourly bookings, §5) adds `unpaidExtraChargesTotal`, never
  `extraCharges`.

### Payment

- The amount is `unpaidExtraChargesTotal` **re-read when the payment starts**,
  never a value kept in the page or the URL.
- On success, mark the charges paid as in §4, in the same transaction as the
  wallet debit for a wallet payment.
- Then send event 14c `extra_charges_paid`, as the app does.
- Receipts and invoices list each charge and the total.

### Done when

The worked example (§1) shows two rows and 3,500, asks for 2,000, and after
paying shows both *Paid*. An older booking with one charge reads exactly as
before.

---

## 7. Admin panel ⬜

`spideli-emart-admin`: on-demand bookings (list, details, exports), and
anything that writes a `provider_orders` document.

- **Booking details**: the same rows and total as §6 (label, amount,
  *Paid* / *Pending*, total, still to pay), each with its `addedAt` time when
  there is one.
- **Lists, totals, reports and exports** use `extraChargesTotal` (§3), not
  `extraCharges`. Where a column showed *Extra charges*, it shows the total;
  an export can add one column per charge, or the charges joined
  (`Second bathroom: 2,000 (Pending)`).
- **Every write keeps `extraChargesList`** (§4). Check status changes, edits,
  cancellations and refunds especially.
- **If the panel lets the admin add a charge**, follow §4 exactly (transaction,
  older charge carried over, `extraPaymentStatus: false`).
- **If the panel completes a booking or credits the provider**, use §5's
  amount with `extraChargesTotal`.

### Done when

The worked example's booking shows its two charges and 3,500 in the details,
the list and the export. Changing its status from the panel leaves both
charges, and the paid one stays paid.

---

## 8. Apps ✅ (for reference)

The same model in all three: `ExtraCharge` (`amount`, `description`, `addedAt`,
`paid`, `tryParse`, `tryParseList`, `ofBooking`, `addTo`, `markPaid`) and the
booking's `extraChargesList`, `extraChargeItems`, `extraChargesTotal`,
`unpaidExtraChargesTotal` and `hasExtraCharges`.

| App | Does | Files |
|---|---|---|
| Worker | **Add Extra Charges** while `Order Ongoing`, as often as needed: amount above 0, optional description, one transaction. Lists each charge (*Paid* / *Pending*) and the total; credits `extraChargesTotal` when it completes the booking (§5) | `spideli_worker/lib/model/onprovider_order_model.dart`, `lib/services/firebase_helper.dart` (`addExtraCharge`), `lib/widgets/common_ui.dart`, `lib/ui/booking_list/booking_list.dart`, `booking_details_screen.dart` |
| Provider | The same Add Extra Charges; credits `extraChargesTotal` on completion (§5); writes bookings back without their charges (`updateOrder`); the booking PDF lists each charge | `spideli_provider/lib/model/onprovider_order_model.dart`, `lib/services/firebase_helper.dart`, `lib/widgets/common_ui.dart`, `lib/ui/booking_list/booking_details_screen.dart`, `lib/utils/booking_receipt_pdf.dart` |
| Customer | Lists each charge and the total; **Pay Extra Amount** and **Pay Now** charge only what is unpaid; marks paid exactly the charges in the amount, on the booking as stored, in the payment's transaction (§4); writes bookings back without their charges (cancelling, paying); receipt and export use the list | `customer/lib/models/onprovider_order_model.dart`, `lib/screen_ui/on_demand_service/on_demand_order_details_screen.dart`, `lib/controllers/on_demand_payment_controller.dart`, `lib/utils/order_receipt_pdf.dart`, `lib/utils/order_history_export_service.dart` |

Tests: `extra_charges_test.dart` in each app (reading older bookings, adding,
totals, paying).

---

## 9. Testing, end to end

1. **Older booking.** One with `extraCharges: "1000"`, no list: the website and
   panel show one charge of 1,000, *Paid* or *Pending* by `extraPaymentStatus`.
2. **Add two.** As the worker, add 1,500 then 2,000 to an ongoing booking:
   `extraChargesList` has two entries, `extraPaymentStatus` false; the customer
   is notified twice (event 10).
3. **Older booking, add one.** Add 500 to the booking from step 1: the list is
   `[1,000 (carried over, addedAt null), 500]`, and `extraCharges` still says
   `"1000"`: the panels show **1,500**, not 2,500.
4. **Pay.** Pay Extra Amount asks for the unpaid total only. By wallet: one
   wallet row, the balance down by exactly that, every charge *Paid*. Repeat by
   a gateway.
5. **Pay, then add.** Pay, then add a third charge: only the new one is
   *Pending*, and Pay Extra Amount asks for it alone.
6. **Write from the panel.** Change the booking's status in the admin panel:
   the list and its paid flags are unchanged.
7. **Complete.** A non-cash booking: the provider's `Booking Amount` row
   includes every charge; the admin commission does not.

---

## 10. Open questions

1. ~~**Paying while a charge is added (apps).**~~ **Fixed, 30 October.** The
   customer app used to mark the charges it had **loaded** paid and write the
   booking back whole. A charge the worker added while the customer had the
   booking open was overwritten. The provider app's `updateOrder` did the same.
   Both now follow §4: the payment marks only the charges in the amount, on the
   booking as stored, in its transaction, and no other write carries the
   charges.
2. **A compatibility value for panels not yet updated.** The apps could also
   write `extraCharges` as the list's total (and the descriptions joined) on
   every change. A panel not yet updated would then total correctly, though
   still without the rows. The client asked for the two fields to be
   *replaced*, so this is not done.
3. **Crediting unpaid charges.** (Apps, 2 Nov 2026: completion is refused while a
   charge is unpaid, and a fixed-price booking credits paid charges only. A
   charge a `cod` booking pays through the app is still not credited: the
   booking does not record how each charge was paid.) On completion, the provider is credited
   **every** charge, paid or not, as the single charge always was. A charge
   added after the customer's last payment is credited without the customer
   having paid it. Should completion wait for it, or credit paid charges only?
