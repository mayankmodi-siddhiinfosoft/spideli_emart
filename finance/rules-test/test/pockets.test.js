// F17 (APP-SPEC-F17-WALLET-POCKETS): wallet pockets. Batches are built as
// the app builds them (customer/lib/utils/finance_pocket_rules.dart
// PocketRules, and the payment plans with a pocket as the debited account);
// each test breaks one thing. A pocket's money only moves between its
// owner's wallet and the pocket, or pays what the wallet pays, the request
// then naming the pocket (fundingSource).

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, seed, as, ALICE, BOB, DAVE, plan, batchOf, rawBatchOf, create, update, patch, without, read, newKey, walletId, platformId, walletFields,
  poolFields, inc, dbl, baseDocs, regionSettings, SERVER_TIME, REGION, OFF_REGION,
} from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const settings = baseDocs()[`finance_settings/${REGION}_wallet`];
const POCKETS = { enabled: true, maxPockets: 5, minTransfer: { XAF: 100 }, maxTransfer: { XAF: 500000 } };
const pid = (uid, n = 1) => `pkt_${uid}_abcdefgh${n}`;
const acct = (id) => `financial_accounts/pocket_${id}`;
const source = (id, name = 'Vacation') => ({ type: 'pocket', pocketId: id, pocketName: name, accountId: `pocket_${id}` });

