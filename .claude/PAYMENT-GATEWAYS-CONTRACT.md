# Hosted payment gateways: MyCoolPay, MyPVIT, Sebpay Cameroon, Sebpay Guinée, PI-SPI

Client point 92, 16 Nov 2026. Four gateways, one country each, set up **like the apps' other gateways**: their keys are in their Firestore settings documents (written by the admin panel), and the apps call the providers themselves (decision of 16 Nov 2026).

| Gateway | Country | Currency | App method name | Finance key | Settings document |
|---|---|---|---|---|---|
| MyCoolPay | Cameroon (CM) | XAF | `myCoolPay` | `mycoolpay` | `settings/mycoolpay_settings` |
| MyPVIT | Gabon (GA) | XAF | `myPvit` | `mypvit` | `settings/mypvit_settings` |
| Sebpay (account SPIDELI) | Cameroon (CM) | XAF | `sebpayCm` | `sebpay_cm` | `settings/sebpay_cm_settings` |
| Sebpay (account AFRILIGHT GUINÉE) | Guinée (GN) | GNF | `sebpayGn` | `sebpay_gn` | `settings/sebpay_gn_settings` |
| PI-SPI (BCEAO, sandbox only from the apps) | the UEMOA: BJ, BF, CI, GW, ML, NE, SN, TG | XOF | `pispi` | `pispi` | `settings/pispi_settings` |

The app method name is what orders store as their payment method, as for the other gateways.

## 1. How a payment runs (in the app)

1. A gateway is offered only when `enable` is true and the payment's region is known. When `regionIds` lists regions, it is offered in exactly those regions, whatever their country (client's choice, 16 Nov 2026). When `regionIds` is empty, it is offered in every region of the gateway's country (`regions.countryCode`; the settings' `countryCode` overrides the gateway's). A customer whose region is unknown sees none of them.
2. On "Pay", the app asks the provider for a hosted checkout page with the settings' keys (MyCoolPay paylink, MyPVIT payment link, Sebpay checkout session), for the amount in whole XAF or GNF, and opens it in the app.
3. While the page is open, the app reads the payment's status from the provider every few seconds; a return to `returnUrl` makes it read at once. Only a status that says paid, for at least the amount, in the gateway's currency, counts as paid; then the checkout's usual success step runs (place the order, pay the ride, credit the wallet, grant the plan, submit the Finance operation).
4. Leaving the page asks once more (a payment that went through meanwhile still counts), else it is cancelled. No word within 90 s after coming back: not confirmed, and the customer is shown the payment reference for support.

## 2. The settings documents (admin panel: spideli-emart-admin)

Four new payment settings pages, like the existing gateways', each writing one document. Common fields:

| Field | Meaning |
|---|---|
| `enable` | the on/off switch; each gateway is independent |
| `isSandbox` | test mode (Sebpay: the sandbox server; MyPVIT: informational, the TEST account code decides) |
| `name`, `image` | label and logo URL (optional) |
| `regionIds` | empty = every region of the gateway's country; else exactly the listed regions, whatever their country |
| `countryCode` | optional; overrides the gateway's country |
| `returnUrl` | optional; the page the provider sends the customer back to. Default `https://spideli.com/admin/payment/hosted-return`. Use the same URL in the providers' dashboards (MyCoolPay redirect URLs, MyPVIT redirection URLs). |

Keys per gateway:

```json
settings/mycoolpay_settings = { "isEnabled": true, "enable": true, "isSandbox": false, "regionIds": [], "countryCode": "CM",
  "gateway": "mycoolpay", "publicKey": "<application public key>", "currency": "XAF", "paymentMode": "paylink",
  "isWithdrawEnabled": true, "successUrl": "https://spideli.com/mycoolpay/return/success",
  "cancelUrl": "https://spideli.com/mycoolpay/return/cancel", "failureUrl": "https://spideli.com/mycoolpay/return/failure",
  "privateKey": "<server only>", "callbackToken": "<server only>", "callbackUrl": "<server only>" }
```

MyCoolPay (APP-SPEC-92, 16 Nov 2026):
- `isEnabled` is the switch (the admin also writes `enable`); `currency` is what it charges (XAF; EUR only on its payment page).
- `paymentMode`: `paylink` opens MyCoolPay's page; `payin` is direct mobile money: the app asks for the Cameroon number, sends `/payin`, asks the SMS code on `REQUIRE_OTP` (`/payin/authorize`), shows the USSD code and reads `checkStatus` every 5 s for 2 minutes, then on request.
- Paid only when `checkStatus` says `SUCCESS` for the same amount, currency and `app_transaction_ref`. The app's web view stops at `https://spideli.com/mycoolpay/return/` (the folder of `successUrl`) and asks `checkStatus` itself.
- The apps never read or keep `privateKey`, `callbackToken` or `callbackUrl` (they are dropped from the settings the apps cache); the website's callback writes `mycoolpay_transactions`, which clients never write.
- MyPVIT (APP-SPEC-92-PAYMENT-MYPVIT, 16 Nov 2026): the spec asks for a server; the client chose to keep the app-side calls (renew-secret, link, status). The link sends `operator_owner_charge` (`operatorOwnerCharge`) and `X-Callback-MediaType: application/json`; the web view stops at the folder of `successUrl` (`https://spideli.com/mypvit/return/`); paid only for `SUCCESS` with our reference (`merchantReferenceId`) and the amount; `AMBIGUOUS` stays open. See .claude/ADMIN-NOTE-GATEWAY-SECRETS.md.
- Withdrawals (`isWithdrawEnabled`, driver, store and provider apps): the user saves MyCoolPay with an operator (`MCP`, `CM_MOMO`, `CM_OM`) and a 9-digit number in `withdraw_method.mycoolpay {operator, phoneNumber}`; a request writes `withdrawMethod: "mycoolpay"` and the same `mycoolpay` map on the payout document. The admin pays it from a server.

