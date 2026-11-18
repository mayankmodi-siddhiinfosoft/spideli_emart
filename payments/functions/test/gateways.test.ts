import assert from 'node:assert/strict';
import { createHash, createHmac } from 'node:crypto';
import { describe, it } from 'node:test';
import { callbackSignature, cameroonPhone, myCoolPay, plainNumber, verifyCallback } from '../src/gateways/mycoolpay';
import { callbackAck, myPvit, renewSecret, transactionIdFromUrl } from '../src/gateways/mypvit';
import { internationalPhone, mapSession, sebpay, verifyAnyKey, verifySignature } from '../src/gateways/sebpay';
import { GatewayError, StartInput } from '../src/types';
import { fakeHttp } from './fakes';

const input: StartInput = {
  paymentId: 'Ab12Cd34Ef56Gh78Ij90',
  amount: 5000,
  currency: 'XAF',
  reason: 'Spideli order',
  lang: 'fr',
  customer: { name: 'Test Customer', phone: '+237 699 00 99 00', email: 'buyer@example.com' },
  returnUrl: 'https://us-central1-p.cloudfunctions.net/payReturn',
  callbackUrl: 'https://us-central1-p.cloudfunctions.net/payHookX',
};

describe('My-CoolPay', () => {
  const config = { publicKey: 'pub-123', privateKey: 'priv-456' };

  it('creates a paylink with our id as app_transaction_ref and returns its page', async () => {
    const { http, calls } = fakeHttp([{ match: (c) => c.url.includes('/paylink'), status: 201, json: { status: 'success', transaction_ref: 'MCP-1', payment_url: 'https://my-coolpay.com/payment/checkout/MCP-1' } }]);
    const r = await myCoolPay.start(config, input, http);
    assert.deepEqual(r, { providerRef: 'MCP-1', checkoutUrl: 'https://my-coolpay.com/payment/checkout/MCP-1' });
    assert.equal(calls[0].url, 'https://my-coolpay.com/api/pub-123/paylink?pid=Ab12Cd34Ef56Gh78Ij90');
    const body = JSON.parse(calls[0].body!);
    assert.equal(body.transaction_amount, 5000);
    assert.equal(body.transaction_currency, 'XAF');
    assert.equal(body.app_transaction_ref, input.paymentId);
    assert.equal(body.customer_phone_number, '699009900', 'a Cameroon number, 9 digits');
    assert.equal(body.customer_lang, 'fr');
    assert.equal(calls[0].headers['x-private-key'], undefined, 'the private key never leaves for a paylink');
  });

  it('a refusal is a gateway error, with the provider message', async () => {
    const { http } = fakeHttp([{ match: () => true, status: 400, json: { status: 'error', message: 'Invalid amount' } }]);
    await assert.rejects(myCoolPay.start(config, input, http), (e: unknown) => e instanceof GatewayError && e.reason === 'gateway_refused' && /Invalid amount/.test(e.message));
  });

  it('reads the status by its own reference', async () => {
    const { http, calls } = fakeHttp([{ match: (c) => c.url.endsWith('/checkStatus/MCP-1'), json: { transaction_status: 'SUCCESS', transaction_amount: 5000, transaction_currency: 'XAF' } }]);
    const s = await myCoolPay.status(config, 'MCP-1', http);
    assert.deepEqual(s, { status: 'paid', providerStatus: 'SUCCESS', amount: 5000, currency: 'XAF' });
    assert.equal(calls[0].method, 'GET');
  });

  it('maps every documented status', async () => {
    for (const [word, want] of [['PENDING', 'pending'], ['CREATED', 'pending'], ['CANCELED', 'cancelled'], ['FAILED', 'failed']] as const) {
      const { http } = fakeHttp([{ match: () => true, json: { transaction_status: word } }]);
      assert.equal((await myCoolPay.status(config, 'X', http)).status, want);
    }
  });

  it('checks the callback signature as documented: md5 of ref, type, amount, currency, operator, private key', () => {
    const p: Record<string, unknown> = { application: 'pub-123', transaction_ref: 'MCP-1', transaction_type: 'PAYIN', transaction_amount: 5000.0, transaction_currency: 'XAF', transaction_operator: 'CM_OM', transaction_status: 'SUCCESS' };
    const want = createHash('md5').update('MCP-1PAYIN5000XAFCM_OMpriv-456').digest('hex');
    assert.equal(callbackSignature(p, 'priv-456'), want);
    assert.equal(verifyCallback({ ...p, signature: want }, config), true);
    assert.equal(verifyCallback({ ...p, signature: want.toUpperCase() }, config), true);
    assert.equal(verifyCallback({ ...p, transaction_amount: 50, signature: want }, config), false, 'an altered amount breaks it');
    assert.equal(verifyCallback({ ...p, application: 'someone-else', signature: want }, config), false, 'another application');
    assert.equal(verifyCallback({ ...p }, config), false, 'no signature');
    assert.equal(verifyCallback({ ...p, signature: 'é'.repeat(32) }, config), false, 'non-ASCII: a plain no, no error');
  });

  it('writes numbers without non-significant zeros, and keeps only Cameroon mobile numbers', () => {
    assert.equal(plainNumber('100.00'), '100');
    assert.equal(plainNumber(100.5), '100.5');
    assert.equal(cameroonPhone('00237677123456'), '677123456');
    assert.equal(cameroonPhone('+241 74 11 11 11'), undefined);
  });
});

