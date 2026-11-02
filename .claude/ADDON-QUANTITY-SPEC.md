# Independent Add-on Quantities — Customer, Vendor and Admin

**Feature:** Independent Add-on Quantity Management, Multivendor & E-commerce
**Written:** 30 October 2026
**Apps built in:** commit `8fa172f0`, branch `feature/restaurant-app-panel-parity`

| Side | Codebase | State |
|---|---|---|
| Customer | Customer app (Flutter, `customer/`) | ✅ built |
| Customer | Customer website (`spideli-emart-web`) | ⬜ specified (§6) |
| Vendor | Store app (Flutter, `vendor/`) | ✅ built |
| Vendor | Store / vendor panel (`spideli-emart-store`) | ⬜ specified (§8) |
| Admin | Admin panel (`spideli-emart-admin`) | ⬜ specified (§9) |
| Driver | Driver app (Flutter, `driver/`) | ✅ built (§10) |

**This file is the one to edit.** It defines the order-line field once (§2) and
the reading rule once (§3); every section after that says what each side does
with them.

> **Additive with a fallback.** A line without the new field reads exactly as
> before, and a line with it still carries the old fields, set so that the old
> formula gives the right total. Nothing breaks the day the apps ship. A panel
> that has not taken this up yet totals correctly but **cannot show the add-on
> quantities**, and must not **erase** them (§4).

---

## Contents

| § | Item |
|---|---|
| 1 | The rule, from the client |
| 2 | The order line: `products[].addons` |
| 3 | Reading and writing a line: one rule everywhere |
| 4 | **Keep `addons` on every write** (all panels, do this first) |
| 5 | Customer app ✅ |
| 6 | Customer website ⬜ |
| 7 | Store app ✅ |
| 8 | Store panel ⬜ |
| 9 | Admin panel ⬜ |
| 10 | Driver app ✅ |
| 11 | Testing, end to end |
| 12 | Open questions |

---

## 1. The rule, from the client

> *"Allow customers to select and manage the quantity of each add-on
> independently of the main product quantity. Display a separate quantity
> selector (+ / −) for every available add-on. Add-on quantities must not
> automatically depend on or multiply with the main product quantity."*

**Before:** a line's add-ons were a list of names charged **once per product
unit**. Two trays of eggs with a cold pack always meant two cold packs.

**Now:** every add-on has its **own** quantity. Changing the product's quantity
never changes an add-on's quantity, and changing an add-on's never changes the
product's.

```
line total = unit price × quantity  +  Σ ( addon.price × addon.quantity )
```

### Worked example (the client's own)

| | Unit | Qty | Subtotal |
|---|---|---|---|
| Organic Eggs | 500 FCFA | 2 | 1,000 |
| + Cold Pack | 33 FCFA | 3 | 99 |
| + Insulated Bag | 66 FCFA | 1 | 66 |
| **Line** | | | **1,165** |

Take the eggs to 5 and the line is 2,500 + 99 + 66 = **2,665**. The add-ons
stayed where they were.

**Scope:** the Multivendor (food) and E-commerce sections, which both write
`vendor_orders`. Rides, parcels, rentals and on-demand are untouched.

---

## 2. The order line: `products[].addons`

Product configuration is **unchanged**: `addOnsTitle[]` and `addOnsPrice[]`
stay as parallel arrays on the product. What changes is the order line.

```json
{
  "id": "eggs",
  "name": "Organic Eggs",
  "price": "500",
  "discountPrice": "0",
  "quantity": 2,
  "addons": [
    { "name": "Cold Pack",     "price": "33", "quantity": 3 },
    { "name": "Insulated Bag", "price": "66", "quantity": 1 }
  ],
  "extras": ["Cold Pack", "Insulated Bag"],
  "extras_price": "82.5"
}
```

| Field | Type | Meaning |
|---|---|---|
| `addons` | array | **New.** One entry per add-on chosen; `[]` when none was chosen |
| `addons[].name` | string | The add-on's title, exactly as in the product's `addOnsTitle` |
| `addons[].price` | string | **Unit price charged**, commission-inclusive: the same basis as the line's `price` |
| `addons[].quantity` | int ≥ 1 | That add-on's own quantity |
| `extras` | array of strings | Unchanged meaning: the names. Still written, for older readers |
| `extras_price` | string | **Compatibility value:** Σ add-on subtotals ÷ `quantity` (165 ÷ 2 = `"82.5"`) |

