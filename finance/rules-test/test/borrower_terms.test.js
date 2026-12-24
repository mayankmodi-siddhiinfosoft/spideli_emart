// F38 (APP-SPEC-F38-BORROWER-LOAN-TERMS, section 4): the borrower chooses the
// loan's terms where the region allows it (finance_settings/{regionId}_lending
// .borrowerTerms: enabled, minInterestPercent, maxInterestPercent,
// maxInstallments, maxMonths, minDaysBetween): a rate a year in the region's
// range, 1 to maxInstallments installments, and the last one's date
// (finalRepaymentDate, the end of the chosen day) at most maxMonths months
// after the request and at least installmentCount x minDaysBetween days.
// The request (allowed inside the limits, every limit refused, other requests
// as before and without the fields), the terms never changed by a client
// afterwards (the borrower, a voter, a lender, the guarantor), the agreement
// of such a loan (its rate, 'custom', its count, the total bounded by the time
// to the last date), the schedule of the pay-out (its count) and the offer
// copy (the loan's terms). F73 (APP-SPEC-F73-LOAN-DURATION-AND-INTEREST-TYPE
// section 4, client point 73): interestType, how the rate is charged
// ('per_duration': a year over the loan's days, as before; missing or
// anything but 'one_time' means it, as the app reads it;
// 'one_time': once on the amount, only where borrowerTerms.interestTypes
// lists it) at a rate within that type's limits (minOneTimePercent /
// maxOneTimePercent for one_time), and durationChoice (one of
// borrowerTerms.durationMonths, the last date then within that many months
// and durationMonths that many, or 'custom'). A yearly rate in a once-only
// region, a day on the calendar with durationsOnly and a listed duration
// beyond maxMonths are the app's checks, not the rules' (the heaviest
// request is near the 1000-expression limit). On the
// request, its copy and (interestType) its agreement only, never changed
// afterwards; a one-time agreement at most principal + ceil(principal x
// rate / 100) + 1 an installment. A loan of the 22 Dec 2026 test builds
// (interestMode only) is read as its interestMode said.

import { describe, it, beforeEach } from 'node:test';
import { readFileSync } from 'node:fs';
import {
  setUp, as, ALICE, BOB, CAROL, MALLORY, plan, batchOf, create, update, merge, patch, without, read, newKey, walletId, platformId, poolFields, walletDoc,
  gateway, SERVER_TIME, inc, union, WALLET, seed, baseDocs, later, day, dbl, DELETE, REGION, RULES_FILE,
} from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

// The emulator's answer to a refused batch evaluates every rule of its writes,
// and there loan_applications' update rule and the admin wildcard (after a
// request refused near the limit, its create too) run out of expressions
// whatever refused the batch (services_on_off.test.js). Any other limit
// message is a write over the limit, not a refusal by the rule.
const RULE_LINES = readFileSync(RULES_FILE, 'utf8').split('\n');
const lineOf = (text) => RULE_LINES.findLastIndex((l) => l.includes(text)) + 1;
const LIMIT = 'Unable to evaluate the expression as the maximum of 1000 expressions to evaluate has been reached\\.';
const NOT_THE_REFUSAL = new RegExp(
  `${LIMIT} for 'update' @ L${lineOf('fLoanUpdateOk(loanId);')}\\b|${LIMIT} for '(create|update)' @ L${lineOf('allow read, write: if isAdmin();')}\\b`, 'g');

/** Refused by the rules, never by the 1000-expression limit. */
function refused(r, what = '') {
  denied(r, what);
  assert.doesNotMatch(String(r.body).replace(NOT_THE_REFUSAL, ''), /maximum of 1000 expressions/, `refused by the expression limit, not the rule: ${what}`);
}

const G = 'grp';
const L = 'loan1';
const app = `loan_applications/${L}`;
const offer = `loan_offers/${L}`;
const LENDING = `finance_settings/${REGION}_lending`;
// Spec section 5's test region: 2 % to 15 % a year, at most 6 installments,
// the last within 9 months, 10 days apart.
const TERMS = { enabled: true, minInterestPercent: 2, maxInterestPercent: 15, maxInstallments: 6, maxMonths: 9, minDaysBetween: 10 };
// F73 section 5's region: durations of 1, 3, 6 and 12 months (12 is beyond
// maxMonths 9) or a day on the calendar, both types, once from 1 % to 25 %.
const T73 = { ...TERMS, durationMonths: [1, 3, 6, 12], interestTypes: ['per_duration', 'one_time'], minOneTimePercent: 1, maxOneTimePercent: 25 };
const FEES = {
  originationPercent: dbl(2), riskBand: 'poor', insurancePremiumPercent: dbl(5), insurerSharePercent: dbl(80),
  lenderCommissionPercent: dbl(10), lateFeePlatformSharePercent: dbl(50),
};
const H = 3600 * 1000;
const at = (ms) => new Date(Date.now() + ms);

/** The end of the day [days] from today, phone time: what the app writes as finalRepaymentDate. */
function endOfDay(days) {
  const d = new Date(Date.now() + days * day);
  d.setHours(23, 59, 59, 999);
  return d;
}
/** The end of the day [months] months from today, phone time: the finalRepaymentDate of a listed duration (F73). */
function endOfMonths(months) {
  const d = new Date();
  d.setMonth(d.getMonth() + months);
  d.setHours(23, 59, 59, 999);
  return d;
}
/** The months from now to [date], rounded up, at least 1 (durationMonths). */
function monthsTo(date) {
  for (let m = 1; ; m++) {
    const t = new Date();
    t.setMonth(t.getMonth() + m);
    if (t >= date) return m;
  }
}
/** The borrower's terms as LoanPlans.apply writes them: [rate] % a year, [n] installments, the last on [last]. */
function own({ rate = 8, n = 3, last = endOfDay(90), months } = {}) {
  return { termsChosenByBorrower: true, interestPercent: dbl(rate), installmentCount: n, finalRepaymentDate: last, repaymentFrequency: 'custom', durationMonths: months ?? monthsTo(last) };
}

/** The region's lending settings as the admin writes them (rules bypassed): [terms] as borrowerTerms (null: none), [extra] beside. */
async function setTerms(terms, extra = {}) {
  const lending = { ...baseDocs()[LENDING], ...extra };
  if (terms) lending.borrowerTerms = terms;
  await seed({ [LENDING]: lending });
}

// ---- the request ----

const CENTRE = { visibility: 'public', groupId: '', groupName: 'Loan Centre', eligibleVoterIds: [], guarantor: { userId: CAROL, status: 'invited' }, status: 'guarantor_pending' };
/** A request as LoanPlans.apply writes it (a group's, the region's terms); [extra] on top, undefined removes a field. */
function application(extra = {}, id = newKey()) {
  const data = {
    id, borrowerId: ALICE, groupId: G, groupName: 'Group', visibility: 'group', anonymous: true, interestPercent: dbl(0), scoreBand: 'fair', status: 'submitted', currency: 'XAF', amount: 20000,
    fundedAmount: 0, outstandingAmount: 0, repaidAmount: 0, durationMonths: 3, repaymentFrequency: 'monthly', purpose: 'business', description: 'Stock', eligibleVoterIds: [BOB, CAROL],
    lenderIds: [], votes: { yes: 0, no: 0 }, documents: [], fees: FEES, createdAt: SERVER_TIME, updatedAt: SERVER_TIME, ...extra,
  };
  for (const k of Object.keys(data)) if (data[k] === undefined) delete data[k];
  return create(`loan_applications/${id}`, data);
}
const apply = (extra) => as(ALICE).commit(batchOf([application(extra)]));

// ---- the loan, as stored ----

