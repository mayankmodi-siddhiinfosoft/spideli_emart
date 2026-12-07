// F36 (APP-SPEC-F36-SERVICES-ON-OFF): the admin switches each Finance service
// on or off per region, with its service account, in the settings document
// the app already reads: finance_settings/{regionId}_{module}.enabled == false
// (the boolean only; missing, true or anything else: on), and an optional
// disabledMessage that only the app shows. Off = closed to NEW use (spec
// 3.1): the creates below are refused in the record's region, or its
// parent's (the loan of a funding or of a guarantor's answer, the tontine of
// an invitation or a join, the goal of a join, the quote of a policy). What
// is already running carries on, and a deposit is never refused: it is also
// the first step of every gateway-paid request and the keep-in-wallet end of
// a gateway payment already taken (FinancePay.gatewayDeposit). Batches are
// built as the app builds them (ports of the other files' builders); each
// check runs the write with the module off (with and without the admin's
// message), on (enabled true), without the field, and off in another region.

import { describe, it, beforeEach } from 'node:test';
import { readFileSync } from 'node:fs';
import {
  setUp, seed, seedRaw, as, stale, ALICE, BOB, CAROL, plan, batchOf, rawBatchOf, create, update, merge, read, newKey,
  walletId, platformId, walletFields, walletDoc, poolFields, gateway, receiptIdOf, baseDocs, regionSettings, SERVER_TIME, inc, union, dbl,
  DELETE, WALLET, later, day, admin, REGION, OTHER_REGION, RULES_FILE,
} from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

// The emulator's answer to a refused batch evaluates every rule of its
// writes, create and update alike, and there loan_applications' update rule
// always runs out of expressions (then the admin wildcard after it): the
// same before F36, for any refusal of a batch writing a loan (a lender
// restricted, a currency the region does not offer). Those two messages say
// nothing of the refusal; any other limit message is a write over the limit.
const RULE_LINES = readFileSync(RULES_FILE, 'utf8').split('\n');
const lineOf = (text) => RULE_LINES.findLastIndex((l) => l.includes(text)) + 1;
const NOT_THE_REFUSAL = new RegExp(
  `Unable to evaluate the expression as the maximum of 1000 expressions to evaluate has been reached\\. for 'update' @ L(${lineOf('fLoanUpdateOk(loanId);')}|${lineOf('allow read, write: if isAdmin();')})\\b`, 'g');

/** Refused by the rules (the switch), never by the 1000-expression limit. */
function refused(r, what = '') {
  denied(r, what);
  assert.doesNotMatch(String(r.body).replace(NOT_THE_REFUSAL, ''), /maximum of 1000 expressions/, `refused by the expression limit, not the rule: ${what}`);
}

// ---- the admin's switch ------------------------------------------------------

const MODULES = ['wallet', 'kyc', 'transfers', 'bills', 'cards', 'savings', 'tontines', 'lending', 'investments', 'insurance', 'financing', 'intelligence'];
const MESSAGE = 'This service is paused for maintenance until Monday 8:00.';
const settingsOf = (module, region = REGION) => `finance_settings/${region}_${module}`;

/** The admin's write (rules bypassed): [fields] merged into the module's settings of [region]. */
async function setSwitch(module, fields, region = REGION) {
  const r = await admin.commit(rawBatchOf([merge(settingsOf(module, region), fields)]));
  assert.ok(r.ok, `the admin's switch: ${r.status} ${String(r.body).slice(0, 300)}`);
}
const switchOff = (module, region = REGION) => setSwitch(module, { enabled: false, disabledMessage: MESSAGE }, region);
async function allOff(region = REGION) {
  for (const m of MODULES) await switchOff(m, region);
}
const deleteSettings = (module, region = REGION) => admin.commit(rawBatchOf([{ path: settingsOf(module, region), op: 'delete' }]));

// The switch states a write is checked in: refused only while off in its own region.
const STATES = [
  { name: 'off, with the admin\'s message', ok: false, set: (m) => setSwitch(m, { enabled: false, disabledMessage: MESSAGE }) },
  { name: 'off, without a message', ok: false, set: (m) => setSwitch(m, { enabled: false, disabledMessage: DELETE }) },
  { name: 'on, a message left', ok: true, set: (m) => setSwitch(m, { enabled: true, disabledMessage: MESSAGE }) },
  { name: 'no enabled field, a message left', ok: true, set: (m) => setSwitch(m, { enabled: DELETE, disabledMessage: MESSAGE }) },
  {
    name: 'off in another region only', ok: true,
    set: async (m) => { await setSwitch(m, { enabled: DELETE, disabledMessage: DELETE }); await setSwitch(m, { enabled: false, disabledMessage: MESSAGE }, OTHER_REGION); },
  },
];

/**
 * [make]() -> { by, writes }, built after [prepare]() (fresh data) in each
 * switch state of [module]: refused while off, allowed otherwise.
 */
async function checkSwitch(module, what, prepare, make) {
  for (const s of STATES) {
    await prepare();
    await s.set(module);
    const { by, writes } = await make();
    const r = await by.commit(batchOf(writes));
    if (s.ok) allowed(r, `${what}: ${s.name}`); else refused(r, `${what}: ${s.name}`);
  }
}
const fresh = (docs) => async () => { await setUp(); if (docs) await seed(typeof docs === 'function' ? docs() : docs); };

// ---- wallet: WalletRules, MainWalletRules (F6), PocketRules (F17), F14 --------

const WALLET_SETTINGS = baseDocs()[settingsOf('wallet')];

/** WalletRules.depositWrites: "Add money", and the gateway step of a request ([purpose]). */
function deposit(uid, amount, g, { opId = newKey(), purpose } = {}) {
  const p = plan({ type: 'deposit', from: platformId(), to: walletId(uid), amount, userIds: [uid], sourceKind: 'wallet_operations', sourceId: opId, createdBy: uid, funding: g });
  return [
    create(`wallet_operations/${opId}`, {
      id: opId, userId: uid, type: 'deposit', status: 'completed', currency: 'XAF', amount, fee: 0, total: amount, accountId: walletId(uid),
      gateway: g, txId: p.txId, reference: p.reference, ...(purpose ? { purpose } : {}), createdAt: SERVER_TIME, completedAt: SERVER_TIME,
    }),
    ...p.writes,
  ];
}

/** WalletRules.withdrawWrites (1 % fee). */
function withdrawal(uid, amount) {
  const opId = newKey();
  const fee = Math.round(amount / 100);
  const p = plan({ type: 'withdrawal', from: walletId(uid), to: platformId(), amount: amount + fee, userIds: [uid], sourceKind: 'wallet_operations', sourceId: opId, createdBy: uid });
  return [
    create(`wallet_operations/${opId}`, {
      id: opId, userId: uid, type: 'withdrawal', status: 'pending', currency: 'XAF', amount, fee, total: amount + fee, accountId: walletId(uid),
      destination: { method: 'mobile_money', operator: 'Orange Money', number: '+237600000000' }, txId: p.txId, reference: p.reference, createdAt: SERVER_TIME,
    }),
    ...p.writes,
  ];
}

/** WalletRules.convertWrites: 100,000 XAF (fee 1,000) -> 150.92 EUR at the published rate. */
function conversion(uid = ALICE) {
  const opId = newKey();
  const tx = `tx_${opId.replace('-', '_')}`;
  const out = plan({ type: 'conversion', currency: 'XAF', from: walletId(uid, 'XAF'), to: platformId('XAF'), amount: 100000, userIds: [uid], sourceKind: 'wallet_operations', sourceId: opId, createdBy: uid, txId: tx });
  const into = plan({ type: 'conversion', currency: 'EUR', from: platformId('EUR'), to: walletId(uid, 'EUR'), amount: 15092, newAccounts: { [walletId(uid, 'EUR')]: walletFields(uid, 'EUR') }, userIds: [uid], sourceKind: 'wallet_operations', sourceId: opId, createdBy: uid, txId: `${tx}b` });
  return [
    create(`wallet_operations/${opId}`, {
      id: opId, userId: uid, type: 'conversion', status: 'completed', currency: 'XAF', amount: 100000, fee: 1000, total: 100000, accountId: walletId(uid, 'XAF'),
      toCurrency: 'EUR', toAccountId: walletId(uid, 'EUR'), rate: 1 / 655.957, rateSource: 'BEAC', rateObservedAt: new Date(), rateSnapshotId: 'eur_xaf',
      receiveAmount: 15092, txId: out.txId, txIds: [out.txId, into.txId], reference: out.reference, createdAt: SERVER_TIME, completedAt: SERVER_TIME,
    }),
    ...out.writes,
    ...into.writes,
  ];
}

const MAIN_WALLET = { toFinance: { enabled: true, min: { XAF: 500 }, max: { XAF: 500000 } }, toMain: { enabled: true, min: { XAF: 100 }, max: { XAF: 200000 } } };
const moveSeeds = () => ({
  ...regionSettings(REGION, { wallet: { ...WALLET_SETTINGS, mainWallet: MAIN_WALLET } }),
  'currencies/cur_xaf': { id: 'cur_xaf', code: 'XAF', isActive: true },
  [`users/${ALICE}`]: { ...baseDocs()[`users/${ALICE}`], wallet_amount: 10000 },
});