/** PocketRules.create: the name and the empty account, together. */
function createPocket(uid, id = pid(uid), { name = 'Vacation', currency = 'XAF', regionId = REGION } = {}) {
  return [
    create(`wallet_pockets/${id}`, { id, userId: uid, regionId, name, purpose: null, status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
    create(acct(id), { id: `pocket_${id}`, kind: 'pocket', userId: uid, currency, balance: 0, normalSide: 'credit', status: 'active', lastTxId: null, createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
  ];
}

/** A pocket holding [balance] (seeded, rules bypassed). */
function pocketDocs(uid, id, balance, { status = 'active', name = 'Vacation' } = {}) {
  return {
    [`wallet_pockets/${id}`]: { id, userId: uid, regionId: REGION, name, purpose: null, status, createdAt: new Date(), updatedAt: new Date() },
    [acct(id)]: { id: `pocket_${id}`, kind: 'pocket', userId: uid, currency: 'XAF', balance, normalSide: 'credit', status, lastTxId: '', createdAt: new Date(), updatedAt: new Date() },
  };
}

/** PocketRules.move: the posting (with its regionId) between [uid]'s wallet and the pocket [id]. */
function move(uid, id, direction, amount, { name = 'Vacation', wallet = walletId(uid), walletExists = true, sourceId = id } = {}) {
  const toPocket = direction === 'in';
  const p = plan({
    type: toPocket ? 'pocket_in' : 'pocket_out', from: toPocket ? wallet : `pocket_${id}`, to: toPocket ? `pocket_${id}` : wallet, amount,
    newAccounts: !toPocket && !walletExists ? { [wallet]: walletFields(uid, 'XAF') } : {},
    userIds: [uid], sourceKind: 'wallet_pockets', sourceId, createdBy: uid,
    description: `${toPocket ? 'Transfer to pocket' : 'Transfer from pocket'}: ${name}`,
  });
  return { txId: p.txId, writes: patch(p.writes, `ledger_transactions/${p.txId}`, (d) => ({ ...d, regionId: REGION })) };
}

/** PocketRules.close: what is left goes back in the write that closes the account; then the name closes. */
function close(uid, id, balance) {
  const name = update(`wallet_pockets/${id}`, { status: 'closed', updatedAt: SERVER_TIME });
  if (balance <= 0) return [update(acct(id), { status: 'closed', updatedAt: SERVER_TIME }), name];
  return [...patch(move(uid, id, 'out', balance).writes, acct(id), (d) => ({ ...d, status: 'closed' })), name];
}

/** BillPlans.payment of [amount] (no fee) from [from]; [fundingSource] when a pocket pays. */
function bill(uid, amount, { from = walletId(uid), fundingSource } = {}) {
  const id = newKey();
  const p = plan({ type: 'bill_payment', from, to: platformId(), amount, userIds: [uid], sourceKind: 'utility_payment_requests', sourceId: id, createdBy: uid });
  return [
    create(`utility_payment_requests/${id}`, {
      id, userId: uid, billerId: 'water', billerName: 'Water', category: 'electricity', account: '123456', currency: 'XAF', amount, fee: 0, total: amount,
      status: 'processing', reference: p.reference, txId: p.txId, funding: { method: 'wallet' }, ...(fundingSource ? { fundingSource } : {}), createdAt: SERVER_TIME,
    }),
    ...p.writes,
  ];
}

/** TransferPlans.internal from [from] (1 % fee to the platform). */
function transfer(from, to, amount, { account = walletId(from), fundingSource } = {}) {
  const id = newKey();
  const fee = Math.round(amount / 100);
  const p = plan({ type: 'transfer', from: account, to: walletId(to), amount, fee, userIds: [from, to], sourceKind: 'money_transfers', sourceId: id, createdBy: from });
  return [
    create(`money_transfers/${id}`, {
      id, senderId: from, senderName: from, recipientId: to, participantIds: [from, to], channel: 'internal', recipient: { email: `${to}@example.test` },
      recipientName: to, recipientVerified: true, currency: 'XAF', amount, fee, total: amount + fee, receiveAmount: amount, funding: { method: 'wallet' },
      ...(fundingSource ? { fundingSource } : {}), createdAt: SERVER_TIME, status: 'completed', reference: p.reference, txId: p.txId, completedAt: SERVER_TIME,
    }),
    ...p.writes,
  ];
}

describe('F17: wallet pockets', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      ...regionSettings(REGION, { wallet: { ...settings, pockets: POCKETS } }),
      'utility_billers/water': { published: true, name: 'Water', category: 'electricity', currency: 'XAF', amountType: 'open', min: 500, max: 500000, feePercent: 0, feeFixed: 0, regionId: REGION },
      [`users/${DAVE}`]: { id: DAVE, role: 'customer', active: true, firstName: DAVE, regionIds: [REGION], financeRestriction: { status: 'restricted', scopes: ['wallet'] } },
    });
  });

  it('spec test: Vacation, 5,000 in, 2,000 back, a 1,000 bill paid from it', async () => {
    const id = pid(ALICE);
    allowed(await as(ALICE).commit(batchOf(createPocket(ALICE))), 'created');
    assert.equal((await read(acct(id))).balance, 0);
    assert.equal((await read(`wallet_pockets/${id}`)).name, 'Vacation');
    const m1 = move(ALICE, id, 'in', 5000);
    allowed(await as(ALICE).commit(batchOf(m1.writes)), '5,000 in');
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 95000);
    assert.equal((await read(acct(id))).balance, 5000);
    allowed(await as(ALICE).commit(batchOf(move(ALICE, id, 'out', 2000).writes)), '2,000 back');
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 97000);
    assert.equal((await read(acct(id))).balance, 3000);
    allowed(await as(ALICE).commit(batchOf(bill(ALICE, 1000, { from: `pocket_${id}`, fundingSource: source(id) }))), 'a bill from the pocket');
    assert.equal((await read(acct(id))).balance, 2000);
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 97000, 'the wallet does not pay');
    assert.equal((await read(`ledger_transactions/${m1.txId}`)).type, 'pocket_in');
  });

  it('a pocket is the caller\'s, opened empty with its name, where the region offers pockets', async () => {
    denied(await as(ALICE).commit(batchOf(createPocket(BOB))), 'someone else\'s pocket');
    denied(await as(ALICE).commit(batchOf(createPocket(ALICE, pid(BOB)))), 'an id that is not the caller\'s');
    denied(await as(ALICE).commit(batchOf(patch(createPocket(ALICE), acct(pid(ALICE)), (d) => ({ ...d, balance: 1000 })))), 'money out of nowhere');
    denied(await as(ALICE).commit(batchOf(without(createPocket(ALICE), acct(pid(ALICE))))), 'the name without its account');
    denied(await as(ALICE).commit(batchOf(without(createPocket(ALICE), `wallet_pockets/${pid(ALICE)}`))), 'the account without its name');
    denied(await as(ALICE).commit(batchOf(createPocket(ALICE, pid(ALICE), { currency: 'USD' }))), 'a currency the region\'s wallet does not take');
    denied(await as(ALICE).commit(batchOf(createPocket(ALICE, pid(ALICE), { name: '' }))), 'no name');
    denied(await as(ALICE).commit(batchOf(createPocket(ALICE, pid(ALICE), { name: 'x'.repeat(61) }))), 'a name too long');
    denied(await as(ALICE).commit(batchOf(createPocket(ALICE, pid(ALICE), { regionId: OFF_REGION }))), 'a region without Finance');
    denied(await as(DAVE).commit(batchOf(createPocket(DAVE))), 'restricted for the wallet');
    await seed(regionSettings(REGION, { wallet: { ...settings, pockets: { ...POCKETS, enabled: false } } }));
    denied(await as(ALICE).commit(batchOf(createPocket(ALICE))), 'pockets switched off');
    await seed(regionSettings(REGION, { wallet: { ...settings, pockets: POCKETS } }));
    allowed(await as(ALICE).commit(batchOf(createPocket(ALICE))));
    denied(await as(ALICE).commit(batchOf(createPocket(ALICE))), 'created twice');
  });

  it('moves follow the switch and the limits; money going back is never switched off', async () => {
    const id = pid(ALICE);
    await seed(pocketDocs(ALICE, id, 1000));
    denied(await as(ALICE).commit(batchOf(move(ALICE, id, 'in', 99).writes)), 'below the minimum');
    denied(await as(ALICE).commit(batchOf(move(ALICE, id, 'in', 500001).writes)), 'above the maximum');
    denied(await as(ALICE).commit(batchOf(move(ALICE, id, 'out', 99).writes)), 'back below the minimum');
    denied(await as(ALICE).commit(batchOf(move(ALICE, id, 'out', 1001).writes)), 'more than the pocket holds');
    await seed(regionSettings(REGION, { wallet: { ...settings, pockets: { ...POCKETS, enabled: false } } }));
    denied(await as(ALICE).commit(batchOf(move(ALICE, id, 'in', 500).writes)), 'in, with pockets switched off');
    allowed(await as(ALICE).commit(batchOf(move(ALICE, id, 'out', 500).writes)), 'back, with pockets switched off');
    assert.equal((await read(acct(id))).balance, 500);
  });

  it('only between the caller\'s own wallet and pocket; never pocket to pocket or out by another type', async () => {
    const a = pid(ALICE);
    const a2 = pid(ALICE, 2);
    const b = pid(BOB);
    await seed({ ...pocketDocs(ALICE, a, 5000), ...pocketDocs(ALICE, a2, 0), ...pocketDocs(BOB, b, 5000) });
    denied(await as(ALICE).commit(batchOf(move(ALICE, b, 'in', 500).writes)), 'into someone else\'s pocket');
    denied(await as(BOB).commit(batchOf(move(BOB, b, 'out', 500, { wallet: walletId(ALICE) }).writes)), 'out to someone else\'s wallet');
    denied(await as(ALICE).commit(batchOf(move(ALICE, a, 'in', 500, { sourceId: b }).writes)), 'named by someone else\'s pocket');
    const p2p = plan({ type: 'pocket_in', from: `pocket_${a}`, to: `pocket_${a2}`, amount: 500, userIds: [ALICE], sourceKind: 'wallet_pockets', sourceId: a2, createdBy: ALICE });
    denied(await as(ALICE).commit(batchOf(p2p.writes)), 'pocket to pocket');
    const opId = newKey();
    const w = plan({ type: 'withdrawal', from: `pocket_${a}`, to: platformId(), amount: 1000, userIds: [ALICE], sourceKind: 'wallet_operations', sourceId: opId, createdBy: ALICE });
    denied(await as(ALICE).commit(batchOf([create(`wallet_operations/${opId}`, {
      id: opId, userId: ALICE, type: 'withdrawal', status: 'pending', currency: 'XAF', amount: 1000, fee: 0, total: 1000, accountId: `pocket_${a}`,
      destination: { method: 'mobile_money', operator: 'Orange Money', number: '+237600000000' }, txId: w.txId, reference: w.reference, createdAt: SERVER_TIME,
    }), ...w.writes])), 'a withdrawal straight out of a pocket');
    denied(await as(ALICE).commit(batchOf([update(acct(a), { balance: inc(-500), updatedAt: SERVER_TIME })])), 'a balance changed without a posting');
  });

  it('closing sends back what is left, even below the minimum; a closed pocket is final', async () => {
    const id = pid(ALICE);
    await seed(pocketDocs(ALICE, id, 50));
    denied(await as(ALICE).commit(batchOf(close(ALICE, id, 50).filter((w) => !w.path.startsWith('wallet_pockets/')))), 'the account closed without its name');
    denied(await as(ALICE).commit(batchOf([update(`wallet_pockets/${id}`, { status: 'closed', updatedAt: SERVER_TIME })])), 'the name closed with money in the pocket');
    denied(await as(ALICE).commit(batchOf(patch(close(ALICE, id, 50), acct(id), (d) => ({ ...d, status: 'active' })))), 'the name closed, the account left open');
    allowed(await as(ALICE).commit(batchOf(close(ALICE, id, 50))), 'closed, 50 back below the minimum of 100');
    assert.equal((await read(acct(id))).status, 'closed');
    assert.equal((await read(acct(id))).balance, 0);
    assert.equal((await read(`wallet_pockets/${id}`)).status, 'closed');
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 100050);
    denied(await as(ALICE).commit(batchOf(move(ALICE, id, 'in', 500).writes)), 'money into a closed pocket');
    denied(await as(ALICE).commit(batchOf([update(`wallet_pockets/${id}`, { status: 'active', updatedAt: SERVER_TIME })])), 'reopened');
    denied(await as(ALICE).commit(batchOf([update(acct(id), { status: 'active', updatedAt: SERVER_TIME })])), 'its account reopened');
    const empty = pid(ALICE, 2);
    await seed(pocketDocs(ALICE, empty, 0));
    allowed(await as(ALICE).commit(batchOf(close(ALICE, empty, 0))), 'an empty pocket closes without a posting');
  });

  it('paying from a pocket: the request names it, and only its owner\'s active pocket pays', async () => {
    const id = pid(ALICE);
    const b = pid(BOB);
    await seed({ ...pocketDocs(ALICE, id, 5000), ...pocketDocs(BOB, b, 5000), ...pocketDocs(ALICE, pid(ALICE, 9), 5000, { status: 'closed' }) });
    denied(await as(ALICE).commit(batchOf(bill(ALICE, 1000, { from: `pocket_${id}` }))), 'without its fundingSource');
    denied(await as(ALICE).commit(batchOf(bill(ALICE, 1000, { from: `pocket_${id}`, fundingSource: source(b) }))), 'naming another pocket');
    denied(await as(ALICE).commit(batchOf(bill(ALICE, 1000, { fundingSource: source(id) }))), 'a wallet payment naming a pocket');
    denied(await as(ALICE).commit(batchOf(bill(ALICE, 1000, { from: `pocket_${b}`, fundingSource: source(b) }))), 'someone else\'s pocket');
    denied(await as(ALICE).commit(batchOf(bill(ALICE, 1000, { from: `pocket_${pid(ALICE, 9)}`, fundingSource: source(pid(ALICE, 9)) }))), 'a closed pocket');
    denied(await as(ALICE).commit(batchOf(bill(ALICE, 5001, { from: `pocket_${id}`, fundingSource: source(id) }))), 'more than it holds');
    allowed(await as(ALICE).commit(batchOf(transfer(ALICE, BOB, 1000, { account: `pocket_${id}`, fundingSource: source(id) }))), 'a transfer from a pocket');
    assert.equal((await read(acct(id))).balance, 3990);
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 51000);
    allowed(await as(ALICE).commit(batchOf(bill(ALICE, 1000))), 'the wallet still pays without one');
  });

  it('a savings contribution from a pocket', async () => {
    const id = pid(ALICE);
    await seed(pocketDocs(ALICE, id, 5000));
    const goalId = newKey();
    allowed(await as(ALICE).commit(batchOf([
      create(`savings_goals/${goalId}`, {
        id: goalId, ownerId: ALICE, memberIds: [ALICE], invitedIds: [], name: 'Trip', purpose: 'travel', description: '', currency: 'XAF', targetAmount: 100000,
        savedAmount: 0, schedule: { frequency: 'monthly', amount: 10000 }, status: 'active', accountId: `goal_${goalId}`, commissionPercent: dbl(5),
        createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
      }),
      create(`financial_accounts/goal_${goalId}`, { ...poolFields('savings_goal', goalId, 'XAF', [ALICE]), id: `goal_${goalId}`, balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
    ])), 'a goal');
    const cid = newKey();
    const p = plan({ type: 'savings_contribution', from: `pocket_${id}`, to: `goal_${goalId}`, amount: 2000, userIds: [ALICE], sourceKind: 'savings_contributions', sourceId: cid, createdBy: ALICE });
    const writes = (extra) => [
      create(`savings_contributions/${cid}`, { id: cid, goalId, userId: ALICE, amount: 2000, currency: 'XAF', status: 'succeeded', reference: p.reference, txId: p.txId, funding: 'wallet', ...extra, createdAt: SERVER_TIME }),
      ...p.writes,
      update(`savings_goals/${goalId}`, { savedAmount: inc(2000), lastTxId: p.txId, updatedAt: SERVER_TIME }),
    ];
    denied(await as(ALICE).commit(batchOf(writes({}))), 'without its fundingSource');
    allowed(await as(ALICE).commit(batchOf(writes({ fundingSource: source(id) }))));
    assert.equal((await read(acct(id))).balance, 3000);
    assert.equal((await read(`financial_accounts/goal_${goalId}`)).balance, 2000);
  });

  it('attacks (review): someone else\'s pocket or wallet, partial or false closes, a replay, a pocket created with ledger fields', async () => {
    const a = pid(ALICE);
    const b = pid(BOB);
    await seed({ ...pocketDocs(ALICE, a, 5000), ...pocketDocs(ALICE, pid(ALICE, 3), 600000), ...pocketDocs(BOB, b, 5000), ...pocketDocs(BOB, pid(BOB, 2), 0) });
    denied(await as(ALICE).commit(batchOf(move(BOB, b, 'out', 500).writes)), 'out of someone else\'s pocket');
    const steal = move(ALICE, a, 'in', 500, { wallet: walletId(BOB) });
    denied(await as(ALICE).commit(batchOf(steal.writes)), 'in from someone else\'s wallet');
    denied(await as(BOB).commit(batchOf(patch(steal.writes, `ledger_transactions/${steal.txId}`, (d) => ({ ...d, createdBy: BOB, userIds: [BOB] })))), 'from one\'s own wallet into someone else\'s pocket');
    denied(await as(ALICE).commit(batchOf(close(BOB, pid(BOB, 2), 0))), 'closing someone else\'s pocket');
    denied(await as(ALICE).commit(batchOf([update(acct(a), { status: 'closed', updatedAt: SERVER_TIME }), update(`wallet_pockets/${a}`, { status: 'closed', updatedAt: SERVER_TIME })])), 'closed with money and no posting');
    denied(await as(ALICE).commit(batchOf(close(ALICE, a, 4000))), 'closed by a pocket_out of part of what it holds');
    const toBob = move(ALICE, a, 'out', 5000, { wallet: walletId(BOB) });
    denied(await as(ALICE).commit(batchOf([...patch(toBob.writes, acct(a), (d) => ({ ...d, status: 'closed' })), update(`wallet_pockets/${a}`, { status: 'closed', updatedAt: SERVER_TIME })])), 'closed into someone else\'s wallet');
    denied(await as(ALICE).commit(batchOf(move(ALICE, pid(ALICE, 3), 'out', 500001).writes)), 'out above the maximum');
    const first = move(ALICE, a, 'in', 500);
    allowed(await as(ALICE).commit(batchOf(first.writes)));
    denied(await as(ALICE).commit(batchOf([update(acct(a), { balance: inc(500), lastTxId: first.txId, updatedAt: SERVER_TIME })])), 'an old posting applied again');
    for (const [what, extra] of [['a lastTxId', { lastTxId: first.txId }], ['a refId', { refId: 'x' }], ['members', { memberIds: [BOB] }]]) {
      denied(await as(ALICE).commit(batchOf(patch(createPocket(ALICE, pid(ALICE, 4)), acct(pid(ALICE, 4)), (d) => ({ ...d, ...extra })))), `created with ${what}`);
    }
    const g = 'gina';
    await seed({ [`users/${g}`]: { id: g, role: 'customer', active: true, firstName: g, regionIds: [REGION] }, ...pocketDocs(g, pid(g), 300) });
    const gm = move(g, pid(g), 'out', 300, { walletExists: false });
    allowed(await as(g).commit(batchOf([...patch(gm.writes, acct(pid(g)), (d) => ({ ...d, status: 'closed' })), update(`wallet_pockets/${pid(g)}`, { status: 'closed', updatedAt: SERVER_TIME })])), 'closing into a wallet it opens');
    assert.equal((await read(`financial_accounts/${walletId(g)}`)).balance, 300);
  });

  it('fundingSource shapes, the types a pocket never pays, restrictions, the payer in the posting (review)', async () => {
    const id = pid(ALICE);
    await seed({ ...pocketDocs(ALICE, id, 50000), ...pocketDocs(DAVE, pid(DAVE), 1000) });
    const shape = (fs) => bill(ALICE, 1000, { from: `pocket_${id}`, fundingSource: fs });
    denied(await as(ALICE).commit(batchOf(shape({ ...source(id), pocketId: pid(BOB) }))), 'the right account, another pocket id');
    denied(await as(ALICE).commit(batchOf(shape({ ...source(id), extra: 1 }))), 'an extra key');
    denied(await as(ALICE).commit(batchOf(shape({ ...source(id), type: 'wallet' }))), 'type wallet');
    denied(await as(ALICE).commit(batchOf(shape({ ...source(id), pocketName: 'x'.repeat(61) }))), 'a name too long');
    denied(await as(ALICE).commit(batchOf(bill(ALICE, 1000, { fundingSource: { type: 'pocket', pocketId: pid(BOB), pocketName: 'Rent' } }))), 'a wallet payment naming a pocket without its account');
    for (const [type, sourceKind] of [['conversion', 'wallet_operations'], ['withdrawal', 'wallet_operations'], ['card_fee', 'virtual_cards'], ['insurance_premium', 'insurance_policies'], ['savings_withdrawal', 'savings_withdrawals']]) {
      const p = plan({ type, from: `pocket_${id}`, to: platformId(), amount: 1000, userIds: [ALICE], sourceKind, sourceId: newKey(), createdBy: ALICE });
      denied(await as(ALICE).commit(batchOf(p.writes)), `${type} (${sourceKind}) from a pocket`);
    }
    denied(await as(DAVE).commit(batchOf(move(DAVE, pid(DAVE), 'in', 500).writes)), 'in, restricted for the wallet');
    allowed(await as(DAVE).commit(batchOf(move(DAVE, pid(DAVE), 'out', 500).writes)), 'back out, restricted for the wallet');
    const t = transfer(ALICE, BOB, 1000, { account: `pocket_${id}`, fundingSource: source(id) });
    const txPath = t.find((w) => w.path.startsWith('ledger_transactions/')).path;
    denied(await as(ALICE).commit(batchOf(patch(t, txPath, (d) => ({ ...d, userIds: [BOB] })))), 'the payer left out of the posting\'s users');
    const xid = newKey();
    const xp = plan({ type: 'transfer_out', from: `pocket_${id}`, to: platformId(), amount: 1010, userIds: [ALICE], sourceKind: 'money_transfers', sourceId: xid, createdBy: ALICE });
    allowed(await as(ALICE).commit(batchOf([create(`money_transfers/${xid}`, {
      id: xid, senderId: ALICE, senderName: ALICE, participantIds: [ALICE], channel: 'mobile_money', recipient: { operator: 'Orange Money', number: '+237600000000' },
      recipientName: 'Ama', recipientVerified: false, currency: 'XAF', amount: 1000, fee: 10, total: 1010, receiveAmount: 1000, funding: { method: 'wallet' }, fundingSource: source(id),
      createdAt: SERVER_TIME, status: 'processing', reference: xp.reference, txId: xp.txId,
    }), ...xp.writes])), 'an external transfer from a pocket');
    assert.equal((await read(acct(id))).balance, 50000 - 1010);
  });

  it('reads: the owner\'s pockets only; a pocket not made yet reads as missing; never deleted', async () => {
    const id = pid(ALICE);
    await seed(pocketDocs(ALICE, id, 1000));
    allowed(await as(ALICE).get(`wallet_pockets/${id}`));
    denied(await as(BOB).get(`wallet_pockets/${id}`));
    assert.equal((await as(ALICE).get(`wallet_pockets/${pid(ALICE, 7)}`)).status, 404, 'a pocket not made yet reads as missing, not refused');
    allowed(await as(ALICE).get(acct(id)), 'its account');
    denied(await as(BOB).get(acct(id)), 'someone else\'s account');
    denied(await as(ALICE).commit(rawBatchOf([{ path: `wallet_pockets/${id}`, op: 'delete' }])), 'deleted');
    allowed(await as(ALICE).commit(batchOf([update(`wallet_pockets/${id}`, { name: 'Holidays', updatedAt: SERVER_TIME })])), 'renamed');
    denied(await as(BOB).commit(batchOf([update(`wallet_pockets/${id}`, { name: 'Mine', updatedAt: SERVER_TIME })])), 'renamed by someone else');
  });
});