/** Alice's group loan L in [status] with the borrower's [terms] (null: the region's terms). */
function seedLoan(status, extra = {}, terms = own()) {
  const data = {
    id: L, borrowerId: ALICE, groupId: G, groupName: 'Group', visibility: 'group', anonymous: true, scoreBand: 'fair', status, currency: 'XAF', amount: 20000,
    fundedAmount: 0, outstandingAmount: 0, repaidAmount: 0, purpose: 'business', description: '', eligibleVoterIds: [BOB, CAROL], lenderIds: [],
    votes: { yes: 0, no: 0 }, votingEndsAt: later(day), documents: [], fees: FEES, createdAt: new Date(), updatedAt: new Date(),
    ...(terms ?? { interestPercent: dbl(0), durationMonths: 3, repaymentFrequency: 'monthly' }), ...extra,
  };
  for (const k of Object.keys(data)) if (data[k] === undefined) delete data[k];
  return seed({ [app]: data });
}
const CENTRE_LOAN = { visibility: 'public', groupId: '', groupName: 'Loan Centre', eligibleVoterIds: [], votingEndsAt: null,
  guarantor: { userId: CAROL, status: 'accepted', noteText: 'I agree', signatureName: 'Carol C', signaturePath: `loan_guarantors/${L}/${CAROL}/signature.png` } };

// ---- the agreement (LoanPlans.agreement, the last funder) ----

/** The days the app spreads the loan over from now: to its last date, at least n x minDaysBetween. */
const daysOf = (loan, md = 10) => Math.max(Math.ceil((loan.finalRepaymentDate.getTime() - Date.now()) / day), loan.installmentCount * md);
/** Flat interest at [rate] (the loan's) over [days]. */
const flatTotal = (loan, days, rate = loan.interestPercent) => loan.amount + Math.round((loan.amount * rate * days) / 36500);
/** The rules' bound computed at time [t]: flat at the loan's rate over max(last date - t, n x md days) + 1 day, + n minor units. */
function bound(loan, { t = Date.now(), md = 10 } = {}) {
  const span = Math.max(loan.finalRepaymentDate.getTime() - t, loan.installmentCount * md * day);
  return loan.amount + Math.ceil((loan.amount * loan.interestPercent * (span + day)) / 3153600000000) + loan.installmentCount;
}
/** The agreement of [loan] with the borrower's terms: [total] over [n] installments; [fields] on top. */
function ownAgreement(loan, { total = flatTotal(loan, daysOf(loan)), n = loan.installmentCount, ...fields } = {}) {
  const each = Math.floor(total / n);
  const data = {
    loanId: L, borrowerId: ALICE, version: 1, principal: loan.amount, currency: 'XAF', interestMethod: 'flat', annualInterestPercent: dbl(loan.interestPercent), fee: 400,
    totalRepayable: total, latePenaltyPercent: dbl(5), durationMonths: loan.durationMonths, repaymentFrequency: 'custom', terms: '',
    installments: Array.from({ length: n }, (_, i) => ({ number: i + 1, amount: i < n - 1 ? each : total - each * (n - 1) })),
    createdAt: SERVER_TIME, acceptedAt: null, ...fields,
  };
  for (const k of Object.keys(data)) if (data[k] === undefined) delete data[k];
  return create(`loan_agreements/${L}`, data);
}
/** The agreement of a loan with the region's terms (12 % flat, 3 months, monthly), as loans.test.js. */
const regionAgreement = (loan, fields = {}) => create(`loan_agreements/${L}`, {
  loanId: L, borrowerId: ALICE, version: 1, principal: 20000, currency: 'XAF', interestMethod: 'flat', annualInterestPercent: dbl(12), fee: 400,
  totalRepayable: 20600, latePenaltyPercent: dbl(5), durationMonths: 3, repaymentFrequency: 'monthly', terms: '',
  installments: [{ number: 1, amount: 6867 }, { number: 2, amount: 6867 }, { number: 3, amount: 6866 }], createdAt: SERVER_TIME, acceptedAt: null, ...fields,
});

/** LoanPlans.fund: [uid] lends [amount] (wallet, or [funding]); the last funder adds [agreement] (built from the loan). */
async function fund(uid, amount, { funding = WALLET, agreement = (l) => ownAgreement(l) } = {}) {
  const loan = await read(app);
  const id = `${L}_${uid}_1`;
  const last = loan.fundedAmount + amount >= loan.amount;
  const p = plan({
    type: 'loan_funding', from: funding.method === 'wallet' ? walletId(uid) : platformId(), to: `loan_${L}`, amount,
    newAccounts: loan.fundedAmount > 0 ? {} : { [`loan_${L}`]: poolFields('loan', L, 'XAF') }, userIds: [uid], sourceKind: 'loan_fundings', sourceId: id, createdBy: uid, funding,
  });
  return [
    ...p.writes,
    create(`loan_fundings/${id}`, { id, loanId: L, lenderId: uid, borrowerId: ALICE, amount, currency: 'XAF', status: 'succeeded', funding: funding.method === 'wallet' ? 'wallet' : 'gateway', reference: p.reference, txId: p.txId, requestKey: newKey(), collected: 0, createdAt: SERVER_TIME }),
    update(app, { fundedAmount: loan.fundedAmount + amount, lenderIds: union(uid), ...(last ? { status: 'agreement_pending', fundedAt: SERVER_TIME } : {}), updatedAt: SERVER_TIME }),
    ...(last ? [agreement(loan)] : []),
  ];
}

// ---- the pay-out with the schedule (LoanPlans.accept, a loan with fees) ----

/** The pay-out (20000, Poor: 18600 to Alice) and its schedule of [lines] installments (the agreement's count), from now to the last date. */
async function accept({ lines } = {}) {
  const loan = await read(app);
  const ag = await read(`loan_agreements/${L}`);
  const n = lines ?? ag.installments.length;
  const last = loan.finalRepaymentDate ? loan.finalRepaymentDate.getTime() : Date.now() + 90 * day;
  const p = plan({ type: 'loan_disbursement', from: `loan_${L}`, to: walletId(ALICE), amount: 18600, userIds: [ALICE], sourceKind: 'loan_disbursements', sourceId: L, createdBy: ALICE, description: 'Loan pay-out' });
  return [
    ...p.writes,
    create(`loan_disbursements/${L}`, { id: L, loanId: L, borrowerId: ALICE, amount: 18600, fee: 0, originationFee: 400, insurancePremium: 1000, insurerShare: 800, brokerage: 200, retained: 1400, currency: 'XAF', status: 'succeeded', reference: p.reference, txId: p.txId, paidAt: SERVER_TIME }),
    update(`loan_agreements/${L}`, { acceptedAt: SERVER_TIME }),
    update(app, { status: 'active', acceptedAt: SERVER_TIME, agreementVersion: 1, disbursedAt: SERVER_TIME, outstandingAmount: ag.totalRepayable, repaidAmount: 0, updatedAt: SERVER_TIME }),
    create(`loan_schedules/${L}`, {
      loanId: L, borrowerId: ALICE, currency: 'XAF', createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
      installments: Array.from({ length: n }, (_, k) => {
        const amount = ag.installments[Math.min(k, ag.installments.length - 1)].amount;
        return { number: k + 1, dueDate: new Date(Date.now() + ((last - Date.now()) * (k + 1)) / n), amount, principal: 0, interest: 0, penalty: 0, amountDue: amount, paidAmount: 0, status: 'upcoming' };
      }),
    }),
  ];
}

/** The borrower repays [amount] from the wallet. */
async function repay(amount) {
  const loan = await read(app);
  const key = newKey();
  const id = `${L}_${key}`;
  const p = plan({ type: 'loan_repayment', from: walletId(ALICE), to: `loan_${L}`, amount, userIds: [ALICE], sourceKind: 'loan_repayments', sourceId: id, createdBy: ALICE });
  return [
    ...p.writes,
    create(`loan_repayments/${id}`, { id, loanId: L, borrowerId: ALICE, amount, currency: 'XAF', status: 'succeeded', funding: 'wallet', reference: p.reference, txId: p.txId, requestKey: key, createdAt: SERVER_TIME }),
    update(app, { outstandingAmount: loan.outstandingAmount - amount, repaidAmount: loan.repaidAmount + amount, updatedAt: SERVER_TIME }),
  ];
}

