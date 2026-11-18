// F6 (APP-SPEC-F6-MAIN-WALLET-TRANSFER): moving money between the
// customer's main wallet (users/{uid}.wallet_amount) and their Finance
// wallet. The batch is built as the app builds it (customer/lib/utils/
// finance_main_wallet_rules.dart MainWalletRules.writes); each test breaks
// one thing. The platform account must never move without the caller's own
// Finance wallet AND main wallet moving by the same amount.

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, seed, as, ALICE, BOB, plan, batchOf, rawBatchOf, create, update, patch, without, read, newKey, walletId, platformId, walletFields,
  baseDocs, regionSettings, walletDoc, SERVER_TIME, REGION, OTHER_REGION, OFF_REGION,
} from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const FRANK = 'frank'; // no Finance wallet yet
const IVAN = 'ivan'; // in the INR region

const exp = (cur) => (['XAF', 'XOF', 'GNF', 'RWF'].includes(cur) ? 0 : 2);
const round2 = (v) => Math.round(v * 100) / 100;

/** MainWalletRules.writes: the posting, the move, the main history record and the main wallet. */
function moveWrites({ uid = ALICE, direction = 'toFinance', amount, currency = 'XAF', regionId = REGION, mainBefore, walletExists = true, moveId = newKey(), wallet }) {
  const toF = direction === 'toFinance';
  const w = wallet || walletId(uid, currency);
  const mainAmount = amount / 10 ** exp(currency);
  const p = plan({
    type: toF ? 'main_wallet_in' : 'main_wallet_out',
    currency,
    from: toF ? platformId(currency) : w,
    to: toF ? w : platformId(currency),
    amount,
    newAccounts: toF && !walletExists ? { [w]: walletFields(uid, currency) } : {},
    userIds: [uid],
    sourceKind: 'wallet_moves',
    sourceId: moveId,
    createdBy: uid,
    description: toF ? 'Main wallet to Finance' : 'Finance to main wallet',
  });
  const ledger = patch(p.writes, `ledger_transactions/${p.txId}`, (d) => ({ ...d, funding: 'main_wallet', regionId }));
  return {
    moveId,
    txId: p.txId,
    writes: [
      ...ledger,
      create(`wallet_moves/${moveId}`, {
        id: moveId, userId: uid, regionId, currency, direction, amount, mainAmount,
        ledgerTxId: p.txId, reference: p.reference, mainWalletRecordId: moveId, status: 'completed', createdAt: SERVER_TIME,
      }),
      create(`wallet/${moveId}`, {
        id: moveId, amount: mainAmount, date: SERVER_TIME, isTopUp: !toF, order_id: '', payment_method: 'Spideli Finance',
        payment_status: 'success', transactionUser: 'user', user_id: uid, note: toF ? 'To Spideli Finance' : 'From Spideli Finance', regionId,
      }),
      update(`users/${uid}`, { wallet_amount: round2(toF ? mainBefore - mainAmount : mainBefore + mainAmount), lastWalletMoveId: moveId }),
    ],
  };
}

const wallet = baseDocs()[`finance_settings/${REGION}_wallet`];
const mainWallet = {
  toFinance: { enabled: true, min: { XAF: 500 }, max: { XAF: 500000 } },
  toMain: { enabled: true, min: { XAF: 100 }, max: { XAF: 200000 } },
};

