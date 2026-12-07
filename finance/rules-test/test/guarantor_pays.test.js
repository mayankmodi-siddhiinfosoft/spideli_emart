// F35 (APP-SPEC-F35-GUARANTOR-PAYS, section 4): the guarantor pays when the
// borrower does not. The admin (Admin SDK, seeded here) takes the late
// instalments from the accepted guarantor's Finance wallet and records them
// (loan_repayments funding 'guarantor' with payerId, guarantorPaidAmount),
// with what the borrower now owes (loan_guarantor_debts/{loanId}), and
// restricts the borrower for loans (source 'guarantor_paid'). The app shows
// it, and the borrower pays the guarantor back in one transaction: the
// posting (guarantor_reimbursement, their wallet -> the guarantor's), the
// debt (repaidAmount, status, updatedAt, lastReimbursementTxId) and, with
// the last of it, the restriction deleted. Each test breaks one thing.

import { describe, it, beforeEach } from 'node:test';
import {
  setUp, seed, as, ALICE, BOB, CAROL, DAVE, MALLORY, plan, batchOf, rawBatchOf, create, update, read, newKey, baseDocs,
  walletId, platformId, walletFields, walletDoc, gateway, SERVER_TIME, inc, dbl, DELETE, WALLET, REGION, admin, Batch, Client,
} from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

/**
 * Refused by the rules for the reason tested, never by the 1000-expression limit.
 * (`denied` below: the emulator's report of a refused loan request, loan update or
 * update of someone else's profile mentions the limit, before F35 too, and so may
 * a 3-line pay-back's; the rule itself answers false.)
 */
function refused(r, what = '') {
  denied(r, what);
  assert.doesNotMatch(String(r.body), /maximum of 1000 expressions/, `refused by the expression limit, not the rule: ${what}`);
}

const L = 'loan9';
const L2 = 'loan8';
const LOAN = `loan_applications/${L}`;
const DEBT = `loan_guarantor_debts/${L}`;
const SCHEDULE = `loan_schedules/${L}`;
// The admin's charge of instalment 1 (1,000 + 100 of penalty) on Carol's wallet.
const CHARGE_TX = 'tx_1764835200000_ADMINCHG1';
const GUARANTOR_PAYMENT = `loan_repayments/${L}_guarantor-${CHARGE_TX}`;
const OWN_REPAYMENT = `loan_repayments/${L}_1764748800000-abcdefabcdef`;
const GUARANTOR = {
  userId: CAROL, status: 'accepted', invitedAt: new Date(), acceptedAt: new Date(), respondedAt: new Date(),
  noteText: 'If Alice does not pay an instalment within 7 days, Spideli takes it from my Finance wallet.', signatureName: 'Carol C',
  signaturePath: `loan_guarantors/${L}/${CAROL}/signature.png`,
};
const FEES = {
  originationPercent: dbl(2), riskBand: 'poor', insurancePremiumPercent: dbl(5), insurerSharePercent: dbl(80),
  lenderCommissionPercent: dbl(10), lateFeePlatformSharePercent: dbl(50),
};

/** users/{uid}.financeRestriction as the admin writes it when the guarantor paid (spec 2.2). */
const restrictionOf = (loanId = L, extra = {}) => ({
  status: 'restricted', scopes: ['loans'], source: 'guarantor_paid', loanId, reason: 'Your guarantor paid a late instalment for you.', since: new Date(), by: 'system', ...extra,
});

/** A debt as the admin's job writes it: Alice owes Carol what Carol paid for loan9. */
const debtDoc = (loanId = L, extra = {}) => ({
  id: loanId, loanId, borrowerId: ALICE, guarantorId: CAROL, regionId: REGION, currency: 'XAF', amount: 1100, repaidAmount: 0, status: 'owed',
  lastTxId: CHARGE_TX, lastChargedAt: new Date(), createdAt: new Date(), updatedAt: new Date(), ...extra,
});

/**
 * What the admin wrote when it took instalment 1 from Carol (spec 2.2): Alice's Loan
 * Centre loan, guaranteed by Carol (accepted), funded by Bob; the posting, Carol's
 * payment, Alice's own earlier repayment, the schedule, the debt, the restriction.
 * [restriction]: null = none, else what replaces the guarantor_paid one.
 */