/** MainWalletRules.writes (XAF): the posting, the move, the main history record and the main wallet (10,000 before). */
function move(direction, amount) {
  const toF = direction === 'toFinance';
  const moveId = newKey();
  const w = walletId(ALICE);
  const p = plan({
    type: toF ? 'main_wallet_in' : 'main_wallet_out', from: toF ? platformId() : w, to: toF ? w : platformId(), amount, userIds: [ALICE],
    sourceKind: 'wallet_moves', sourceId: moveId, createdBy: ALICE, description: toF ? 'Main wallet to Finance' : 'Finance to main wallet',
  });
  const posting = p.writes.map((x) => (x.path === `ledger_transactions/${p.txId}` ? { ...x, data: { ...x.data, funding: 'main_wallet', regionId: REGION } } : x));
  return [
    ...posting,
    create(`wallet_moves/${moveId}`, { id: moveId, userId: ALICE, regionId: REGION, currency: 'XAF', direction, amount, mainAmount: amount, ledgerTxId: p.txId, reference: p.reference, mainWalletRecordId: moveId, status: 'completed', createdAt: SERVER_TIME }),
    create(`wallet/${moveId}`, {
      id: moveId, amount, date: SERVER_TIME, isTopUp: !toF, order_id: '', payment_method: 'Spideli Finance', payment_status: 'success', transactionUser: 'user',
      user_id: ALICE, note: toF ? 'To Spideli Finance' : 'From Spideli Finance', regionId: REGION,
    }),
    update(`users/${ALICE}`, { wallet_amount: toF ? 10000 - amount : 10000 + amount, lastWalletMoveId: moveId }),
  ];
}