describe('Sebpay', () => {
  const config = { publicKey: 'pk_live_a', secretKey: 'sk_live_b', sandbox: { publicKey: 'pk_test_c', secretKey: 'sk_test_d' } };

  it('opens a checkout session on the live host with both keys, our id as the reference', async () => {
    const { http, calls } = fakeHttp([{ match: (c) => c.url.endsWith('/checkout/sessions'), status: 201, json: { success: true, data: { id: 'cs_1', checkout_url: 'https://pay.sebpay.bj/cs_1', status: 'open' } } }]);
    const r = await sebpay(false).start(config, { ...input, currency: 'XAF' }, http);
    assert.deepEqual(r, { providerRef: 'cs_1', checkoutUrl: 'https://pay.sebpay.bj/cs_1' });
    assert.equal(calls[0].url, 'https://newapi.sebpay.bj/api/v1/checkout/sessions');
    assert.equal(calls[0].headers['x-public-key'], 'pk_live_a');
    assert.equal(calls[0].headers['x-secret-key'], 'sk_live_b');
    const body = JSON.parse(calls[0].body!);
    assert.equal(body.external_reference, input.paymentId);
    assert.equal(body.callback_url, input.callbackUrl);
    assert.equal(body.redirect_url, `${input.returnUrl}?pid=${input.paymentId}`);
    assert.equal(body.customer_phone, '237699009900', 'international, without the +');
    const local = fakeHttp([{ match: () => true, status: 201, json: { success: true, data: { id: 'cs_2', checkout_url: 'https://x/cs_2' } } }]);
    await sebpay(false).start(config, { ...input, customer: { phone: '620000000' }, callingCode: '224' }, local.http);
    assert.equal(JSON.parse(local.calls[0].body!).customer_phone, '224620000000');
    assert.deepEqual(body.metadata, { paymentId: input.paymentId });
  });

  it('sandbox mode uses the test keys and the sandbox host', async () => {
    const { http, calls } = fakeHttp([{ match: () => true, json: { success: true, data: { id: 'cs_t', checkout_url: 'https://x/cs_t' } } }]);
    await sebpay(true).start(config, input, http);
    assert.equal(calls[0].url, 'https://api.sandbox.sebpay.bj/api/v1/checkout/sessions');
    assert.equal(calls[0].headers['x-secret-key'], 'sk_test_d');
    await assert.rejects(sebpay(true).start({ publicKey: 'a', secretKey: 'b' }, input, http), /gateway_not_configured/);
  });

  it('only an approved transaction is paid; an open session after a rejection is still open', async () => {
    assert.equal(mapSession('completed', 'approved'), 'paid');
    assert.equal(mapSession('open', 'rejected'), 'pending');
    assert.equal(mapSession('open', 'pending'), 'pending');
    assert.equal(mapSession('expired', null as unknown as string), 'expired');
    assert.equal(mapSession('completed', 'rejected'), 'failed');
    assert.equal(mapSession('completed', 'pending'), 'pending', 'the operator has not answered yet');
    const { http } = fakeHttp([{ match: (c) => c.url.endsWith('/checkout/sessions/cs_1'), json: { success: true, data: { status: 'completed', transaction_status: 'approved', amount: 75000, currency: 'GNF' } } }]);
    assert.deepEqual(await sebpay(false).status(config, 'cs_1', http), { status: 'paid', providerStatus: 'completed/approved', amount: 75000, currency: 'GNF' });
  });

  it('checks the webhook: HMAC-SHA256 of the raw body with the secret key', () => {
    const raw = Buffer.from('{"transaction_id":"t1","status":"approved","amount":5000}');
    const sig = createHmac('sha256', 'sk_live_b').update(raw).digest('hex');
    assert.equal(verifySignature(raw, sig, 'sk_live_b'), true);
    assert.equal(verifySignature(raw, `sha256=${sig}`, 'sk_live_b'), true);
    assert.equal(verifySignature(Buffer.from(raw.toString().replace('5000', '50')), sig, 'sk_live_b'), false, 'an altered body');
    assert.equal(verifySignature(raw, sig, 'sk_other'), false, 'another account');
    assert.equal(verifySignature(raw, undefined, 'sk_live_b'), false);
    assert.equal(verifySignature(raw, 'ü'.repeat(64), 'sk_live_b'), false, 'non-ASCII: a plain no, no error');
  });

  it('phone numbers go international without the plus; a local number gets the country code', () => {
    assert.equal(internationalPhone('+224 620 00 00 00'), '224620000000');
    assert.equal(internationalPhone('620 00 00 00', '224'), '224620000000');
    assert.equal(internationalPhone('699009900', '237'), '237699009900');
    assert.equal(internationalPhone('237699009900', '237'), '237699009900');
    assert.equal(internationalPhone('0033612345678', '237'), '33612345678', 'another country, written with 00');
    assert.equal(internationalPhone('12'), undefined);
  });

  it('a webhook signed with the live key or the sandbox key is accepted, any other is not', () => {
    const raw = Buffer.from('{"status":"approved"}');
    const live = createHmac('sha256', 'sk_live_b').update(raw).digest('hex');
    const test = createHmac('sha256', 'sk_test_d').update(raw).digest('hex');
    assert.equal(verifyAnyKey(raw, live, config), true);
    assert.equal(verifyAnyKey(raw, test, config), true);
    assert.equal(verifyAnyKey(raw, test, { publicKey: 'a', secretKey: 'sk_live_b' }), false, 'no sandbox key set');
    assert.equal(verifyAnyKey(raw, createHmac('sha256', 'x').update(raw).digest('hex'), config), false);
  });
});

