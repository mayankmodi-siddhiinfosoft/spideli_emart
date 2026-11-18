# Security note for the admin team: payment secrets in public settings

**Written:** 16 November 2026 · **About:** `settings/mycoolpay_settings`, `settings/mypvit_settings` (and the Sebpay
documents once their keys are filled in) · **Severity:** high once real money flows.

## What we found

The `settings` collection is readable by **anyone, without signing in** (the apps' public web key is enough). We
read both documents on 16 Nov with the apps' key and no account (values not copied, only whether each field is set):

| Document | Server-only fields present in it |
|---|---|
| `settings/mycoolpay_settings` (live, enabled) | `privateKey`, `callbackToken`, `callbackUrl` (it contains the token) |
| `settings/mypvit_settings` (live, enabled, sandbox) | `password` (Renew Secret), `callbackToken`, `callbackUrl` |

What someone can do with them:
- **MyCoolPay `privateKey`:** it signs callbacks and authorizes payouts (APP-SPEC-92 §2, §7). With it, a forged
  callback passes the signature check, and payouts can be requested from a whitelisted server.
- **Callback tokens:** they are the only secret in the callback URLs.
- **MyPVIT `password`:** with the account code (also public), anyone can renew the account's secret key and call
  PVit's APIs as Spideli. PVit's own guide says: never expose the secret key on the client side.

## What the apps do

- The apps **never read or keep** MyCoolPay's `privateKey`, the `callbackToken`s or the callback URLs: they are dropped
  before the settings are cached on the phone. They are still sent to every phone that reads the document.
- **MyPVIT:** the client chose (16 Nov) to keep calling PVit from the apps. The apps need `password` and the API codes,
  so these stay readable for now. This is a known, accepted risk: moving it to a server (the Cloud Functions written in
  `payments/functions`, not deployed) removes it.

## What we recommend

1. Move the server-only fields (`privateKey`, `callbackToken`, `callbackUrl`, and MyPVIT's `password` if MyPVIT moves
   to a server) out of `settings/*`: into a collection that only the admin's server reads (rules: no client access),
   or Google Secret Manager.
2. Then **rotate** them: MyCoolPay's private key (merchant space), a new 40-character callback token for each gateway
   (update the URL in the merchant spaces), and MyPVIT's API password. They have been readable since they were saved.
3. Keep in `settings/*` only what the apps need: `isEnabled`/`enable`, `regionIds`, `currency`, `paymentMode`,
   `isWithdrawEnabled`, `publicKey` (MyCoolPay), the return links, and MyPVIT's fields for as long as the apps call it.

## Update, 17 November 2026: Sebpay

Sebpay's spec (APP-SPEC-92-PAYMENT-SEBPAY) says the **secret key must never be in an app**: a server creates the
checkout sessions. As with MyPVIT, the apps call Sebpay themselves for now, with `publicKey` and `secretKey` from
`settings/sebpay_cm_settings` (and `sebpay_gn_settings`), so these keys are readable by anyone too, once they are
filled in (on 17 Nov both documents had empty keys and were switched off). With the secret key, someone can create
sessions on the account and forge Sebpay's signed webhooks. Moving the session creation to a server (the website, or a
Cloud Function) removes it; then rotate the keys. The apps keep `callbackUrl` for Sebpay (it is sent with each
payment), never `callbackToken`.

MyPVIT: the apps now confirm payments with the website's `GET /mypvit/status/{reference}` (section 4b), so the status
step no longer needs the secret; creating the payment link still does.

## Update, 17 November 2026: PI-SPI

PI-SPI's spec (APP-SPEC-92-PAYMENT-PISPI) says `clientSecret`, `apiKey` and `mtlsKey` must never be in an app. The
client chose to call the **BCEAO sandbox** from the apps for now. So the apps read `clientId`, `clientSecret` and
`apiKey` from `settings/pispi_settings`. On 17 Nov those were filled in and readable without signing in, like the other
gateways' keys. With them, someone can get tokens and send payment requests in Spideli's name on the sandbox.

The apps never use production: with `isSandbox: false` they switch PI-SPI off, and they never read or keep `mtlsCert`
or `mtlsKey`. **Before going live, PI-SPI must move to a server** (the website, or a Cloud Function), with the
production `clientSecret`, `apiKey` and mTLS key stored there and not in `settings/pispi_settings`. Then rotate the
sandbox keys.

No change was made in Firebase by us.