const POCKETS = { enabled: true, maxPockets: 5, minTransfer: { XAF: 100 }, maxTransfer: { XAF: 500000 } };
const PKT = `pkt_${ALICE}_abcdefgh1`;
const pocketSeeds = (withPocket = true) => ({
  ...regionSettings(REGION, { wallet: { ...WALLET_SETTINGS, pockets: POCKETS } }),
  ...(withPocket ? {
    [`wallet_pockets/${PKT}`]: { id: PKT, userId: ALICE, regionId: REGION, name: 'Vacation', purpose: null, status: 'active', createdAt: new Date(), updatedAt: new Date() },
    [`financial_accounts/pocket_${PKT}`]: { id: `pocket_${PKT}`, kind: 'pocket', userId: ALICE, currency: 'XAF', balance: 5000, normalSide: 'credit', status: 'active', lastTxId: '', createdAt: new Date(), updatedAt: new Date() },
  } : {}),
});
/** PocketRules.move: the posting (with its regionId) between Alice's wallet and her pocket. */
function pocketMove(direction, amount) {
  const toPocket = direction === 'in';
  const p = plan({
    type: toPocket ? 'pocket_in' : 'pocket_out', from: toPocket ? walletId(ALICE) : `pocket_${PKT}`, to: toPocket ? `pocket_${PKT}` : walletId(ALICE), amount,
    userIds: [ALICE], sourceKind: 'wallet_pockets', sourceId: PKT, createdBy: ALICE, description: `${toPocket ? 'Transfer to pocket' : 'Transfer from pocket'}: Vacation`,
  });
  return p.writes.map((x) => (x.path === `ledger_transactions/${p.txId}` ? { ...x, data: { ...x.data, regionId: REGION } } : x));
}
/** PocketRules.create: the name and the empty account, together. */
const createPocket = () => [
  create(`wallet_pockets/${PKT}`, { id: PKT, userId: ALICE, regionId: REGION, name: 'Vacation', purpose: null, status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
  create(`financial_accounts/pocket_${PKT}`, { id: `pocket_${PKT}`, kind: 'pocket', userId: ALICE, currency: 'XAF', balance: 0, normalSide: 'credit', status: 'active', lastTxId: null, createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
];
const POCKET_SOURCE = { type: 'pocket', pocketId: PKT, pocketName: 'Vacation', accountId: `pocket_${PKT}` };

const topupSeeds = () => ({
  'currencies/cur_xaf': { id: 'cur_xaf', code: 'XAF', isActive: true },
  ...regionSettings(REGION, { wallet: { ...WALLET_SETTINGS, deposit: { enabled: true, methods: ['mobile_money', 'card'], min: { XAF: 100 }, max: { XAF: 5000000 } } } }),
  'settings/mycoolpay_settings': { isEnabled: true, regionIds: [] },
});
/** F14: the customer's own website top-up request (opens the website's payment page). */
const topup = () => [create('finance_topups/Ab12Cd34Ef56Gh78Ij90', { userId: ALICE, regionId: REGION, gateway: 'mycoolpay', amount: 1000, currency: 'XAF', status: 'created', createdAt: SERVER_TIME })];

// ---- transfers and bills: TransferPlans, BillPlans ----------------------------

/** TransferPlans.internal (1 % fee): from the sender's wallet, or its pocket [from] with [fundingSource]; [funding] records how it was paid. */
function internalTransfer(from, to, amount, { funding = WALLET, account = walletId(from), fundingSource } = {}) {
  const id = newKey();
  const fee = Math.round(amount / 100);
  const p = plan({ type: 'transfer', from: account, to: walletId(to), amount, fee, userIds: [from, to], sourceKind: 'money_transfers', sourceId: id, createdBy: from });
  return [
    create(`money_transfers/${id}`, {
      id, senderId: from, senderName: from, recipientId: to, participantIds: [from, to], channel: 'internal', recipient: { email: `${to}@example.test` },
      recipientName: to, recipientVerified: true, currency: 'XAF', amount, fee, total: amount + fee, receiveAmount: amount, funding,
      ...(fundingSource ? { fundingSource } : {}), createdAt: SERVER_TIME, status: 'completed', reference: p.reference, txId: p.txId, completedAt: SERVER_TIME,
    }),
    ...p.writes,
  ];
}

/** TransferPlans.external: Mobile Money, processing for the admin's payout. */
function mobileMoneyTransfer({ id = newKey(), funding = WALLET } = {}) {
  const p = plan({ type: 'transfer_out', from: walletId(ALICE), to: platformId(), amount: 10100, userIds: [ALICE], sourceKind: 'money_transfers', sourceId: id, createdBy: ALICE });
  return [
    create(`money_transfers/${id}`, {
      id, senderId: ALICE, senderName: 'A', participantIds: [ALICE], channel: 'mobile_money', recipient: { operator: 'Orange Money', number: '+237611111111' },
      recipientName: 'X', recipientVerified: false, currency: 'XAF', amount: 10000, fee: 100, total: 10100, receiveAmount: 10000, funding,
      createdAt: SERVER_TIME, status: 'processing', reference: p.reference, txId: p.txId,
    }),
    ...p.writes,
  ];
}

const ENEO = { 'utility_billers/eneo': { published: true, name: 'ENEO', category: 'electricity', currency: 'XAF', amountType: 'open', min: 500, max: 500000, feePercent: 0, feeFixed: 100, regionId: REGION } };
/** BillPlans.payment: 5,000 + 100 of fee to the platform; [funding] records how it was paid. */
function bill({ funding = WALLET } = {}) {
  const id = newKey();
  const p = plan({ type: 'bill_payment', from: walletId(ALICE), to: platformId(), amount: 5100, userIds: [ALICE], sourceKind: 'utility_payment_requests', sourceId: id, createdBy: ALICE });
  return [
    create(`utility_payment_requests/${id}`, {
      id, userId: ALICE, billerId: 'eneo', billerName: 'ENEO', category: 'electricity', account: '123456', currency: 'XAF', amount: 5000, fee: 100, total: 5100,
      status: 'processing', reference: p.reference, txId: p.txId, funding, createdAt: SERVER_TIME,
    }),
    ...p.writes,
  ];
}

// ---- cards: CardWrites ----------------------------------------------------------

const CARD = { 'virtual_cards/c1': { id: 'c1', userId: ALICE, label: 'Main', currency: 'XAF', network: 'visa', status: 'active', balance: 20000, termsVersion: 2, createdAt: new Date() } };
/** A card request paying its issuance fee (1,000). */
function cardRequest() {
  const key = newKey();
  const p = plan({ type: 'card_fee', from: walletId(ALICE), to: platformId(), amount: 1000, userIds: [ALICE], sourceKind: 'virtual_cards', sourceId: key, createdBy: ALICE });
  return [
    create(`virtual_cards/${key}`, {
      id: key, userId: ALICE, label: 'Online', currency: 'XAF', network: 'visa', status: 'requested', balance: 0, termsVersion: 2, acceptedAt: SERVER_TIME, issuanceFee: 1000,
      feeTxId: p.txId, payment: { method: 'wallet' }, reference: p.reference, createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
    }),
    ...p.writes,
  ];
}
/** A top-up of the card c1: 10,000 + 1.5 % to the platform. */
function cardFund() {
  const key = newKey();
  const p = plan({ type: 'card_funding', from: walletId(ALICE), to: platformId(), amount: 10150, userIds: [ALICE], sourceKind: 'card_funding_requests', sourceId: key, createdBy: ALICE });
  return [
    create(`card_funding_requests/${key}`, {
      id: key, userId: ALICE, cardId: 'c1', type: 'fund', amount: 10000, fee: 150, total: 10150, currency: 'XAF', status: 'pending', txId: p.txId, reference: p.reference,
      payment: { method: 'wallet' }, createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
    }),
    ...p.writes,
  ];
}
const cardWithdraw = () => create(`card_funding_requests/${newKey()}`, { userId: ALICE, cardId: 'c1', type: 'withdraw', amount: 5000, fee: 0, currency: 'XAF', destination: { method: 'wallet' }, status: 'pending', reference: 'SPF-1', createdAt: SERVER_TIME, updatedAt: SERVER_TIME });
const cardTerminate = () => update('virtual_cards/c1', { status: 'termination_requested', statusBefore: 'active', terminationRequestedAt: SERVER_TIME, updatedAt: SERVER_TIME });

// ---- kyc --------------------------------------------------------------------------

const kycApplication = () => create('kyc_applications/app1', { id: 'app1', userId: ALICE, level: 'basic', accountType: 'individual', status: 'draft', revision: 1, personal: {}, reason: null, createdAt: SERVER_TIME, updatedAt: SERVER_TIME });
const kycSeed = (status) => ({ 'kyc_applications/k1': { id: 'k1', userId: ALICE, level: 'basic', accountType: 'individual', status, revision: 1, personal: { fullName: 'Alice A' }, reason: null } });
const kycDocument = (side = 'front') => create(`kyc_documents/k1_national_id_${side}_1`, {
  id: `k1_national_id_${side}_1`, applicationId: 'k1', userId: ALICE, type: 'national_id', side, status: 'uploaded', storagePath: `kyc/${ALICE}/k1/national_id-${side}-1.jpg`,
  contentType: 'image/jpeg', size: 1000, revision: 1, createdAt: SERVER_TIME,
});
const kycSubmit = () => [
  update('kyc_applications/k1', { status: 'submitted', submittedAt: SERVER_TIME, updatedAt: SERVER_TIME }),
  create(`kyc_reviews/${newKey()}`, { applicationId: 'k1', userId: ALICE, action: 'submit', reason: null, at: SERVER_TIME }),
];

// ---- savings: SavingsWrites ------------------------------------------------------

/** A new goal (5 % commission, the region's) with its empty account. */
function createGoal(uid, goalId, invitedIds = []) {
  return [
    create(`savings_goals/${goalId}`, {
      id: goalId, ownerId: uid, memberIds: [uid], invitedIds, name: 'Trip', purpose: 'travel', description: '', currency: 'XAF', targetAmount: 100000, savedAmount: 0,
      schedule: { frequency: 'monthly', amount: 10000 }, status: 'active', accountId: `goal_${goalId}`, commissionPercent: dbl(5), createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
    }),
    create(`financial_accounts/goal_${goalId}`, { ...poolFields('savings_goal', goalId, 'XAF', [uid]), id: `goal_${goalId}`, balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
  ];
}
/** The goal g1 of Alice (5 %), Bob invited, [saved] in it. */
const goalSeeds = (saved = 0) => ({
  'savings_goals/g1': { id: 'g1', ownerId: ALICE, memberIds: [ALICE], invitedIds: [BOB], name: 'Trip', purpose: 'travel', description: '', currency: 'XAF', targetAmount: 100000, savedAmount: saved, status: 'active', accountId: 'goal_g1', commissionPercent: 5, createdAt: new Date(), updatedAt: new Date() },
  'financial_accounts/goal_g1': { id: 'goal_g1', kind: 'savings_goal', refId: 'g1', currency: 'XAF', memberIds: [ALICE], balance: saved, normalSide: 'credit', status: 'active', lastTxId: '' },
});
function contribute(uid, goalId, amount) {
  const id = newKey();
  const p = plan({ type: 'savings_contribution', from: walletId(uid), to: `goal_${goalId}`, amount, userIds: [uid], sourceKind: 'savings_contributions', sourceId: id, createdBy: uid });
  return [
    create(`savings_contributions/${id}`, { id, goalId, userId: uid, amount, currency: 'XAF', status: 'succeeded', reference: p.reference, txId: p.txId, funding: 'wallet', createdAt: SERVER_TIME }),
    ...p.writes,
    update(`savings_goals/${goalId}`, { savedAmount: inc(amount), lastTxId: p.txId, updatedAt: SERVER_TIME }),
  ];
}
/** SavingsWrites.withdraw (solo goal): the amount less Spideli's 5 %, the commission a third line. */
function soloWithdraw(uid, goalId, amount) {
  const id = newKey();
  const com = Math.round((amount * 5) / 100);
  const p = plan({ type: 'savings_withdrawal', from: `goal_${goalId}`, to: walletId(uid), amount: amount - com, fee: com, userIds: [uid], sourceKind: 'savings_withdrawals', sourceId: id, createdBy: uid });
  return [
    create(`savings_withdrawals/${id}`, { id, goalId, userId: uid, amount, currency: 'XAF', destination: { method: 'wallet', accountId: walletId(uid) }, createdAt: SERVER_TIME, status: 'completed', paidAmount: amount - com, commission: com, reference: p.reference, txId: p.txId, completedAt: SERVER_TIME }),
    ...p.writes,
    update(`savings_goals/${goalId}`, { savedAmount: inc(-amount), lastTxId: p.txId, updatedAt: SERVER_TIME }),
  ];
}

// ---- tontines: TontineWrites ---------------------------------------------------

const TONTINE_SETTINGS = baseDocs()[settingsOf('tontines')];
/** TontineWrites.create of a group tontine; [terms]: a restart's pot, duration, previous tontine and round. */
function createTontine(uid, tid, terms = {}) {
  return [
    create(`tontines/${tid}`, {
      id: tid, name: 'Club', description: '', rules: '', currency: 'XAF', contributionAmount: 3000, frequency: 'monthly', membersLimit: 5,
      payoutOrderMethod: 'fixed', startDate: new Date(), status: 'forming', type: 'group', adminIds: [uid], memberIds: [uid], currentCycle: 0,
      potAccountId: `tontine_${tid}`, commissionPercent: dbl(0), ...terms, createdBy: uid, createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
    }),
    create(`tontine_members/${tid}_${uid}`, { id: `${tid}_${uid}`, tontineId: tid, tontineName: 'Club', userId: uid, displayName: uid, email: '', role: 'admin', status: 'active', payoutPosition: 1, joinedAt: SERVER_TIME, createdAt: SERVER_TIME }),
    create(`financial_accounts/tontine_${tid}`, { ...poolFields('tontine_pot', tid, 'XAF'), id: `tontine_${tid}`, balance: 0, normalSide: 'credit', status: 'active', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
  ];
}
/** F31: a completed tontine of Alice, restarted as old1_r2 (round 2) when the region offers it. */
const restartSeeds = () => ({
  ...regionSettings(REGION, { tontines: { ...TONTINE_SETTINGS, pot: { enabled: true, maxCycles: 24 }, restart: { enabled: true } } }),
  'tontines/old1': { id: 'old1', name: 'Old', currency: 'XAF', contributionAmount: 3000, potAmount: 9000, durationCycles: 3, membersLimit: 5, status: 'completed', type: 'group', adminIds: [ALICE], memberIds: [ALICE, BOB, CAROL], currentCycle: 3, createdBy: ALICE, createdAt: new Date() },
});
const restart = () => createTontine(ALICE, 'old1_r2', { potAmount: 9000, durationCycles: 3, contributionAmount: 3000, previousTontineId: 'old1', round: 2 });

/** A forming tontine tn of Alice, [regionId] stamped by seed() unless seeded raw. */
const NOW = new Date('2026-12-01T10:00:00.000Z');
const forming = () => ({ 'tontines/tn': { id: 'tn', name: 'Club', description: '', rules: 'Be on time', currency: 'XAF', contributionAmount: 5000, frequency: 'monthly', membersLimit: 3, payoutOrderMethod: 'fixed', startDate: NOW, status: 'forming', type: 'group', adminIds: [ALICE], memberIds: [ALICE], currentCycle: 0, potAccountId: 'tontine_tn', createdBy: ALICE, createdAt: NOW } });
const inviteData = (uid) => ({
  id: `tn_${uid}`, tontineId: 'tn', tontineName: 'Club', userId: uid, displayName: uid, email: '', role: 'member', status: 'invited', invitedBy: ALICE, invitedByName: ALICE,
  contributionAmount: 5000, currency: 'XAF', frequency: 'monthly', membersLimit: 3, startDate: NOW, rules: 'Be on time', payoutOrderMethod: 'fixed',
});
const invite = (uid) => create(`tontine_members/tn_${uid}`, { ...inviteData(uid), invitedAt: SERVER_TIME, createdAt: SERVER_TIME });
const invitation = (uid, status = 'invited') => ({ [`tontine_members/tn_${uid}`]: { ...inviteData(uid), status, invitedAt: NOW, createdAt: NOW, ...(status === 'invited' ? {} : { respondedAt: NOW }) } });
const inviteAgain = (uid) => update(`tontine_members/tn_${uid}`, { ...inviteData(uid), invitedAt: SERVER_TIME });
const join = (uid) => [update(`tontine_members/tn_${uid}`, { status: 'active', respondedAt: SERVER_TIME, joinedAt: SERVER_TIME }), update('tontines/tn', { memberIds: union(uid), updatedAt: SERVER_TIME })];
const decline = (uid) => [update(`tontine_members/tn_${uid}`, { status: 'declined', respondedAt: SERVER_TIME })];

// A running tontine t1: Alice and Bob administrators, Bob receives cycle 1 (15,000).
const T = 't1';
function activeTontine() {
  const members = [ALICE, BOB, CAROL];
  const docs = {
    [`tontines/${T}`]: { id: T, name: 'Family', currency: 'XAF', contributionAmount: 5000, frequency: 'monthly', membersLimit: 5, payoutOrderMethod: 'fixed', status: 'active', adminIds: [ALICE, BOB], memberIds: members, currentCycle: 1, potAccountId: `tontine_${T}`, createdBy: ALICE, createdAt: new Date() },
    [`financial_accounts/tontine_${T}`]: { id: `tontine_${T}`, kind: 'tontine_pot', refId: T, currency: 'XAF', balance: 0, normalSide: 'credit', status: 'active', lastTxId: '' },
  };
  [BOB, ALICE, CAROL].forEach((uid, i) => {
    docs[`tontine_members/${T}_${uid}`] = { id: `${T}_${uid}`, tontineId: T, userId: uid, role: [ALICE, BOB].includes(uid) ? 'admin' : 'member', status: 'active', payoutPosition: i + 1 };
    docs[`tontine_cycles/${T}_${i + 1}`] = { id: `${T}_${i + 1}`, tontineId: T, number: i + 1, beneficiaryUserId: uid, expectedAmount: 15000, collectedAmount: 0, currency: 'XAF', status: i === 0 ? 'collecting' : 'upcoming', dueDate: later(30 * (i + 1) * day) };
  });
  return docs;
}
async function tontineContribution(uid, cycleId) {
  const cycle = await read(`tontine_cycles/${cycleId}`);
  const id = `${cycleId}_${uid}`;
  const completes = cycle.collectedAmount + 5000 >= cycle.expectedAmount;
  const p = plan({ type: 'tontine_contribution', from: walletId(uid), to: `tontine_${T}`, amount: 5000, userIds: [uid], sourceKind: 'tontine_contributions', sourceId: id, createdBy: uid });
  return [
    create(`tontine_contributions/${id}`, { id, tontineId: T, cycleId, cycleNumber: cycle.number, userId: uid, amount: 5000, currency: 'XAF', status: 'paid', reference: p.reference, txId: p.txId, funding: 'wallet', paidAt: SERVER_TIME, createdAt: SERVER_TIME }),
    ...p.writes,
    update(`tontine_cycles/${cycleId}`, { collectedAmount: inc(5000), ...(completes ? { status: 'payout_pending' } : {}), lastTxId: p.txId, updatedAt: SERVER_TIME }),
    ...(completes ? [create(`tontine_payouts/${cycleId}`, { id: cycleId, tontineId: T, cycleId, cycleNumber: cycle.number, beneficiaryUserId: cycle.beneficiaryUserId, amount: cycle.expectedAmount, currency: 'XAF', status: 'pending_approval', createdAt: SERVER_TIME })] : []),
  ];
}
/** TontineWrites.approvePayout of cycle 1 (no commission): the pot to the beneficiary's wallet, cycle 2 opens. */
async function approvePayout(approver) {
  const cycleId = `${T}_1`;
  const payout = await read(`tontine_payouts/${cycleId}`);
  const next = await read(`tontine_cycles/${T}_2`);
  const p = plan({ type: 'tontine_payout', from: `tontine_${T}`, to: walletId(payout.beneficiaryUserId), amount: payout.amount, userIds: [payout.beneficiaryUserId], sourceKind: 'tontine_payouts', sourceId: cycleId, createdBy: approver });
  return [
    ...p.writes,
    update(`tontine_payouts/${cycleId}`, { status: 'paid', amount: payout.amount, grossAmount: payout.amount, commission: 0, commissionPercent: 0, txId: p.txId, reference: p.reference, approvedBy: approver, approvedAt: SERVER_TIME, paidAt: SERVER_TIME }),
    update(`tontine_cycles/${cycleId}`, { status: 'paid', paidAt: SERVER_TIME, updatedAt: SERVER_TIME }),
    update(`tontine_cycles/${T}_2`, { status: 'collecting', updatedAt: SERVER_TIME }),
    update(`tontines/${T}`, { currentCycle: 2, nextDueAt: next.dueDate, updatedAt: SERVER_TIME }),
  ];
}

// F23: a running tontine with a 500 penalty; Carol owes Bob 500 for cycle 1.
const PEN = `tontine_penalties/${T}_1_${CAROL}`;
function penaltySeeds() {
  const docs = {
    ...regionSettings(REGION, { tontines: { ...TONTINE_SETTINGS, penalty: { enabled: true, graceDays: 2, max: { XAF: 2000 } } } }),
    [`tontines/${T}`]: { id: T, name: 'Family', currency: 'XAF', contributionAmount: 5000, frequency: 'monthly', membersLimit: 5, payoutOrderMethod: 'fixed', status: 'active', type: 'group', adminIds: [ALICE], memberIds: [ALICE, BOB, CAROL], currentCycle: 1, potAccountId: `tontine_${T}`, penaltyAmount: 500, penaltyGraceDays: 2, createdBy: ALICE, createdAt: new Date() },
    [`financial_accounts/tontine_${T}`]: { id: `tontine_${T}`, kind: 'tontine_pot', refId: T, currency: 'XAF', balance: 5000, normalSide: 'credit', status: 'active', lastTxId: '' },
    [PEN]: { id: `${T}_1_${CAROL}`, tontineId: T, tontineName: 'Family', cycleId: `${T}_1`, cycleNumber: 1, userId: CAROL, beneficiaryUserId: BOB, regionId: REGION, currency: 'XAF', amount: 500, status: 'owed', dueDate: later(-3 * day), createdAt: new Date() },
  };
  [BOB, ALICE, CAROL].forEach((uid, i) => {
    docs[`tontine_members/${T}_${uid}`] = { id: `${T}_${uid}`, tontineId: T, userId: uid, role: uid === ALICE ? 'admin' : 'member', status: 'active', payoutPosition: i + 1 };
    docs[`tontine_cycles/${T}_${i + 1}`] = { id: `${T}_${i + 1}`, tontineId: T, number: i + 1, beneficiaryUserId: uid, expectedAmount: 15000, collectedAmount: i === 0 ? 5000 : 0, currency: 'XAF', status: i === 0 ? 'collecting' : 'upcoming', dueDate: later(30 * (i + 1) * day) };
  });
  return docs;
}
/** TontineWrites.payPenalty: Carol's wallet -> Bob's (the spec's own posting shape) and the penalty paid. */
function payPenalty() {
  const l = plan({ type: 'tontine_penalty', from: walletId(CAROL), to: walletId(BOB), amount: 500, userIds: [CAROL, BOB], sourceKind: 'tontine_penalties', sourceId: `${T}_1_${CAROL}`, createdBy: CAROL, description: 'Tontine penalty: Family #1' });
  const writes = l.writes.map((x) => {
    if (x.path !== `ledger_transactions/${l.txId}`) return x;
    const { funding, ...d } = x.data;
    return { ...x, data: { ...d, regionId: REGION, createdBy: `user:${CAROL}` } };
  });
  return [...writes, update(PEN, { status: 'paid', txId: l.txId, reference: l.reference, paidAt: SERVER_TIME })];
}

// ---- lending: LoanPlans ----------------------------------------------------------

const G = 'grp';
const L = 'loan1';
const FEES = {
  originationPercent: dbl(2), riskBand: 'poor', insurancePremiumPercent: dbl(5), insurerSharePercent: dbl(80),
  lenderCommissionPercent: dbl(10), lateFeePlatformSharePercent: dbl(50),
};
const groupSeeds = () => ({
  [`tontines/${G}`]: { id: G, name: 'Group', currency: 'XAF', contributionAmount: 5000, status: 'active', adminIds: [ALICE], memberIds: [ALICE, BOB, CAROL], membersLimit: 10, currentCycle: 1, createdBy: ALICE, createdAt: new Date() },
});
/** The loan L of Alice in the group ({ fees: null }: an older loan, without them). */
function loanDoc(status, extra = {}) {
  const data = {
    id: L, borrowerId: ALICE, groupId: G, groupName: 'Group', status, currency: 'XAF', amount: 20000, fundedAmount: 0, outstandingAmount: 0, repaidAmount: 0,
    durationMonths: 3, repaymentFrequency: 'monthly', purpose: 'business', description: '', eligibleVoterIds: [BOB, CAROL], lenderIds: [],
    votes: { yes: 0, no: 0 }, votingEndsAt: later(day), documents: [], fees: FEES, createdAt: new Date(), ...extra,
  };
  if (data.fees === null) delete data.fees;
  return { [`loan_applications/${L}`]: data };
}
/** LoanPlans.apply: a group request, or a Loan Centre one ([extra]). */
const application = (extra = {}) => {
  const id = newKey();
  return create(`loan_applications/${id}`, {
    id, borrowerId: ALICE, groupId: G, groupName: 'Group', status: 'submitted', currency: 'XAF', amount: 20000, fundedAmount: 0, outstandingAmount: 0, repaidAmount: 0,
    durationMonths: 3, repaymentFrequency: 'monthly', purpose: 'business', description: 'Stock', eligibleVoterIds: [BOB, CAROL],
    lenderIds: [], votes: { yes: 0, no: 0 }, documents: [], fees: FEES, createdAt: SERVER_TIME, updatedAt: SERVER_TIME, ...extra,
  });
};
const LOAN_CENTRE = { visibility: 'public', groupId: '', groupName: 'Loan Centre', eligibleVoterIds: [], guarantor: { userId: CAROL, status: 'invited' }, status: 'guarantor_pending' };
const vote = (uid) => [
  create(`loan_votes/${L}_${uid}`, { loanId: L, voterId: uid, approve: true, comment: '', at: SERVER_TIME }),
  update(`loan_applications/${L}`, { 'votes.yes': inc(1), updatedAt: SERVER_TIME }),
];
/** LoanPlans.fund: [uid] lends [amount] from the wallet, or by a gateway ([funding]: platform -> loan). */
async function fund(uid, amount, { funding = WALLET } = {}) {
  const loan = await read(`loan_applications/${L}`);
  const id = `${L}_${uid}_1`;
  const last = loan.fundedAmount + amount >= loan.amount;
  const p = plan({
    type: 'loan_funding', from: funding.method === 'wallet' ? walletId(uid) : platformId(), to: `loan_${L}`, amount,
    newAccounts: loan.fundedAmount > 0 ? {} : { [`loan_${L}`]: poolFields('loan', L, 'XAF') }, userIds: [uid], sourceKind: 'loan_fundings', sourceId: id, createdBy: uid, funding,
  });
  return [
    ...p.writes,
    create(`loan_fundings/${id}`, { id, loanId: L, lenderId: uid, borrowerId: loan.borrowerId, amount, currency: 'XAF', status: 'succeeded', funding: funding.method === 'wallet' ? 'wallet' : 'gateway', reference: p.reference, txId: p.txId, requestKey: newKey(), collected: 0, createdAt: SERVER_TIME }),
    update(`loan_applications/${L}`, { fundedAmount: loan.fundedAmount + amount, lenderIds: union(uid), ...(last ? { status: 'agreement_pending', fundedAt: SERVER_TIME } : {}), updatedAt: SERVER_TIME }),
    ...(last ? [create(`loan_agreements/${L}`, {
      loanId: L, borrowerId: loan.borrowerId, version: 1, principal: 20000, currency: 'XAF', interestMethod: 'flat', annualInterestPercent: dbl(12), fee: 400,
      totalRepayable: 20600, latePenaltyPercent: dbl(5), durationMonths: 3, repaymentFrequency: 'monthly', terms: '',
      installments: [{ number: 1, amount: 6867, principal: 6667, interest: 200 }, { number: 2, amount: 6867, principal: 6667, interest: 200 }, { number: 3, amount: 6866, principal: 6666, interest: 200 }],
      createdAt: SERVER_TIME, acceptedAt: null,
    })] : []),
  ];
}
/** LoanPlans.accept of an older loan (no fees): the funded amount less the agreement's fee (3 lines). */
async function acceptAgreement() {
  const loan = await read(`loan_applications/${L}`);
  const ag = await read(`loan_agreements/${L}`);
  const fee = Math.min(ag.fee, loan.fundedAmount - 1);
  const amount = loan.fundedAmount - fee;
  const p = plan({ type: 'loan_disbursement', from: `loan_${L}`, to: walletId(ALICE), amount, fee, userIds: [ALICE], sourceKind: 'loan_disbursements', sourceId: L, createdBy: ALICE, description: 'Loan pay-out' });
  return [
    ...p.writes,
    create(`loan_disbursements/${L}`, { id: L, loanId: L, borrowerId: ALICE, amount, fee, currency: 'XAF', status: 'succeeded', reference: p.reference, txId: p.txId, paidAt: SERVER_TIME }),
    update(`loan_agreements/${L}`, { acceptedAt: SERVER_TIME }),
    update(`loan_applications/${L}`, { status: 'active', acceptedAt: SERVER_TIME, agreementVersion: 1, disbursedAt: SERVER_TIME, outstandingAmount: ag.totalRepayable, repaidAmount: 0, updatedAt: SERVER_TIME }),
    create(`loan_schedules/${L}`, { loanId: L, borrowerId: ALICE, currency: 'XAF', installments: [{ number: 1, amount: 6867, status: 'upcoming' }, { number: 2, amount: 6867, status: 'upcoming' }, { number: 3, amount: 6866, status: 'upcoming' }], createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
  ];
}
async function repay(amount) {
  const loan = await read(`loan_applications/${L}`);
  const key = newKey();
  const id = `${L}_${key}`;
  const p = plan({ type: 'loan_repayment', from: walletId(ALICE), to: `loan_${L}`, amount, userIds: [ALICE], sourceKind: 'loan_repayments', sourceId: id, createdBy: ALICE });
  return [
    ...p.writes,
    create(`loan_repayments/${id}`, { id, loanId: L, borrowerId: ALICE, amount, currency: 'XAF', status: 'succeeded', funding: 'wallet', reference: p.reference, txId: p.txId, requestKey: key, createdAt: SERVER_TIME }),
    update(`loan_applications/${L}`, { outstandingAmount: loan.outstandingAmount - amount, repaidAmount: loan.repaidAmount + amount, updatedAt: SERVER_TIME }),
  ];
}
async function collect(uid, amount) {
  const fundingId = `${L}_${uid}_1`;
  const f = await read(`loan_fundings/${fundingId}`);
  const p = plan({ type: 'loan_lender_payout', from: `loan_${L}`, to: walletId(uid), amount, userIds: [uid], sourceKind: 'loan_fundings', sourceId: fundingId, createdBy: uid });
  return [...p.writes, update(`loan_fundings/${fundingId}`, { collected: f.collected + amount, updatedAt: SERVER_TIME })];
}
/** LoanPlans.acceptGuarantor (F15): Carol signs the note; declining instead. */
const guarantorAccepts = () => update(`loan_applications/${L}`, {
  'guarantor.status': 'accepted', 'guarantor.acceptedAt': SERVER_TIME, 'guarantor.respondedAt': SERVER_TIME,
  'guarantor.noteText': 'I, Carol C, agree to be the guarantor of the loan of 20 000 XAF requested by Alice A on Spideli Finance.',
  'guarantor.signatureName': 'Carol C', 'guarantor.signaturePath': `loan_guarantors/${L}/${CAROL}/signature.png`, status: 'submitted', updatedAt: SERVER_TIME,
});
const guarantorDeclines = () => update(`loan_applications/${L}`, { 'guarantor.status': 'declined', 'guarantor.respondedAt': SERVER_TIME, status: 'rejected', reason: 'guarantor_declined', updatedAt: SERVER_TIME });
const guarantorPending = () => ({ ...groupSeeds(), ...loanDoc('guarantor_pending', { guarantor: { userId: CAROL, status: 'invited' } }) });

// F35: Alice owes Carol 1,100 that Carol paid as her guarantor (the admin's charge).
const L9 = 'loan9';
const CHARGE_TX = 'tx_1764835200000_ADMINCHG1';
function guarantorPaidSeeds() {
  return {
    [`loan_applications/${L9}`]: {
      id: L9, borrowerId: ALICE, visibility: 'public', groupId: '', groupName: 'Loan Centre', eligibleVoterIds: [], anonymous: true, interestPercent: dbl(0),
      guarantor: { userId: CAROL, status: 'accepted', invitedAt: new Date(), acceptedAt: new Date(), respondedAt: new Date(), noteText: 'If Alice does not pay, Spideli takes it from my Finance wallet.', signatureName: 'Carol C', signaturePath: `loan_guarantors/${L9}/${CAROL}/signature.png` },
      status: 'active', currency: 'XAF', amount: 20000, fundedAmount: 20000, outstandingAmount: 19500, repaidAmount: 1100, guarantorPaidAmount: 1100, durationMonths: 3,
      repaymentFrequency: 'monthly', purpose: 'business', description: '', lenderIds: [BOB], votes: { yes: 0, no: 0 }, documents: [], fees: FEES, createdAt: new Date(), updatedAt: new Date(),
    },
    [`financial_accounts/loan_${L9}`]: { id: `loan_${L9}`, kind: 'loan', refId: L9, currency: 'XAF', balance: 1100, normalSide: 'credit', status: 'active', lastTxId: CHARGE_TX },
    [`ledger_transactions/${CHARGE_TX}`]: {
      id: CHARGE_TX, type: 'loan_repayment', status: 'posted', reference: 'SPF-261204-ADMIN1', currency: 'XAF',
      lines: [{ accountId: walletId(CAROL), direction: 'debit', amount: 1100 }, { accountId: `loan_${L9}`, direction: 'credit', amount: 1100 }],
      userIds: [CAROL, ALICE], accountIds: [walletId(CAROL), `loan_${L9}`], source: { kind: 'loan_guarantor_debts', id: L9 }, funding: 'wallet',
      description: 'Guarantor payment of a late loan instalment', createdBy: 'system', createdAt: new Date(),
    },
    [`loan_guarantor_debts/${L9}`]: { id: L9, loanId: L9, borrowerId: ALICE, guarantorId: CAROL, regionId: REGION, currency: 'XAF', amount: 1100, repaidAmount: 0, status: 'owed', lastTxId: CHARGE_TX, lastChargedAt: new Date(), createdAt: new Date(), updatedAt: new Date() },
    [`users/${ALICE}`]: { ...baseDocs()[`users/${ALICE}`], financeRestriction: { status: 'restricted', scopes: ['loans'], source: 'guarantor_paid', loanId: L9, reason: 'Your guarantor paid a late instalment for you.', since: new Date(), by: 'system' } },
  };
}
/** The borrower pays [amount] back to the guarantor (F35), in part: the restriction stays. */
function payBack(amount) {
  const p = plan({ type: 'guarantor_reimbursement', from: walletId(ALICE), to: walletId(CAROL), amount, userIds: [ALICE, CAROL], sourceKind: 'loan_guarantor_debts', sourceId: L9, createdBy: ALICE, description: 'Guarantor reimbursement' });
  return [...p.writes, update(`loan_guarantor_debts/${L9}`, { repaidAmount: amount, status: 'owed', updatedAt: SERVER_TIME, lastReimbursementTxId: p.txId })];
}

// ---- investments, insurance, financing ------------------------------------------

const FUND = {
  'investment_funds/f1': { published: true, status: 'open', name: 'Money market', currency: 'XAF', minInvestment: 10000, minAdditional: 5000, termsVersion: 3, redemption: { allowed: true, partial: false } },
  [`investment_holdings/${ALICE}_f1`]: { userId: ALICE, fundId: 'f1', units: 10, redeemableValue: 20000 },
};
/** InvestmentWrites.subscribe: 6,000 (Alice holds units: minAdditional), Spideli's 2 % (120) off the posting. */
function subscription() {
  const key = newKey();
  const p = plan({ type: 'investment_subscription', from: walletId(ALICE), to: platformId(), amount: 5880, userIds: [ALICE], sourceKind: 'investment_subscriptions', sourceId: key, createdBy: ALICE });
  return [create(`investment_subscriptions/${key}`, {
    id: key, userId: ALICE, fundId: 'f1', fundName: 'Money market', assetClass: 'money_market', currency: 'XAF', amount: 6000, fee: 0, commissionPercent: dbl(2), commission: 120,
    termsVersion: 3, signatureName: 'Alice A', riskAcknowledged: true, acceptedAt: SERVER_TIME, status: 'paid', txId: p.txId, reference: p.reference, payment: { method: 'wallet' }, createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
  }), ...p.writes];
}
const redemption = () => create(`investment_redemptions/${newKey()}`, { userId: ALICE, fundId: 'f1', fundName: 'MM', currency: 'XAF', full: true, amount: null, destination: { method: 'wallet' }, commissionPercent: dbl(2), status: 'submitted', reference: 'R', createdAt: SERVER_TIME, updatedAt: SERVER_TIME });

const PRODUCT = { 'insurance_products/p1': { published: true, status: 'open', name: 'Health', currency: 'XAF', partnerName: 'Insurer', category: 'health', rating: { frequencies: { annual: 0 } } } };
const QUOTE = { 'insurance_quotes/q1': { id: 'q1', userId: ALICE, productId: 'p1', currency: 'XAF', status: 'quoted', premium: 60000, installmentAmount: 60000, frequency: 'annual', termsVersion: 1, validUntil: later(day) } };
const quoteRequest = () => create(`insurance_quotes/${newKey()}`, { userId: ALICE, productId: 'p1', productName: 'Health', partnerName: 'Insurer', category: 'health', currency: 'XAF', answers: { age: 30 }, frequency: 'annual', coverStart: new Date(), termMonths: 12, status: 'requested', createdAt: SERVER_TIME, updatedAt: SERVER_TIME });
/** The quote q1 accepted: the policy (pending activation) and its first premium paid from the wallet. */
function acceptQuote() {
  const p = plan({ type: 'insurance_premium', from: walletId(ALICE), to: platformId(), amount: 60000, userIds: [ALICE], sourceKind: 'insurance_premiums', sourceId: 'q1_1', createdBy: ALICE });
  return [
    update('insurance_quotes/q1', { status: 'accepted', acceptedAt: SERVER_TIME, signatureName: 'Alice A', policyId: 'q1', updatedAt: SERVER_TIME }),
    create('insurance_policies/q1', { id: 'q1', userId: ALICE, quoteId: 'q1', productId: 'p1', currency: 'XAF', premium: 60000, frequency: 'annual', installmentAmount: 60000, termsVersion: 1, signatureName: 'Alice A', acceptedAt: SERVER_TIME, autoRenew: false, status: 'pending_activation', createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
    create('insurance_premiums/q1_1', { id: 'q1_1', userId: ALICE, policyId: 'q1', amount: 60000, currency: 'XAF', dueDate: SERVER_TIME, status: 'paid', paidAt: SERVER_TIME, txId: p.txId, reference: p.reference, payment: { method: 'wallet' }, createdAt: SERVER_TIME, updatedAt: SERVER_TIME }),
    ...p.writes,
  ];
}
const POLICIES = {
  'insurance_policies/pol': { id: 'pol', userId: ALICE, quoteId: 'pol', currency: 'XAF', premium: 60000, installmentAmount: 5000, status: 'active' },
  'insurance_premiums/pol_2': { id: 'pol_2', userId: ALICE, policyId: 'pol', amount: 5000, currency: 'XAF', status: 'due', dueDate: new Date() },
  'insurance_policies/pol2': { id: 'pol2', userId: ALICE, currency: 'XAF', premium: 60000, status: 'active', policyNumber: 'P-1', productName: 'Health' },
};

const FINANCING = {
  [settingsOf('financing')]: { currencies: ['XAF'], financingTypes: ['loan'], sectors: ['commerce'], stages: ['startup'], documentTypes: ['business_plan'], minAmount: { XAF: 500000 }, maxAmount: { XAF: 50000000 }, durationsMonths: [12], allowedContentTypes: ['application/pdf'], maxFileBytes: 20971520, regionId: REGION, module: 'financing' },
  'financing_projects/pr1': { id: 'pr1', ownerId: ALICE, name: 'Shop', sector: 'commerce', country: 'CM', city: 'Douala', description: 'A shop', createdAt: new Date(), updatedAt: new Date() },
};
const financingApplication = () => create('financing_applications/a1', { id: 'a1', ownerId: ALICE, projectId: 'pr1', projectName: 'Shop', financingType: 'loan', amount: 1000000, currency: 'XAF', durationMonths: 12, useOfFunds: 'Stock', status: 'draft', reviewerIds: [], createdAt: SERVER_TIME, updatedAt: SERVER_TIME });

const by = (who, writes) => ({ by: who, writes: Array.isArray(writes) ? writes : [writes] });

describe('F36: a service switched off in a region refuses new use', () => {
  beforeEach(setUp);

  it('only enabled == false (the boolean) switches it off; the admin\'s message changes nothing', async () => {
    await seed(ENEO);
    for (const enabled of [true, null, 'false', 0, 'off', {}]) {
      await setSwitch('bills', { enabled, disabledMessage: MESSAGE });
      allowed(await as(ALICE).commit(batchOf(bill())), `enabled: ${JSON.stringify(enabled)}`);
    }
    await setSwitch('bills', { enabled: true, disabledMessage: 'x'.repeat(5000) });
    allowed(await as(ALICE).commit(batchOf(bill())), 'a message of any length, the service on');
    await setSwitch('bills', { enabled: DELETE, disabledMessage: 12 });
    allowed(await as(ALICE).commit(batchOf(bill())), 'a message that is not text, no enabled field');
    await setSwitch('bills', { enabled: false, disabledMessage: DELETE });
    refused(await as(ALICE).commit(batchOf(bill())), 'enabled: false');
  });

  it('wallet: converting, main wallet <-> Finance (F6), moving into a pocket, a new pocket, a website top-up (F14)', async () => {
    await checkSwitch('wallet', 'conversion', fresh(), () => by(as(ALICE), conversion()));
    await checkSwitch('wallet', 'main wallet -> Finance', fresh(moveSeeds), () => by(as(ALICE), move('toFinance', 2000)));
    await checkSwitch('wallet', 'Finance -> main wallet', fresh(moveSeeds), () => by(as(ALICE), move('toMain', 1000)));
    await checkSwitch('wallet', 'into a pocket', fresh(pocketSeeds), () => by(as(ALICE), pocketMove('in', 500)));
    await checkSwitch('wallet', 'a new pocket', fresh(() => pocketSeeds(false)), () => by(as(ALICE), createPocket()));
    await checkSwitch('wallet', 'a website top-up request', fresh(topupSeeds), () => by(as(ALICE), topup()));
  });

  it('kyc: a new verification and new documents; the documents the reviewer asked for, and their submit, go on', async () => {
    await checkSwitch('kyc', 'a new application', fresh(), () => by(as(ALICE), kycApplication()));
    await checkSwitch('kyc', 'a document of a draft', fresh(kycSeed('draft')), () => by(as(ALICE), kycDocument()));
    await seed(kycSeed('additional_info_required'));
    await switchOff('kyc');
    allowed(await as(ALICE).commit(batchOf([kycDocument('back')])), 'a document the reviewer asked for');
    allowed(await as(ALICE).commit(batchOf(kycSubmit())), 'sent again');
  });

  it('transfers: a new transfer, internal or Mobile Money; the sender\'s cancel request goes on', async () => {
    await checkSwitch('transfers', 'an internal transfer', fresh(), () => by(as(ALICE), internalTransfer(ALICE, BOB, 5000)));
    await checkSwitch('transfers', 'a Mobile Money transfer', fresh(), () => by(as(ALICE), mobileMoneyTransfer()));
    await setUp();
    const id = newKey();
    allowed(await as(ALICE).commit(batchOf(mobileMoneyTransfer({ id }))), 'sent while on');
    await switchOff('transfers');
    allowed(await as(ALICE).commit(batchOf([update(`money_transfers/${id}`, { cancelRequested: true, cancelRequestedAt: SERVER_TIME })])), 'the cancel request of a transfer already sent');
  });

  it('transfers off after a gateway took the money: its deposit is kept in the wallet, the transfer refused', async () => {
    await switchOff('transfers');
    const g = gateway('stripe', 'pi_f36t1');
    allowed(await as(ALICE).commit(batchOf(deposit(ALICE, 5050, g, { opId: receiptIdOf(g), purpose: { kind: 'money_transfers', id: 'k' } }))), 'the gateway step');
    refused(await as(ALICE).commit(batchOf(internalTransfer(ALICE, BOB, 5000, { funding: g }))), 'the transfer itself');
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 105050, 'the money is in the sender\'s wallet');
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 50000);
  });

  it('bills: a new bill payment; the gateway step of one goes on', async () => {
    await checkSwitch('bills', 'a bill payment', fresh(ENEO), () => by(as(ALICE), bill()));
    await setUp();
    await switchOff('bills');
    const g = gateway('orange_money', 'OM-f36b');
    allowed(await as(ALICE).commit(batchOf(deposit(ALICE, 5100, g, { opId: receiptIdOf(g), purpose: { kind: 'utility_payment_requests', id: 'b' } }))), 'the gateway step');
  });

  it('cards: a new card and a top-up; taking money off a card and terminating it go on', async () => {
    await checkSwitch('cards', 'a new card', fresh(), () => by(as(ALICE), cardRequest()));
    await checkSwitch('cards', 'a top-up', fresh(CARD), () => by(as(ALICE), cardFund()));
    await setUp();
    await seed(CARD);
    await switchOff('cards');
    allowed(await as(ALICE).commit(batchOf([cardWithdraw()])), 'money back to the wallet');
    allowed(await as(ALICE).commit(batchOf([cardTerminate()])), 'termination');
  });

  it('savings: a new goal and joining one; declining, contributing, withdrawing and inviting go on', async () => {
    await checkSwitch('savings', 'a new goal', fresh(), () => by(as(ALICE), createGoal(ALICE, 'g9', [BOB])));
    await checkSwitch('savings', 'joining a goal', fresh(goalSeeds()), () => by(as(BOB), update('savings_goals/g1', { invitedIds: [], memberIds: union(BOB), updatedAt: SERVER_TIME })));
    await setUp();
    await seed(goalSeeds(10000));
    await switchOff('savings');
    allowed(await as(ALICE).commit(batchOf(contribute(ALICE, 'g1', 7000))), 'a contribution');
    allowed(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'g1', 2000))), 'a withdrawal');
    allowed(await as(ALICE).commit(batchOf([update('savings_goals/g1', { invitedIds: [BOB, CAROL], updatedAt: SERVER_TIME })])), 'the owner invites');
    allowed(await as(BOB).commit(batchOf([update('savings_goals/g1', { invitedIds: [CAROL], updatedAt: SERVER_TIME })])), 'Bob declines');
  });

  it('tontines: creating, restarting (F31), inviting, inviting again after a decline, joining; declining goes on', async () => {
    await checkSwitch('tontines', 'a new tontine', fresh(), () => by(as(ALICE), createTontine(ALICE, 'tc')));
    await checkSwitch('tontines', 'a restart', fresh(restartSeeds), () => by(as(ALICE), restart()));
    await checkSwitch('tontines', 'an invitation', fresh(forming), () => by(as(ALICE), invite(BOB)));
    await checkSwitch('tontines', 'an invitation again', fresh(() => ({ ...forming(), ...invitation(BOB, 'declined') })), () => by(as(ALICE), inviteAgain(BOB)));
    await checkSwitch('tontines', 'joining', fresh(() => ({ ...forming(), ...invitation(BOB) })), () => by(as(BOB), join(BOB)));
    await setUp();
    await seed({ ...forming(), ...invitation(BOB) });
    await switchOff('tontines');
    allowed(await as(BOB).commit(batchOf(decline(BOB))), 'declining');
  });

  it('tontines: a tontine without regionId, or no settings document, adds no refusal to an invitation or a join', async () => {
    await seedRaw(forming());
    await switchOff('tontines');
    allowed(await as(ALICE).commit(batchOf([invite(BOB)])), 'an invitation, no regionId');
    allowed(await as(BOB).commit(batchOf(join(BOB))), 'joining, no regionId');
    await setUp();
    await seed(forming());
    const r = await deleteSettings('tontines');
    assert.ok(r.ok, r.body);
    allowed(await as(ALICE).commit(batchOf([invite(BOB)])), 'an invitation, no settings document');
    allowed(await as(BOB).commit(batchOf(join(BOB))), 'joining, no settings document');
  });

  it('lending: a request (group, Loan Centre with a guarantor), lending in a loan, accepting to be its guarantor; declining goes on', async () => {
    await checkSwitch('lending', 'a group request', fresh(groupSeeds), () => by(as(ALICE), application()));
    await checkSwitch('lending', 'lending from the wallet', fresh(() => ({ ...groupSeeds(), ...loanDoc('funding') })), async () => by(as(BOB), await fund(BOB, 5000)));
    await checkSwitch('lending', 'accepting to be the guarantor', fresh(guarantorPending), () => by(as(CAROL), guarantorAccepts()));
    await setUp();
    await switchOff('lending');
    refused(await as(ALICE).commit(batchOf([application(LOAN_CENTRE)])), 'a Loan Centre request with a guarantor');
    await seed(guarantorPending());
    allowed(await as(CAROL).commit(batchOf([guarantorDeclines()])), 'the guarantor declines');
    await setSwitch('lending', { enabled: true });
    allowed(await as(ALICE).commit(batchOf([application(LOAN_CENTRE)])), 'the Loan Centre request, lending on');
  });

  it('lending off: a funding by a gateway is refused, the money it took is kept in the lender\'s wallet', async () => {
    await seed({ ...groupSeeds(), ...loanDoc('funding') });
    await switchOff('lending');
    const g = gateway('stripe', 'pi_f36l1');
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { funding: g }))), 'lending by a gateway');
    allowed(await as(BOB).commit(batchOf(deposit(BOB, 20000, g, { opId: receiptIdOf(g), purpose: { kind: 'loan_fundings', id: `${L}_${BOB}_1` } }))), 'kept in the wallet');
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 70000);
  });

  it('lending: a loan without regionId, or no settings document, adds no refusal to lending in it or guaranteeing it', async () => {
    await seed(groupSeeds());
    await seedRaw(loanDoc('funding'));
    await switchOff('lending');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 5000))), 'lending, no regionId');
    await setUp();
    await seed({ ...groupSeeds(), ...loanDoc('funding') });
    assert.ok((await deleteSettings('lending')).ok);
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 5000))), 'lending, no settings document');
    await seed(guarantorPending());
    allowed(await as(CAROL).commit(batchOf([guarantorAccepts()])), 'guaranteeing, no settings document');
  });

  it('investments: a new subscription', async () => {
    await checkSwitch('investments', 'a subscription', fresh(FUND), () => by(as(ALICE), subscription()));
  });

  it('insurance: a new quote, a new policy (a quote accepted)', async () => {
    await checkSwitch('insurance', 'a quote', fresh(PRODUCT), () => by(as(ALICE), quoteRequest()));
    await checkSwitch('insurance', 'a quote accepted', fresh({ ...PRODUCT, ...QUOTE }), () => by(as(ALICE), acceptQuote()));
  });

  it('insurance: a quote without regionId, or no settings document, adds no refusal to accepting it', async () => {
    await seed(PRODUCT);
    await seedRaw(QUOTE);
    await switchOff('insurance');
    allowed(await as(ALICE).commit(batchOf(acceptQuote())), 'no regionId');
    await setUp();
    await seed({ ...PRODUCT, ...QUOTE });
    assert.ok((await deleteSettings('insurance')).ok);
    allowed(await as(ALICE).commit(batchOf(acceptQuote())), 'no settings document');
  });

  it('financing: a new application', async () => {
    await checkSwitch('financing', 'an application', fresh(FINANCING), () => by(as(ALICE), financingApplication()));
  });

  it('intelligence: not a rule (the app closes the screens); the investor profile is still written', async () => {
    await switchOff('intelligence');
    allowed(await as(ALICE).commit(batchOf([merge(`investor_profiles/${ALICE}`, { currency: 'XAF', sectors: ['agriculture'], countries: ['CM'], types: ['equity'], minTicket: 1000, maxTicket: 50000, maxRisk: 4, maxHorizonMonths: 24, updatedAt: SERVER_TIME })])));
  });
});