function seedCharged({ debt = {}, restriction, guarantor = {}, loan = {} } = {}) {
  const alice = { ...baseDocs()[`users/${ALICE}`] };
  const r = restriction === undefined ? restrictionOf() : restriction;
  if (r !== null) alice.financeRestriction = r;
  return seed({
    [LOAN]: {
      id: L, borrowerId: ALICE, visibility: 'public', groupId: '', groupName: 'Loan Centre', eligibleVoterIds: [], anonymous: true, interestPercent: dbl(0),
      guarantor: { ...GUARANTOR, ...guarantor }, status: 'active', currency: 'XAF', amount: 20000, fundedAmount: 20000, outstandingAmount: 19500,
      repaidAmount: 1100, guarantorPaidAmount: 1100, durationMonths: 3, repaymentFrequency: 'monthly', purpose: 'business', description: '',
      lenderIds: [BOB], votes: { yes: 0, no: 0 }, documents: [], fees: FEES, createdAt: new Date(), updatedAt: new Date(), ...loan,
    },
    [`financial_accounts/loan_${L}`]: { id: `loan_${L}`, kind: 'loan', refId: L, currency: 'XAF', balance: 1100, normalSide: 'credit', status: 'active', lastTxId: CHARGE_TX },
    [SCHEDULE]: {
      loanId: L, borrowerId: ALICE, currency: 'XAF', createdAt: new Date(), updatedAt: new Date(),
      installments: [
        { number: 1, amount: 6867, penalty: 100, paidAmount: 1100, status: 'overdue' },
        { number: 2, amount: 6867, status: 'upcoming' },
        { number: 3, amount: 6866, status: 'upcoming' },
      ],
    },
    [`ledger_transactions/${CHARGE_TX}`]: {
      id: CHARGE_TX, type: 'loan_repayment', status: 'posted', reference: 'SPF-261204-ADMIN1', currency: 'XAF',
      lines: [{ accountId: walletId(CAROL), direction: 'debit', amount: 1100 }, { accountId: `loan_${L}`, direction: 'credit', amount: 1100 }],
      userIds: [CAROL, ALICE], accountIds: [walletId(CAROL), `loan_${L}`], source: { kind: 'loan_guarantor_debts', id: L }, funding: 'wallet',
      description: 'Guarantor payment of a late loan instalment', createdBy: 'system', createdAt: new Date(),
    },
    [GUARANTOR_PAYMENT]: {
      id: `${L}_guarantor-${CHARGE_TX}`, loanId: L, borrowerId: ALICE, payerId: CAROL, amount: 1100, currency: 'XAF', status: 'succeeded',
      funding: 'guarantor', reference: 'SPF-261204-ADMIN1', txId: CHARGE_TX, requestKey: `guarantor-${CHARGE_TX}`, createdAt: new Date(),
    },
    [OWN_REPAYMENT]: {
      id: `${L}_1764748800000-abcdefabcdef`, loanId: L, borrowerId: ALICE, amount: 500, currency: 'XAF', status: 'succeeded', funding: 'wallet',
      reference: 'SPF-261203-OWN001', txId: 'tx_1764748800000_OWNREPAY1', requestKey: '1764748800000-abcdefabcdef', createdAt: new Date(),
    },
    [DEBT]: debtDoc(L, debt),
    [`users/${ALICE}`]: alice,
  });
}

/**
 * The app's pay-back (spec 3.2), one transaction: the posting Alice's wallet ->
 * the guarantor's wallet (FinanceLedger.plan), the debt and, with the last of it
 * (or [lift]), the restriction deleted. Each option breaks one thing. The
 * returned writes carry the posting's id (txId).
 */
