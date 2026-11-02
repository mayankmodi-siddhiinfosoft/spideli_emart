# Add-on quantities: one contract for the Customer, Store and Driver apps

Client requirement (30 Oct 2026): in the Multivendor and E-commerce sections a
customer orders each add-on at its OWN quantity, independent of the product's
quantity (2 × Organic Eggs, 3 × Cold Pack, 1 × Insulated Bag). The store and
the driver see exactly those quantities, and every total is the same in every
app.

The full spec, covering the customer app and website, the Store app and store
panel, the admin panel and the driver app, is `ADDON-QUANTITY-SPEC.md`.

## The rule
- An add-on's quantity is never derived from, or multiplied by, the product's
  `quantity`. Changing the product's quantity (product sheet or cart) leaves
  the add-ons alone; each add-on has its own +/- stepper (0 removes it).
- Line total = `unit price × quantity` + Σ (`addon.price × addon.quantity`).
- Product add-on configuration is unchanged: `addOnsTitle[]` / `addOnsPrice[]`
  on the product. The customer app charges an add-on at
  `Constant.addOnCommissionPrice` (the commission rule of the product's price;
  a free add-on stays free).

## What is written on each `vendor_orders.products[]` line

| Field | Value |
|---|---|
| `addons` | `[{ name, price, quantity }]`: `name` is the add-on title, `price` the commission-inclusive unit price charged (string), `quantity` an int ≥ 1. `[]` when none was chosen. |
| `extras` | the add-on names, as before, for readers that predate `addons` |
| `extras_price` | Σ addon subtotals ÷ the line `quantity`, so a reader that predates `addons` (`extras_price × quantity`) gets the same total |

The `addons` key is what marks the new format. A line WITHOUT it is a legacy
line: its add-ons are the names in `extras`, charged `extras_price` once per
product unit. Existing orders keep their totals.

## How every app reads a line
`CartProductModel.addonsTotal` (all three apps):
- `addons` present → Σ `price × quantity`, the product's `quantity` not involved;
- else → `extras_price × quantity` (legacy).

`addonLines` lists them for display; on a legacy line each name is shown at the
product's quantity, since that is what was charged, and only the group total is
priced.

The Store and Driver apps rewrite `products[]` from their model when they update
an order, so their `CartProductModel` round-trips `addons`. Any other writer
(admin panel, website, Cloud Functions) must keep `addons` when it rewrites the
array, and should read totals the same way.

## Customer cart (local sqflite)
`cart.db` v3 adds the `addons` column (JSON). Cart lines from before v3 stay
legacy until they are saved again from the product sheet. Reordering a legacy
order line converts its add-ons to `addons` (each at the product's quantity, at
the store's current add-on prices) when every name still exists on the product;
otherwise the line stays legacy.
