// F22 (client point 74, 22 Dec 2026): paid account statements. History older
// than the region's free days is paid, per calendar month and currency
// (finance_settings/{regionId}_wallet.statements {enabled, freeDays,
// pricePerMonth}). The customer buys a month in ONE batch, as the app builds
// it (customer/lib/utils/finance_statement_rules.dart StatementWrites.unlock):
// the statement_fee posting (their wallet -> platform_{CUR}) and
// statement_unlocks/{uid}_{CUR}_{YYYY-MM}. Each test breaks one thing.

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, seed, as, ALICE, BOB, plan, batchOf, rawBatchOf, create, update, patch, without, read, walletId, platformId,
  baseDocs, regionSettings, walletDoc, SERVER_TIME, REGION, OTHER_REGION, OFF_REGION, dbl,
} from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const wallet = baseDocs()[`finance_settings/${REGION}_wallet`];
const STATEMENTS = { enabled: true, freeDays: 1, pricePerMonth: { XAF: 500 } };

/** The admin's wallet settings with [statements] (undefined: none). */
const withStatements = (statements, extra = {}) => regionSettings(REGION, { wallet: { ...wallet, ...(statements === undefined ? {} : { statements }), ...extra } });

/** StatementWrites.unlock: the posting and the unlock record of [month]. */
function unlockWrites({ uid = ALICE, currency = 'XAF', month = '2026-08', amount = 500, regionId = REGION, id } = {}) {
  const unlockId = id || `${uid}_${currency}_${month}`;
  const p = plan({
    type: 'statement_fee',
    currency,
    from: walletId(uid, currency),
    to: platformId(currency),
    amount,
    userIds: [uid],
    sourceKind: 'statement_unlocks',
    sourceId: unlockId,
    createdBy: uid,
    description: `Account statement: ${month}`,
  });
  return {
    id: unlockId,
    txId: p.txId,
    writes: [
      ...p.writes,
      create(`statement_unlocks/${unlockId}`, {
        id: unlockId, userId: uid, regionId, currency, month, amount, txId: p.txId, reference: p.reference, createdAt: SERVER_TIME,
      }),
    ],
  };
}