**The presence of `addons` marks the new format.** A line without that key is
a **legacy line**: its add-ons are the names in `extras`, charged `extras_price`
once per product unit. Every order placed before this change is a legacy line.

### Why `extras_price` is a fraction

A reader nobody has updated yet (an older app install, an unchanged panel
screen) computes `extras_price × quantity` = 82.5 × 2 = **165**. That is right,
so the money is right everywhere from the first day. Only a screen that
**displays** `extras_price` as a per-unit figure shows an odd number, and those
are exactly the screens this spec replaces.

**Never compute a new line from `extras_price`.** It exists for old readers and
is re-derived on every write; the source of truth is `addons`.

### What does not change

- **Tax.** Product-scope tax is worked on the line amount *including* add-ons,
  after the discount ratio. A `fix` tax is still multiplied by the **product**
  quantity, not by add-on quantities.
- **Coupons and the special discount** apply to a subtotal that includes
  add-ons, as before.
- **Commission.** An add-on's price goes through the product's own commission
  rule, except that **a free add-on stays free**: a fixed commission is not
  added to a price of 0. (Before this change, the customer app *displayed* the
  fixed commission as a free add-on's price.)
- **Stock.** Add-ons have none, and their quantity is not limited (§12).
- **Wholesale** reprices the **product** unit only. Add-ons have no tiers.

---

## 3. Reading and writing a line: one rule everywhere

Every app and panel must total a line the same way, or the same basket costs a
different amount depending on where it is opened.

### Browser (admin panel, store panel, website)

```js
// Total of a line's add-ons. Use this everywhere a line is totalled.
function lineAddonsTotal(line) {
  if (Array.isArray(line.addons)) {
    return line.addons.reduce((sum, a) => sum + (parseFloat(a.price) || 0) * (parseInt(a.quantity, 10) || 0), 0);
  }
  return (parseFloat(line.extras_price) || 0) * (parseInt(line.quantity, 10) || 0); // legacy
}

// Add-ons to list on a line. A legacy line charged every add-on once per
// product unit, so each is shown at the product's quantity and only the group
// total is priced (there is no per-add-on price to show).
function lineAddonRows(line) {
  if (Array.isArray(line.addons)) {
    return line.addons
      .filter(a => a && String(a.name || '').trim() !== '' && (parseInt(a.quantity, 10) || 0) > 0)
      .map(a => ({ name: a.name, quantity: parseInt(a.quantity, 10), unit: parseFloat(a.price) || 0, priced: true }));
  }
  return (line.extras || [])
    .map(n => String(n).replace(/"/g, '').trim())
    .filter(n => n !== '')
    .map(n => ({ name: n, quantity: parseInt(line.quantity, 10) || 0, unit: null, priced: false }));
}

function lineTotal(line) {
  const unit = (parseFloat(line.discountPrice) || 0) > 0 ? parseFloat(line.discountPrice) : (parseFloat(line.price) || 0);
  return unit * (parseInt(line.quantity, 10) || 0) + lineAddonsTotal(line);
}

// Any screen that CREATES an order line (website checkout, either POS).
function writeAddons(line, addons /* [{name, price, quantity}] */) {
  const kept = addons.filter(a => a.quantity > 0);
  const total = kept.reduce((s, a) => s + (parseFloat(a.price) || 0) * a.quantity, 0);
  line.addons = kept.map(a => ({ name: a.name, price: String(a.price), quantity: a.quantity }));
  line.extras = kept.map(a => a.name);
  line.extras_price = line.quantity > 0 ? String(total / line.quantity) : "0";
  return line;
}
```

### Server (website and store panel, next to `applyWholesalePrice()`)

```php
/** Total of a cart / order line's add-ons. */
private function lineAddonsTotal(array $line): float
{
    if (isset($line['addons']) && is_array($line['addons'])) {
        $total = 0.0;
        foreach ($line['addons'] as $a) {
            $total += (float) ($a['price'] ?? 0) * (int) ($a['quantity'] ?? 0);
        }
        return $total;
    }
    return (float) ($line['extras_price'] ?? 0) * (int) ($line['quantity'] ?? 0); // legacy
}
```

### Rules for all three

- **Read tolerantly**, as the apps do: `price` may arrive as a number and
  `quantity` as a numeric string. Drop an entry with a blank name or a
  quantity below 1.
- `lineTotal` keeps the existing unit-price rule (`discountPrice` when above 0,
  else `price`), which already covers wholesale lines: the app writes the
  charged price in `price` with `discountPrice` "0", and the website writes it
  in `discountPrice`.
- Write `extras_price` **unrounded** (`100 / 3` gives as many digits as the
  language produces), because readers multiply it back by `quantity`.
- **Never take an add-on's price from the browser.** Look the name up in the
  product's `addOnsTitle` and price it from `addOnsPrice`.

---

## 4. Keep `addons` on every write (all panels, do this first)

**This is the one item that can lose data.** Firestore replaces an array whole.
A screen that reads an order, rebuilds each `products[]` entry field by field,
and writes the array back **erases `addons`**. The order then reads as a legacy
line with `extras_price` 82.5 per unit, and the quantities the store needed are
gone.

| Write | Safe? |
|---|---|
| `update({ status: … })`, field paths, `FieldValue.*` | ✅ never touches `products` |
| `products` written back **exactly as read**, entries untouched | ✅ keeps every key |
| `products` **rebuilt** from a model or a mapping of known keys | ❌ **drops `addons`**: copy the key across, or stop writing `products` |

The Store app (accepting an order) and the Driver app (its order updates) both
rewrite the array from their models; both were fixed to carry `addons`
(§7, §10). **The admin panel and the store panel must each be checked screen by
screen**: status changes, accept / reject, driver or delivery-man assignment,
refunds, edits, cancellations with a reason.

---

## 5. Customer app ✅

### Product sheet

- Each add-on's checkbox is now a **+/− stepper** starting at 0 (0 means not
  chosen). The number can be typed, like the product's own quantity box.