// ---- the offer copy (LoanPlans.offerCopy, merged) ----

/** The copy of the loan as it now is: with the borrower's terms when it has them; [extra] on top, undefined removes a field. */
async function copyOf(extra = {}) {
  const l = await read(app);
  const data = {
    loanId: L, groupId: l.groupId, visibility: l.visibility, regionId: REGION, amount: l.amount, currency: 'XAF', durationMonths: l.durationMonths, repaymentFrequency: l.repaymentFrequency,
    interestPercent: dbl(l.interestPercent ?? 0), purpose: 'business', scoreBand: 'fair', status: l.status, fundedAmount: l.fundedAmount, votes: l.votes,
    votingEndsAt: l.votingEndsAt ?? null, createdAt: l.createdAt, updatedAt: SERVER_TIME,
    // F73: the app's copy carries the loan's interestType (from a 22 Dec 2026 loan's interestMode; 'per_duration' when it has
    // neither) and its durationChoice when it has one.
    ...(l.termsChosenByBorrower ? {
      termsChosenByBorrower: true, installmentCount: l.installmentCount, finalRepaymentDate: l.finalRepaymentDate,
      interestType: l.interestType ?? (l.interestMode === 'one_time' ? 'one_time' : 'per_duration'),
      ...(l.durationChoice !== undefined ? { durationChoice: l.durationChoice } : {}),
    } : {}),
    ...extra,
  };
  for (const k of Object.keys(data)) if (data[k] === undefined) delete data[k];
  return data;
}
const sync = async (uid, extra) => as(uid).commit(batchOf([merge(offer, await copyOf(extra))]));

/** A fresh database: the base documents, Alice's group, Mallory's wallet, the region's [terms] (null: none). */
async function reset(terms = TERMS) {
  await setUp();
  await seed({
    [`tontines/${G}`]: { id: G, name: 'Group', currency: 'XAF', contributionAmount: 5000, status: 'active', adminIds: [ALICE], memberIds: [ALICE, BOB, CAROL], membersLimit: 10, currentCycle: 1, createdBy: ALICE, createdAt: new Date() },
    [`financial_accounts/${walletId(MALLORY)}`]: walletDoc(MALLORY, 'XAF', 50000),
  });
  await setTerms(terms);
}

