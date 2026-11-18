// F14 (APP-SPEC-F14-FINANCE-TOPUP-GATEWAYS): "Add money" with MyCoolPay,
// MyPVIT, Sebpay or PI-SPI runs on the website. The customer creates their
// own finance_topups request (status created) and reads it; nothing else.

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, seed, as, ALICE, BOB, EVE, Batch, admin, rawBatchOf, batchOf, create, update, baseDocs, regionSettings, plan, newKey, walletId, platformId, gateway, SERVER_TIME,
  REGION, OTHER_REGION, OFF_REGION,
} from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const wallet = baseDocs()[`finance_settings/${REGION}_wallet`];
const topup = (extra = {}) => ({ userId: ALICE, regionId: REGION, gateway: 'mycoolpay', amount: 1000, currency: 'XAF', status: 'created', createdAt: SERVER_TIME, ...extra });
const make = (who, id, data) => who.commit(rawBatchOf([create(`finance_topups/${id}`, data)]));

describe('F14: website top-ups', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      'currencies/cur_xaf': { id: 'cur_xaf', code: 'XAF', isActive: true },
      'currencies/cur_inr': { id: 'cur_inr', code: 'INR' },
      ...regionSettings(REGION, { wallet: { ...wallet, deposit: { enabled: true, methods: ['mobile_money', 'card'], min: { XAF: 100 }, max: { XAF: 5000000 } } } }),
      // The gateways' public switches (no keys), as the admin saves them.
      'settings/mycoolpay_settings': { isEnabled: true, regionIds: [] },
      'settings/mypvit_settings': { isEnabled: true, regionIds: [REGION] },
      'settings/sebpay_cm_settings': { enable: true },
      'settings/sebpay_gn_settings': { isEnabled: true, regionIds: [] },
      'settings/pispi_settings': { isEnabled: true, regionIds: [] },
    });
  });

  it('the customer creates their own request, as the app writes it, and reads it', async () => {
    allowed(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup()));
    for (const gateway of ['mypvit', 'sebpay_cm']) allowed(await make(as(ALICE), `t-${gateway.replace('_', '-')}-0001`, topup({ gateway })), gateway);
    allowed(await as(ALICE).get('finance_topups/Ab12Cd34Ef56Gh78Ij90'));
    denied(await as(BOB).get('finance_topups/Ab12Cd34Ef56Gh78Ij90'), 'someone else\'s');
    const mine = await as(ALICE).query('finance_topups', { where: [['userId', '==', ALICE]] });
    allowed(mine);
  });

  it('never for someone else, never past "created", never updated or deleted by the app', async () => {
    denied(await make(as(BOB), 'Ab12Cd34Ef56Gh78Ij90', topup()), 'for Alice, by Bob');
    for (const status of ['paying', 'completed', 'paid_not_credited']) denied(await make(as(ALICE), `t-${status.replace(/_/g, '-')}-0001`, topup({ status })), status);
    allowed(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup()));
    denied(await as(ALICE).commit(rawBatchOf([update('finance_topups/Ab12Cd34Ef56Gh78Ij90', { status: 'completed' })])), 'the app completes it');
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ amount: 999999 })), 'written again over itself');
    denied(await as(ALICE).commit(rawBatchOf([{ path: 'finance_topups/Ab12Cd34Ef56Gh78Ij90', op: 'delete' }])), 'deleted');
  });

  it('the shape: the five gateways, the id, the amount, nothing more', async () => {
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ gateway: 'stripe' })), 'another gateway');
    denied(await make(as(ALICE), 'short', topup()), 'an id under 8 characters');
    denied(await make(as(ALICE), 'stripe_pi_FAKE000001', topup()), 'an id that could be a payment_receipts id (method_reference)');
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ amount: 10.5 })), 'not whole minor units');
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ amount: 0 })), 'nothing');
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ ledgerTxId: 'tx_1_ABCD' })), 'an extra field');
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ createdAt: new Date(Date.now() - 60000) })), 'a time of its own');
  });

  it('the region, its currency, its deposit settings and the restriction', async () => {
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ regionId: OFF_REGION })), 'Finance off in that region');
    // Each clause on its own (review: the gateway's currency must not be what refuses these).
    await seed({
      'regions/reg_kribi': { id: 'reg_kribi', name: 'Kribi', currencyId: 'cur_xaf', financeEnabled: true, publish: true },
      ...regionSettings('reg_kribi', { wallet: { ...wallet, regionId: 'reg_kribi', deposit: { enabled: true, methods: ['mobile_money'] } } }),
    });
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ regionId: 'reg_kribi' })), 'a Finance region in XAF, but not one of the customer\'s');
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ gateway: 'pispi', currency: 'XOF' })), 'PI-SPI in XOF, but the region is in XAF');
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ regionId: OTHER_REGION, currency: 'INR' })), 'India: no gateway takes INR, nor is it the customer\'s');
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ amount: 50 })), 'below the deposit minimum');
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ amount: 5000001 })), 'above the deposit maximum');
    await seed(regionSettings(REGION, { wallet: { ...wallet, deposit: { enabled: true, methods: ['card'] } } }));
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ gateway: 'sebpay_cm' })), 'Sebpay is mobile money; only card offered');
    allowed(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ gateway: 'mypvit' })), 'MyPVIT takes cards');
    await seed(regionSettings(REGION, { wallet: { ...wallet, deposit: { enabled: false } } }));
    denied(await make(as(ALICE), 'Zz12Cd34Ef56Gh78Ij90', topup()), 'Add money off');
    await seed(regionSettings(REGION, { wallet: { ...wallet, deposit: { enabled: true } } }));
    allowed(await make(as(ALICE), 'Zz12Cd34Ef56Gh78Ij90', topup()), 'no methods list: all');
    await seed({ [`users/${ALICE}`]: { id: ALICE, role: 'customer', regionIds: [REGION], financeRestriction: { status: 'restricted', scopes: ['wallet'] } } });
    denied(await make(as(ALICE), 'Yy12Cd34Ef56Gh78Ij90', topup()), 'restricted for the wallet');
    assert.ok(EVE);
  });

  it('only a gateway that takes the region\'s currency and is switched on there (spec section 1, phone test of 17 Nov 2026)', async () => {
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij90', topup({ gateway: 'sebpay_gn' })), 'Sebpay Guinee takes GNF, not XAF');
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij91', topup({ gateway: 'pispi' })), 'PI-SPI takes XOF, not XAF');
    await seed({ 'settings/mycoolpay_settings': { isEnabled: false, enable: false } });
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij92', topup()), 'switched off');
    await seed({ 'settings/mycoolpay_settings': { isEnabled: 'true' } });
    allowed(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij93', topup()), 'switched on as text, as the app reads it');
    await seed({ 'settings/mycoolpay_settings': { enable: 1 } });
    allowed(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ia93', topup()), 'switched on as 1');
    await seed({ 'settings/mycoolpay_settings': { isEnabled: true, regionIds: REGION } });
    allowed(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ib93', topup()), 'regionIds not a list: every region, as the app reads it');
    await seed({ 'settings/mypvit_settings': { isEnabled: true, regionIds: [OTHER_REGION] } });
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij94', topup({ gateway: 'mypvit' })), 'on, but in another region only');
    const gone = new Batch();
    gone.delete('settings/sebpay_cm_settings');
    assert.ok((await admin.commit(gone)).ok);
    denied(await make(as(ALICE), 'Ab12Cd34Ef56Gh78Ij95', topup({ gateway: 'sebpay_cm' })), 'no settings document: off');
    // PI-SPI in a XOF region of the customer's.
    await seed({
      'currencies/cur_xof': { id: 'cur_xof', code: 'XOF' },
      'regions/reg_dakar': { id: 'reg_dakar', name: 'Dakar', currencyId: 'cur_xof', financeEnabled: true, publish: true },
      ...regionSettings('reg_dakar', { wallet: { ...wallet, regionId: 'reg_dakar', deposit: { enabled: true, methods: ['mobile_money'] } } }),
      [`users/${ALICE}`]: { id: ALICE, role: 'customer', regionIds: [REGION, 'reg_dakar'] },
    });
    allowed(await make(as(ALICE), 'Dk12Cd34Ef56Gh78Ij90', topup({ gateway: 'pispi', regionId: 'reg_dakar', currency: 'XOF' })), 'PI-SPI in XOF');
    denied(await make(as(ALICE), 'Dk12Cd34Ef56Gh78Ij91', topup({ gateway: 'mycoolpay', regionId: 'reg_dakar', currency: 'XOF' })), 'MyCoolPay takes XAF only');
  });

  it('the app can no longer report an "Add money" deposit paid with these five gateways (review F14)', async () => {
    // WalletRules.depositWrites, as the old in-app Add money wrote it.
    const deposit = (g, purpose) => {
      const opId = newKey();
      const p = plan({ type: 'deposit', from: platformId(), to: walletId(ALICE), amount: 5000, userIds: [ALICE], sourceKind: 'wallet_operations', sourceId: opId, createdBy: ALICE, funding: g });
      return [
        create(`wallet_operations/${opId}`, {
          id: opId, userId: ALICE, type: 'deposit', status: 'completed', currency: 'XAF', amount: 5000, fee: 0, total: 5000,
          accountId: walletId(ALICE), gateway: g, txId: p.txId, reference: p.reference, ...(purpose ? { purpose } : {}), createdAt: SERVER_TIME, completedAt: SERVER_TIME,
        }),
        ...p.writes,
      ];
    };
    for (const method of ['mycoolpay', 'mypvit', 'sebpay_cm', 'sebpay_gn', 'pispi']) {
      denied(await as(ALICE).commit(batchOf(deposit(gateway(method, `REF${method}01`)))), `a plain deposit by ${method}`);
    }
    allowed(await as(ALICE).commit(batchOf(deposit(gateway('stripe', 'pi_ok0001')))), 'other gateways keep the in-app Add money');
    allowed(await as(ALICE).commit(batchOf(deposit(gateway('mycoolpay', 'MCP-PAY-1'), { kind: 'money_transfers', id: 'tr1' }))), 'a #92 payment of another request still lands in the wallet first');
  });
});