describe('F36: what is already running carries on, every service off', () => {
  beforeEach(setUp);

  it('wallet: withdrawing; moving out of a pocket; receiving a transfer', async () => {
    await seed(pocketSeeds());
    await allOff();
    allowed(await as(ALICE).commit(batchOf(withdrawal(ALICE, 5000))), 'a withdrawal');
    allowed(await as(ALICE).commit(batchOf(pocketMove('out', 2000))), 'out of a pocket');
    refused(await as(ALICE).commit(batchOf(pocketMove('in', 500))), 'into it (control)');
    await setSwitch('transfers', { enabled: true });
    allowed(await as(ALICE).commit(batchOf(internalTransfer(ALICE, BOB, 5000))), 'Bob receives with the wallet service off');
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 55000);
  });

  it('a deposit: "Add money" and the gateway step of any request, the wallet off', async () => {
    await allOff();
    allowed(await as(ALICE).commit(batchOf(deposit(ALICE, 5000, gateway('stripe', 'pi_f36d1')))), 'Add money paid by a gateway');
    for (const [kind, n] of [['money_transfers', 1], ['utility_payment_requests', 2], ['card_funding_requests', 3], ['tontine_contributions', 4], ['loan_fundings', 5]]) {
      const g = gateway('orange_money', `OM-f36-${n}`);
      allowed(await as(ALICE).commit(batchOf(deposit(ALICE, 1000, g, { opId: receiptIdOf(g), purpose: { kind, id: `r${n}` } }))), `the gateway step of ${kind}`);
    }
    assert.equal((await read(`financial_accounts/${walletId(ALICE)}`)).balance, 110000);
  });

  it('a loan: the vote', async () => {
    await seed({ ...groupSeeds(), ...loanDoc('voting') });
    await allOff();
    allowed(await as(BOB).commit(batchOf(vote(BOB))));
  });

  it('a loan funded before: the agreement accepted and paid out, a repayment, a lender collecting', async () => {
    await seed({ ...groupSeeds(), ...loanDoc('funding', { fees: null }) });
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 15000))), 'funded while on');
    allowed(await as(CAROL).commit(batchOf(await fund(CAROL, 5000))), 'the rest');
    await allOff();
    allowed(await as(ALICE).commit(batchOf(await acceptAgreement())), 'the agreement and the pay-out');
    allowed(await as(ALICE).commit(batchOf(await repay(8000))), 'a repayment');
    allowed(await as(BOB).commit(batchOf(await collect(BOB, 4000))), 'Bob collects his share');
  });

  it('F35: the borrower pays the guarantor back', async () => {
    await seed(guarantorPaidSeeds());
    await allOff();
    allowed(await as(ALICE).commit(batchOf(payBack(500))));
    assert.equal((await read(`loan_guarantor_debts/${L9}`)).repaidAmount, 500);
  });

  it('a tontine: the contributions and the payout (money received)', async () => {
    await seed(activeTontine());
    await allOff();
    for (const uid of [ALICE, BOB, CAROL]) allowed(await as(uid).commit(batchOf(await tontineContribution(uid, `${T}_1`))), `${uid}'s contribution`);
    allowed(await as(ALICE).commit(batchOf(await approvePayout(ALICE))), 'the payout to Bob');
    assert.equal((await read(`financial_accounts/${walletId(BOB)}`)).balance, 60000);
  });

  it('a tontine penalty', async () => {
    await seed(penaltySeeds());
    await allOff();
    allowed(await as(CAROL).commit(batchOf(payPenalty())));
    assert.equal((await read(PEN)).status, 'paid');
  });

  it('savings: a contribution and a withdrawal', async () => {
    await seed(goalSeeds(10000));
    await allOff();
    allowed(await as(ALICE).commit(batchOf(contribute(ALICE, 'g1', 3000))), 'a contribution');
    allowed(await as(ALICE).commit(batchOf(soloWithdraw(ALICE, 'g1', 2000))), 'a withdrawal');
  });

  it('a redemption; a card terminated and money taken off it; a claim, a premium paid, a policy cancelled', async () => {
    await seed({ ...FUND, ...CARD, ...POLICIES });
    await allOff();
    allowed(await as(ALICE).commit(batchOf([redemption()])), 'a redemption');
    allowed(await as(ALICE).commit(batchOf([cardWithdraw()])), 'money off the card');
    allowed(await as(ALICE).commit(batchOf([cardTerminate()])), 'the card terminated');
    allowed(await as(ALICE).commit(batchOf([create(`insurance_claims/${newKey()}`, { userId: ALICE, policyId: 'pol2', policyNumber: 'P-1', productName: 'Health', currency: 'XAF', incidentDate: new Date(), description: 'Broken arm', amountClaimed: 30000, documents: [], status: 'submitted', createdAt: SERVER_TIME, updatedAt: SERVER_TIME })])), 'a claim');
    const p = plan({ type: 'insurance_premium', from: walletId(ALICE), to: platformId(), amount: 5000, userIds: [ALICE], sourceKind: 'insurance_premiums', sourceId: 'pol_2', createdBy: ALICE });
    allowed(await as(ALICE).commit(batchOf([update('insurance_premiums/pol_2', { status: 'paid', paidAt: SERVER_TIME, txId: p.txId, reference: p.reference, payment: { method: 'wallet' }, updatedAt: SERVER_TIME }), ...p.writes])), 'a premium due');
    allowed(await as(ALICE).commit(batchOf([update('insurance_policies/pol2', { status: 'cancellation_requested', statusBefore: 'active', cancellationReason: 'Too expensive', cancellationRequestedAt: SERVER_TIME, updatedAt: SERVER_TIME })])), 'a cancellation');
  });
});

