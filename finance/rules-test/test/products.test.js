// Chat membership, catalogs (published only), investments, insurance,
// project financing, intelligence, and the restriction scopes.

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, as, ALICE, BOB, CAROL, MALLORY, plan, batchOf, create, update, merge, patch, read, newKey, walletId, platformId,
  SERVER_TIME, seed, union, later, day, DELETE, REGION, OTHER_REGION, dbl, rawBatchOf, stamp,
} from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

/** Refused by the rules for the reason tested, never by the 1000-expression limit. */
function refused(r, what = '') {
  denied(r, what);
  assert.doesNotMatch(String(r.body), /maximum of 1000 expressions/, `refused by the expression limit, not the rule: ${what}`);
}

// InvestmentCalculator.commissionOn (F8): round(base x % / 100), never all of it.
const commissionOn = (base, pct) => (base <= 0 || pct <= 0 ? 0 : Math.max(0, Math.min(Math.round((base * pct) / 100), base - 1)));

// As InvestmentWrites.subscribe + FinanceDirect.payPlatform (F8): the fund's
// fee first, Spideli's commission (the region's commission.subscriptionPercent,
// 2 in the test region) on what is left, copied onto the request; the
// subscription's posting moves amount - commission.
function subscription(uid, amount, { fundId = 'f1', feePct = 0, pct = 2, commission, postingAmount, fields = true, extra = {}, key = newKey(), wallet = walletId(uid) } = {}) {
  const fee = Math.round((amount * feePct) / 100);
  const com = commission ?? commissionOn(amount - fee, pct);
  const p = plan({ type: 'investment_subscription', from: wallet, to: platformId(), amount: postingAmount ?? amount - com, userIds: [uid], sourceKind: 'investment_subscriptions', sourceId: key, createdBy: uid });
  return [create(`investment_subscriptions/${key}`, {
    id: key, userId: uid, fundId, fundName: 'Money market', assetClass: 'money_market', currency: 'XAF', amount, fee, ...(fields ? { commissionPercent: dbl(pct), commission: com } : {}),
    termsVersion: 3, signatureName: 'Alice A', riskAcknowledged: true, acceptedAt: SERVER_TIME, status: 'paid', txId: p.txId, reference: p.reference, payment: { method: 'wallet' }, createdAt: SERVER_TIME, updatedAt: SERVER_TIME, ...extra,
  }), ...p.writes];
}

// FinanceChatRules.send
function send(chatId, uid, text, { memberIds, tontineId } = {}) {
  const messageId = newKey();
  return [
    create(`finance_chats/${chatId}/messages/${messageId}`, { id: messageId, senderId: uid, senderName: uid, text, createdAt: SERVER_TIME }),
    merge(`finance_chats/${chatId}`, {
      id: chatId, type: tontineId ? 'tontine' : 'direct', ...(tontineId ? { tontineId } : { memberIds: [...memberIds].sort() }),
      lastMessage: { text, senderId: uid, at: SERVER_TIME }, updatedAt: SERVER_TIME, lastReadAt: { [uid]: SERVER_TIME },
    }),
  ];
}
const dm = (a, b) => `dm_${[a, b].sort()[0]}_${[a, b].sort()[1]}`;

describe('chat', () => {
  beforeEach(async () => {
    await setUp();
    await seed({ 'tontines/club': { id: 'club', status: 'active', adminIds: [ALICE], memberIds: [ALICE, BOB], currency: 'XAF', contributionAmount: 5000, membersLimit: 5, currentCycle: 1 } });
  });

  it('a direct conversation: its two members only', async () => {
    const id = dm(ALICE, BOB);
    allowed(await as(ALICE).commit(batchOf(send(id, ALICE, 'Hello', { memberIds: [ALICE, BOB] }))));
    allowed(await as(BOB).commit(batchOf(send(id, BOB, 'Hi', { memberIds: [ALICE, BOB] }))));
    denied(await as(MALLORY).commit(batchOf(send(id, MALLORY, 'Hey', { memberIds: [ALICE, BOB] }))), 'not a member');
    denied(await as(MALLORY).commit(batchOf(send(dm(ALICE, BOB) + 'x', MALLORY, 'Hey', { memberIds: [ALICE, MALLORY] }))), 'an id that is not dm_{sorted members}');
    allowed(await as(BOB).get(`finance_chats/${id}`));
    allowed(await as(BOB).query('messages', { orderBy: [['createdAt', 'desc']] }, `finance_chats/${id}`));
    denied(await as(MALLORY).get(`finance_chats/${id}`));
    denied(await as(MALLORY).query('messages', {}, `finance_chats/${id}`));
    allowed(await as(ALICE).query('finance_chats', { where: [['memberIds', 'array-contains', ALICE]] }));
    // read receipts: own only
    allowed(await as(BOB).commit(batchOf([update(`finance_chats/${id}`, { [`lastReadAt.${BOB}`]: SERVER_TIME })])));
    denied(await as(BOB).commit(batchOf([update(`finance_chats/${id}`, { [`lastReadAt.${ALICE}`]: SERVER_TIME })])), 'someone else\'s read time');
    denied(await as(BOB).commit(batchOf([update(`finance_chats/${id}`, { memberIds: [BOB, MALLORY].sort() })])), 'changing the members');
  });

  it('messages: own sender, 1..1000 characters, never edited or deleted', async () => {
    const id = dm(ALICE, BOB);
    const first = send(id, ALICE, 'Hello', { memberIds: [ALICE, BOB] });
    allowed(await as(ALICE).commit(batchOf(first)));
    denied(await as(ALICE).commit(batchOf(send(id, ALICE, 'x'.repeat(1001), { memberIds: [ALICE, BOB] }))));
    denied(await as(ALICE).commit(batchOf(send(id, ALICE, '', { memberIds: [ALICE, BOB] }))));
    denied(await as(ALICE).commit(batchOf(patch(send(id, ALICE, 'Hi', { memberIds: [ALICE, BOB] }), first[0].path, (d) => d).map((w, i) => (i === 0 ? { ...w, data: { ...w.data, senderId: BOB } } : w)))), 'as someone else');
    denied(await as(ALICE).commit(batchOf([update(first[0].path, { text: 'edited' })])));
    denied(await as(ALICE).commit(batchOf([{ path: first[0].path, op: 'delete' }])));
  });

  it('a tontine group: its active members only (the first message creates the conversation)', async () => {
    allowed(await as(BOB).commit(batchOf(send('tontine_club', BOB, 'Cycle 1 is due', { tontineId: 'club' }))));
    allowed(await as(ALICE).get('finance_chats/tontine_club'));
    denied(await as(CAROL).commit(batchOf(send('tontine_club', CAROL, 'Let me in', { tontineId: 'club' }))));
    denied(await as(CAROL).get('finance_chats/tontine_club'));
    denied(await as(CAROL).commit(batchOf(send('tontine_other', CAROL, 'x', { tontineId: 'club' }))), 'id and tontine do not match');
  });
});