- Each row shows the name and the unit price ("33 FCFA each"); once the
  quantity is above 0 it also shows the subtotal (`3 × 33 FCFA = 99 FCFA`).
- **Add item** shows product unit × product quantity + Σ add-on subtotals, and
  updates on every change of either.
- Opened on a product that is already in the cart, the steppers start at that
  cart line's add-on quantities. A legacy cart line starts each add-on at the
  product's quantity, which is what it was being charged.

### Cart

- **The product's stepper changes the product only.** Going from 2 trays to 5
  keeps 3 cold packs.
- Under each line: "Addons" with their total, and one row per add-on with
  `3 × 33 FCFA = 99 FCFA` and its **own stepper**. 0 removes that add-on,
  never the line.
- A legacy line shows its add-ons as `Cold Pack × 2` with the group total and
  no steppers.
- One cart line per product (per variant: `productId~variantId`). Adding a
  product that is already in the cart **replaces** its add-ons with the ones
  just chosen.

### Checkout, order details, receipts

- The order line is written as in §2: `addons`, `extras` and `extras_price`.
  **Free add-ons are kept** with their quantity, so the store packs them.
- Order details: one row per add-on with quantity × unit and subtotal.
- PDF receipt: one indented row per add-on, with its own quantity and unit.
  HTML invoice: add-ons listed as `name x quantity`, with the add-on total.
- Subtotal, coupon base and product-scope tax all use the add-ons total.

### Reorder

- A line **with** `addons` is carried over as it is.
- A **legacy** line is converted: each name in `extras` becomes an add-on at the
  **order line's quantity**, priced from the product's current `addOnsPrice`.
  If any name is no longer on the product, the line stays legacy rather than
  guessing. After conversion it behaves like any other line.

### Local cart (sqflite)

`cart.db` **v3** adds an `addons` column (JSON). Lines added before the update
stay legacy until they are saved again from the product sheet. No cart is
emptied and no price jumps.

### Files

