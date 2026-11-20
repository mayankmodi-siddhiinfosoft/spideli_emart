// Subscriptions a provider sells to its clients (client point 114, APP-SPEC-114
// section 5): the Provider app's plans (create, mergeFields edit, enable /
// disable, delete), the Customer app's plan list (guests too) and its checkout
// request, and the server-written subscriptions and payments (read only).
// PROV is the provider (zone REGION, section 'sec_od'), PROV2 another provider,
// ALICE a customer, MALLORY another customer, ROOT the admin.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, rawBatchOf, create, update, merge, read, Client, SERVER_TIME, ALICE, MALLORY, REGION, OTHER_REGION } from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const PROV = 'prov_one';
const PROV2 = 'prov_two';
const ROOT = 'root_admin';
const SECTION = 'sec_od';
const PLANS = 'provider_subscription_plans';
const guest = new Client(null);

const del = (path) => ({ path, op: 'delete' });
const write = (uid, ...ops) => as(uid).commit(rawBatchOf(ops));

// ProviderSubscriptionPlanModel.toJson: exactly the 12 fields of spec 3.1.
const plan = (id, extra = {}) => ({
  id, providerId: PROV, regionId: REGION, sectionId: SECTION, title: 'Home cleaning, monthly', description: 'Two visits',
  photo: '', price: '20000', expiryDay: '30', plan_points: ['2 visits a month'], isEnable: true, createdAt: new Date('2026-11-19T10:00:00Z'), ...extra,
});

// ProviderSubscriptionCheckouts.request: exactly these 10 fields.
const checkout = (id, extra = {}) => ({
  id, planId: 'p_on', providerId: PROV, customerId: ALICE, method: 'wallet', regionId: REGION, sectionId: SECTION,
  source: 'app', status: 'created', createdAt: SERVER_TIME, ...extra,
});

const sub = (id, customerId, providerId = PROV) => ({ id, planId: 'p_on', providerId, customerId, plan: { title: 'x' }, status: 'active', paymentId: `psp_${id}`, regionId: REGION, sectionId: SECTION, createdAt: new Date() });
const payment = (id, customerId, providerId = PROV) => ({ id, subscriptionId: 'ps_1', planId: 'p_on', providerId, customerId, amount: 20000, adminCommission: 2000, providerEarning: 18000, walletCredited: true, payment_method: 'wallet', status: 'paid', createdAt: new Date() });