```json
settings/mypvit_settings = { "enable": true, "isSandbox": true, "regionIds": [], "countryCode": "GA",
  "accountCode": "ACC_...", "password": "<Renew Secret API password>",
  "secretCode": "<Renew Secret code URL>", "linkCode": "<Payment link code URL>", "statusCode": "<Check Status code URL>",
  "callbackCode": "<Callback URL code>", "successRedirectCode": "<success Redirection URL code>", "failedRedirectCode": "<failed Redirection URL code>",
  "ownerCharge": "MERCHANT" }
```

```json
settings/sebpay_cm_settings = { "enable": true, "isSandbox": false, "regionIds": [], "countryCode": "CM",
  "publicKey": "pk_live_...", "secretKey": "sk_live_..." }
settings/sebpay_gn_settings = { ... "countryCode": "GN", "publicKey": "pk_live_...", "secretKey": "sk_live_..." }
```

Sebpay optional: `baseUrl` (live default `https://newapi.sebpay.africa/api/v1`, sandbox `https://api.sandbox.sebpay.bj/api/v1`; APP-SPEC-92-PAYMENT-SEBPAY, 17 Nov 2026), `callbackUrl`, `returnUrl`. MyPVIT optional: `service` (`WEB` default), `baseUrl`. With `isSandbox: true`, put the sandbox keys (`pk_test_…`, `sk_test_…`) in `publicKey` / `secretKey`.

**Sebpay, as the apps call it (17 Nov 2026):**
- The host follows the key: `pk_test_…` the sandbox, `pk_live_…` live (the admin refuses a key that does not match its switch); a key without either prefix follows `isSandbox`.
- `redirect_url` is the website's return page, `https://spideli.com/sebpay/cm/return` (Guinée: `/sebpay/gn/return`) unless the settings name a `returnUrl`; Sebpay adds `?checkout_session_id=`. The app's checkout screen stops at it.
- `callback_url` is the settings' `callbackUrl` (`https://spideli.com/sebpay/cm/callback/{callbackToken}`): the app keeps it for the Sebpay documents only (their webhooks are signed with the secret key), never `callbackToken` itself. The website then keeps `sebpay_transactions/{external_reference}`.
- `external_reference` is the app's payment id (20 letters and digits); the website's own are `SPD-CM-` + 16 hex, so they never collide.
- Paid only when `transaction_status == "approved"` for at least the amount, in the currency (XAF or GNF).

**MyPVIT, how the apps confirm (APP-SPEC-92-PAYMENT-MYPVIT section 4b, 17 Nov 2026):** `GET https://spideli.com/mypvit/status/{reference}` (our reference: the payment id sent as `reference`) → `{reference, status, amount, verified}`, from the website's server record. Paid only when `verified` is true and `status` is `SUCCESS`, for at least the amount; a verified `FAILED` is failed; anything else (no record yet, not verified) keeps waiting. Only when the website cannot be reached does the app ask PVit's status API with the secret, as before.