| File | What changed |
|---|---|
| `customer/lib/models/cart_product_model.dart` | `CartAddon`; `addons`; `addonsTotal`, `legacyExtrasPrice`, `addonLines`; the compatibility `extras` / `extras_price` on write |
| `customer/lib/controllers/restaurant_details_controller.dart` | per-add-on quantities, prefill, pricing, add to cart |
| `customer/lib/screen_ui/multi_vendor_service/restaurant_details_screen/restaurant_details_screen.dart` | the steppers in the product sheet |
| `customer/lib/widget/line_addons_view.dart` | `LineAddonsView`: add-on rows, with steppers in the cart, read-only on orders |
| `customer/lib/controllers/cart_controller.dart` | totals; `setAddonQuantity`; checkout |
| `customer/lib/screen_ui/multi_vendor_service/cart_screen/cart_screen.dart` | cart add-on rows |
| `customer/lib/controllers/order_details_controller.dart`, `…/order_list_screen/order_details_screen.dart` | order totals and rows |
| `customer/lib/constant/constant.dart` | `addOnCommissionPrice`; order totals; HTML invoice |
| `customer/lib/utils/order_receipt_pdf.dart` | PDF rows |
| `customer/lib/utils/wholesale_pricing.dart` | reorder: legacy conversion |
| `customer/lib/service/database_helper.dart`, `cart_provider.dart` | cart.db v3; add-ons carried on update |
| `customer/test/addon_quantities_test.dart` | 16 tests: totals, the order line, the compatibility total, sqflite round-trip, parsing, free add-ons, the cart rows and steppers |

---

## 6. Customer website ⬜

The website is the other place a customer orders from, so it has the same work
as the customer app. **The same basket must cost the same on the website and in
the app**, the rule `APP-SPEC-WEB.md` §10 already holds for wholesale.

Until this goes up, the website keeps writing legacy lines. Every app reads
those correctly, so nothing breaks in the meantime; the website simply cannot
sell an add-on at its own quantity yet.

### Product page (`products/detail`)

- Replace each add-on checkbox with a **+/− stepper** starting at 0, minimum 0,
  typeable. Show the unit price ("each") and, above 0, the subtotal.
- The **Add to cart** total = product unit × product quantity + Σ add-on
  subtotals, redrawn on every change. The quantity box and
  `updateWholesaleNote()` concern the product only.
- Format prices with `getProductFormattedPrice(...)` in the store's currency.
  The hard-coded `+$` fixed on 30 September must not come back with the new
  markup.
- **Add-on unit price** = `addOnsPrice[i]` through the same admin commission as
  the product's price in `processVendorData()`, **0 stays 0**. Check the current
  `FINAL_ADDON_PRICE` against that rule.
- Opened on a product already in the cart, start the steppers at that line's
  add-on quantities.

### Cart (server session)

- A cart line gains `addons: [{name, price, quantity}]`.
- **`addToCart`** posts `[{name, quantity}]`. The server prices each add-on
  from the product (§3), drops unknown names and quantities below 1, and keeps
  **one line per product (per variant)**: re-adding replaces the add-ons.
- **`changeQuantityCart`** changes the product quantity (and reprices it through
  `applyWholesalePrice()`) and **never touches `addons`**.
- **New: `changeAddonQuantityCart(line, name, quantity)`** sets one add-on's
  quantity on one line. 0 removes the add-on, never the line.

### Cart view (`vendor/cart_item`)

Under each line: the add-ons' total, then one row per add-on with
`3 × 33 FCFA = 99 FCFA` and its own stepper. A legacy line shows names at the
product's quantity, the group total, and no steppers.

### Checkout, order screens, PDF receipt

- Checkout writes `addons`, `extras` and `extras_price` with `writeAddons()`
  (§3), next to `isWholesale` / `wholesaleMinQty`. Free add-ons are kept.
- Order details, order list amounts and `partials/order_receipt.blade.php`: one
  row per add-on under its product; totals through `lineAddonsTotal`, never
  `extras_price` as a unit price.

### Reorder

Same rule as the app (§5): carry `addons` over as they are, convert a legacy
line at the order line's quantity, and leave it legacy if a name is gone.

### Carts already open

A session cart from before the upload has no `addons` on its lines. It keeps
working the legacy way and is written as a legacy line at checkout; re-adding
the product from its page converts it.

---

## 7. Store app ✅

### What the store sees

On the order cards (new, accepted, completed / rejected) and the order detail
screen, under each product:

```
Organic Eggs                         ×2          1,000 FCFA
ADDONS                                             165 FCFA
 ×3   Cold Pack                                     99 FCFA
      3 × 33 FCFA
 ×1   Insulated Bag                                 66 FCFA
      1 × 66 FCFA
```

- Each add-on leads with **its own quantity chip** (`×3`), the number the
  kitchen or packer works from, then its name, `quantity × unit price` and its
  subtotal. The header shows the add-ons' total.
- A legacy order shows each add-on at the product's quantity, which is what it
  was charged, and prices only the group total.
- Amounts are in the order's region currency.

### Totals, wallet credit, exports