describe('F22: paid statements', () => {
  beforeEach(async () => {
    await setUp();
    await seed({ ...withStatements(STATEMENTS), 'currencies/cur_xaf': { id: 'cur_xaf', code: 'XAF', isActive: true } });
  });

  it('the customer buys August: wallet -500, platform +500, the posting and the unlock in one batch', async () => {
    const u = unlockWrites();
    allowed(await as(ALICE).commit(batchOf(u.writes)));
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 99500);
    assert.equal((await read('financial_accounts/platform_XAF')).balance, 500);
    assert.equal((await read(`ledger_transactions/${u.txId}`)).type, 'statement_fee');
    assert.equal((await read(`statement_unlocks/${u.id}`)).txId, u.txId);
  });

  it('a plain number prices the region\'s currency only', async () => {
    await seed(withStatements({ enabled: true, freeDays: 30, pricePerMonth: 700 }));
    await seed({ [`financial_accounts/${walletId(ALICE, 'EUR')}`]: walletDoc(ALICE, 'EUR', 5000) });
    denied(await as(ALICE).commit(batchOf(unlockWrites({ currency: 'EUR', amount: 700 }).writes)), 'EUR is not the region\'s currency');
    allowed(await as(ALICE).commit(batchOf(unlockWrites({ amount: 700 }).writes)));
  });

  it('exactly the region\'s price, in the shapes the app reads', async () => {
    denied(await as(ALICE).commit(batchOf(unlockWrites({ amount: 499 }).writes)), '499');
    denied(await as(ALICE).commit(batchOf(unlockWrites({ amount: 501 }).writes)), '501');
    await seed(withStatements({ ...STATEMENTS, pricePerMonth: { XAF: '500' } }));
    denied(await as(ALICE).commit(batchOf(unlockWrites().writes)), 'a price as text (the app shows it free)');
    await seed(withStatements({ ...STATEMENTS, pricePerMonth: { XAF: dbl(500.5) } }));
    denied(await as(ALICE).commit(batchOf(unlockWrites().writes)), 'not a whole number');
    await seed(withStatements({ ...STATEMENTS, enabled: 'true' }));
    denied(await as(ALICE).commit(batchOf(unlockWrites().writes)), 'enabled as text');
    await seed(withStatements({ ...STATEMENTS, freeDays: '1' }));
    denied(await as(ALICE).commit(batchOf(unlockWrites().writes)), 'freeDays as text');
    await seed(withStatements({ enabled: true, pricePerMonth: { XAF: 500 } }));
    denied(await as(ALICE).commit(batchOf(unlockWrites().writes)), 'no freeDays');
    await seed(withStatements({ ...STATEMENTS, enabled: false }));
    denied(await as(ALICE).commit(batchOf(unlockWrites().writes)), 'paid statements switched off: nothing to buy');
    await seed(withStatements(undefined));
    denied(await as(ALICE).commit(batchOf(unlockWrites().writes)), 'no statements settings');
    assert.equal((await read('financial_accounts/platform_XAF')).balance, 0);
  });

  it('F36 and the restriction: refused while the wallet is off, or the customer restricted for it', async () => {
    await seed(withStatements(STATEMENTS, { enabled: false }));
    denied(await as(ALICE).commit(batchOf(unlockWrites().writes)), 'wallet switched off');
    await seed(withStatements(STATEMENTS));
    await seed({ [`users/${ALICE}`]: { id: ALICE, role: 'customer', regionIds: [REGION], financeRestriction: { status: 'restricted', scopes: ['wallet'] } } });
    denied(await as(ALICE).commit(batchOf(unlockWrites().writes)), 'restricted for the wallet');
    await seed({ [`users/${ALICE}`]: { id: ALICE, role: 'customer', regionIds: [REGION], financeRestriction: { status: 'restricted', scopes: ['loans'] } } });
    allowed(await as(ALICE).commit(batchOf(unlockWrites().writes)), 'restricted for loans only');
  });

  it('the id, the month and the region name the record', async () => {
    denied(await as(ALICE).commit(batchOf(unlockWrites({ id: `${BOB}_XAF_2026-08` }).writes)), 'another customer\'s id');
    const u = unlockWrites();
    denied(await as(ALICE).commit(batchOf(patch(u.writes, `statement_unlocks/${u.id}`, (d) => ({ ...d, month: '2026-09' })))), 'the month differs from the id');
    denied(await as(ALICE).commit(batchOf(unlockWrites({ month: '2026-13' }).writes)), 'month 13');
    denied(await as(ALICE).commit(batchOf(unlockWrites({ month: '26-08' }).writes)), 'not YYYY-MM');
    denied(await as(ALICE).commit(batchOf(unlockWrites({ regionId: OFF_REGION }).writes)), 'Finance off in that region');
    denied(await as(ALICE).commit(batchOf(unlockWrites({ regionId: OTHER_REGION }).writes)), 'a region not the customer\'s');
    const extra = unlockWrites();
    denied(await as(ALICE).commit(batchOf(patch(extra.writes, `statement_unlocks/${extra.id}`, (d) => ({ ...d, paid: true })))), 'another field');
    denied(await as(BOB).commit(batchOf(unlockWrites().writes)), 'Bob sends Alice\'s purchase');
  });

  it('the posting and the record go together, from the caller\'s own wallet to the platform', async () => {
    const u = unlockWrites();
    denied(await as(ALICE).commit(batchOf(without(u.writes, `statement_unlocks/${u.id}`))), 'a posting without its unlock');
    denied(await as(ALICE).commit(rawBatchOf([u.writes.find((w) => w.path.startsWith('statement_unlocks/'))])), 'an unlock without its posting');
    const toBob = unlockWrites();
    const redirected = toBob.writes.map((w) => (w.path === 'financial_accounts/platform_XAF' ? { ...w, path: `financial_accounts/${walletId(BOB)}` } : w));
    denied(await as(ALICE).commit(batchOf(patch(redirected, `ledger_transactions/${toBob.txId}`, (d) => ({
      ...d, lines: [d.lines[0], { ...d.lines[1], accountId: walletId(BOB) }], accountIds: [walletId(ALICE), walletId(BOB)], userIds: [ALICE, BOB],
    })))), 'paid to a wallet instead of the platform');
    const small = unlockWrites();
    denied(await as(ALICE).commit(batchOf(patch(small.writes, `statement_unlocks/${small.id}`, (d) => ({ ...d, amount: 1000 })))), 'record above its posting');
    const gw = unlockWrites();
    denied(await as(ALICE).commit(batchOf(patch(gw.writes, `ledger_transactions/${gw.txId}`, (d) => ({ ...d, type: 'card_fee' })))), 'another type');
    assert.equal((await read('financial_accounts/platform_XAF')).balance, 0);
  });

  it('a month is bought once; never updated or deleted by a client', async () => {
    const u = unlockWrites();
    allowed(await as(ALICE).commit(batchOf(u.writes)));
    const again = unlockWrites();
    denied(await as(ALICE).commit(batchOf(again.writes)), 'the same month again');
    denied(await as(ALICE).commit(rawBatchOf([update(`statement_unlocks/${u.id}`, { amount: 1 })])), 'update');
    const b = rawBatchOf([]);
    b.delete(`statement_unlocks/${u.id}`);
    denied(await as(ALICE).commit(b), 'delete');
    assert.equal((await read('financial_accounts/platform_XAF')).balance, 500);
  });

  it('the customer reads and lists their own months only', async () => {
    const u = unlockWrites();
    allowed(await as(ALICE).commit(batchOf(u.writes)));
    allowed(await as(ALICE).get(`statement_unlocks/${u.id}`));
    assert.equal((await as(ALICE).get(`statement_unlocks/${ALICE}_XAF_2026-01`)).status, 404, 'a month not bought reads as missing, not refused');
    denied(await as(BOB).get(`statement_unlocks/${u.id}`));
    const mine = await as(ALICE).query('statement_unlocks', { where: [['userId', '==', ALICE]] });
    allowed(mine);
    assert.equal(mine.docs.length, 1);
    denied(await as(BOB).query('statement_unlocks', { where: [['userId', '==', ALICE]] }), 'another customer\'s months');
    denied(await as(BOB).query('statement_unlocks', {}), 'every month');
  });

  it('the heaviest purchase (signed in long ago, a restriction for another scope) stays under the 1000-expression limit', async () => {
    await seed({ [`users/${ALICE}`]: { id: ALICE, role: 'customer', regionIds: [REGION, OFF_REGION], financeRestriction: { status: 'restricted', scopes: ['loans', 'tontines'] } } });
    await seed(withStatements({ enabled: true, freeDays: 1, pricePerMonth: 500 }));
    const r = await as(ALICE, 600).commit(batchOf(unlockWrites().writes));
    allowed(r);
    assert.doesNotMatch(String(r.body), /maximum of 1000 expressions/);
  });
});