describe('F6: main wallet <-> Finance wallet', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      ...regionSettings(REGION, { wallet: { ...wallet, mainWallet } }),
      ...regionSettings(OTHER_REGION, {
        wallet: { currencies: ['INR'], mainWallet: { toFinance: { enabled: true, min: { INR: 1000 } }, toMain: { enabled: true } } },
      }),
      'currencies/cur_xaf': { id: 'cur_xaf', code: 'XAF', isActive: true },
      'currencies/cur_inr': { id: 'cur_inr', code: 'INR', isActive: false },
      'financial_accounts/platform_INR': { id: 'platform_INR', kind: 'platform', currency: 'INR', balance: 0, normalSide: 'credit', status: 'active', lastTxId: '' },
      [`users/${ALICE}`]: { id: ALICE, role: 'customer', active: true, firstName: ALICE, wallet_amount: 10000, regionIds: [REGION, OFF_REGION] },
      [`users/${FRANK}`]: { id: FRANK, role: 'customer', active: true, firstName: FRANK, wallet_amount: 3000, regionIds: [REGION] },
      [`users/${IVAN}`]: { id: IVAN, role: 'customer', active: true, firstName: IVAN, wallet_amount: 25.75, regionIds: [OTHER_REGION] },
      [`financial_accounts/wallet_${IVAN}_INR`]: walletDoc(IVAN, 'INR', 500),
    });
  });

  it('spec test: 2,000 to Finance, then 1,000 back (main 10,000 -> 8,000 -> 9,000)', async () => {
    const m1 = moveWrites({ amount: 2000, mainBefore: 10000 });
    allowed(await as(ALICE).commit(batchOf(m1.writes)), 'to Finance');
    assert.equal((await read(`users/${ALICE}`)).wallet_amount, 8000);
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 102000);
    assert.equal((await read('financial_accounts/platform_XAF')).balance, -2000);
    assert.equal((await read(`ledger_transactions/${m1.txId}`)).type, 'main_wallet_in');
    assert.equal((await read(`wallet/${m1.moveId}`)).note, 'To Spideli Finance');

    const m2 = moveWrites({ direction: 'toMain', amount: 1000, mainBefore: 8000 });
    allowed(await as(ALICE).commit(batchOf(m2.writes)), 'to main');
    assert.equal((await read(`users/${ALICE}`)).wallet_amount, 9000);
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 101000);
    assert.equal((await read('financial_accounts/platform_XAF')).balance, -1000);
    assert.equal((await read(`wallet/${m2.moveId}`)).isTopUp, true);
  });

  it('a first move in opens the Finance wallet', async () => {
    allowed(await as(FRANK).commit(batchOf(moveWrites({ uid: FRANK, amount: 3000, mainBefore: 3000, walletExists: false }).writes)));
    assert.equal((await read(`financial_accounts/${walletId(FRANK)}`)).balance, 3000);
    assert.equal((await read(`users/${FRANK}`)).wallet_amount, 0);
  });

  it('INR (2 decimals): 10.50 is 1,050 minor units; the main wallet keeps 2 decimals', async () => {
    const m = moveWrites({ uid: IVAN, amount: 1050, currency: 'INR', regionId: OTHER_REGION, mainBefore: 25.75 });
    allowed(await as(IVAN).commit(batchOf(m.writes)));
    assert.equal((await read(`users/${IVAN}`)).wallet_amount, 15.25);
    assert.equal((await read(`financial_accounts/wallet_${IVAN}_INR`)).balance, 1550);
    // 10.50 INR is not 105 minor units.
    const bad = moveWrites({ uid: IVAN, amount: 1050, currency: 'INR', regionId: OTHER_REGION, mainBefore: 15.25 });
    denied(await as(IVAN).commit(batchOf(patch(bad.writes, `wallet_moves/${bad.moveId}`, (d) => ({ ...d, mainAmount: 1.05 })))), 'mainAmount in the wrong unit');
  });

  it('the limits and switches of the region (spec test 4)', async () => {
    denied(await as(ALICE).commit(batchOf(moveWrites({ amount: 400, mainBefore: 10000 }).writes)), 'below the minimum');
    await seed({ [`users/${ALICE}`]: { id: ALICE, role: 'customer', active: true, wallet_amount: 900000, regionIds: [REGION] } });
    denied(await as(ALICE).commit(batchOf(moveWrites({ amount: 500001, mainBefore: 900000 }).writes)), 'above the maximum');
    denied(await as(ALICE).commit(batchOf(moveWrites({ direction: 'toMain', amount: 50, mainBefore: 900000 }).writes)), 'below the toMain minimum');
    await seed(regionSettings(REGION, { wallet: { ...wallet, mainWallet: { toFinance: { enabled: true }, toMain: { enabled: false } } } }));
    denied(await as(ALICE).commit(batchOf(moveWrites({ direction: 'toMain', amount: 1000, mainBefore: 900000 }).writes)), 'direction switched off');
    await seed(regionSettings(REGION, { wallet }));
    denied(await as(ALICE).commit(batchOf(moveWrites({ amount: 1000, mainBefore: 900000 }).writes)), 'no mainWallet settings');
  });

  it('more than either wallet holds (spec test 4)', async () => {
    denied(await as(ALICE).commit(batchOf(moveWrites({ amount: 20000, mainBefore: 20000 }).writes)), 'the main wallet holds 10,000 (the app claimed 20,000)');
    denied(await as(ALICE).commit(batchOf(moveWrites({ amount: 10001, mainBefore: 10000 }).writes)), 'main wallet would go below zero');
    denied(await as(ALICE).commit(batchOf(moveWrites({ direction: 'toMain', amount: 100001, mainBefore: 10000 }).writes)), 'more than the Finance wallet');
    // Nothing moved.
    assert.equal((await read(`users/${ALICE}`)).wallet_amount, 10000);
    assert.equal((await read('financial_accounts/platform_XAF')).balance, 0);
  });

  it('the main wallet must move by exactly the amount, in the same write', async () => {
    const m = moveWrites({ amount: 2000, mainBefore: 10000 });
    denied(await as(ALICE).commit(batchOf(without(m.writes, `users/${ALICE}`))), 'main wallet not debited');
    denied(await as(ALICE).commit(batchOf(patch(m.writes, `users/${ALICE}`, () => ({ wallet_amount: 9000, lastWalletMoveId: m.moveId })))), 'main wallet debited by less');
    denied(await as(ALICE).commit(batchOf(patch(m.writes, `users/${ALICE}`, () => ({ wallet_amount: '8000', lastWalletMoveId: m.moveId })))), 'main wallet as text');
    denied(await as(ALICE).commit(batchOf(patch(m.writes, `users/${ALICE}`, () => ({ wallet_amount: 8000 })))), 'the main wallet write does not name the move');
    const out = moveWrites({ direction: 'toMain', amount: 1000, mainBefore: 10000 });
    denied(await as(ALICE).commit(batchOf(patch(out.writes, `users/${ALICE}`, () => ({ wallet_amount: 12000, lastWalletMoveId: out.moveId })))), 'main wallet credited by more');
    denied(await as(ALICE).commit(batchOf(without(out.writes, `users/${ALICE}`))), 'main wallet not credited');
  });

  it('the platform account never moves without the caller\'s own wallet and move', async () => {
    const m = moveWrites({ amount: 2000, mainBefore: 10000 });
    const ledgerOnly = m.writes.filter((w) => w.path.startsWith('ledger_transactions/') || w.path.startsWith('financial_accounts/'));
    denied(await as(ALICE).commit(batchOf(ledgerOnly)), 'posting without its move');
    denied(await as(ALICE).commit(batchOf(ledgerOnly, without(m.writes.filter((w) => !ledgerOnly.includes(w)), `wallet_moves/${m.moveId}`))), 'posting and main wallet, no move');
    // Into someone else's Finance wallet, with the caller's own main wallet.
    const toBob = moveWrites({ amount: 2000, mainBefore: 10000, wallet: walletId(BOB) });
    denied(await as(ALICE).commit(batchOf(patch(toBob.writes, `ledger_transactions/${toBob.txId}`, (d) => ({ ...d, userIds: [ALICE, BOB] })))), 'into another customer\'s wallet');
    denied(await as(ALICE).commit(batchOf(toBob.writes)), 'into another customer\'s wallet (userIds as the caller)');
    // Someone else's move.
    denied(await as(BOB).commit(batchOf(m.writes)), 'Bob sends Alice\'s move');
    // The posting larger than the move.
    const big = moveWrites({ amount: 2000, mainBefore: 10000 });
    denied(await as(ALICE).commit(batchOf(patch(big.writes, `wallet_moves/${big.moveId}`, (d) => ({ ...d, amount: 1000, mainAmount: 1000 })))), 'move smaller than its posting');
    assert.equal((await read('financial_accounts/platform_XAF')).balance, 0);
  });

  it('one main wallet debit pays for one move: two moves in two currencies in one batch are refused (review C2)', async () => {
    await seed({ [`users/${ALICE}`]: { id: ALICE, role: 'customer', active: true, wallet_amount: 10000, regionIds: [REGION, OTHER_REGION] } });
    const m1 = moveWrites({ amount: 2000, mainBefore: 10000 });
    const m2 = moveWrites({ amount: 200000, currency: 'INR', regionId: OTHER_REGION, mainBefore: 10000, walletExists: false });
    denied(await as(ALICE).commit(batchOf([...m1.writes, ...without(m2.writes, `users/${ALICE}`)])), 'the users write names m1 only');
    denied(await as(ALICE).commit(batchOf([...without(m1.writes, `users/${ALICE}`), ...m2.writes])), 'the users write names m2 only');
    assert.equal((await read('financial_accounts/platform_INR')).balance, 0);
    allowed(await as(ALICE).commit(batchOf(m1.writes)), 'each on its own');
  });

  it('the posting\'s type and funding go together', async () => {
    const m = moveWrites({ amount: 2000, mainBefore: 10000 });
    denied(await as(ALICE).commit(batchOf(patch(m.writes, `ledger_transactions/${m.txId}`, (d) => ({ ...d, funding: 'wallet' })))), 'main_wallet_in funded by the wallet');
    denied(await as(ALICE).commit(batchOf(patch(m.writes, `ledger_transactions/${m.txId}`, (d) => ({ ...d, type: 'deposit' })))), 'a deposit funded by the main wallet');
    const out = moveWrites({ direction: 'toMain', amount: 1000, mainBefore: 10000 });
    denied(await as(ALICE).commit(batchOf(patch(out.writes, `ledger_transactions/${out.txId}`, (d) => ({ ...d, type: 'withdrawal' })))), 'a withdrawal funded by the main wallet');
    denied(await as(ALICE).commit(batchOf(patch(out.writes, `wallet_moves/${out.moveId}`, (d) => ({ ...d, direction: 'toFinance' })))), 'direction and posting disagree');
  });

  it('the main history record is part of the move', async () => {
    const m = moveWrites({ amount: 2000, mainBefore: 10000 });
    denied(await as(ALICE).commit(batchOf(without(m.writes, `wallet/${m.moveId}`))), 'no history record');
    denied(await as(ALICE).commit(batchOf(patch(m.writes, `wallet/${m.moveId}`, (d) => ({ ...d, amount: 20 })))), 'record of another amount');
    denied(await as(ALICE).commit(batchOf(patch(m.writes, `wallet/${m.moveId}`, (d) => ({ ...d, isTopUp: true })))), 'a move in recorded as a top-up');
  });

  it('a move is made once; the region, currency and restriction apply', async () => {
    const m = moveWrites({ amount: 2000, mainBefore: 10000 });
    allowed(await as(ALICE).commit(batchOf(m.writes)));
    const again = moveWrites({ amount: 2000, mainBefore: 8000, moveId: m.moveId });
    denied(await as(ALICE).commit(batchOf(again.writes)), 'the same move id again');
    denied(await as(ALICE).commit(batchOf(moveWrites({ amount: 2000, mainBefore: 8000, regionId: OFF_REGION }).writes)), 'Finance off in that region');
    denied(await as(ALICE).commit(batchOf(moveWrites({ amount: 2000, mainBefore: 8000, regionId: OTHER_REGION }).writes)), 'a region not the caller\'s');
    await seed({ [`financial_accounts/wallet_${ALICE}_EUR`]: walletDoc(ALICE, 'EUR', 0) });
    denied(await as(ALICE).commit(batchOf(moveWrites({ amount: 2000, currency: 'EUR', mainBefore: 8000 }).writes)), 'not the region\'s currency');
    await seed({ [`users/${ALICE}`]: { id: ALICE, role: 'customer', wallet_amount: 8000, regionIds: [REGION], financeRestriction: { status: 'restricted', scopes: ['wallet'] } } });
    denied(await as(ALICE).commit(batchOf(moveWrites({ amount: 2000, mainBefore: 8000 }).writes)), 'restricted for the wallet');
    await seed({ [`users/${ALICE}`]: { id: ALICE, role: 'customer', wallet_amount: 8000, regionIds: [REGION], financeRestriction: { status: 'restricted', scopes: ['loans'] } } });
    allowed(await as(ALICE).commit(batchOf(moveWrites({ amount: 2000, mainBefore: 8000 }).writes)), 'restricted for loans only');
  });

  it('the customer reads their own moves only', async () => {
    const m = moveWrites({ amount: 2000, mainBefore: 10000 });
    allowed(await as(ALICE).commit(batchOf(m.writes)));
    allowed(await as(ALICE).get(`wallet_moves/${m.moveId}`));
    denied(await as(BOB).get(`wallet_moves/${m.moveId}`));
    assert.equal((await as(ALICE).get('wallet_moves/not-made-yet')).status, 404, 'a move not made yet reads as missing, not refused');
    denied(await as(ALICE).commit(rawBatchOf([update(`wallet_moves/${m.moveId}`, { amount: 1 })])), 'no update');
  });
});