describe('F36: the heaviest writes it changes stay under the 1000-expression limit', () => {
  beforeEach(setUp);

  // Signed in more than 5 minutes ago (most customers), under reauthAbove:
  // fReauthOk's second branch; a gateway's funding map: fGatewayOk.
  it('a transfer or a bill paid by a gateway, or a transfer from a pocket, by someone signed in long ago', async () => {
    const g = gateway('stripe', 'pi_f36h1');
    allowed(await stale(ALICE).commit(batchOf(deposit(ALICE, 5050, g, { opId: receiptIdOf(g), purpose: { kind: 'money_transfers', id: 'k' } }))));
    allowed(await stale(ALICE).commit(batchOf(internalTransfer(ALICE, BOB, 5000, { funding: g }))), 'internal, gateway-paid');
    allowed(await stale(ALICE).commit(batchOf(mobileMoneyTransfer({ funding: gateway('stripe', 'pi_f36h2') }))), 'Mobile Money, gateway-paid');
    await seed({ ...ENEO, ...pocketSeeds() });
    allowed(await stale(ALICE).commit(batchOf(bill({ funding: gateway('stripe', 'pi_f36h3') }))), 'a bill, gateway-paid');
    allowed(await stale(ALICE).commit(batchOf(internalTransfer(ALICE, BOB, 500, { account: `pocket_${PKT}`, fundingSource: POCKET_SOURCE }))), 'internal, from a pocket');
  });
});