Every total now uses the line's add-on total (§3, with the legacy fallback): the
order cards, the order detail bill, **the store's wallet credit and the Wallet
screen's Commissions tab** (one formula for both), and the order history export.

### PDF receipt and thermal ticket

- **PDF:** one indented row per add-on, with its own quantity, unit and total.
- **Thermal ticket:** one row per add-on with its subtotal, then `33 x 3`.
- **Fixed in passing:** the ticket's *Subtotal → Items* never included the
  add-ons, and with more than one add-on the old code read past the end of its
  price list.

### Accepting an order keeps the quantities

Accepting an order rewrites `products[]` from the app's model (§4). The model
now reads and writes `addons`, so an accepted order keeps every quantity.

### Add-on configuration

Unchanged: the product form still writes `addOnsTitle[]` / `addOnsPrice[]`. A
price of 0 is a free add-on, and it still appears on the order with its
quantity.

### Files

| File | What changed |
|---|---|
| `vendor/lib/models/cart_product_model.dart` | `CartAddon`; `addons` read and written; `addonsTotal`, `addonLines`, `hasAddonQuantities` |
| `vendor/lib/widget/order_line_addons.dart` | `OrderLineAddons`: the block above |
| `vendor/lib/app/Home_screen/home_screen.dart`, `order_details_screen.dart` | order cards and detail: totals and the add-on block |
| `vendor/lib/controller/order_details_controller.dart` | the bill; the thermal ticket |
| `vendor/lib/utils/fire_store_utils.dart` | the store credit formula |
| `vendor/lib/utils/order_history_export.dart`, `order_receipt_pdf.dart` | export totals; PDF rows |
| `vendor/test/addon_quantities_test.dart` | 4 tests: own-quantity totals, the array round-trip, legacy lines, no add-ons |

---

## 8. Store panel ⬜

Blade with client-side Firestore. Use the helpers in §3, **not a local
variant**.

1. **Keep `addons` on every write** (§4). Check accept, reject, mark ready,
   delivery-man assignment and edits. The panel's order writes should already
   follow the app's rule (`APP-SPEC-STORE.md` §5a): **write only your own
   fields**.
2. **Order screens, invoice, print:** under each product, each add-on with its
   own quantity first (`×3`), name, `quantity × unit` and subtotal, then the
   add-ons' total (the layout in §7). Legacy lines show names at the product's
   quantity with the group total. Totals through `lineAddonsTotal` /
   `lineTotal`; remove any `extras_price` shown per unit.
3. **Point Of Sale (`pos/index.blade.php`):**
   - A **+/− stepper per add-on** in the product modal, starting at 0. The modal
     has no product quantity picker today (`APP-SPEC-STORE.md` §3); it still
     needs the add-on steppers.
   - The cart line carries `addons`. The line's +/− changes the product
     quantity only; each add-on gets its own +/− (0 removes the add-on).
   - The add-on unit price comes from the product on the server, with **0
     staying 0**. `applyWholesalePrice()` reprices the product unit only, on
     `original_base_price` as now.
   - The order is written with `writeAddons()`.
4. **Item form:** reject duplicate titles on one product (trimmed,
   case-insensitive) and blank titles; a price must be 0 or more. The title is
   what an order line is matched on.
5. **Reports and exports:** totals through `lineAddonsTotal`; an add-on column
   lists `name × quantity` (`Cold Pack × 3; Insulated Bag × 1`).

---

## 9. Admin panel ⬜

Blade with client-side Firestore. Use the helpers in §3.

1. **Keep `addons` on every write** (§4): status changes, assigning a driver,
   refunds, edits, cancellations with a reason.
2. **Order view, invoice, print:** the same layout as §7 (quantity chip, name,
   `quantity × unit`, subtotal, add-ons total). Legacy lines show names at the
   product's quantity with the group total only. Amounts in the **order's region
   currency** (`APP-SPEC-ADMIN.md` §2), never a hard-coded symbol.
3. **Lists, dashboards, reports, exports, earnings, commission statistics,
   payouts:** replace `(price + extras_price) × quantity` and
   `extras_price × quantity` with `lineAddonsTotal` / `lineTotal`. Totals do not
   move for either kind of line, but the old formula cannot itemise, and on
   thirds (100 ÷ 3) it drifts by floating-point dust. An export with an add-on
   column lists `name × quantity`.