describe('MyPVIT', () => {
  const config = {
    accountCode: 'ACC_TEST1',
    password: 'pw',
    codes: { secret: 'SEC1', link: 'LNK1', status: 'STA1', callback: 'CB1', successRedirect: 'OK1', failedRedirect: 'KO1' },
  };
  const secrets = (values: string[]) => {
    let i = 0;
    return { get: async (notEqual?: string) => (notEqual && values[i] === notEqual ? values[++i] ?? values[i - 1] : values[i]) };
  };

  it('renews the secret with the account code and password (form body first)', async () => {
    const { http, calls } = fakeHttp([{ match: (c) => c.url.endsWith('/v2/SEC1/renew-secret'), json: { operation_account_code: 'ACC_TEST1', secret: 'sk_live_x', expires_in: 3600 } }]);
    assert.deepEqual(await renewSecret(config, http), { secret: 'sk_live_x', expiresIn: 3600 });
    assert.equal(calls[0].headers['content-type'], 'application/x-www-form-urlencoded');
    assert.equal(calls[0].body, 'operationAccountCode=ACC_TEST1&password=pw');
  });

  it('falls back to the query string when the form is refused', async () => {
    const { http, calls } = fakeHttp([
      { match: (c) => !c.url.includes('?'), status: 422, json: { message: 'missing' } },
      { match: (c) => c.url.includes('?operationAccountCode=ACC_TEST1'), json: { secret: 'sk_q' } },
    ]);
    assert.equal((await renewSecret(config, http)).secret, 'sk_q');
    assert.equal(calls.length, 2);
  });

  it('creates a payment link with the registered codes, our id as the reference', async () => {
    const { http, calls } = fakeHttp([{ match: (c) => c.url === 'https://api.mypvit.pro/LNK1/link', json: { url: 'https://checkout.mypvit.pro/PAY23102400001', merchantReferenceId: input.paymentId, status: 'PENDING' } }]);
    const r = await myPvit(secrets(['sk_1'])).start(config, input, http);
    assert.deepEqual(r, { providerRef: 'PAY23102400001', checkoutUrl: 'https://checkout.mypvit.pro/PAY23102400001' });
    assert.equal(calls[0].headers['x-secret'], 'sk_1');
    const body = JSON.parse(calls[0].body!);
    assert.equal(body.reference, input.paymentId);
    assert.equal(body.merchant_operation_account_code, 'ACC_TEST1');
    assert.equal(body.callback_url_code, 'CB1');
    assert.equal(body.success_redirection_url_code, 'OK1');
    assert.equal(body.failed_redirection_url_code, 'KO1');
    assert.equal(body.service, 'WEB');
    assert.equal(body.transaction_type, 'PAYMENT');
  });

  it('a refused secret is renewed once and the call sent again', async () => {
    const { http, calls } = fakeHttp([
      { match: (c) => c.headers['x-secret'] === 'sk_old', status: 401, json: { message: 'expired' } },
      { match: (c) => c.headers['x-secret'] === 'sk_new', json: { status: 'SUCCESS', amount: 5000 } },
    ]);
    const s = await myPvit(secrets(['sk_old', 'sk_new'])).status(config, 'PAY1', http);
    assert.equal(s.status, 'paid');
    assert.equal(calls.length, 2);
    assert.match(calls[1].url, /\/STA1\/status\?transactionId=PAY1&accountOperationCode=ACC_TEST1&transactionOperation=PAYMENT$/);
  });

  it('a reference that is not 20 alphanumerics is refused before PVit sees it', async () => {
    const { http, calls } = fakeHttp([]);
    await assert.rejects(myPvit(secrets(['s'])).start(config, { ...input, paymentId: 'has-dash_and_long_id_123' }, http), /reference format/);
    assert.equal(calls.length, 0);
  });

  it('PENDING and AMBIGUOUS stay open, FAILED (also a cancellation) is failed, a transaction not found yet is open', async () => {
    for (const [word, want] of [['PENDING', 'pending'], ['AMBIGUOUS', 'pending'], ['FAILED', 'failed']] as const) {
      const { http } = fakeHttp([{ match: () => true, json: { status: word } }]);
      assert.equal((await myPvit(secrets(['s'])).status(config, 'P', http)).status, want);
    }
    const { http } = fakeHttp([{ match: () => true, status: 404, json: { message: 'TRANSACTION_NOT_FOUND' } }]);
    assert.equal((await myPvit(secrets(['s'])).status(config, 'P', http)).status, 'pending');
  });

  it('acknowledges a callback by echoing transactionId and code as responseCode', () => {
    assert.equal(callbackAck({ transactionId: 'PAY1', code: 200, status: 'SUCCESS' }), '{"transactionId":"PAY1","responseCode":200}');
    assert.equal(transactionIdFromUrl('https://checkout.mypvit.pro/PAY23102400001?x=1'), 'PAY23102400001');
  });
});