describe('catalogs and owner-only records', () => {
  beforeEach(setUp);

  it('published documents only; list queries must filter on published', async () => {
    allowed(await as(ALICE).get('market_securities/pub'));
    denied(await as(ALICE).get('market_securities/draft'));
    allowed(await as(ALICE).query('market_securities', { where: [['published', '==', true]] }));
    denied(await as(ALICE).query('market_securities', {}), 'an unfiltered query would include drafts');
    denied(await new (await import('../lib/firestore-rest.js')).Client(null).get('market_securities/pub'), 'signed out');
    allowed(await as(ALICE).get(`finance_settings/${REGION}_wallet`));
    allowed(await as(ALICE).get('platform_settings/wallet'), 'the old global documents stay readable');
    allowed(await as(ALICE).query('exchange_rate_snapshots', { where: [['pair', '==', 'EUR_XAF']], orderBy: [['observedAt', 'desc']] }));
    denied(await as(ALICE).commit(batchOf([update(`finance_settings/${REGION}_wallet`, { deposit: { enabled: true, max: { XAF: 999999999 } } })])), 'settings are the admin\'s');
    denied(await as(ALICE).commit(batchOf([create('market_securities/x', { published: true })])));
    denied(await as(ALICE).get('insurance_partners/p1'), 'admin only');
  });

  it('an admin (role) writes and reads everything through the admin wildcard', async () => {
    await seed({ 'users/root': { role: 'admin' } });
    allowed(await as('root').commit(batchOf([update(`finance_settings/${REGION}_wallet`, { 'deposit.enabled': false }), update(`users/${ALICE}`, { kycLevel: 'basic', kycStatus: 'approved' })])));
    allowed(await as('root').get('market_securities/draft'));
  });
});