4. **Admin POS (`pos/index.blade.php`)**, if it sells products with add-ons: the
   same work as the store POS (§8 item 3). **The two POS screens must agree**,
   as they do for wholesale.
5. **Item form:** the same two validations as §8 item 4.

---

## 10. Driver app ✅

- **Order details:** each add-on with its quantity chip, name,
  `quantity × unit` and subtotal, then the add-ons' total.
- **Pickup / deliver manifest:** add-ons as `Cold Pack × 3` badges, with no
  prices, so the driver can check them at pickup and delivery.
- **Totals and the store's wallet credit at delivery** use the add-on total.
- **Order updates keep the quantities:** the driver writes the order back with
  `products[]` from its model (§4), and the model now carries `addons`.
- Files: `driver/lib/models/cart_product_model.dart`,
  `driver/lib/app/widgets/order_line_addons.dart`, `order_details_screen.dart`,
  `home_screen/widgets/order_manifest.dart`, `home_screen.dart`,
  `controllers/order_details_controller.dart`, `utils/fire_store_utils.dart`,
  `services/vendor_wallet_service.dart`; 4 tests in
  `driver/test/addon_quantities_test.dart`.

---

## 11. Testing, end to end

**Done:** the new tests above pass (customer 16, Store 4, Driver 4), and the
full suites pass with the change (customer 926, Store 359, Driver 633). The
analyzer reports nothing new.

**Not yet done:** the flow driven on a device. On 30 October the three debug
builds were installed on an Android test phone and each one launched; the order
flow was not run because the apps were not yet signed in.

With the client's product (Organic Eggs, Cold Pack 33, Insulated Bag 66):

| # | Where | Step | Expect |
|---|---|---|---|
| 1 | Customer app / website | Product: 2 eggs, Cold Pack 3, Insulated Bag 1 | Button shows **1,165** |
| 2 | Same | Eggs to 5 | **2,665**; add-on steppers still 3 and 1 |
| 3 | Cart | Product stepper to 3; Cold Pack stepper to 0 | Add-ons unchanged by the first; the second removes only Cold Pack |
| 4 | Checkout (cash) | Place the order | Firestore: `addons` with both entries, `extras` the names, `extras_price` = 165 ÷ quantity |
| 5 | Store app / store panel | New order, accept it, re-open | `×3 Cold Pack 99`, `×1 Insulated Bag 66`, Addons 165, **still there after accepting** |
| 6 | Store app | Print the ticket, share the PDF | One row per add-on; *Subtotal → Items* includes them |
| 7 | Driver app | Pickup manifest, order details, deliver | `Cold Pack × 3`, `Insulated Bag × 1`; quantities still there after the driver's updates |
| 8 | Store app | Completion | Wallet credit and the Commissions tab use the same line total |
| 9 | Admin panel | Order view, list, report, export; change the status | The same figures; `addons` still on the document afterwards |
| 10 | Any | An order from before 30 October with add-ons | Names at the product's quantity, the same total as before |
| 11 | Any | Free add-on with a fixed commission | Shows 0, and stays on the order with its quantity |
| 12 | Customer app / website | Reorder a legacy order, then the new one | Legacy converted at the old quantity; the new one carried over as it is |
| 13 | Any | 3 × a product with one 100-FCFA add-on at quantity 1 | `extras_price` "33.333333333333336"; every screen shows 100 for the add-on |
| 14 | Both POS | Ring up the basket from step 1 | The same document the app writes, key for key |

---

## 12. Open questions

**With the client:**

- [ ] **A cap on an add-on's quantity?** The apps allow any whole number, and
      the customer can type one. Is there a per-add-on maximum, or one tied to
      the product's quantity (no more cold packs than trays)?
- [ ] **Add-on stock?** Add-ons have none today. Should a store be able to run
      out of insulated bags?

**With the panel developers:**

- [ ] Which admin and store panel screens write `products[]` today (§4). Until
      that is known, an order changed from a **panel**, rather than an app, may
      lose its add-on quantities.
- [ ] How the website's cart keys lines today: by product (+ variant), or by
      product + add-on choice. §6 assumes the first; if it is the second,
      re-adding must still not produce two lines for one product that differ
      only in add-on quantities.

**Settled:**

- [x] Field name and shape: `addons: [{name, price, quantity}]` (§2).
- [x] How older readers keep the right total: the `extras_price` value (§2).