// A test that funds the loan again starts from reset(): the agreement, the
// funding and the loan's account of the earlier funding would make the next
// one's creates updates.
describe('F38: the borrower chooses the loan\'s terms', () => {
  beforeEach(() => reset());

  // ---- the request ----

  it('a request with the borrower\'s terms inside the region\'s limits: to the group, to the Loan Centre, in one go, the limits themselves', async () => {
    const id = newKey();
    allowed(await as(ALICE).commit(batchOf([application(own(), id)])), '8 %, 3 installments, the last in 90 days');
    const l = await read(`loan_applications/${id}`);
    assert.deepEqual([l.termsChosenByBorrower, l.interestPercent, l.installmentCount, l.repaymentFrequency], [true, 8, 3, 'custom']);
    assert.ok(l.finalRepaymentDate instanceof Date);
    allowed(await apply({ ...CENTRE, ...own() }), 'the Loan Centre, with a guarantor');
    allowed(await apply(own({ n: 1, last: endOfDay(10) })), 'in one go, 10 days ahead');
    allowed(await apply(own({ rate: 2 })), 'the lowest rate');
    allowed(await apply(own({ rate: 15 })), 'the highest rate');
    allowed(await apply({ ...own(), interestPercent: 15 }), 'the rate written as a whole number');
    allowed(await apply(own({ rate: 7.25 })), 'a rate with decimals');
    allowed(await apply(own({ n: 6, last: endOfDay(60) })), 'the most installments, 6 x 10 days');
    const latest = new Date();
    latest.setMonth(latest.getMonth() + 9);
    latest.setHours(23, 59, 59, 999);
    allowed(await apply(own({ last: latest })), 'the last day the app offers: today + 9 months, end of the day');
    allowed(await apply(own({ last: at(280 * day - H) })), 'just inside 9 x 31 days + 1 day');
    allowed(await apply(own({ last: at(29 * day + H) })), 'just inside 3 x 10 days - 1 day');
    allowed(await apply(own({ months: 10, last: endOfDay(250) })), 'durationMonths maxMonths + 1');
  });

  it('the heaviest request: a group\'s, with a guarantor, a credit score and a restriction elsewhere, under the expression limit', async () => {
    await seed({ [`credit_scores/${ALICE}`]: { userId: ALICE, score: 600 } });
    const fair = { ...FEES, riskBand: 'fair', insurancePremiumPercent: dbl(4) };
    const heavy = { guarantor: { userId: CAROL, status: 'invited' }, status: 'guarantor_pending', fees: fair };
    allowed(await apply({ ...heavy, ...own({ n: 6, last: endOfDay(200) }) }), 'the borrower\'s terms');
    // F73: a listed duration, charged once, in a region offering both (the most the rules read).
    await setTerms(T73);
    const listedOnce = { ...own({ n: 6, last: endOfMonths(6), months: 6 }), interestType: 'one_time', interestPercent: dbl(20), durationChoice: 6 };
    allowed(await apply({ ...heavy, ...listedOnce }), 'the borrower\'s terms, 6 months listed, 20 % once (F73)');
    allowed(await apply({ ...heavy, ...own({ n: 6, last: endOfDay(200) }), interestType: 'per_duration', durationChoice: 'custom' }), 'a custom date, a year (F73)');
    allowed(await apply(heavy), 'the region\'s terms');
    refused(await apply({ ...heavy, ...own({ rate: 16 }) }), 'above the highest rate');
    // Restricted for tontines only: fRestricted('loans') reads every part of it.
    const alice = baseDocs()[`users/${ALICE}`];
    await seed({ [`users/${ALICE}`]: { ...alice, financeRestriction: { status: 'restricted', reason: 'late', since: new Date(), scopes: ['tontines'] } } });
    allowed(await apply({ ...heavy, ...own({ n: 6, last: endOfDay(200) }) }), 'restricted for tontines: the borrower\'s terms');
    allowed(await apply({ ...heavy, ...listedOnce }), 'restricted for tontines: 6 months listed, 20 % once (F73)');
    allowed(await apply(heavy), 'restricted for tontines: the region\'s terms');
    await seed({ [`users/${ALICE}`]: { ...alice, financeRestriction: { status: 'restricted', reason: 'late', since: new Date(), scopes: ['tontines', 'loans'] } } });
    refused(await apply({ ...heavy, ...own({ n: 6, last: endOfDay(200) }) }), 'restricted for loans too');
  });

  it('refused when the region does not offer it: the setting off, missing or without a highest rate; lending off (F36)', async () => {
    await setTerms({ ...TERMS, enabled: false });
    refused(await apply(own()), 'switched off');
    allowed(await apply(), 'the region\'s terms, setting off');
    await setTerms(null);
    refused(await apply(own()), 'no borrowerTerms');
    await setTerms({ ...TERMS, enabled: undefined });
    refused(await apply(own()), 'enabled missing');
    await setTerms({ ...TERMS, enabled: 'true' });
    refused(await apply(own()), 'enabled as text');
    const { maxInterestPercent, ...noMax } = TERMS;
    await setTerms(noMax);
    refused(await apply(own()), 'no highest rate');
    await setTerms({ ...TERMS, maxInterestPercent: '15' });
    refused(await apply(own()), 'the highest rate as text');
    await setTerms(TERMS, { enabled: false });
    refused(await apply(own()), 'lending switched off in the region (F36)');
    await setTerms(TERMS, { durationsMonths: [], repaymentFrequencies: [] });
    allowed(await apply(own()), 'a region without durations or frequencies');
    refused(await apply(), 'there, the region\'s terms');
  });

  it('refused: a rate below or above the region\'s, not a number, missing', async () => {
    refused(await apply(own({ rate: 1.99 })), 'below 2 %');
    refused(await apply(own({ rate: 15.01 })), 'above 15 %');
    refused(await apply(own({ rate: 20 })), '20 % (spec 5.2)');
    refused(await apply(own({ rate: -1 })), 'negative');
    refused(await apply({ ...own(), interestPercent: '8' }), 'text');
    refused(await apply({ ...own(), interestPercent: null }), 'null');
    refused(await apply({ ...own(), interestPercent: undefined }), 'missing');
  });

  it('refused: 0 installments, more than the region\'s most, not a whole number, missing', async () => {
    refused(await apply(own({ n: 0 })), '0');
    refused(await apply(own({ n: 7, last: endOfDay(120) })), '7 of 6 (spec 5.2)');
    refused(await apply({ ...own(), installmentCount: 2.5 }), '2.5');
    refused(await apply({ ...own(), installmentCount: dbl(3) }), '3 written as a double');
    refused(await apply({ ...own(), installmentCount: '3' }), 'text');
    refused(await apply({ ...own(), installmentCount: undefined }), 'missing');
  });

  it('refused: the last date too late, too early for the installments, past, not a date, missing', async () => {
    refused(await apply(own({ last: at(280 * day + H) })), 'beyond 9 x 31 days + 1 day');
    refused(await apply(own({ last: endOfDay(400), months: 10 })), 'in 400 days');
    refused(await apply(own({ last: at(29 * day - H) })), 'under 3 x 10 days - 1 day');
    refused(await apply(own({ last: endOfDay(28) })), 'the day before the first one the app offers');
    allowed(await apply(own({ n: 6, last: at(59 * day + H) })), '6 installments: 6 x 10 days - 1 day');
    refused(await apply(own({ n: 6, last: at(59 * day - H) })), '6 installments: under 6 x 10 days - 1 day');
    refused(await apply(own({ last: at(-day) })), 'yesterday');
    refused(await apply({ ...own(), finalRepaymentDate: endOfDay(90).toISOString() }), 'a date as text');
    refused(await apply({ ...own(), finalRepaymentDate: endOfDay(90).getTime() }), 'a date as a number');
    refused(await apply({ ...own(), finalRepaymentDate: undefined }), 'missing');
  });

  it('refused: a frequency other than custom; durationMonths outside 1 to maxMonths + 1', async () => {
    refused(await apply({ ...own(), repaymentFrequency: 'monthly' }), 'monthly (offered by the region)');
    refused(await apply({ ...own(), repaymentFrequency: undefined }), 'no frequency');
    refused(await apply(own({ months: 0 })), '0 months');
    refused(await apply(own({ months: 11, last: endOfDay(250) })), '11 months (maxMonths 9 + 2)');
    refused(await apply(own({ months: dbl(4) })), 'a double');
    refused(await apply({ ...own(), durationMonths: undefined }), 'missing');
  });

  it('a request with the region\'s terms: as before, and never one of the three fields', async () => {
    allowed(await apply(), 'the region\'s durations and frequencies, the setting on');
    refused(await apply({ installmentCount: 3 }), 'a count');
    refused(await apply({ finalRepaymentDate: endOfDay(90) }), 'a last date');
    refused(await apply({ termsChosenByBorrower: false }), 'termsChosenByBorrower false');
    refused(await apply({ termsChosenByBorrower: null }), 'termsChosenByBorrower null');
    refused(await apply({ ...own(), termsChosenByBorrower: undefined }), 'the terms without termsChosenByBorrower');
    refused(await apply({ ...own(), termsChosenByBorrower: 'true' }), 'termsChosenByBorrower as text');
    refused(await apply({ repaymentFrequency: 'custom' }), '\'custom\' without the terms');
    refused(await apply({ durationMonths: 4 }), 'a duration the region does not offer');
  });

  it('the region\'s defaults: lowest rate 0, 12 installments, 12 months, 7 days apart', async () => {
    await setTerms({ enabled: true, maxInterestPercent: 10 });
    allowed(await apply(own({ rate: 0 })), '0 %');
    refused(await apply(own({ rate: 10.5 })), 'above 10 %');
    allowed(await apply(own({ n: 12, last: at(83 * day + H) })), '12 installments, 12 x 7 days - 1 day');
    refused(await apply(own({ n: 12, last: at(83 * day - H) })), '12 installments, under 12 x 7 days - 1 day');
    refused(await apply(own({ n: 13, last: endOfDay(200) })), 'a 13th installment');
    allowed(await apply(own({ n: 1, last: at(373 * day - H) })), 'just inside 12 x 31 days + 1 day');
    refused(await apply(own({ n: 1, last: at(373 * day + H) })), 'beyond 12 x 31 days + 1 day');
    allowed(await apply(own({ n: 1, last: endOfDay(300), months: 13 })), 'durationMonths 13');
    refused(await apply(own({ n: 1, last: endOfDay(300), months: 14 })), 'durationMonths 14');
  });

  // ---- never changed afterwards (spec section 4) ----

  // Each field of the terms changed or removed by a client, in an allowed write or alone.
  const TAMPER = [
    ['termsChosenByBorrower', () => false], ['termsChosenByBorrower', () => DELETE],
    ['installmentCount', () => 2], ['installmentCount', () => 4], ['installmentCount', () => DELETE],
    ['finalRepaymentDate', () => endOfDay(150)], ['finalRepaymentDate', () => DELETE],
    ['interestPercent', () => dbl(5)], ['interestPercent', () => dbl(14)], ['interestPercent', () => DELETE],
    // F73: how the rate is charged and the duration picked (the loan has neither: a year, a day on the calendar).
    ['interestType', () => 'one_time'], ['interestType', () => 'per_duration'], ['durationChoice', () => 3], ['durationChoice', () => 'custom'],
  ];
  async function termsLocked(who, writes, label) {
    for (const [k, v] of TAMPER) {
      const value = v();
      const how = `${k} ${value === DELETE ? 'removed' : 'changed'}`;
      refused(await as(who).commit(batchOf(patch(writes, app, (d) => ({ ...d, [k]: value })))), `${label}, with ${how}`);
      refused(await as(who).commit(batchOf([update(app, { [k]: value, updatedAt: SERVER_TIME })])), `${label.split(':')[0]}: ${how} alone`);
    }
    const before = await read(app);
    allowed(await as(who).commit(batchOf(writes)), `${label}, the terms untouched`);
    const after = await read(app);
    assert.deepEqual(
      ['termsChosenByBorrower', 'installmentCount', 'finalRepaymentDate', 'interestPercent', 'interestType', 'durationChoice'].map((k) => String(after[k])),
      ['termsChosenByBorrower', 'installmentCount', 'finalRepaymentDate', 'interestPercent', 'interestType', 'durationChoice'].map((k) => String(before[k])),
    );
  }

  it('no client changes the terms after the request: the borrower', async () => {
    await seedLoan('submitted');
    await termsLocked(ALICE, [update(app, { documents: union({ name: 'Bill', storagePath: `loan_documents/${ALICE}/${L}/bill.pdf` }), updatedAt: SERVER_TIME })], 'the borrower: a document');
    await seedLoan('voting');
    await termsLocked(ALICE, [update(app, { status: 'cancelled', cancelledAt: SERVER_TIME, updatedAt: SERVER_TIME })], 'the borrower: a cancel');
    // Active: funded, paid out, then a repayment.
    await seedLoan('funding');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000))));
    allowed(await as(ALICE).commit(batchOf(await accept())));
    await termsLocked(ALICE, await repay(5000), 'the borrower: a repayment');
  });

  it('no client changes the terms after the request: a voter, a lender, the guarantor', async () => {
    await seedLoan('voting');
    await termsLocked(BOB, [
      create(`loan_votes/${L}_${BOB}`, { loanId: L, voterId: BOB, approve: true, comment: '', at: SERVER_TIME }),
      update(app, { 'votes.yes': inc(1), updatedAt: SERVER_TIME }),
    ], 'a voter: a vote');
    await seedLoan('voting', { votingEndsAt: new Date(Date.now() - 1000), votes: { yes: 2, no: 0 } });
    await termsLocked(BOB, [update(app, { status: 'funding', votingClosedAt: SERVER_TIME, updatedAt: SERVER_TIME })], 'a voter: the vote closed');
    await seedLoan('funding');
    await termsLocked(BOB, await fund(BOB, 5000), 'a lender: a funding');
    await reset();
    await seedLoan('funding');
    await termsLocked(CAROL, await fund(CAROL, 20000), 'a lender: the last funding with the agreement');
    await seedLoan('guarantor_pending', { guarantor: { userId: CAROL, status: 'invited' } });
    await termsLocked(CAROL, [update(app, {
      'guarantor.status': 'accepted', 'guarantor.acceptedAt': SERVER_TIME, 'guarantor.respondedAt': SERVER_TIME,
      'guarantor.noteText': 'I, Carol C, agree to be the guarantor of the loan of 20 000 XAF requested by Alice A on Spideli Finance.',
      'guarantor.signatureName': 'Carol C', 'guarantor.signaturePath': `loan_guarantors/${L}/${CAROL}/signature.png`, status: 'submitted', updatedAt: SERVER_TIME,
    })], 'the guarantor: accepts');
    // A stranger, and the terms added to a loan with the region's terms.
    await seedLoan('voting');
    refused(await as(MALLORY).commit(batchOf([update(app, { installmentCount: 2, updatedAt: SERVER_TIME })])), 'a stranger');
    await seedLoan('submitted', {}, null);
    refused(await as(ALICE).commit(batchOf([update(app, { ...own(), updatedAt: SERVER_TIME })])), 'the borrower turns a loan into one with her terms');
  });

  // ---- the agreement (the last funder) ----

  it('the agreement of a loan with the borrower\'s terms: its rate, custom, its count, the total bounded by the time to its last date', async () => {
    await seedLoan('funding');
    const loan = await read(app);
    const last = (agreement) => fund(BOB, 20000, { agreement });
    // The app's flat total over the days to the last date (8 %, 90-odd days: about 400).
    assert.ok(flatTotal(loan, daysOf(loan)) - 20000 >= 390);
    refused(await as(BOB).commit(batchOf(await last((l) => ownAgreement(l, { annualInterestPercent: dbl(12), total: flatTotal(l, daysOf(l), 12) })))), 'the region\'s rate (12 %), not the loan\'s');
    refused(await as(BOB).commit(batchOf(await last((l) => ownAgreement(l, { total: flatTotal(l, daysOf(l), 12) })))), 'interest at 12 % stated as 8 %');
    refused(await as(BOB).commit(batchOf(await last((l) => ownAgreement(l, { total: bound(l) + 1 })))), 'one above the bound');
    refused(await as(BOB).commit(batchOf(await last((l) => ownAgreement(l, { n: 2 })))), '2 installments of 3');
    refused(await as(BOB).commit(batchOf(await last((l) => ownAgreement(l, { n: 4 })))), '4 installments of 3');
    refused(await as(BOB).commit(batchOf(await last((l) => ownAgreement(l, { repaymentFrequency: 'monthly' })))), 'monthly');
    refused(await as(BOB).commit(batchOf(await last((l) => ownAgreement(l, { repaymentFrequency: undefined })))), 'no frequency');
    refused(await as(BOB).commit(batchOf(await last((l) => ownAgreement(l, { interestMethod: 'declining' })))), 'another method than the region\'s');
    refused(await as(BOB).commit(batchOf(await last((l) => ownAgreement(l, { durationMonths: l.durationMonths + 1 })))), 'another duration than the loan\'s');
    refused(await as(BOB).commit(batchOf(await last((l) => ownAgreement(l, { total: 19999 })))), 'below the principal');
    refused(await as(BOB).commit(batchOf(without(await last((l) => ownAgreement(l)), `loan_agreements/${L}`))), 'funded without the agreement');
    allowed(await as(BOB).commit(batchOf(await last((l) => ownAgreement(l, { total: bound(l, { t: Date.now() + 60000 }) })))), 'the bound itself');
    const ag = await read(`loan_agreements/${L}`);
    assert.deepEqual([ag.annualInterestPercent, ag.repaymentFrequency, ag.installments.length], [8, 'custom', 3]);
  });

  it('the agreement: the app\'s flat total, a declining one, in one go, the Loan Centre by a gateway', async () => {
    await seedLoan('funding');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000))), 'flat over the days to the last date');
    await reset();
    await seedLoan('funding');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => ownAgreement(l, { total: 20000 + 200 }) }))), 'less (a declining balance)');
    await reset();
    await seedLoan('funding', {}, own({ n: 1, last: endOfDay(30) }));
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000))), 'in one go');
    await reset();
    await seedLoan('funding', CENTRE_LOAN, own({ rate: 15, n: 6, last: endOfDay(250) }));
    refused(await as(CAROL).commit(batchOf(await fund(CAROL, 20000))), 'the guarantor');
    allowed(await as(MALLORY).commit(batchOf(await fund(MALLORY, 20000, { funding: gateway('stripe', 'pi_f38a1'), agreement: (l) => ownAgreement(l, { total: bound(l, { t: Date.now() + 60000 }) }) }))), 'the Loan Centre, by a gateway, at the bound');
  });

  it('the agreement when the funding took long: the dates spaced minDaysBetween from now, the last moved later', async () => {
    // The last date 20 days ahead, 3 installments 10 days apart: 30 days from now (+ 1): 20000 x 8 % x 31 / 365 = 135.9 -> 136, + 3.
    await seedLoan('funding', {}, own({ last: at(20 * day) }));
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => ownAgreement(l, { total: 20140 }) }))), 'one above interest over 30 + 1 days');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => ownAgreement(l, { total: 20139 }) }))), 'interest over 30 + 1 days');
    // The last date already passed.
    await reset();
    await seedLoan('funding', {}, own({ last: at(-5 * day) }));
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => ownAgreement(l, { total: 20140 }) }))), 'passed: one above');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => ownAgreement(l, { total: 20139 }) }))), 'passed: interest over 30 + 1 days');
    // The region now asks 20 days apart: 60 + 1 days, 20000 x 8 % x 61 / 365 = 267.4 -> 268, + 3.
    await reset({ ...TERMS, minDaysBetween: 20 });
    await seedLoan('funding', {}, own({ last: at(20 * day) }));
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => ownAgreement(l, { total: 20272 }) }))), '20 days apart: one above');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => ownAgreement(l, { total: 20271 }) }))), '20 days apart');
  });

  it('the agreement of a loan with the borrower\'s terms after the region switched them off or removed them; a loan with the region\'s terms as before', async () => {
    await setTerms({ ...TERMS, enabled: false });
    await seedLoan('funding');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000))), 'the setting off: the loan carries on');
    await reset(null);
    await seedLoan('funding');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000))), 'no setting: 7 days apart (the default)');
    await reset();
    // A loan with the region's terms and a rate of its own on the request: the region's rate, the bound by months.
    await seedLoan('funding', { interestPercent: dbl(8) }, null);
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => regionAgreement(l, { annualInterestPercent: dbl(8), totalRepayable: 20400 }) }))), 'the request\'s rate');
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => regionAgreement(l, { repaymentFrequency: 'custom' }) }))), '\'custom\' on a monthly loan');
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => regionAgreement(l, { totalRepayable: 20804 }) }))), 'above the months\' bound (12 % x 4 / 12 + 3 = 803)');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => regionAgreement(l, { totalRepayable: 20803 }) }))), 'the months\' bound');
  });

  // ---- the schedule (the pay-out) ----

  it('the schedule of a loan with the borrower\'s terms has its installmentCount lines; others as before', async () => {
    await seedLoan('funding');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000))));
    refused(await as(ALICE).commit(batchOf(await accept({ lines: 2 }))), '2 lines of 3');
    refused(await as(ALICE).commit(batchOf(await accept({ lines: 4 }))), '4 lines of 3');
    allowed(await as(ALICE).commit(batchOf(await accept())), '3 lines');
    const s = await read(`loan_schedules/${L}`);
    assert.equal(s.installments.length, 3);
    assert.equal((await read(app)).status, 'active');
    // In one go.
    await reset();
    await seedLoan('funding', {}, own({ n: 1, last: endOfDay(30) }));
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000))));
    refused(await as(ALICE).commit(batchOf(await accept({ lines: 3 }))), '3 lines of 1');
    allowed(await as(ALICE).commit(batchOf(await accept())), '1 line');
    // A loan with the region's terms: the size is not tied to it.
    await reset();
    await seedLoan('funding', {}, null);
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: regionAgreement }))));
    allowed(await as(ALICE).commit(batchOf(await accept({ lines: 2 }))), 'the region\'s terms: 2 lines');
  });

  // ---- the offer copy ----

  it('the copy carries the borrower\'s terms, as the loan\'s: the request, a vote, a funding', async () => {
    await seedLoan('voting');
    refused(await sync(BOB, { installmentCount: 4 }), 'another count');
    refused(await sync(BOB, { finalRepaymentDate: endOfDay(120) }), 'another last date');
    refused(await sync(BOB, { termsChosenByBorrower: false }), 'termsChosenByBorrower false');
    refused(await sync(BOB, { interestPercent: dbl(12) }), 'another rate');
    refused(await sync(BOB, { termsChosenByBorrower: undefined, installmentCount: undefined, finalRepaymentDate: undefined, interestType: undefined }), 'without them');
    refused(await sync(MALLORY), 'not part of the loan');
    allowed(await sync(BOB), 'a voter');
    const c = await read(offer);
    assert.deepEqual([c.termsChosenByBorrower, c.installmentCount, c.interestPercent, c.repaymentFrequency], [true, 3, 8, 'custom']);
    assert.equal(c.finalRepaymentDate.getTime(), (await read(app)).finalRepaymentDate.getTime());
    assert.equal('borrowerId' in c, false);
    allowed(await sync(BOB, { votes: { yes: 1, no: 0 } }), 'merged again, the terms unchanged');
    refused(await as(BOB).commit(batchOf([update(offer, { installmentCount: 2, updatedAt: SERVER_TIME })])), 'the count changed later');
    refused(await as(ALICE).commit(batchOf([update(offer, { interestPercent: dbl(15), updatedAt: SERVER_TIME })])), 'the rate changed later, by the borrower');
    refused(await as(BOB).commit(batchOf([update(offer, { finalRepaymentDate: DELETE, updatedAt: SERVER_TIME })])), 'the last date removed');
    allowed(await as(ALICE).commit(batchOf([update(offer, { status: 'cancelled', updatedAt: SERVER_TIME })])), 'a status, as before');
    // The borrower's copy with the request (the Loan Centre, waiting for the guarantor).
    await seedLoan('guarantor_pending', { ...CENTRE_LOAN, guarantor: { userId: CAROL, status: 'invited' } });
    allowed(await sync(ALICE), 'the borrower, with the request');
    // A copy made by an older build: the terms added by the next merge.
    await seedLoan('funding');
    const older = await copyOf({ termsChosenByBorrower: undefined, installmentCount: undefined, finalRepaymentDate: undefined, interestType: undefined });
    await seed({ [offer]: { ...older, updatedAt: new Date() } });
    refused(await sync(BOB, { installmentCount: 5 }), 'added, but another count');
    allowed(await sync(BOB), 'added by a lender\'s merge');
  });

  it('the copy of a loan with the region\'s terms carries none of them; a published copy as before', async () => {
    await seedLoan('voting', {}, null);
    refused(await sync(BOB, { installmentCount: 3 }), 'a count');
    refused(await sync(BOB, { termsChosenByBorrower: true }), 'termsChosenByBorrower true');
    refused(await sync(BOB, { finalRepaymentDate: endOfDay(90) }), 'a last date');
    refused(await sync(BOB, { interestType: 'one_time' }), 'a rate charged once (F73)');
    refused(await sync(BOB, { durationChoice: 6 }), 'a duration picked (F73)');
    allowed(await sync(BOB, { termsChosenByBorrower: false, installmentCount: null, finalRepaymentDate: null }), 'false and nulls (a model\'s defaults)');
    allowed(await sync(BOB, { interestPercent: dbl(9) }), 'its rate is display only, as before');
    // A Loan Centre loan with the borrower's terms, published by the panel with them.
    await seedLoan('funding', { ...CENTRE_LOAN, approvedBy: 'admin:7', approvedAt: new Date(), publishedAt: new Date() });
    await seed({ [offer]: { ...(await copyOf()), updatedAt: new Date(), publishedAt: new Date() } });
    allowed(await as(MALLORY).query('loan_offers', { where: [['visibility', '==', 'public'], ['status', '==', 'funding']] }), 'listed with its terms');
    refused(await as(ALICE).commit(batchOf([update(offer, { fundedAmount: 0, installmentCount: 2, updatedAt: SERVER_TIME })])), 'published: the count');
    allowed(await as(ALICE).commit(batchOf([update(offer, { fundedAmount: 0, updatedAt: SERVER_TIME })])), 'published: the app\'s update');
  });

  // ---- F73: how the rate is charged (interestType) and the duration picked (durationChoice) ----

  it('F73: the spec\'s example: 250 000 XAF, 6 months listed, 3 installments, 20 % once', async () => {
    await setTerms(T73);
    const id = newKey();
    // durationMonths 6, as the app writes it (LoanCalculator.monthsUntil, by days).
    const example = { ...own({ n: 3, last: endOfMonths(6), rate: 20, months: 6 }), amount: 250000, interestType: 'one_time', durationChoice: 6 };
    allowed(await as(ALICE).commit(batchOf([application(example, id)])), 'the example');
    const l = await read(`loan_applications/${id}`);
    assert.deepEqual([l.interestType, l.durationChoice, l.interestPercent, l.installmentCount, l.durationMonths], ['one_time', 6, 20, 3, 6]);
    refused(await apply({ ...example, interestType: 'per_duration' }), '20 % a year: above the yearly 15 %');
    refused(await apply({ ...example, interestMode: 'one_time', interestType: undefined }), 'the 22 Dec test builds\' interestMode: no longer written');
    refused(await apply({ ...example, interestMode: 'one_time' }), 'interestMode beside interestType');
  });

  it('F73: each type within its own limits; once only where the region offers it', async () => {
    await setTerms(T73);
    allowed(await apply({ ...own(), interestType: 'one_time' }), '8 % once');
    allowed(await apply({ ...own({ rate: 1 }), interestType: 'one_time' }), 'the lowest one-time rate');
    allowed(await apply({ ...own({ rate: 25 }), interestType: 'one_time' }), 'the highest one-time rate, above the yearly 15 %');
    refused(await apply({ ...own({ rate: 0.99 }), interestType: 'one_time' }), 'once: below 1 %');
    refused(await apply({ ...own({ rate: 25.01 }), interestType: 'one_time' }), 'once: above 25 %');
    allowed(await apply({ ...own({ rate: 2 }), interestType: 'per_duration' }), 'the lowest yearly rate, said');
    refused(await apply({ ...own({ rate: 1.5 }), interestType: 'per_duration' }), 'a year: below 2 %, though within the one-time limits');
    refused(await apply({ ...own({ rate: 16 }), interestType: 'per_duration' }), 'a year: above 15 %');
    allowed(await apply(own()), 'without it: a year, as before');
    allowed(await apply({ ...CENTRE, ...own({ rate: 20 }), interestType: 'one_time' }), 'the Loan Centre, 20 % once');
    // Anything but 'one_time' is a yearly rate, as the app reads it: the yearly limits hold.
    for (const other of ['duration', 'monthly', '', 5, null, true]) {
      allowed(await apply({ ...own(), interestType: other }), `interestType ${JSON.stringify(other)}: a year`);
      refused(await apply({ ...own({ rate: 20 }), interestType: other }), `interestType ${JSON.stringify(other)}: 20 %, above the yearly 15 %`);
    }
    refused(await apply({ interestType: 'per_duration' }), 'the region\'s terms with interestType');
    refused(await apply({ interestType: 'one_time' }), 'the region\'s terms, charged once');
    // The region offers a year only: listed so, an empty list, none listed (F38's region).
    for (const [terms, label] of [[{ ...T73, interestTypes: ['per_duration'] }, 'listed'], [{ ...T73, interestTypes: [] }, 'an empty list'], [TERMS, 'no list']]) {
      await setTerms(terms);
      refused(await apply({ ...own(), interestType: 'one_time' }), `a year only (${label}): once refused`);
      allowed(await apply({ ...own(), interestType: 'per_duration' }), `a year only (${label})`);
      allowed(await apply(own()), `a year only (${label}), without the field`);
    }
    // Once only, the yearly limits kept: the app offers no yearly rate, the
    // rules do not check the list for it (the heaviest request is near the
    // 1000-expression limit); the yearly limits still hold.
    await setTerms({ ...T73, interestTypes: ['one_time'] });
    allowed(await apply({ ...own(), interestType: 'per_duration' }), 'once only, yearly limits kept: a year within them (the app\'s check)');
    refused(await apply({ ...own({ rate: 16 }), interestType: 'per_duration' }), 'once only, yearly limits kept: above them');
    // Once only without the yearly limits: a year refused, its field missing too.
    const { maxInterestPercent, ...noYearly } = T73;
    await setTerms({ ...noYearly, interestTypes: ['one_time'] });
    refused(await apply({ ...own(), interestType: 'per_duration' }), 'once only: a year refused');
    refused(await apply(own()), 'once only: without the field (a year)');
    allowed(await apply({ ...own({ rate: 20 }), interestType: 'one_time' }), 'once only, no yearly highest rate');
    // Offered without a highest one-time rate (or as text): refused.
    const { maxOneTimePercent, ...noOnce } = T73;
    await setTerms(noOnce);
    refused(await apply({ ...own(), interestType: 'one_time' }), 'no highest one-time rate');
    allowed(await apply(own()), 'there, a year');
    await setTerms({ ...T73, maxOneTimePercent: '25' });
    refused(await apply({ ...own(), interestType: 'one_time' }), 'the highest one-time rate as text');
    // The lowest one-time rate missing: 0.
    const { minOneTimePercent, ...noLowOnce } = T73;
    await setTerms(noLowOnce);
    allowed(await apply({ ...own({ rate: 0 }), interestType: 'one_time' }), 'no lowest one-time rate: 0 %');
  });

  it('F73: a listed duration ends within that many months, durationMonths that many; a day on the calendar within the region\'s months', async () => {
    await setTerms(T73);
    // durationMonths that many, as the app writes it for a listed duration.
    allowed(await apply({ ...own({ n: 3, last: endOfMonths(3), months: 3 }), durationChoice: 3 }), '3 months');
    allowed(await apply({ ...own({ n: 1, last: endOfMonths(1), months: 1 }), durationChoice: 1 }), '1 month, in one go');
    allowed(await apply({ ...own({ n: 1, last: at(31 * day + day - H), months: 1 }), durationChoice: 1 }), '1 month: just inside 31 days + 1 day');
    refused(await apply({ ...own({ n: 1, last: at(31 * day + day + H), months: 1 }), durationChoice: 1 }), '1 month: a last date beyond 31 days + 1 day');
    refused(await apply({ ...own({ last: endOfMonths(6), months: 3 }), durationChoice: 3 }), '3 months listed, the last date 6 months ahead');
    refused(await apply({ ...own({ n: 3, last: endOfMonths(3), months: 4 }), durationChoice: 3 }), '3 months listed, durationMonths 4');
    refused(await apply({ ...own({ last: endOfMonths(2), months: 2 }), durationChoice: 2 }), '2 months: not listed');
    // 12 months, beyond the region's 9 but in the admin's own list: the app
    // does not offer it; the rules hold it to its 12 months (expression cost).
    allowed(await apply({ ...own({ n: 1, last: endOfMonths(12), months: 12 }), durationChoice: 12 }), '12 months: listed beyond the region\'s 9 (the app\'s check)');
    refused(await apply({ ...own({ n: 1, last: endOfMonths(13), months: 12 }), durationChoice: 12 }), '12 months listed, the last date 13 months ahead');
    for (const bad of ['3', dbl(3.5), 0, -3, null, 'Custom', true]) refused(await apply({ ...own({ last: endOfMonths(3), months: 3 }), durationChoice: bad }), `durationChoice ${JSON.stringify(bad)}`);
    allowed(await apply({ ...own(), durationChoice: 'custom' }), 'a day on the calendar');
    allowed(await apply(own()), 'without it (an F38 app): a day on the calendar');
    refused(await apply({ durationChoice: 3 }), 'the region\'s terms with durationChoice');
    refused(await apply({ durationChoice: 'custom' }), 'the region\'s terms with custom');
    // Only the listed durations: the app shows no calendar; the rules leave
    // that to it (the heaviest request is near the 1000-expression limit), a
    // day on the calendar is still held to the region's months.
    await setTerms({ ...T73, durationsOnly: true });
    allowed(await apply({ ...own(), durationChoice: 'custom' }), 'only the list: custom (the app\'s check)');
    refused(await apply({ ...own({ last: endOfDay(300) }), durationChoice: 'custom' }), 'only the list: custom beyond the region\'s months');
    allowed(await apply({ ...own({ last: endOfMonths(6), months: 6 }), durationChoice: 6 }), 'only the list: 6 months');
    await setTerms({ ...T73, durationsOnly: false });
    allowed(await apply({ ...own(), durationChoice: 'custom' }), 'durationsOnly false: custom');
    // A region that lists none (F38): only the calendar.
    await setTerms(TERMS);
    refused(await apply({ ...own({ last: endOfMonths(3), months: 3 }), durationChoice: 3 }), 'no list: 3 months');
    allowed(await apply({ ...own(), durationChoice: 'custom' }), 'no list: custom');
    await setTerms({ ...TERMS, durationsOnly: true });
    refused(await apply({ ...own({ last: endOfMonths(3), months: 3 }), durationChoice: 3 }), 'only the list, but none listed: no listed duration');
  });

  it('F73: nobody changes the type or the duration after the request, the borrower included', async () => {
    await setTerms(T73);
    const picked = { interestType: 'one_time', interestPercent: dbl(20), durationChoice: 6, finalRepaymentDate: endOfMonths(6) };
    await seedLoan('voting', picked);
    const changes = [['interestType', 'per_duration'], ['interestType', DELETE], ['durationChoice', 3], ['durationChoice', 'custom'], ['durationChoice', DELETE]];
    for (const [who, label] of [[ALICE, 'the borrower'], [BOB, 'a voter'], [CAROL, 'a voter'], [MALLORY, 'a stranger']]) {
      for (const [k, v] of changes) refused(await as(who).commit(batchOf([update(app, { [k]: v, updatedAt: SERVER_TIME })])), `${label}: ${k} ${v === DELETE ? 'removed' : `to ${v}`}`);
    }
    refused(await as(ALICE).commit(batchOf([update(app, { status: 'cancelled', cancelledAt: SERVER_TIME, durationChoice: 3, updatedAt: SERVER_TIME })])), 'the borrower, with a cancel');
    refused(await as(ALICE).commit(batchOf([update(app, { documents: union({ name: 'Bill', storagePath: `loan_documents/${ALICE}/${L}/bill.pdf` }), interestType: 'per_duration', updatedAt: SERVER_TIME })])),
      'the borrower, with a document');
    refused(await as(BOB).commit(batchOf([
      create(`loan_votes/${L}_${BOB}`, { loanId: L, voterId: BOB, approve: true, comment: '', at: SERVER_TIME }),
      update(app, { 'votes.yes': inc(1), interestType: 'per_duration', updatedAt: SERVER_TIME }),
    ])), 'a voter, with a vote');
    await seedLoan('funding', picked);
    refused(await as(BOB).commit(batchOf(patch(await fund(BOB, 5000), app, (d) => ({ ...d, durationChoice: 'custom' })))), 'a lender, with a funding');
    await seedLoan('guarantor_pending', { ...picked, guarantor: { userId: CAROL, status: 'invited' } });
    refused(await as(CAROL).commit(batchOf([update(app, {
      'guarantor.status': 'accepted', 'guarantor.acceptedAt': SERVER_TIME, 'guarantor.respondedAt': SERVER_TIME,
      'guarantor.noteText': 'I, Carol C, agree to be the guarantor of the loan of 20 000 XAF requested by Alice A on Spideli Finance.',
      'guarantor.signatureName': 'Carol C', 'guarantor.signaturePath': `loan_guarantors/${L}/${CAROL}/signature.png`, status: 'submitted', interestType: 'per_duration', updatedAt: SERVER_TIME,
    })])), 'the guarantor, with the acceptance');
    const l = await read(app);
    assert.deepEqual([l.interestType, l.durationChoice], ['one_time', 6]);
  });

  it('F73: the agreement of a loan charged once: the rate of the principal, whatever the days; its type the loan\'s', async () => {
    // 1 month, in one go, 8 % once: 20 000 + 1 600; the bound 20 000 + 1 600 + 1.
    const oneMonth = { ...own({ n: 1, last: endOfDay(30) }), interestType: 'one_time' };
    const once = (fields) => (l) => ownAgreement(l, { interestType: 'one_time', total: 21600, ...fields });
    await seedLoan('funding', {}, oneMonth);
    const loan = await read(app);
    assert.ok(21600 > bound(loan), 'the yearly bound (about 20 140) would refuse it');
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: once({ total: 21602 }) }))), 'one above the bound');
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: once({ interestType: 'per_duration' }) }))), 'stated as a year');
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: once({ interestType: undefined }) }))), 'without it (an older app as the last funder)');
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: once({ interestType: 'duration' }) }))), 'the 22 Dec value');
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: once({ interestMode: 'one_time' }) }))), 'with the 22 Dec field beside it');
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: once({ annualInterestPercent: dbl(9), total: 21800 }) }))), 'another rate');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: once({ total: 21601 }) }))), 'the bound itself');
    assert.equal((await read(`loan_agreements/${L}`)).interestType, 'one_time');
    // The spec's rate, 20 % once over 6 months listed in 3 installments: 20 000 + 4 000, then the pay-out.
    await reset(T73);
    await seedLoan('funding', {}, { ...own({ rate: 20, n: 3, last: endOfMonths(6) }), interestType: 'one_time', durationChoice: 6 });
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: once({ total: 24000 }) }))), '3 installments, the app\'s total');
    allowed(await as(ALICE).commit(batchOf(await accept())), 'paid out with its 3 lines');
    assert.equal((await read(app)).outstandingAmount, 24000);
    // A year: the agreement may say so, never 'one_time'; the yearly bound as before.
    await reset();
    await seedLoan('funding', {}, { ...own(), interestType: 'per_duration' });
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => ownAgreement(l, { interestType: 'one_time' }) }))), 'a yearly loan stated as charged once');
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => ownAgreement(l, { interestType: 'per_duration', total: 21600 }) }))), 'a yearly loan at the one-time total');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => ownAgreement(l, { interestType: 'per_duration' }) }))), 'a year, said');
    // An older loan (neither field): its agreement with or without 'per_duration'.
    await reset();
    await seedLoan('funding');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => ownAgreement(l, { interestType: 'per_duration' }) }))), 'an older loan, the new app');
    // A loan of the 22 Dec 2026 test builds (interestMode 'one_time' only): read as charged once.
    await reset();
    await seedLoan('funding', {}, { ...own({ n: 1, last: endOfDay(30) }), interestMode: 'one_time' });
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: once({ interestType: 'per_duration' }) }))), 'a 22 Dec loan: stated as a year');
    allowed(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: once({}) }))), 'a 22 Dec loan: charged once, said in interestType');
    // A loan with the region's terms: never.
    await reset();
    await seedLoan('funding', {}, null);
    refused(await as(BOB).commit(batchOf(await fund(BOB, 20000, { agreement: (l) => regionAgreement(l, { interestType: 'per_duration' }) }))), 'the region\'s terms with it');
  });

  it('F73: the copy states the loan\'s interestType and durationChoice', async () => {
    await seedLoan('voting', { interestType: 'one_time', durationChoice: 6, finalRepaymentDate: endOfMonths(6) });
    refused(await sync(BOB, { interestType: 'per_duration' }), 'another type');
    refused(await sync(BOB, { interestType: undefined }), 'without it: a year, not the loan\'s');
    refused(await sync(BOB, { durationChoice: 3 }), 'another duration');
    refused(await sync(BOB, { durationChoice: 'custom' }), 'custom, not the loan\'s');
    refused(await sync(BOB, { durationChoice: undefined }), 'without the duration');
    refused(await sync(BOB, { interestMode: 'one_time' }), 'the 22 Dec field');
    allowed(await sync(BOB), 'the loan\'s');
    const c = await read(offer);
    assert.deepEqual([c.interestType, c.durationChoice], ['one_time', 6]);
    refused(await as(ALICE).commit(batchOf([update(offer, { interestType: 'per_duration', updatedAt: SERVER_TIME })])), 'the type changed later, by the borrower');
    refused(await as(BOB).commit(batchOf([update(offer, { durationChoice: 12, updatedAt: SERVER_TIME })])), 'the duration changed later');
    // An older loan (neither) and its copy from before F73: a year, no duration.
    await seedLoan('voting');
    await seed({ [offer]: { ...(await copyOf({ interestType: undefined })), updatedAt: new Date() } });
    allowed(await sync(BOB), 'an older loan: per_duration, no duration');
    refused(await sync(BOB, { interestType: 'one_time' }), 'an older loan: one_time');
    refused(await sync(BOB, { durationChoice: 'custom' }), 'an older loan: a duration it does not have');
    // A loan of the 22 Dec 2026 test builds (interestMode 'one_time') and its copy from then
    // (interestMode, no interestType): the new copy says one_time.
    await seedLoan('voting', { interestMode: 'one_time' });
    await seed({ [offer]: { ...(await copyOf({ interestType: undefined })), interestMode: 'one_time', updatedAt: new Date() } });
    refused(await sync(BOB, { interestType: 'per_duration' }), 'a 22 Dec loan: per_duration');
    allowed(await sync(BOB), 'a 22 Dec loan: one_time');
    assert.equal((await read(offer)).interestType, 'one_time');
  });
});