describe('investments, insurance, financing, intelligence', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      'investment_funds/f1': { published: true, status: 'open', name: 'Money market', currency: 'XAF', minInvestment: 10000, minAdditional: 5000, termsVersion: 3, redemption: { allowed: true, partial: false } },
      [`investment_holdings/${ALICE}_f1`]: { userId: ALICE, fundId: 'f1', units: 10, redeemableValue: 20000 },
      'insurance_products/p1': { published: true, status: 'open', name: 'Health', currency: 'XAF', partnerName: 'Insurer', category: 'health', rating: { frequencies: { annual: 0 } } },
      'insurance_quotes/q1': { id: 'q1', userId: ALICE, productId: 'p1', currency: 'XAF', status: 'quoted', premium: 60000, installmentAmount: 60000, frequency: 'annual', termsVersion: 1, validUntil: later(day) },
      [`finance_settings/${REGION}_financing`]: { currencies: ['XAF'], financingTypes: ['loan'], sectors: ['commerce'], stages: ['startup'], documentTypes: ['business_plan'], minAmount: { XAF: 500000 }, maxAmount: { XAF: 50000000 }, durationsMonths: [12], allowedContentTypes: ['application/pdf'], maxFileBytes: 20971520 },
      'investment_opportunities/o1': { published: true, status: 'open', title: 'Farm', currency: 'XAF' },
    });
  });

  const subscribe = (uid, amount, extra = {}) => subscription(uid, amount, { extra });

  it('a subscription is paid by its posting, under the current terms, above the minimum; never completed by the client', async () => {
    allowed(await as(ALICE).commit(batchOf(subscribe(ALICE, 6000))), 'a holder: minAdditional');
    denied(await as(BOB).commit(batchOf(subscribe(BOB, 6000))), 'below minInvestment for a new investor');
    denied(await as(ALICE).commit(batchOf(subscribe(ALICE, 6000, { termsVersion: 2 }))), 'outdated terms');
    denied(await as(ALICE).commit(batchOf(subscribe(ALICE, 6000, { status: 'completed', units: 100 }))));
    const r = (extra = {}) => create(`investment_redemptions/${newKey()}`, { userId: ALICE, fundId: 'f1', fundName: 'MM', currency: 'XAF', full: true, amount: null, destination: { method: 'wallet' }, commissionPercent: dbl(2), status: 'submitted', reference: 'R', createdAt: SERVER_TIME, updatedAt: SERVER_TIME, ...extra });
    allowed(await as(ALICE).commit(batchOf([r()])));
    denied(await as(ALICE).commit(batchOf([r({ full: false, amount: 1000 })])), 'partial redemption not allowed by the fund');
    denied(await as(BOB).commit(batchOf([{ ...r(), data: { ...r().data, userId: BOB } }])), 'no holding');
  });

  it('insurance: request a quote; accept it with the first premium paid; never activate it', async () => {
    allowed(await as(ALICE).commit(batchOf([create(`insurance_quotes/${newKey()}`, { userId: ALICE, productId: 'p1', productName: 'Health', partnerName: 'Insurer', category: 'health', currency: 'XAF', answers: { age: 30 }, frequency: 'annual', coverStart: new Date(), termMonths: 12, status: 'requested', createdAt: SERVER_TIME, updatedAt: SERVER_TIME })])));
    denied(await as(ALICE).commit(batchOf([create(`insurance_quotes/${newKey()}`, { userId: ALICE, productId: 'p1', currency: 'XAF', answers: {}, frequency: 'annual', coverStart: new Date(), status: 'quoted', premium: 1, createdAt: SERVER_TIME })])), 'self-priced quote');
    const p = plan({ type: 'insurance_premium', from: walletId(ALICE), to: platformId(), amount: 60000, userIds: [ALICE], sourceKind: 'insurance_premiums', sourceId: 'q1_1', createdBy: ALICE });
    const acceptBatch = (policyStatus = 'pending_activation') => [
      update('insurance_quotes/q1', { status: 'accepted', acceptedAt: SERVER_TIME, signatureName: 'Alice A', policyId: 'q1', updatedAt: SERVER_TIME }),
      create('insurance_policies/q1', { id: 'q1', userId: ALICE, quoteId: 'q1', productId: 'p1', currency: 'XAF', premium: 60000, frequency: 'annual', installmentAmount: 60000, termsVersion: 1, signatureName: 'Alice A', acceptedAt: SERVER_TIME, autoRenew: false, status: policyStatus, createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      create('insurance_premiums/q1_1', { id: 'q1_1', userId: ALICE, policyId: 'q1', amount: 60000, currency: 'XAF', dueDate: SERVER_TIME, status: 'paid', paidAt: SERVER_TIME, txId: p.txId, reference: p.reference, payment: { method: 'wallet' }, createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      ...p.writes,
    ];
    denied(await as(ALICE).commit(batchOf(acceptBatch('active'))), 'policy active without the insurer');
    denied(await as(ALICE).commit(batchOf(acceptBatch().slice(0, 2))), 'accepted without paying');
    allowed(await as(ALICE).commit(batchOf(acceptBatch())));
    denied(await as(MALLORY).get('insurance_policies/q1'));
  });

  it('F17: the first premium of an accepted quote paid from a pocket names it', async () => {
    const pkt = (uid) => `pkt_${uid}_abcdefgh1`;
    const pocket = (uid, balance = 20000) => ({
      [`wallet_pockets/${pkt(uid)}`]: { id: pkt(uid), userId: uid, regionId: REGION, name: 'Spend', purpose: null, status: 'active', createdAt: new Date(), updatedAt: new Date() },
      [`financial_accounts/pocket_${pkt(uid)}`]: { id: `pocket_${pkt(uid)}`, kind: 'pocket', userId: uid, currency: 'XAF', balance, normalSide: 'credit', status: 'active', lastTxId: '' },
    });
    const src = (uid) => ({ type: 'pocket', pocketId: pkt(uid), pocketName: 'Spend', accountId: `pocket_${pkt(uid)}` });
    await seed(pocket(ALICE, 100000));
    const p = plan({ type: 'insurance_premium', from: `pocket_${pkt(ALICE)}`, to: platformId(), amount: 60000, userIds: [ALICE], sourceKind: 'insurance_premiums', sourceId: 'q1_1', createdBy: ALICE });
    const acceptBatch = (extra) => [
      update('insurance_quotes/q1', { status: 'accepted', acceptedAt: SERVER_TIME, signatureName: 'Alice A', policyId: 'q1', updatedAt: SERVER_TIME }),
      create('insurance_policies/q1', { id: 'q1', userId: ALICE, quoteId: 'q1', productId: 'p1', currency: 'XAF', premium: 60000, frequency: 'annual', installmentAmount: 60000, termsVersion: 1, signatureName: 'Alice A', acceptedAt: SERVER_TIME, autoRenew: false, status: 'pending_activation', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      create('insurance_premiums/q1_1', { id: 'q1_1', userId: ALICE, policyId: 'q1', amount: 60000, currency: 'XAF', dueDate: SERVER_TIME, status: 'paid', paidAt: SERVER_TIME, txId: p.txId, reference: p.reference, payment: { method: 'wallet' }, ...extra, createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      ...p.writes,
    ];
    denied(await as(ALICE).commit(batchOf(acceptBatch({}))), 'from a pocket without its fundingSource');
    allowed(await as(ALICE).commit(batchOf(acceptBatch({ fundingSource: src(ALICE) }))));
    assert.equal((await read(`financial_accounts/pocket_${pkt(ALICE)}`)).balance, 40000);
  });

  it('financing: a project, a draft application, its documents under the owner\'s folder; submit with the declaration', async () => {
    allowed(await as(ALICE).commit(batchOf([create('financing_projects/pr1', { id: 'pr1', ownerId: ALICE, name: 'Shop', sector: 'commerce', country: 'CM', city: 'Douala', description: 'A shop', createdAt: SERVER_TIME, updatedAt: SERVER_TIME })])));
    allowed(await as(ALICE).commit(batchOf([create('financing_applications/a1', { id: 'a1', ownerId: ALICE, projectId: 'pr1', projectName: 'Shop', financingType: 'loan', amount: 1000000, currency: 'XAF', durationMonths: 12, useOfFunds: 'Stock', status: 'draft', reviewerIds: [], createdAt: SERVER_TIME, updatedAt: SERVER_TIME })])));
    denied(await as(BOB).commit(batchOf([create('financing_applications/a2', { id: 'a2', ownerId: BOB, projectId: 'pr1', projectName: 'Shop', financingType: 'loan', amount: 1000000, currency: 'XAF', useOfFunds: 'x', status: 'draft', reviewerIds: [], createdAt: SERVER_TIME, updatedAt: SERVER_TIME })])), 'someone else\'s project');
    const doc = (path) => create('financing_documents/d1', { id: 'd1', ownerId: ALICE, applicationId: 'a1', type: 'business_plan', name: 'plan.pdf', storagePath: path, contentType: 'application/pdf', size: 1000, status: 'received', note: '', uploadedAt: SERVER_TIME });
    denied(await as(ALICE).commit(batchOf([doc(`financing_documents/${BOB}/a1/plan.pdf`)])));
    allowed(await as(ALICE).commit(batchOf([doc(`financing_documents/${ALICE}/a1/plan.pdf`)])));
    denied(await as(ALICE).commit(batchOf([update('financing_applications/a1', { status: 'approved', updatedAt: SERVER_TIME })])));
    allowed(await as(ALICE).commit(batchOf([update('financing_applications/a1', { status: 'submitted', declarationAccepted: true, declarationAcceptedAt: SERVER_TIME, submittedAt: SERVER_TIME, ownerMessage: '', reason: null, updatedAt: SERVER_TIME })])));
    denied(await as(ALICE).commit(batchOf([{ path: 'financing_documents/d1', op: 'delete' }])), 'removing a document once submitted');
  });

  it('intelligence: own profile, watchlist and interest only', async () => {
    allowed(await as(ALICE).commit(batchOf([merge(`investor_profiles/${ALICE}`, { currency: 'XAF', sectors: ['agriculture'], countries: ['CM'], types: ['equity'], minTicket: 1000, maxTicket: 50000, maxRisk: 4, maxHorizonMonths: 24, updatedAt: SERVER_TIME })])));
    denied(await as(BOB).commit(batchOf([merge(`investor_profiles/${ALICE}`, { currency: 'XAF', sectors: [], countries: [], types: [], minTicket: 1, maxTicket: 2, maxRisk: 1, maxHorizonMonths: 0, updatedAt: SERVER_TIME })])));
    denied(await as(BOB).get(`investor_profiles/${ALICE}`));
    allowed(await as(ALICE).commit(batchOf([merge(`investor_watchlists/${ALICE}`, { securityIds: ['pub'], updatedAt: SERVER_TIME })])));
    allowed(await as(ALICE).commit(batchOf([merge(`opportunity_interests/o1_${ALICE}`, { opportunityId: 'o1', userId: ALICE, interested: true, message: 'Hi', name: 'Alice', email: 'a@x.test', createdAt: SERVER_TIME })])));
    allowed(await as(ALICE).commit(batchOf([merge(`opportunity_interests/o1_${ALICE}`, { opportunityId: 'o1', userId: ALICE, interested: false, message: '', name: DELETE, email: DELETE, createdAt: SERVER_TIME })])));
    denied(await as(ALICE).commit(batchOf([merge(`opportunity_interests/o1_${BOB}`, { opportunityId: 'o1', userId: BOB, interested: true, message: '', createdAt: SERVER_TIME })])));
  });
});

describe('F8: Spideli commissions on investments and insurance', () => {
  const INSURER = 'insurance_payable_XAF';
  beforeEach(async () => {
    await setUp();
    await seed({
      // A fund with its own fees: 1 % on subscriptions and redemptions.
      'investment_funds/f2': { published: true, status: 'open', name: 'Growth', currency: 'XAF', minInvestment: 10000, minAdditional: 5000, termsVersion: 3, fees: { subscriptionPercent: 1, redemptionPercent: 1 }, redemption: { allowed: true, partial: true } },
      [`investment_holdings/${ALICE}_f2`]: { userId: ALICE, fundId: 'f2', units: 10, redeemableValue: 20000 },
      // Policies: with Spideli's brokerage (20 %, fixed at activation) and one activated before F8.
      'insurance_policies/pol': { id: 'pol', userId: ALICE, quoteId: 'pol', currency: 'XAF', premium: 120000, installmentAmount: 10000, frequency: 'monthly', status: 'active', brokeragePercent: 20 },
      'insurance_premiums/pol_1': { id: 'pol_1', userId: ALICE, policyId: 'pol', amount: 10000, currency: 'XAF', status: 'paid', dueDate: new Date() },
      'insurance_premiums/pol_2': { id: 'pol_2', userId: ALICE, policyId: 'pol', amount: 10000, currency: 'XAF', status: 'due', dueDate: new Date() },
      'insurance_premiums/pol_3': { id: 'pol_3', userId: ALICE, policyId: 'pol', amount: 10000, currency: 'XAF', status: 'due', dueDate: later(30 * day) },
      'insurance_policies/old': { id: 'old', userId: ALICE, quoteId: 'old', currency: 'XAF', premium: 120000, installmentAmount: 10000, frequency: 'monthly', status: 'active' },
      'insurance_premiums/old_2': { id: 'old_2', userId: ALICE, policyId: 'old', amount: 10000, currency: 'XAF', status: 'paid', dueDate: new Date() },
    });
  });

  // FinanceInvestmentService.settleSubscriptionCommission: its own posting, once.
  async function commissionPosting(uid, subId, { amount, by = uid, to = platformId(), wallet = walletId(by) } = {}) {
    const sub = await read(`investment_subscriptions/${subId}`);
    const p = plan({ type: 'investment_commission', from: wallet, to, amount: amount ?? sub.commission, userIds: [by], sourceKind: 'investment_subscriptions', sourceId: subId, createdBy: by, description: 'Spideli commission: Growth' });
    return [...p.writes, update(`investment_subscriptions/${subId}`, { commissionTxId: p.txId, updatedAt: SERVER_TIME })];
  }

  // InsuranceWrites.payPremium: a due premium paid from the wallet.
  function payPremium(uid, premiumId, amount = 10000) {
    const p = plan({ type: 'insurance_premium', from: walletId(uid), to: platformId(), amount, userIds: [uid], sourceKind: 'insurance_premiums', sourceId: premiumId, createdBy: uid });
    return [update(`insurance_premiums/${premiumId}`, { status: 'paid', paidAt: SERVER_TIME, txId: p.txId, reference: p.reference, payment: { method: 'wallet' }, updatedAt: SERVER_TIME }), ...p.writes];
  }

  // InsuranceWrites.insurerShare: platform_{CUR} -> insurance_payable_{CUR}
  // (created by its first credit) of premium - round(premium x 20 / 100).
  async function insurerShare(uid, premiumId, { amount, to = INSURER, pct = 20 } = {}) {
    const pr = await read(`insurance_premiums/${premiumId}`);
    const exists = !!(await read(`financial_accounts/${to}`));
    const insurer = amount ?? pr.amount - Math.round((pr.amount * pct) / 100);
    const p = plan({ type: 'insurance_insurer_share', from: platformId(), to, amount: insurer, newAccounts: exists ? {} : { [to]: { kind: 'insurer_payable' } }, userIds: [uid], sourceKind: 'insurance_premiums', sourceId: premiumId, createdBy: uid, description: `Insurer's share of the premium (Spideli brokerage ${pct} %: ${(pr.amount - insurer).toLocaleString('fr-FR').replace(/\u202f/g, ' ')} XAF)` });
    return [...p.writes, update(`insurance_premiums/${premiumId}`, { insurerShareTxId: p.txId, updatedAt: SERVER_TIME })];
  }

  it('a subscription of 10,000 (fund fee 1 %, commission 2 %): the posting moves 9,802, the commission 198 is its own posting, once', async () => {
    const opts = { fundId: 'f2', feePct: 1 };
    refused(await as(BOB).commit(batchOf(subscription(BOB, 10000, { ...opts, commission: 200 }))), 'the commission on the whole amount (fee not taken first)');
    refused(await as(BOB).commit(batchOf(subscription(BOB, 10000, { ...opts, commission: 99 }))), 'a lower commission');
    refused(await as(BOB).commit(batchOf(subscription(BOB, 10000, { ...opts, pct: 1 }))), 'a lower rate than the region\'s');
    refused(await as(BOB).commit(batchOf(subscription(BOB, 10000, { ...opts, fields: false }))), 'no commission in a region that takes one');
    refused(await as(BOB).commit(batchOf(subscription(BOB, 10000, { ...opts, postingAmount: 10000 }))), 'the posting of the whole amount (the commission paid twice)');
    refused(await as(BOB).commit(batchOf(subscription(BOB, 10000, { ...opts, postingAmount: 9700 }))), 'the posting short of amount - commission');
    const key = newKey();
    allowed(await as(BOB).commit(batchOf(subscription(BOB, 10000, { ...opts, key }))));
    const sub = await read(`investment_subscriptions/${key}`);
    assert.deepEqual([sub.amount, sub.fee, sub.commission, sub.commissionPercent], [10000, 100, 198, 2]);
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 50000 - 9802);
    assert.equal((await read(`financial_accounts/${platformId()}`)).balance, 9802);

    refused(await as(BOB).commit(batchOf(await commissionPosting(BOB, key, { amount: 197 }))), 'commission 197');
    refused(await as(BOB).commit(batchOf(await commissionPosting(BOB, key, { amount: 199 }))), 'commission 199');
    refused(await as(CAROL).commit(batchOf(await commissionPosting(BOB, key, { by: CAROL }))), 'paid by someone else for the subscription');
    refused(await as(BOB).commit(batchOf((await commissionPosting(BOB, key)).filter((w) => !w.path.startsWith('investment_subscriptions/')))), 'a commission posting without its request');
    refused(await as(BOB).commit(batchOf([update(`investment_subscriptions/${key}`, { commission: 1, updatedAt: SERVER_TIME })])), 'the commission lowered by the client');
    allowed(await as(BOB).commit(batchOf(await commissionPosting(BOB, key))));
    refused(await as(BOB).commit(batchOf(await commissionPosting(BOB, key))), 'a second commissionTxId');
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 50000 - 10000);
    assert.equal((await read(`financial_accounts/${platformId()}`)).balance, 10000);
    const posted = await read(`investment_subscriptions/${key}`);
    allowed(await as(BOB).get(`ledger_transactions/${posted.commissionTxId}`), 'the commission shows in the customer\'s history');
  });

  it('F17: a subscription paid from a pocket takes its commission from that pocket; a premium paid from a pocket names it', async () => {
    const pkt = (uid) => `pkt_${uid}_abcdefgh1`;
    const pa = (uid) => `pocket_${pkt(uid)}`;
    const pocket = (uid) => ({
      [`wallet_pockets/${pkt(uid)}`]: { id: pkt(uid), userId: uid, regionId: REGION, name: 'Invest', purpose: null, status: 'active', createdAt: new Date(), updatedAt: new Date() },
      [`financial_accounts/${pa(uid)}`]: { id: pa(uid), kind: 'pocket', userId: uid, currency: 'XAF', balance: 20000, normalSide: 'credit', status: 'active', lastTxId: '' },
    });
    const src = (uid) => ({ type: 'pocket', pocketId: pkt(uid), pocketName: 'Invest', accountId: pa(uid) });
    await seed({ ...pocket(BOB), ...pocket(ALICE) });
    const opts = { fundId: 'f2', feePct: 1, wallet: pa(BOB) };
    refused(await as(BOB).commit(batchOf(subscription(BOB, 10000, opts))), 'paid from a pocket without its fundingSource');
    const key = newKey();
    allowed(await as(BOB).commit(batchOf(subscription(BOB, 10000, { ...opts, key, extra: { fundingSource: src(BOB) } }))));
    assert.equal((await read(`financial_accounts/${pa(BOB)}`)).balance, 20000 - 9802);
    refused(await as(BOB).commit(batchOf(await commissionPosting(BOB, key))), 'the commission from the wallet, not the pocket that paid');
    await seed({ [`financial_accounts/${pa(BOB)}x`]: { id: `${pa(BOB)}x`, kind: 'pocket', userId: BOB, currency: 'XAF', balance: 20000, normalSide: 'credit', status: 'active', lastTxId: '' } });
    refused(await as(BOB).commit(batchOf(await commissionPosting(BOB, key, { wallet: `${pa(BOB)}x` }))), 'the commission from another pocket');
    allowed(await as(BOB).commit(batchOf(await commissionPosting(BOB, key, { wallet: pa(BOB) }))));
    assert.equal((await read(`financial_accounts/${pa(BOB)}`)).balance, 10000);
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 50000, 'the wallet pays nothing');
    const p = plan({ type: 'insurance_premium', from: pa(ALICE), to: platformId(), amount: 10000, userIds: [ALICE], sourceKind: 'insurance_premiums', sourceId: 'pol_2', createdBy: ALICE });
    const paid = (extra) => [update('insurance_premiums/pol_2', { status: 'paid', paidAt: SERVER_TIME, txId: p.txId, reference: p.reference, payment: { method: 'wallet' }, ...extra, updatedAt: SERVER_TIME }), ...p.writes];
    refused(await as(ALICE).commit(batchOf(paid({}))), 'a premium from a pocket without its fundingSource');
    allowed(await as(ALICE).commit(batchOf(paid({ fundingSource: src(ALICE) }))));
    assert.equal((await read(`financial_accounts/${pa(ALICE)}`)).balance, 10000);
    // Set failed by the admin, then paid again from the wallet: the app
    // removes the pocket the first try named.
    await seed({ 'insurance_premiums/pol_2': { ...(await read('insurance_premiums/pol_2')), status: 'failed' } });
    const w = plan({ type: 'insurance_premium', from: walletId(ALICE), to: platformId(), amount: 10000, userIds: [ALICE], sourceKind: 'insurance_premiums', sourceId: 'pol_2', createdBy: ALICE });
    const again = (extra) => [update('insurance_premiums/pol_2', { status: 'paid', paidAt: SERVER_TIME, txId: w.txId, reference: w.reference, payment: { method: 'wallet' }, ...extra, updatedAt: SERVER_TIME }), ...w.writes];
    refused(await as(ALICE).commit(batchOf(again({}))), 'paid from the wallet while still naming the pocket');
    allowed(await as(ALICE).commit(batchOf(again({ fundingSource: DELETE }))), 'paid from the wallet, the pocket removed');
  });

  it('the commission is never charged on an order that ended, and comes from the wallet the subscription debited', async () => {
    const opts = { fundId: 'f2', feePct: 1 };
    // Posted from the subscription's own wallet: an older wallet id too.
    const OLD = `w_old_${CAROL}`;
    await seed({ [`financial_accounts/${OLD}`]: { id: OLD, kind: 'wallet', userId: CAROL, currency: 'XAF', balance: 50000, normalSide: 'credit', status: 'active', lastTxId: '' } });
    const key = newKey();
    allowed(await as(CAROL).commit(batchOf(subscription(CAROL, 10000, { ...opts, key, wallet: OLD }))));
    refused(await as(CAROL).commit(batchOf(await commissionPosting(CAROL, key, { wallet: walletId(CAROL) }))), 'from another wallet than the subscription\'s');
    allowed(await as(CAROL).commit(batchOf(await commissionPosting(CAROL, key, { wallet: OLD }))));
    assert.equal((await read(`financial_accounts/${OLD}`)).balance, 50000 - 10000);
    // An order the admin refused (its posting reversed): no commission any more.
    const other = newKey();
    allowed(await as(BOB).commit(batchOf(subscription(BOB, 10000, { ...opts, key: other }))));
    const sub = await read(`investment_subscriptions/${other}`);
    for (const status of ['rejected', 'cancelled', 'payment_failed']) {
      await seed({ [`investment_subscriptions/${other}`]: { ...sub, status } });
      refused(await as(BOB).commit(batchOf(await commissionPosting(BOB, other))), `the commission on a ${status} order`);
    }
    await seed({ [`investment_subscriptions/${other}`]: { ...sub, status: 'processing' } });
    allowed(await as(BOB).commit(batchOf(await commissionPosting(BOB, other))), 'while the order is being executed');
  });

  it('a region without a commission: the subscription and the redemption carry none, as before', async () => {
    await seed({ [`finance_settings/${REGION}_investments`]: { currencies: ['XAF'], paymentMethods: ['wallet'], regionId: REGION, module: 'investments' } });
    refused(await as(BOB).commit(batchOf(subscription(BOB, 10000, { fundId: 'f2', feePct: 1 }))), 'a commission the region does not take');
    const key = newKey();
    allowed(await as(BOB).commit(batchOf(subscription(BOB, 10000, { fundId: 'f2', feePct: 1, pct: 0, fields: false, key }))), 'an older subscription shape');
    refused(await as(BOB).commit(batchOf(await commissionPosting(BOB, key, { amount: 100 }))), 'a commission posting on a subscription without one');
    const red = (extra = {}) => create(`investment_redemptions/${newKey()}`, { userId: ALICE, fundId: 'f2', fundName: 'Growth', currency: 'XAF', full: false, amount: 5000, destination: { method: 'wallet' }, status: 'submitted', reference: 'R', createdAt: SERVER_TIME, updatedAt: SERVER_TIME, ...extra });
    allowed(await as(ALICE).commit(batchOf([red()])));
    refused(await as(ALICE).commit(batchOf([red({ commissionPercent: dbl(2) })])), 'a rate the region does not take');
  });

  it('a redemption carries the region\'s redemption commission rate and names its region', async () => {
    const red = (extra = {}) => create(`investment_redemptions/${newKey()}`, { userId: ALICE, fundId: 'f2', fundName: 'Growth', currency: 'XAF', full: false, amount: 5000, destination: { method: 'wallet' }, commissionPercent: dbl(2), status: 'submitted', reference: 'R', createdAt: SERVER_TIME, updatedAt: SERVER_TIME, ...extra });
    const r = red();
    allowed(await as(ALICE).commit(batchOf([r])));
    const saved = await read(r.path);
    assert.deepEqual([saved.commissionPercent, saved.regionId], [2, REGION]);
    refused(await as(ALICE).commit(batchOf([red({ commissionPercent: dbl(1) })])), 'a lower rate');
    const { commissionPercent, ...noRate } = red().data;
    refused(await as(ALICE).commit(batchOf([create(`investment_redemptions/${newKey()}`, noRate)])), 'no rate in a region that takes one');
    refused(await as(ALICE).commit(rawBatchOf([red()])), 'without its region');
    refused(await as(ALICE).commit(rawBatchOf(stamp([red()], OTHER_REGION))), 'a region that is not the user\'s');
  });

  it('F11 phase 3: a finance partner\'s fund carries its own commission rates (5 % in, 3 % out) instead of the region\'s 2 %', async () => {
    await seed({
      'investment_funds/fp': { published: true, status: 'open', name: 'Partner growth', currency: 'XAF', minInvestment: 10000, minAdditional: 5000, termsVersion: 3, fees: { subscriptionPercent: 1, redemptionPercent: 1 }, redemption: { allowed: true, partial: true }, partnerId: 'fedhen', partnerName: 'Fedhen Capital', manager: 'Fedhen Capital', commission: { subscriptionPercent: 5, redemptionPercent: 3 } },
      [`investment_holdings/${ALICE}_fp`]: { userId: ALICE, fundId: 'fp', units: 10, redeemableValue: 20000 },
      // The partner's percentage blanked in the admin: the fund keeps no rate.
      'investment_funds/fq': { published: true, status: 'open', name: 'Partner bonds', currency: 'XAF', minInvestment: 10000, minAdditional: 5000, termsVersion: 3, fees: { subscriptionPercent: 1 }, redemption: { allowed: true, partial: true }, partnerId: 'fedhen', partnerName: 'Fedhen Capital', commission: {} },
    });
    const opts = { fundId: 'fp', feePct: 1 };
    refused(await as(BOB).commit(batchOf(subscription(BOB, 10000, { ...opts, pct: 2 }))), 'the region\'s rate on a fund with its own');
    allowed(await as(BOB).commit(batchOf(subscription(BOB, 10000, { ...opts, pct: 5 }))));
    const sub = (await as(BOB).commit(batchOf(subscription(BOB, 10000, { ...opts, pct: 5, commission: 494 }))));
    refused(sub, 'a commission that is not 5 % of what the fee leaves');
    // No own rate: the region's 2 % again.
    refused(await as(BOB).commit(batchOf(subscription(BOB, 10000, { fundId: 'fq', feePct: 1, pct: 5 }))), 'the partner\'s old rate once blanked');
    allowed(await as(BOB).commit(batchOf(subscription(BOB, 10000, { fundId: 'fq', feePct: 1, pct: 2 }))));
    const red = (pct) => create(`investment_redemptions/${newKey()}`, { userId: ALICE, fundId: 'fp', fundName: 'Partner growth', currency: 'XAF', full: false, amount: 5000, destination: { method: 'wallet' }, commissionPercent: dbl(pct), status: 'submitted', reference: 'R', createdAt: SERVER_TIME, updatedAt: SERVER_TIME });
    refused(await as(ALICE).commit(batchOf([red(2)])), 'the region\'s redemption rate on a fund with its own');
    allowed(await as(ALICE).commit(batchOf([red(3)])));
    // A commission that is not a map (null after a panel blanked it): the
    // region's rate, as the app reads it.
    await seed({ 'investment_funds/fn': { published: true, status: 'open', name: 'Partner cash', currency: 'XAF', minInvestment: 10000, minAdditional: 5000, termsVersion: 3, fees: { subscriptionPercent: 1 }, partnerName: 'Fedhen Capital', commission: null } });
    allowed(await as(BOB).commit(batchOf(subscription(BOB, 10000, { fundId: 'fn', feePct: 1, pct: 2 }))));
    await seed({ 'investment_funds/fn': { published: true, status: 'open', name: 'Partner cash', currency: 'XAF', minInvestment: 10000, minAdditional: 5000, termsVersion: 3, fees: { subscriptionPercent: 1 }, partnerName: 'Fedhen Capital', commission: 'none' } });
    allowed(await as(BOB).commit(batchOf(subscription(BOB, 10000, { fundId: 'fn', feePct: 1, pct: 2 }))));
  });

  it('the insurer\'s share of a later premium at 20 % brokerage on 10,000: 8,000 to insurance_payable_XAF (created by its first credit), once', async () => {
    allowed(await as(ALICE).commit(batchOf(payPremium(ALICE, 'pol_2'))));
    refused(await as(ALICE).commit(batchOf(await insurerShare(ALICE, 'pol_3'))), 'a premium not paid yet');
    refused(await as(ALICE).commit(batchOf(await insurerShare(ALICE, 'pol_2', { amount: 10000 }))), 'the whole premium to the insurer');
    refused(await as(ALICE).commit(batchOf(await insurerShare(ALICE, 'pol_2', { amount: 7999 }))), 'insurer 7999');
    refused(await as(ALICE).commit(batchOf(await insurerShare(ALICE, 'pol_2', { amount: 8001 }))), 'insurer 8001');
    refused(await as(ALICE).commit(batchOf(await insurerShare(ALICE, 'pol_2', { to: walletId(ALICE) }))), 'the insurer\'s share to the holder\'s wallet');
    refused(await as(ALICE).commit(batchOf(await insurerShare(ALICE, 'pol_1'))), 'the first premium (the admin\'s, at activation)');
    // A later premium the admin handled itself (no app payment recorded): its share is the admin's.
    await seed({ 'insurance_premiums/pol_9': { id: 'pol_9', userId: ALICE, policyId: 'pol', amount: 10000, currency: 'XAF', status: 'paid', dueDate: new Date() } });
    refused(await as(ALICE).commit(batchOf(await insurerShare(ALICE, 'pol_9'))), 'a premium the app did not collect');
    refused(await as(ALICE).commit(batchOf(await insurerShare(ALICE, 'old_2'))), 'a policy without brokeragePercent');
    refused(await as(BOB).commit(batchOf(await insurerShare(BOB, 'pol_2'))), 'by another user');
    refused(await as(ALICE).commit(batchOf((await insurerShare(ALICE, 'pol_2')).filter((w) => !w.path.startsWith('insurance_premiums/')))), 'a platform debit without its premium');
    refused(await as(ALICE).commit(batchOf([create(`financial_accounts/${INSURER}`, { id: INSURER, kind: 'insurer_payable', currency: 'XAF', balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME })])), 'the insurer account opened empty');
    allowed(await as(ALICE).commit(batchOf(await insurerShare(ALICE, 'pol_2'))));
    const insurer = await read(`financial_accounts/${INSURER}`);
    assert.deepEqual([insurer.kind, insurer.balance], ['insurer_payable', 8000]);
    assert.equal((await read(`financial_accounts/${platformId()}`)).balance, 2000, 'Spideli keeps its 20 % brokerage');
    refused(await as(ALICE).commit(batchOf(await insurerShare(ALICE, 'pol_2'))), 'the share twice');
    refused(await as(ALICE).get(`financial_accounts/${INSURER}`), 'no client reads the insurer account');
    const pr = await read('insurance_premiums/pol_2');
    allowed(await as(ALICE).get(`ledger_transactions/${pr.insurerShareTxId}`), 'the share shows in the holder\'s history');
    // The next premium credits the existing account.
    allowed(await as(ALICE).commit(batchOf(payPremium(ALICE, 'pol_3'))));
    allowed(await as(ALICE).commit(batchOf(await insurerShare(ALICE, 'pol_3'))));
    assert.equal((await read(`financial_accounts/${INSURER}`)).balance, 16000);
  });

  it('no member takes insurance_payable_{CUR}, and the share never goes to an account of another kind', async () => {
    const base = { id: INSURER, currency: 'XAF', balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME };
    refused(await as(MALLORY).commit(batchOf([create(`financial_accounts/${INSURER}`, { ...base, kind: 'wallet', userId: MALLORY })])), 'as a wallet');
    refused(await as(MALLORY).commit(batchOf([create(`financial_accounts/${INSURER}`, { ...base, kind: 'savings_goal', refId: 'payable_XAF' })])), 'as a pool');
    // Created by a first credit from her own wallet.
    const t = plan({ type: 'transfer', from: walletId(MALLORY), to: INSURER, amount: 100, newAccounts: { [INSURER]: { kind: 'insurer_payable' } }, userIds: [MALLORY], sourceKind: 'money_transfers', sourceId: 'x1', createdBy: MALLORY });
    refused(await as(MALLORY).commit(batchOf(t.writes)), 'credited by a transfer');
    // Even if such an account existed (written before this rule), the share never goes to it.
    await seed({ [`financial_accounts/${INSURER}`]: { id: INSURER, kind: 'savings_goal', refId: 'payable_XAF', memberIds: [MALLORY], currency: 'XAF', balance: 0, normalSide: 'credit', status: 'active', lastTxId: '' } });
    allowed(await as(ALICE).commit(batchOf(payPremium(ALICE, 'pol_2'))));
    refused(await as(ALICE).commit(batchOf(await insurerShare(ALICE, 'pol_2'))), 'the share to a pool account named like the insurer\'s');
  });
});

describe('restriction scopes (users.financeRestriction, admin only)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      'users/frank': { role: 'customer', active: true, financeRestriction: { status: 'restricted', reason: 'x', scopes: ['all'] } },
      'users/gina': { role: 'customer', active: true, financeRestriction: { status: 'restricted', reason: 'x' } }, // no scopes = all
      'savings_goals/g9': { id: 'g9', ownerId: ALICE, memberIds: [ALICE], invitedIds: ['frank', BOB], name: 'G', purpose: 'travel', currency: 'XAF', targetAmount: 1000, savedAmount: 0, status: 'active' },
      'tontine_members/tz_gina': { id: 'tz_gina', tontineId: 'tz', userId: 'gina', role: 'member', status: 'invited' },
      'tontines/tz': { id: 'tz', status: 'forming', adminIds: [ALICE], memberIds: [ALICE], membersLimit: 5, currency: 'XAF', contributionAmount: 5000 },
    });
  });

  const goal = (uid, id) => [
    create(`savings_goals/${id}`, { id, ownerId: uid, memberIds: [uid], invitedIds: [], name: 'Trip', purpose: 'travel', description: '', currency: 'XAF', targetAmount: 1000, savedAmount: 0, status: 'active', accountId: `goal_${id}`, commissionPercent: dbl(5), createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
    create(`financial_accounts/goal_${id}`, { kind: 'savings_goal', refId: id, currency: 'XAF', memberIds: [uid], id: `goal_${id}`, balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
  ];
  const join = (uid) => [update('savings_goals/g9', { invitedIds: ['frank', BOB].filter((x) => x !== uid), memberIds: union(uid), updatedAt: SERVER_TIME })];

  it('savings: a restricted user (all / no scopes) cannot create or join a goal; others can; declining stays possible', async () => {
    denied(await as('frank').commit(batchOf(goal('frank', 'gf'))));
    denied(await as('gina').commit(batchOf(goal('gina', 'gg'))));
    allowed(await as('eve').commit(batchOf(goal('eve', 'ge'))), 'restricted for loans only');
    denied(await as('frank').commit(batchOf(join('frank'))));
    allowed(await as('frank').commit(batchOf([update('savings_goals/g9', { invitedIds: [BOB], updatedAt: SERVER_TIME })])), 'declining');
    allowed(await as(BOB).commit(batchOf([update('savings_goals/g9', { invitedIds: [], memberIds: union(BOB), updatedAt: SERVER_TIME })])));
  });

  it('tontines: a restricted user cannot join', async () => {
    denied(await as('gina').commit(batchOf([update('tontine_members/tz_gina', { status: 'active', respondedAt: SERVER_TIME, joinedAt: SERVER_TIME }), update('tontines/tz', { memberIds: union('gina'), updatedAt: SERVER_TIME })])));
    allowed(await as('gina').commit(batchOf([update('tontine_members/tz_gina', { status: 'declined', respondedAt: SERVER_TIME })])), 'declining');
  });
});