async function payBack(amount, o = {}) {
  const debtId = o.debtId ?? L;
  const d = await read(`loan_guarantor_debts/${debtId}`);
  const uid = o.uid ?? ALICE;
  const cur = o.currency ?? d.currency;
  const g = o.toUser ?? d.guarantorId;
  const to = o.to ?? walletId(g, cur);
  const funding = o.funding ?? WALLET;
  const p = plan({
    type: o.type ?? 'guarantor_reimbursement', currency: cur, from: o.from ?? (funding.method === 'wallet' ? walletId(uid, cur) : platformId(cur)), to, amount,
    fee: o.fee ?? 0, newAccounts: o.newWallet ? { [to]: walletFields(g, cur) } : {}, userIds: o.userIds ?? [uid, g],
    sourceKind: o.sourceKind ?? 'loan_guarantor_debts', sourceId: o.sourceId ?? debtId, createdBy: uid, funding, description: 'Guarantor reimbursement',
  });
  const repaid = (d.repaidAmount ?? 0) + amount;
  const full = repaid >= d.amount;
  const debt = { repaidAmount: o.inc ? inc(amount) : repaid, status: full ? 'repaid' : 'owed', updatedAt: SERVER_TIME, lastReimbursementTxId: p.txId, ...(o.debt ?? {}) };
  const writes = [
    ...p.writes,
    ...(o.noDebt ? [] : [update(`loan_guarantor_debts/${o.debtWritten ?? debtId}`, debt)]),
    ...((o.lift ?? full) ? [update(`users/${uid}`, { financeRestriction: DELETE })] : []),
  ];
  writes.txId = p.txId;
  return writes;
}

const lift = (uid = ALICE, data = { financeRestriction: DELETE }) => batchOf([update(`users/${uid}`, data)]);
const balance = async (id) => (await read(`financial_accounts/${id}`)).balance;

/** A Loan Centre request as the app writes it (LoanPlans.apply). */
function application(uid, extra = {}) {
  const id = newKey();
  return create(`loan_applications/${id}`, {
    id, borrowerId: uid, visibility: 'public', groupId: '', groupName: 'Loan Centre', eligibleVoterIds: [], status: 'submitted', currency: 'XAF', amount: 20000,
    fundedAmount: 0, outstandingAmount: 0, repaidAmount: 0, durationMonths: 3, repaymentFrequency: 'monthly', purpose: 'business', description: 'Stock',
    lenderIds: [], votes: { yes: 0, no: 0 }, documents: [], fees: FEES, createdAt: SERVER_TIME, updatedAt: SERVER_TIME, ...extra,
  });
}

/** The borrower's own repayment (LoanPlans.repay); [loan] / [record] break it. */
async function repay(amount, { loan: loanExtra = {}, record = {} } = {}) {
  const loan = await read(LOAN);
  const key = newKey();
  const id = `${L}_${key}`;
  const p = plan({ type: 'loan_repayment', from: walletId(ALICE), to: `loan_${L}`, amount, userIds: [ALICE], sourceKind: 'loan_repayments', sourceId: id, createdBy: ALICE, description: 'Loan repayment' });
  return [
    ...p.writes,
    create(`loan_repayments/${id}`, { id, loanId: L, borrowerId: ALICE, amount, currency: 'XAF', status: 'succeeded', funding: 'wallet', reference: p.reference, txId: p.txId, requestKey: key, createdAt: SERVER_TIME, ...record }),
    update(LOAN, { outstandingAmount: loan.outstandingAmount - amount, repaidAmount: loan.repaidAmount + amount, updatedAt: SERVER_TIME, ...loanExtra }),
  ];
}