**PI-SPI (APP-SPEC-92-PAYMENT-PISPI, 17 Nov 2026), BCEAO sandbox only from the apps (client's choice of 17 Nov 2026):**
- Offered in every UEMOA country (`regions.countryCode` one of BJ, BF, CI, GW, ML, NE, SN, TG) when `regionIds` is empty; else exactly the listed regions. In XOF.
- The apps offer it only while `isSandbox` is true. Production needs the BCEAO mTLS client certificate, which only a server may hold; with `isSandbox: false` the apps switch it off. They never read or keep `mtlsCert` or `mtlsKey`.
- No payment page: the app asks for the customer's PI-SPI alias (the 36-character payment address from their bank or wallet app), gets a token from `tokenUrl` (client credentials, scope `piz/demande_paiement.write piz/demande_paiement.read`), sends `POST {apiUrl}/demandes-paiements` (`categorie` 521, `confirmation` false, `payeAlias` from the settings, deadline 150 s), then reads `GET {apiUrl}/demandes-paiements/{txId}` every 3 s for 160 s, then on request. Every call sends `Authorization: Bearer` and `x-api-key`.
- Paid only for `IRREVOCABLE`, for at least the amount, in XOF. `REJETE` is failed. `BE23` at once: "address not found". A request whose answer was lost is followed like any other, never sent again under another id. A refused token is renewed once.
- Leaving while the request is open, or still being sent, gives **pending** with the reference: the request cannot be withdrawn and can still be accepted in the bank app until its deadline.
- The app's `txId` is its payment id (20 letters and digits); the website's are `SPD` + 20 hex.

**Regions:** on 16 Nov 2026 the live regions were Cameroun, Douala-Cameroun, Yaoundé-Cameroun (`countryCode: CM`) and India. **Gabon and Guinée regions must be created, with `countryCode` `GA` and `GN`**, or MyPVIT and Sebpay Guinée are offered to nobody. On 17 Nov 2026 a Conakry-Guinée region (GN) existed, and no region in a UEMOA country: **PI-SPI needs one** (for example Dakar, `countryCode` `SN`, currency XOF).

**Website** (spideli-emart-web, not in this repository): to offer them there, add the five documents to `enforcePaymentMethodRegions()` and its own integration.

## 3. In each provider's portal (by the account owner)

- **MyCoolPay** (application "Spideli"): copy the public and private keys (Applications → Details; the application must be validated). Set the success, cancel and failure redirect URLs to the `returnUrl`. The apps read the status themselves; the callback URL can be any HTTPS URL of yours. No test mode: tests are small real payments, or the public demo application (public key `118a4852-7df8-46d9-834b-23b4ef25aaab`, from MyCoolPay's API docs).
- **MyPVIT** (mypvit.pro, version 2): APIs → copy the code URLs of Renew Secret, Payment link, Check Status, and set the Renew Secret password; Accounts → the TEST account code, then the live one(s); Urls → a Callback URL and two Redirection URLs (success and failure, both the `returnUrl`), copy their codes. IP addresses: leave the list empty (the apps call from customers' phones). Going live needs 2 successful and 2 failed test payments with their callbacks acknowledged, and PVit's validation of the merchant profile (see section 4).
- **Sebpay** (sebpay.africa), each account: API développeur → copy the public and secret keys (live keys need an approved KYC), and the sandbox keys if open. Check who pays the fee.

## 4. Known limits of calling the providers from the apps

These follow from working like the other gateways:

- **The keys are readable by app users**, as the other gateways' keys are today (`settings/*` is readable by every app; the Firestore rules draft notes it). Anyone who extracts them can open payments on the accounts; MyPVIT's password and Sebpay's secret key may also allow payouts where the account permits them. Rotate them if they leak.
- **Sebpay may require an approved server IP.** If its allow-list is mandatory, calls from customers' phones are refused (403 `IP_NOT_ALLOWED`); only a server with a fixed IP can call it. Ask Sebpay first.
- **MyPVIT renews its secret key every hour, and a renewal may end the previous key.** Each phone renews its own; two customers paying at the same moment can make each other's call fail once (the app renews and tries again once). PVit also requires each callback to be acknowledged before going live; without a server, point the callback URL at a page that answers `{"transactionId", "responseCode"}` (the website or admin panel).
- **No callback is received**, so a payment completed after the customer left the page is not recorded by the app: reconcile from the provider's dashboard and refund there.
- **The amount comes from the app**, as for every existing gateway.

## 5. Where the apps offer them

- **Spideli Finance "Add money" (F14, 17 Nov 2026)**: these gateways' top-ups run on the website (`finance_topups`, `https://spideli.com/finance/topup/{id}`), which keeps their keys and credits the wallet; the app only creates the request and follows it (`.claude/FINANCE-DIRECT-FIRESTORE.md` section 3.2). Every other checkout below still calls the providers from the app.

- **Customer**: store cart (all store sections), Cab, Intercity, My cab bookings, Parcel, On-demand services, Rental, Gift cards, Wallet top-up, store and customer plan purchases, every Spideli Finance payment.
- **Driver**: wallet top-up. **Store (vendor)**: platform plan purchase. **Provider**: platform plan purchase. **Worker**: no payments.

## 6. Files

- Each app: `lib/payment/hosted_gateway/` (`hosted_gateways.dart` the five gateways and the label helper, `hosted_gateway_direct.dart` the provider calls, `hosted_gateway_service.dart`, `hosted_gateway_screen.dart`, `hosted_gateway_payin_screen.dart` (MyCoolPay direct mobile money and the PI-SPI alias), `hosted_gateway_checkout.dart`), `lib/models/payment_model/hosted_gateway_settings.dart`, tests `test/hosted_gateway_test.dart`, `test/hosted_gateway_direct_test.dart`, `test/hosted_payin_screen_test.dart`. The Provider app keeps the model in `lib/model/`.
- `payments/functions/`: a server version (Cloud Functions, keys in Secret Manager, sealed payment records, callbacks, a 10-minute sweep), written and reviewed before this decision. **Not used by the apps and not deployed.** Kept in case payments should move to a server later (it removes the limits of section 4).