describe('provider subscriptions (#114)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${PROV}`]: { id: PROV, role: 'provider', firstName: 'Paul', lastName: 'Provider', regionId: REGION, section_id: SECTION, wallet_amount: 0 },
      [`users/${PROV2}`]: { id: PROV2, role: 'provider', firstName: 'Other', regionId: REGION, section_id: SECTION, wallet_amount: 0 },
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      [`${PLANS}/p_on`]: plan('p_on'),
      [`${PLANS}/p_off`]: plan('p_off', { isEnable: false }),
      [`${PLANS}/p_other`]: plan('p_other', { providerId: PROV2 }),
      [`${PLANS}/p_noregion`]: plan('p_noregion', { regionId: '', sectionId: '' }),
      // A plan the provider panel wrote with a key the app does not know.
      [`${PLANS}/p_panel`]: { ...plan('p_panel'), updatedAt: new Date() },
      'provider_subscriptions/ps_alice': sub('ps_alice', ALICE),
      'provider_subscriptions/ps_mallory': sub('ps_mallory', MALLORY),
      'provider_subscriptions/ps_prov2': sub('ps_prov2', MALLORY, PROV2),
      'provider_subscription_payments/psp_alice': payment('psp_alice', ALICE),
      'provider_subscription_payments/psp_prov2': payment('psp_prov2', MALLORY, PROV2),
      'provider_subscription_checkouts/psc_mallory': { ...checkout('psc_mallory', { customerId: MALLORY }), createdAt: new Date() },
      'providers_services/svc1': { id: 'svc1', author: PROV, title: 'Cleaning', regionId: OTHER_REGION },
      [`providers_workers/wk1`]: { id: 'wk1', providerId: PROV, firstName: 'W', regionId: OTHER_REGION },
    });
  });

  // ---------------------------------------------------------------- reading plans

  it('a signed-out guest and a customer list a provider\'s enabled plans (providerId + isEnable query)', async () => {
    const q = { where: [['providerId', '==', PROV], ['isEnable', '==', true]] };
    for (const c of [guest, as(ALICE)]) {
      const r = await c.query(PLANS, q);
      allowed(r);
      assert.deepEqual(r.docs.map((d) => d.id).sort(), ['p_noregion', 'p_on', 'p_panel']);
      allowed(await c.get(`${PLANS}/p_on`));
      denied(await c.get(`${PLANS}/p_off`), 'a disabled plan');
      denied(await c.query(PLANS, { where: [['providerId', '==', PROV]] }), 'without the isEnable filter');
    }
  });

  it('the provider lists all its plans (disabled too); another provider does not see them', async () => {
    const r = await as(PROV).query(PLANS, { where: [['providerId', '==', PROV]] });
    allowed(r);
    assert.ok(r.docs.some((d) => d.id === 'p_off'));
    allowed(await as(PROV).get(`${PLANS}/p_off`));
    denied(await as(PROV2).get(`${PLANS}/p_off`));
    denied(await as(PROV2).query(PLANS, { where: [['providerId', '==', PROV]] }));
    allowed(await as(ROOT).get(`${PLANS}/p_off`), 'the admin');
  });

  // ---------------------------------------------------------------- creating plans

  it('the provider creates a plan as the app writes it (set of the 12 fields)', async () => {
    allowed(await write(PROV, create(`${PLANS}/p_new`, plan('p_new'))));
    allowed(await write(PROV, create(`${PLANS}/p_new2`, plan('p_new2', { price: '12.5', expiryDay: '365', plan_points: [], photo: 'https://x.test/a.jpg', isEnable: false }))));
  });

  it('a provider without a section writes sectionId \'\'', async () => {
    await seed({ [`users/${PROV}`]: { id: PROV, role: 'provider', regionId: REGION, wallet_amount: 0 } });
    allowed(await write(PROV, create(`${PLANS}/p_new`, plan('p_new', { sectionId: '' }))));
    denied(await write(PROV, create(`${PLANS}/p_new2`, plan('p_new2', { sectionId: SECTION }))), 'a section it does not have');
  });

  it('a plan create is refused for another provider, a customer, or a wrong field', async () => {
    const bad = {
      'another provider id': plan('p_x', { providerId: PROV2 }),
      'another region': plan('p_x', { regionId: OTHER_REGION }),
      'no region': plan('p_x', { regionId: '' }),
      'another section': plan('p_x', { sectionId: 'sec_other' }),
      'an extra key': { ...plan('p_x'), amount: 20000 },
      'a missing key': (({ photo, ...rest }) => rest)(plan('p_x')),
      'price 0': plan('p_x', { price: '0' }),
      'price 0.00': plan('p_x', { price: '0.00' }),
      'price not a number': plan('p_x', { price: 'abc' }),
      'price negative': plan('p_x', { price: '-5' }),
      'price as a number': plan('p_x', { price: 20000 }),
      'a weekly period': plan('p_x', { expiryDay: '7' }),
      'isEnable a string': plan('p_x', { isEnable: 'true' }),
      'an empty title': plan('p_x', { title: '   ' }),
      'plan_points not a list': plan('p_x', { plan_points: 'a' }),
      'createdAt a string': plan('p_x', { createdAt: '2026-11-19' }),
      'id not the document id': plan('p_y'),
    };
    for (const [what, data] of Object.entries(bad)) denied(await write(PROV, create(`${PLANS}/p_x`, data)), what);
    denied(await write(ALICE, create(`${PLANS}/p_x`, plan('p_x', { providerId: ALICE }))), 'a customer');
    denied(await guest.commit(rawBatchOf([create(`${PLANS}/p_x`, plan('p_x'))])), 'signed out');
  });

  // ---------------------------------------------------------------- editing plans

  it('the provider edits a plan with mergeFields of the 12 keys (id and createdAt kept)', async () => {
    allowed(await write(PROV, merge(`${PLANS}/p_on`, plan('p_on', { title: 'Cleaning, monthly', price: '25000', plan_points: ['3 visits'] }))));
    const after = await read(`${PLANS}/p_on`);
    assert.equal(after.title, 'Cleaning, monthly');
    // The panel's own key is kept by the app's edit.
    allowed(await write(PROV, merge(`${PLANS}/p_panel`, plan('p_panel', { title: 'Edited' }))));
    assert.ok((await read(`${PLANS}/p_panel`)).updatedAt, 'the panel key stays');
  });

  it('after a region change, an edit re-copies the provider\'s new region; a stale one is refused', async () => {
    await seed({ [`users/${PROV}`]: { id: PROV, role: 'provider', regionId: OTHER_REGION, section_id: SECTION, wallet_amount: 0 } });
    allowed(await write(PROV, merge(`${PLANS}/p_on`, plan('p_on', { regionId: OTHER_REGION }))));
    denied(await write(PROV, update(`${PLANS}/p_off`, { regionId: 'reg_somewhere' })), 'a region that is not the provider\'s');
    // A toggle that does not touch the region passes on the old one.
    allowed(await write(PROV, update(`${PLANS}/p_off`, { isEnable: true })));
  });

  it('an edit may not add a key, change the id, the provider or createdAt', async () => {
    denied(await write(PROV, merge(`${PLANS}/p_on`, { ...plan('p_on'), amount: 1 })), 'a new key');
    denied(await write(PROV, update(`${PLANS}/p_on`, { providerId: PROV2 })), 'the provider');
    denied(await write(PROV, update(`${PLANS}/p_on`, { id: 'other' })), 'the id');
    denied(await write(PROV, update(`${PLANS}/p_on`, { createdAt: new Date() })), 'createdAt');
    denied(await write(PROV, update(`${PLANS}/p_on`, { price: '0' })), 'price 0');
    denied(await write(PROV, update(`${PLANS}/p_on`, { expiryDay: '-1' })), 'expiryDay');
  });

  it('the provider enables / disables its plan ({isEnable}); nobody else does', async () => {
    allowed(await write(PROV, update(`${PLANS}/p_on`, { isEnable: false })));
    allowed(await write(PROV, update(`${PLANS}/p_off`, { isEnable: true })));
    denied(await write(PROV, update(`${PLANS}/p_on`, { isEnable: 'false' })), 'not a bool');
    denied(await write(PROV2, update(`${PLANS}/p_on`, { isEnable: false })), 'another provider');
    denied(await write(ALICE, update(`${PLANS}/p_on`, { isEnable: false })), 'a customer');
    denied(await write(PROV2, merge(`${PLANS}/p_on`, plan('p_on', { providerId: PROV2, title: 'Mine now' }))), 'another provider\'s edit');
  });

  it('the provider deletes its plan; another provider or a customer cannot; the admin can', async () => {
    denied(await write(PROV2, del(`${PLANS}/p_on`)));
    denied(await write(ALICE, del(`${PLANS}/p_on`)));
    allowed(await write(PROV, del(`${PLANS}/p_on`)));
    allowed(await write(ROOT, del(`${PLANS}/p_other`)));
  });

  it('the provider\'s region change batch (services, workers, own profile) still passes', async () => {
    // The provider (and its service and worker, seeded above) in OTHER_REGION,
    // moving all three to REGION: users.regionId really changes.
    await seed({ [`users/${PROV}`]: { id: PROV, role: 'provider', firstName: 'Paul', lastName: 'Provider', regionId: OTHER_REGION, section_id: SECTION, wallet_amount: 0 } });
    allowed(await write(PROV,
      update('providers_services/svc1', { regionId: REGION }),
      update('providers_workers/wk1', { regionId: REGION }),
      merge(`users/${PROV}`, { regionId: REGION })));
    assert.equal((await read(`users/${PROV}`)).regionId, REGION);
    assert.equal((await read('providers_services/svc1')).regionId, REGION);
    assert.equal((await read('providers_workers/wk1')).regionId, REGION);
  });

  // ---------------------------------------------------------------- subscriptions and payments

  it('a customer reads only its own subscriptions (customerId == me)', async () => {
    const r = await as(ALICE).query('provider_subscriptions', { where: [['customerId', '==', ALICE]] });
    allowed(r);
    assert.deepEqual(r.docs.map((d) => d.id), ['ps_alice']);
    allowed(await as(ALICE).get('provider_subscriptions/ps_alice'));
    denied(await as(ALICE).get('provider_subscriptions/ps_mallory'), 'another customer\'s');
    denied(await as(ALICE).query('provider_subscriptions', { where: [['customerId', '==', MALLORY]] }));
    denied(await as(ALICE).query('provider_subscriptions', {}), 'everyone\'s');
    denied(await guest.query('provider_subscriptions', { where: [['customerId', '==', ALICE]] }), 'signed out');
  });

  it('the provider reads its subscribers and payments and its clients\' names, not another provider\'s', async () => {
    const subs = await as(PROV).query('provider_subscriptions', { where: [['providerId', '==', PROV]] });
    allowed(subs);
    assert.deepEqual(subs.docs.map((d) => d.id).sort(), ['ps_alice', 'ps_mallory']);
    allowed(await as(PROV).query('provider_subscription_payments', { where: [['providerId', '==', PROV]] }));
    allowed(await as(PROV).get(`users/${ALICE}`));
    denied(await as(PROV).get('provider_subscriptions/ps_prov2'));
    denied(await as(PROV).get('provider_subscription_payments/psp_prov2'));
    denied(await as(PROV).query('provider_subscription_payments', { where: [['providerId', '==', PROV2]] }));
    allowed(await as(ALICE).get('provider_subscription_payments/psp_alice'), 'the paying customer');
    allowed(await as(ROOT).query('provider_subscription_payments', {}), 'the admin');
  });

  it('no client writes a subscription or a payment', async () => {
    denied(await write(ALICE, create('provider_subscriptions/ps_new', sub('ps_new', ALICE))));
    denied(await write(ALICE, update('provider_subscriptions/ps_alice', { status: 'active', expiryDate: new Date('2030-01-01') })));
    denied(await write(PROV, create('provider_subscription_payments/psp_new', payment('psp_new', ALICE))));
    denied(await write(PROV, update('provider_subscription_payments/psp_alice', { walletCredited: false })));
    denied(await write(PROV, del('provider_subscriptions/ps_alice')));
  });

  // ---------------------------------------------------------------- checkouts

  it('the customer creates its checkout request as the app writes it, then reads it', async () => {
    allowed(await write(ALICE, create('provider_subscription_checkouts/psc_A1b2C3', checkout('psc_A1b2C3'))));
    allowed(await write(ALICE, create('provider_subscription_checkouts/psc_A1b2C4', checkout('psc_A1b2C4', { method: 'sebpay_gn' }))));
    allowed(await as(ALICE).get('provider_subscription_checkouts/psc_A1b2C3'));
    assert.equal((await as(ALICE).get('provider_subscription_checkouts/psc_missing')).status, 404, 'a lost create reads as missing, not refused');
    denied(await as(MALLORY).get('provider_subscription_checkouts/psc_A1b2C3'), 'another customer');
    denied(await as(ALICE).get('provider_subscription_checkouts/psc_mallory'), 'another customer\'s request');
    denied(await as(ALICE).query('provider_subscription_checkouts', { where: [['customerId', '==', ALICE]] }), 'lists are the admin\'s');
  });

  it('a plan with no region / section is bought with regionId and sectionId \'\'', async () => {
    allowed(await write(ALICE, create('provider_subscription_checkouts/psc_nr', checkout('psc_nr', { planId: 'p_noregion', regionId: '', sectionId: '' }))));
  });

  it('a checkout is refused with an amount, for someone else, a wrong method or a disabled / mismatched plan', async () => {
    const bad = {
      'an amount': { ...checkout('psc_x'), amount: 1 },
      'a missing key': (({ sectionId, ...rest }) => rest)(checkout('psc_x')),
      'another customer\'s id': checkout('psc_x', { customerId: MALLORY }),
      'a wrong method': checkout('psc_x', { method: 'stripe' }),
      'a disabled plan': checkout('psc_x', { planId: 'p_off' }),
      'a missing plan': checkout('psc_x', { planId: 'p_none' }),
      'another provider': checkout('psc_x', { providerId: PROV2 }),
      'another region': checkout('psc_x', { regionId: OTHER_REGION }),
      'another section': checkout('psc_x', { sectionId: 'sec_other' }),
      'a completed status': checkout('psc_x', { status: 'completed' }),
      'another source': checkout('psc_x', { source: 'web' }),
      'a device time': checkout('psc_x', { createdAt: new Date() }),
      'an id that is not the document id': checkout('psc_y'),
    };
    for (const [what, data] of Object.entries(bad)) denied(await write(ALICE, create('provider_subscription_checkouts/psc_x', data)), what);
    denied(await write(ALICE, create('provider_subscription_checkouts/x1', checkout('x1'))), 'an id without psc_');
    denied(await write(PROV, create('provider_subscription_checkouts/psc_x', checkout('psc_x', { customerId: PROV }))), 'the provider buying its own plan');
    denied(await guest.commit(rawBatchOf([create('provider_subscription_checkouts/psc_x', checkout('psc_x'))])), 'signed out');
  });

  it('the customer never updates or deletes a checkout', async () => {
    allowed(await write(ALICE, create('provider_subscription_checkouts/psc_A1', checkout('psc_A1'))));
    denied(await write(ALICE, update('provider_subscription_checkouts/psc_A1', { status: 'completed' })));
    denied(await write(ALICE, del('provider_subscription_checkouts/psc_A1')));
    allowed(await write(ROOT, update('provider_subscription_checkouts/psc_A1', { status: 'completed' })), 'the admin');
  });
});