describe('F35: the guarantor pays when the borrower does not', () => {
  beforeEach(async () => {
    await setUp();
    await seedCharged();
  });

  it('the borrower pays the guarantor back in part, then the rest; the last payment lifts the restriction in the same transaction', async () => {
    const part = await payBack(500);
    allowed(await as(ALICE).commit(batchOf(part)), '500 of 1,100');
    let d = await read(DEBT);
    assert.equal(d.repaidAmount, 500);
    assert.equal(d.status, 'owed');
    assert.equal(d.lastReimbursementTxId, part.txId);
    assert.ok((await read(`users/${ALICE}`)).financeRestriction, 'still restricted while 600 is owed');
    assert.equal(await balance(walletId(CAROL)), 50500);
    assert.equal(await balance(walletId(ALICE)), 99500);

    const rest = await payBack(600, { inc: true });
    allowed(await as(ALICE).commit(batchOf(rest)), 'the last 600 (FieldValue.increment), the restriction deleted with it');
    d = await read(DEBT);
    assert.equal(d.repaidAmount, 1100);
    assert.equal(d.status, 'repaid');
    assert.equal((await read(`users/${ALICE}`)).financeRestriction, undefined, 'the restriction is gone');
    assert.equal(await balance(walletId(CAROL)), 51100);
    assert.equal(await balance(walletId(ALICE)), 98900);

    // Both see the pay-back in their wallet history; nobody else does.
    allowed(await as(ALICE).get(`ledger_transactions/${rest.txId}`));
    allowed(await as(CAROL).get(`ledger_transactions/${rest.txId}`));
    denied(await as(MALLORY).get(`ledger_transactions/${rest.txId}`));
  });

  it('the whole debt at once; the restriction may also be deleted afterwards, once the debt is repaid', async () => {
    allowed(await as(ALICE).commit(batchOf(await payBack(1100, { lift: false }))), 'paid, the restriction kept for now');
    assert.equal((await read(DEBT)).status, 'repaid');
    allowed(await as(ALICE).commit(lift()), 'deleted in its own write, the debt being repaid');
    assert.equal((await read(`users/${ALICE}`)).financeRestriction, undefined);
  });

  it('a new loan stays refused while restricted; allowed again once the guarantor is paid back', async () => {
    denied(await as(ALICE).commit(batchOf([application(ALICE)])), 'restricted for loans (guarantor_paid)');
    allowed(await as(ALICE).commit(batchOf(await payBack(1100))));
    allowed(await as(ALICE).commit(batchOf([application(ALICE)])), 'the restriction lifted');
  });

  it('the guarantor\'s wallet in the debt\'s currency is opened by the first pay-back', async () => {
    await admin.commit(new Batch().delete(`financial_accounts/${walletId(CAROL)}`));
    refused(await as(ALICE).commit(batchOf(await payBack(500, { newWallet: true, toUser: BOB, to: walletId(CAROL) }))), 'opened in someone else\'s name');
    allowed(await as(ALICE).commit(batchOf(await payBack(500, { newWallet: true }))));
    const w = await read(`financial_accounts/${walletId(CAROL)}`);
    assert.equal(w.userId, CAROL);
    assert.equal(w.balance, 500);
  });

  it('a borrower restricted by the admin for everything still pays back, and that restriction stays', async () => {
    await seed({ [`users/${ALICE}`]: { ...baseDocs()[`users/${ALICE}`], financeRestriction: { status: 'restricted', scopes: ['all'], reason: 'fraud', since: new Date(), by: 'admin:7' } } });
    refused(await as(ALICE).commit(batchOf(await payBack(1100))), 'paid back and the admin\'s restriction deleted with it');
    allowed(await as(ALICE).commit(batchOf(await payBack(1100, { lift: false }))), 'paid back');
    refused(await as(ALICE).commit(lift()), 'the admin\'s restriction (no source), the debt repaid');
  });

  it('never above what is owed, never nothing, never once repaid; the admin may re-open it', async () => {
    refused(await as(ALICE).commit(batchOf(await payBack(1101))), '1,101 of 1,100');
    refused(await as(ALICE).commit(batchOf(await payBack(1101, { debt: { repaidAmount: 1100 } }))), 'a posting above the debt, the debt counting 1,100');
    refused(await as(ALICE).commit(batchOf(await payBack(0, { lift: false }))), 'nothing');
    allowed(await as(ALICE).commit(batchOf(await payBack(500))));
    refused(await as(ALICE).commit(batchOf(await payBack(601))), '601 of the 600 left');
    allowed(await as(ALICE).commit(batchOf(await payBack(600))));
    refused(await as(ALICE).commit(batchOf(await payBack(100, { lift: false, debt: { repaidAmount: 1100, status: 'repaid' } }))), 'a repaid debt');
    // The admin's job charged Carol again (amount 2,200, owed): Alice pays the rest.
    await seed({ [DEBT]: debtDoc(L, { amount: 2200, repaidAmount: 1100, status: 'owed' }), [`users/${ALICE}`]: { ...baseDocs()[`users/${ALICE}`], financeRestriction: restrictionOf() } });
    allowed(await as(ALICE).commit(batchOf(await payBack(1100))), 'the second charge, paid back');
    assert.equal((await read(DEBT)).status, 'repaid');
  });

  it('the debt\'s status follows repaidAmount: "repaid" exactly when it reaches amount; updatedAt is now', async () => {
    refused(await as(ALICE).commit(batchOf(await payBack(500, { debt: { status: 'repaid' } }))), 'a part marked repaid');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { debt: { status: 'repaid' }, lift: true }))), 'a part marked repaid, the restriction deleted with it');
    refused(await as(ALICE).commit(batchOf(await payBack(1100, { debt: { status: 'owed' }, lift: false }))), 'all of it left owed');
    refused(await as(ALICE).commit(batchOf(await payBack(1100, { debt: { status: 'paid' }, lift: false }))), 'another status');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { debt: { updatedAt: new Date() } }))), 'updatedAt from the phone');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { debt: { repaidAmount: dbl(500) } }))), 'repaidAmount as a double');
    allowed(await as(ALICE).commit(batchOf(await payBack(500))));
  });

  it('repaidAmount moves only with its own posting, by exactly its amount, and nothing else of the debt changes', async () => {
    refused(await as(ALICE).commit(batchOf([update(DEBT, { repaidAmount: 1100, status: 'repaid', updatedAt: SERVER_TIME })])), 'repaidAmount without a posting');
    refused(await as(ALICE).commit(batchOf([update(DEBT, { repaidAmount: 1100, status: 'repaid', updatedAt: SERVER_TIME, lastReimbursementTxId: CHARGE_TX })])), 'naming an older posting');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { debt: { repaidAmount: 600 } }))), '600 counted for a posting of 500');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { debt: { repaidAmount: 400 } }))), '400 counted for a posting of 500');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { noDebt: true }))), 'a posting without its debt');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { debt: { lastReimbursementTxId: CHARGE_TX } }))), 'the debt naming another posting');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { debt: { amount: 500 } }))), 'the amount owed lowered');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { debt: { guarantorId: BOB } }))), 'another guarantor');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { debt: { lastTxId: 'tx_1764835200001_ADMINCHG2' } }))), 'the admin\'s lastTxId');
    allowed(await as(ALICE).commit(batchOf(await payBack(500))));
  });

  it('only the borrower pays, from their own wallet, to the debt\'s guarantor only, in both their names', async () => {
    refused(await as(BOB).commit(batchOf(await payBack(500, { uid: BOB }))), 'a lender pays the borrower\'s debt');
    refused(await as(DAVE).commit(batchOf(await payBack(500, { uid: DAVE }))), 'a stranger');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { from: walletId(BOB) }))), 'from someone else\'s wallet');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { toUser: BOB }))), 'to another person\'s wallet');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { to: walletId(BOB), userIds: [ALICE, CAROL] }))), 'to another wallet, in the guarantor\'s name');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { to: platformId(), userIds: [ALICE, CAROL] }))), 'to the platform');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { userIds: [CAROL, ALICE] }))), 'userIds in another order');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { userIds: [ALICE] }))), 'without the guarantor');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { userIds: [ALICE, CAROL, BOB] }))), 'a third user');
    // The posting's rule answers false (2 lines only) and so does the debt's;
    // a 3-line posting is the costliest refusal: the admin wildcard evaluated
    // after it may pass the 1000-expression limit (as F23's 3-line penalty).
    denied(await as(ALICE).commit(batchOf(await payBack(500, { fee: 50 }))), 'a fee line (two lines only)');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { funding: gateway() }))), 'a gateway payment straight to the guarantor');
    allowed(await as(ALICE).commit(batchOf(await payBack(500))));
  });

  it('the posting names its debt, in its currency, and is a guarantor_reimbursement: no other type moves money this way', async () => {
    await seed({
      [`loan_guarantor_debts/${L2}`]: debtDoc(L2, { guarantorId: DAVE, amount: 3000 }),
      [`financial_accounts/${walletId(ALICE, 'EUR')}`]: walletDoc(ALICE, 'EUR', 10000),
      [`financial_accounts/${walletId(CAROL, 'EUR')}`]: walletDoc(CAROL, 'EUR', 0),
    });
    refused(await as(ALICE).commit(batchOf(await payBack(500, { sourceKind: 'money_transfers' }))), 'another source kind');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { sourceId: L2 }))), 'naming the other debt, updating this one');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { debtId: L2, debtWritten: L, toUser: DAVE }))), 'paying Dave, counted on Carol\'s debt');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { currency: 'EUR' }))), 'in another currency');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { type: 'transfer' }))), 'a transfer');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { type: 'tontine_penalty' }))), 'a tontine penalty');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { type: 'loan_repayment' }))), 'a loan repayment');
    allowed(await as(ALICE).commit(batchOf(await payBack(500, { debtId: L2 }))), 'the other debt, to its own guarantor');
    allowed(await as(ALICE).commit(batchOf(await payBack(500))), 'this one');
  });

  it('the guarantor never changes the debt; no client creates or deletes one', async () => {
    refused(await as(CAROL).commit(batchOf([update(DEBT, { status: 'repaid', updatedAt: SERVER_TIME })])), 'the guarantor forgives it');
    refused(await as(CAROL).commit(batchOf([update(DEBT, { amount: 5000, updatedAt: SERVER_TIME })])), 'the guarantor raises it');
    refused(await as(CAROL).commit(batchOf([update(DEBT, { repaidAmount: 1100, status: 'repaid', updatedAt: SERVER_TIME })])), 'the guarantor marks it paid');
    refused(await as(ALICE).commit(batchOf([update(DEBT, { status: 'repaid', updatedAt: SERVER_TIME })])), 'the borrower marks it repaid');
    refused(await as(ALICE).commit(batchOf([create(`loan_guarantor_debts/${L2}`, debtDoc(L2, { status: 'repaid', repaidAmount: 1100 }))])), 'the borrower creates one');
    refused(await as(CAROL).commit(batchOf([create(`loan_guarantor_debts/${L2}`, debtDoc(L2, { amount: 5000 }))])), 'the guarantor creates one');
    refused(await as(ALICE).commit(batchOf([create(DEBT, debtDoc(L, { repaidAmount: 1100, status: 'repaid' }))])), 'the borrower writes it whole');
    refused(await as(ALICE).commit(rawBatchOf([{ path: DEBT, op: 'delete' }])), 'the borrower deletes it');
    refused(await as(CAROL).commit(rawBatchOf([{ path: DEBT, op: 'delete' }])), 'the guarantor deletes it');
    allowed(await as(ALICE).commit(batchOf(await payBack(1100))));
    refused(await as(ALICE).commit(rawBatchOf([{ path: DEBT, op: 'delete' }])), 'deleted once repaid');
  });

  it('what the guarantor paid is the admin\'s: guarantorPaidAmount, a guarantor payment, taking money from the guarantor', async () => {
    denied(await as(ALICE).commit(batchOf([update(LOAN, { guarantorPaidAmount: 0, updatedAt: SERVER_TIME })])), 'the borrower clears it');
    denied(await as(CAROL).commit(batchOf([update(LOAN, { guarantorPaidAmount: 5000, updatedAt: SERVER_TIME })])), 'the guarantor raises it');
    denied(await as(BOB).commit(batchOf([update(LOAN, { guarantorPaidAmount: 0, updatedAt: SERVER_TIME })])), 'a lender');
    denied(await as(ALICE).commit(batchOf(await repay(1000, { loan: { guarantorPaidAmount: 0 } }))), 'with a repayment');
    denied(await as(DAVE).commit(batchOf([application(DAVE, { guarantorPaidAmount: 0 })])), 'set on a new request');
    allowed(await as(DAVE).commit(batchOf([application(DAVE)])), 'the same request without it');
    // A client never records a guarantor payment (funding 'guarantor', payerId).
    denied(await as(ALICE).commit(batchOf(await repay(1000, { record: { funding: 'guarantor' } }))), 'funding guarantor');
    denied(await as(ALICE).commit(batchOf(await repay(1000, { record: { funding: 'guarantor', payerId: CAROL } }))), 'funding guarantor, Carol paying');
    denied(await as(ALICE).commit(batchOf(await repay(1000, { record: { payerId: ALICE } }))), 'any payerId (the app writes none)');
    // Nor takes money from the guarantor: the admin's charge, written by a client.
    const charge = (uid) => {
      const p = plan({ type: 'loan_repayment', from: walletId(CAROL), to: `loan_${L}`, amount: 1000, userIds: [CAROL, ALICE], sourceKind: 'loan_guarantor_debts', sourceId: L, createdBy: uid, description: 'Guarantor payment of a late loan instalment' });
      const id = `${L}_guarantor-${p.txId}`;
      return batchOf([
        ...p.writes,
        create(`loan_repayments/${id}`, { id, loanId: L, borrowerId: ALICE, payerId: CAROL, amount: 1000, currency: 'XAF', status: 'succeeded', funding: 'guarantor', reference: p.reference, txId: p.txId, requestKey: `guarantor-${p.txId}`, createdAt: SERVER_TIME }),
        update(LOAN, { outstandingAmount: 18500, repaidAmount: 2100, guarantorPaidAmount: 2100, updatedAt: SERVER_TIME }),
        update(DEBT, { amount: 2100, lastTxId: p.txId, lastChargedAt: SERVER_TIME, updatedAt: SERVER_TIME }),
      ]);
    };
    denied(await as(CAROL).commit(await charge(CAROL)), 'the guarantor\'s charge, by the guarantor');
    denied(await as(ALICE).commit(await charge(ALICE)), 'the guarantor\'s charge, by the borrower');
    allowed(await as(ALICE).commit(batchOf(await repay(1000))), 'the borrower\'s own repayment still works');
  });

  it('the restriction: only the guarantor_paid one, only deleted, only once the debt it names is repaid, only by its account', async () => {
    refused(await as(ALICE).commit(lift()), 'the debt still owed');
    refused(await as(ALICE).commit(batchOf(await payBack(500, { lift: true }))), 'with a part of it');
    allowed(await as(ALICE).commit(batchOf(await payBack(1100, { lift: false }))));
    denied(await as(BOB).commit(lift(ALICE)), 'someone else deletes it');
    refused(await as(ALICE).commit(lift(ALICE, { 'financeRestriction.scopes': [] })), 'changed, not deleted');
    refused(await as(ALICE).commit(lift(ALICE, { financeRestriction: null })), 'set to null');
    refused(await as(ALICE).commit(lift(ALICE, { 'financeRestriction.source': 'admin' })), 'its source changed');
    refused(await as(ALICE).commit(lift(ALICE, { financeRestriction: DELETE, kycLevel: 'full' })), 'with a KYC level');
    allowed(await as(ALICE).commit(lift(ALICE, { financeRestriction: DELETE, financeNotificationPrefs: { push: { loans: true } } })), 'with the account\'s own fields');
    // The exception opens no sign-up: a new account never carries a restriction.
    denied(await new Client('newbie').commit(batchOf([create('users/newbie', { role: 'customer', active: true, wallet_amount: 0, financeRestriction: restrictionOf() })])), 'a sign-up with a guarantor_paid restriction');
  });

  it('the restriction: another source, or a debt that is not the borrower\'s or does not exist, stays', async () => {
    const restrict = (r) => seed({ [`users/${ALICE}`]: { ...baseDocs()[`users/${ALICE}`], financeRestriction: r } });
    await seed({ [`loan_guarantor_debts/${L2}`]: debtDoc(L2, { borrowerId: BOB, repaidAmount: 1100, status: 'repaid' }) });
    allowed(await as(ALICE).commit(batchOf(await payBack(1100, { lift: false }))));
    for (const [what, r] of [
      ['an admin restriction', { status: 'restricted', scopes: ['loans'], reason: 'insolvency', since: new Date() }],
      ['another source, naming the repaid debt', restrictionOf(L, { source: 'admin' })],
      ['someone else\'s repaid debt', restrictionOf(L2)],
      ['a debt that does not exist', restrictionOf('nope')],
      ['no loanId', (({ loanId, ...rest }) => rest)(restrictionOf())],
    ]) {
      await restrict(r);
      refused(await as(ALICE).commit(lift()), what);
    }
    await restrict(restrictionOf());
    allowed(await as(ALICE).commit(lift()), 'the guarantor_paid one, its debt repaid');
  });

  it('limit: the rules see the one debt the restriction names (the app checks the others; the admin\'s job restores the restriction)', async () => {
    await seed({ [`loan_guarantor_debts/${L2}`]: debtDoc(L2, { guarantorId: DAVE, amount: 3000 }) });
    allowed(await as(ALICE).commit(batchOf(await payBack(1100))), 'deleted while loan8\'s debt to Dave is still owed');
  });

  it('reads: the debt by its borrower and its guarantor only', async () => {
    allowed(await as(ALICE).get(DEBT), 'the borrower');
    allowed(await as(CAROL).get(DEBT), 'the guarantor');
    denied(await as(BOB).get(DEBT), 'a lender');
    denied(await as(MALLORY).get(DEBT), 'a stranger');
    assert.equal((await as(MALLORY).get('loan_guarantor_debts/none')).status, 404, 'a missing debt reads as missing');
    const mine = await as(ALICE).query('loan_guarantor_debts', { where: [['borrowerId', '==', ALICE]] });
    allowed(mine, 'the borrower lists their debts');
    assert.equal(mine.docs.length, 1);
    const owed = await as(CAROL).query('loan_guarantor_debts', { where: [['guarantorId', '==', CAROL]] });
    allowed(owed, 'the guarantor lists what is owed to them');
    assert.equal(owed.docs.length, 1);
    denied(await as(MALLORY).query('loan_guarantor_debts', { where: [['borrowerId', '==', ALICE]] }), 'a stranger lists the borrower\'s');
    denied(await as(MALLORY).query('loan_guarantor_debts', { where: [['guarantorId', '==', CAROL]] }), 'a stranger lists the guarantor\'s');
    denied(await as(MALLORY).query('loan_guarantor_debts', {}), 'an unfiltered list');
  });

  it('reads: the accepted guarantor gets the schedule and their own payments, nothing else; the borrower and lenders as before', async () => {
    allowed(await as(CAROL).get(SCHEDULE), 'the guarantor');
    allowed(await as(ALICE).get(SCHEDULE), 'the borrower');
    allowed(await as(BOB).get(SCHEDULE), 'a lender');
    denied(await as(MALLORY).get(SCHEDULE), 'a stranger');
    denied(await as(DAVE).get(SCHEDULE), 'another member');

    allowed(await as(CAROL).get(GUARANTOR_PAYMENT), 'the guarantor, their payment');
    const paid = await as(CAROL).query('loan_repayments', { where: [['loanId', '==', L], ['funding', '==', 'guarantor'], ['payerId', '==', CAROL]] });
    allowed(paid, 'the guarantor lists their payments on the loan');
    assert.equal(paid.docs.length, 1);
    denied(await as(CAROL).get(OWN_REPAYMENT), 'the borrower\'s own repayment');
    denied(await as(CAROL).query('loan_repayments', { where: [['loanId', '==', L]] }), 'every repayment of the loan');
    denied(await as(CAROL).query('loan_repayments', { where: [['loanId', '==', L], ['funding', '==', 'guarantor']] }), 'every guarantor payment of the loan');
    denied(await as(CAROL).query('loan_repayments', { where: [['funding', '==', 'guarantor'], ['payerId', '==', CAROL]] }), 'without the loan (the rule reads it)');
    denied(await as(MALLORY).get(GUARANTOR_PAYMENT), 'a stranger');
    denied(await as(MALLORY).query('loan_repayments', { where: [['loanId', '==', L], ['funding', '==', 'guarantor'], ['payerId', '==', MALLORY]] }), 'a stranger naming themself');

    allowed(await as(ALICE).get(GUARANTOR_PAYMENT), 'the borrower: "Paid by your guarantor"');
    const all = await as(ALICE).query('loan_repayments', { where: [['loanId', '==', L]] });
    allowed(all, 'the borrower lists every repayment');
    assert.equal(all.docs.length, 2);
    allowed(await as(BOB).query('loan_repayments', { where: [['loanId', '==', L]] }), 'a lender');

    // The charge is in both wallet histories (ledger_transactions with their uid).
    allowed(await as(CAROL).get(`ledger_transactions/${CHARGE_TX}`));
    allowed(await as(ALICE).get(`ledger_transactions/${CHARGE_TX}`));
    denied(await as(MALLORY).get(`ledger_transactions/${CHARGE_TX}`));
  });

  it('reads: a guarantor who did not accept, or no longer guarantees the loan, reads neither', async () => {
    for (const guarantor of [{ status: 'invited' }, { status: 'declined' }, { userId: DAVE }]) {
      await seedCharged({ guarantor });
      denied(await as(CAROL).get(SCHEDULE), JSON.stringify(guarantor));
      denied(await as(CAROL).get(GUARANTOR_PAYMENT), JSON.stringify(guarantor));
      denied(await as(CAROL).query('loan_repayments', { where: [['loanId', '==', L], ['funding', '==', 'guarantor'], ['payerId', '==', CAROL]] }), JSON.stringify(guarantor));
    }
  });
});
