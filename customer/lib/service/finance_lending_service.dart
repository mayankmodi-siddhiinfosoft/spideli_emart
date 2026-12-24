import 'dart:typed_data';
import 'dart:async';
import 'dart:developer' show log;
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/service/finance_direct.dart' show FinancePay;
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/push_message.dart';
import 'package:customer/service/send_notification.dart';
import 'package:customer/utils/finance_group_rules.dart' show MemberSalary, SalaryWrites;
import 'package:customer/utils/finance_lending_rules.dart';
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/finance_security_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:get/get.dart';

int _int(dynamic v) => v is num ? v.round() : int.tryParse('${v ?? ''}') ?? 0;

List<String> _strings(dynamic v) => v is List ? v.map((e) => e.toString()).where((e) => e.isNotEmpty).toList() : const [];

/// Member-to-member lending for the customer app
/// (.claude/FINANCE-DIRECT-FIRESTORE.md section 3.8). The app writes each
/// member step directly to Firestore, checked by the security rules: the
/// writes are the pure plans of [LoanPlans], committed in one batch, or in
/// one transaction when they depend on the loan as it is now (closing the
/// vote, funding, the pay-out, repaying, collecting). Money moves only as
/// ledger postings. The ADMIN reviews requests, writes the credit
/// assessment, opens the vote, applies penalties and decides defaults. A Loan
/// Centre request has no vote: the admin approves and publishes it (F25).
///
/// A refusal of the rules becomes `FinanceException('permission_denied')`;
/// the other refusals use the reasons of [LoanChecks] (and [LoanErrors]).
abstract final class FinanceLendingService {
  static FirebaseFirestore get _db => debugDb ?? FirebaseFirestore.instance;
  static String get _uid => debugUid ?? FinanceService.uid;

  /// Tests: the database and the signed-in user instead of the app's.
  @visibleForTesting
  static FirebaseFirestore? debugDb;
  @visibleForTesting
  static String? debugUid;

  /// The lending settings of [regionId] (a loan's own region), else of the
  /// customer's Finance region (`finance_settings/{regionId}_lending`).
  ///
  /// [underWay]: for a loan already requested ([LendingConfig.parse]).
  static Future<LendingConfig?> config({String? regionId, bool underWay = false}) async =>
      LendingConfig.parse(await FinanceRegion.settings(FinanceModules.lending, regionId: regionId), underWay: underWay);

  /// The region of a stored loan (its own), else the customer's: its
  /// settings apply and its postings carry it.
  static String? _regionOf(Loan loan) => loan.regionId.isNotEmpty ? loan.regionId : FinanceRegion.currentId;

  /// F38: the fewest days between two installments in [regionId] now (its
  /// `borrowerTerms.minDaysBetween`; 7 when it names none), for the dates of
  /// a loan with the borrower's terms. Read from the settings as they are
  /// stored, whether or not the region still lets borrowers choose. A
  /// failed read throws.
  static Future<int> _minDaysBetween(String? regionId) async =>
      BorrowerTerms.parse((await FinanceRegion.settings(FinanceModules.lending, regionId: regionId))?['borrowerTerms']).minDaysBetween;

  static Loan? _parse(DocumentSnapshot<Map<String, dynamic>> s) => s.data() == null ? null : Loan.fromMap({...s.data()!, 'id': s.id}, FinanceGroupService.toDate);

  static Stream<List<Loan>> _query(Query<Map<String, dynamic>> q) =>
      q.orderBy('createdAt', descending: true).limit(50).snapshots().map((s) => s.docs.map((d) => Loan.fromMap({...d.data(), 'id': d.id}, FinanceGroupService.toDate)).toList());

  /// The user's own requests and loans.
  static Stream<List<Loan>> borrowed() => _query(_db.collection('loan_applications').where('borrowerId', isEqualTo: _uid));

  /// Requests in the user's groups (to vote on or fund).
  /// Never a Loan Centre request: it has no voters (F25).
  static Stream<List<Loan>> groupRequests() =>
      _query(_db.collection('loan_applications').where('eligibleVoterIds', arrayContains: _uid)).map((list) => [for (final l in list) if (!l.isLoanCentre) l]);

  /// Loans the user has funded.
  static Stream<List<Loan>> lent() => _query(_db.collection('loan_applications').where('lenderIds', arrayContains: _uid));

  /// Null when it is gone, or not this user's to see any more: a Loan Centre
  /// loan is read by everyone only while it is being funded.
  static Stream<Loan?> loan(String id) => _db.collection('loan_applications').doc(id).snapshots().map(_parse).transform(
        StreamTransformer<Loan?, Loan?>.fromHandlers(
          handleError: (e, st, sink) {
            if (e is FirebaseException && e.code == 'permission-denied') {
              sink.add(null);
            } else {
              sink.addError(e, st);
            }
          },
        ),
      );

  /// The user's vote on a loan (`loan_votes/{loanId}_{uid}`), or null.
  static Stream<Map<String, dynamic>?> myVote(String loanId) => _db.collection('loan_votes').doc(LoanPlans.voteId(loanId, _uid)).snapshots().map((s) => s.data());

  /// The binding schedule (`loan_schedules/{loanId}.installments`), once paid out.
  static Stream<List<Map<String, dynamic>>> schedule(String loanId) => _db.collection('loan_schedules').doc(loanId).snapshots().map((s) => _installments(s.data()));

  static List<Map<String, dynamic>> _installments(Map<String, dynamic>? schedule) {
    final list = schedule?['installments'];
    return list is List ? list.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() : <Map<String, dynamic>>[];
  }

  static Stream<Map<String, dynamic>?> agreement(String loanId) => _db.collection('loan_agreements').doc(loanId).snapshots().map((s) => s.data());

  /// The borrower's credit assessment for this request (score and the main
  /// factors), written by the admin.
  static Stream<Map<String, dynamic>?> creditAssessment(String loanId) => _db.collection('credit_assessments').doc(loanId).snapshots().map((s) => s.data());

  static Stream<List<Map<String, dynamic>>> repayments(String loanId) =>
      _db.collection('loan_repayments').where('loanId', isEqualTo: loanId).orderBy('createdAt', descending: true).snapshots().map((s) => s.docs.map((d) => d.data()).toList());

  static Query<Map<String, dynamic>> _myFundingsQuery(String loanId) => _db.collection('loan_fundings').where('loanId', isEqualTo: loanId).where('lenderId', isEqualTo: _uid);

  /// The user's own fundings of a loan as a lender (with their `id`).
  static Stream<List<Map<String, dynamic>>> myFundings(String loanId) => _myFundingsQuery(loanId).snapshots().map((s) => s.docs.map((d) => {...d.data(), 'id': d.id}).toList());

  /// The user's profile (`users/{uid}`), for the restriction shown on the screens.
  static Stream<Map<String, dynamic>> profile() => FinanceService.myProfile();

  /// [q] (equality filters only, so no composite index is needed), sorted here.
  static Stream<List<Loan>> _newestFirst(Query<Map<String, dynamic>> q) =>
      q.limit(50).snapshots().map((s) => LoanActions.newestFirst(s.docs.map((d) => Loan.fromMap({...d.data(), 'id': d.id}, FinanceGroupService.toDate))));

  /// The Loan Centre, for everyone (F25): the requests the admin published, read
  /// from their anonymous copies (`loan_offers`), which the panel and the app
  /// keep up to date. Equality filters only, so no composite index is needed,
  /// and no limit: it would keep any of them, not the last published.
  static Stream<List<LoanOffer>> loanCentreOffers() => _db
      .collection('loan_offers')
      .where('visibility', isEqualTo: 'public')
      .where('status', isEqualTo: 'funding')
      .snapshots()
      .map((s) => LoanOffer.published(s.docs.map((d) => LoanOffer.fromMap({...d.data(), 'id': d.id}, FinanceGroupService.toDate))));

  /// Pending requests for the user to be a guarantor (`loan_applications`).
  static Stream<List<Loan>> guarantorRequests() => _newestFirst(
        _db
            .collection('loan_applications')
            .where('guarantor.userId', isEqualTo: _uid)
            .where('guarantor.status', isEqualTo: 'invited')
            .where('status', isEqualTo: 'guarantor_pending'),
      );

  /// The member's credit score (`credit_scores/{uid}`).
  static Stream<CreditScore?> myCreditScore() => _db
      .collection('credit_scores')
      .doc(_uid)
      .snapshots()
      .map((s) => s.data() == null ? null : CreditScore.fromMap(s.data()!, FinanceGroupService.toDate));

  /// Deadline extension requests for a loan (`loan_extension_requests`).
  static Stream<List<LoanExtensionRequest>> loanExtensions(String loanId) => _db
      .collection('loan_extension_requests')
      .where('loanId', isEqualTo: loanId)
      .snapshots()
      .map((s) => s.docs.map((d) => LoanExtensionRequest.fromMap({...d.data(), 'id': d.id}, FinanceGroupService.toDate)).toList());

  // ── F35: the guarantor pays (APP-SPEC-F35-GUARANTOR-PAYS) ────────────
  // The admin's daily job takes a late instalment from the guarantor's
  // Finance wallet; the app never does, never writes guarantorPaidAmount,
  // a guarantor's loan_repayments or a loan_guarantor_debts document. It
  // shows them, and the borrower pays the guarantor back.

  /// The loans the user guarantees (they accepted), newest first.
  static Stream<List<Loan>> guaranteed() => _newestFirst(
        _db.collection('loan_applications').where('guarantor.userId', isEqualTo: _uid).where('guarantor.status', isEqualTo: 'accepted'),
      );

  /// What the borrower of [loanId] owes its guarantor
  /// (`loan_guarantor_debts/{loanId}`, read by both of them): null while
  /// there is none, or for someone else.
  static Stream<GuarantorDebt?> guarantorDebt(String loanId) =>
      _db.collection('loan_guarantor_debts').doc(loanId).snapshots().map((s) => GuarantorDebt.fromMap(s.data(), s.id)).transform(_deniedAs<GuarantorDebt?>(null));

  /// What the user owes the guarantors who paid for them, one debt per loan.
  static Stream<List<GuarantorDebt>> myGuarantorDebts() => _db
      .collection('loan_guarantor_debts')
      .where('borrowerId', isEqualTo: _uid)
      .snapshots()
      .map((s) => [for (final d in s.docs) ?GuarantorDebt.fromMap(d.data(), d.id)])
      .transform(_deniedAs(const <GuarantorDebt>[]));

  /// The guarantor's own payments of [loanId], newest first: the
  /// `loan_repayments` the admin made from their wallet (`funding:
  /// guarantor`, `payerId`: the user). Equality filters only (no index): the
  /// rules let a guarantor list these alone.
  static Stream<List<Map<String, dynamic>>> myGuarantorPayments(String loanId) => _db
      .collection('loan_repayments')
      .where('loanId', isEqualTo: loanId)
      .where('funding', isEqualTo: 'guarantor')
      .where('payerId', isEqualTo: _uid)
      .snapshots()
      .map((s) => _newestRecordsFirst([for (final d in s.docs) {...d.data(), 'id': d.id}]))
      .transform(_deniedAs(const <Map<String, dynamic>>[]));

  /// The loan [loanId] read once for the session, for the names it keeps
  /// (the history's guarantor rows, F35): null when it cannot be read. One
  /// the rules refuse stays null; a failed read (offline) is tried again.
  static Future<Loan?> keptLoan(String loanId) {
    if (loanId.isEmpty) return Future.value(null);
    return _kept[loanId] ??= _loanOnce(loanId).then<Loan?>((l) => l, onError: (Object e) {
      if (!(e is FirebaseException && e.code == 'permission-denied')) _kept.remove(loanId);
      return null;
    });
  }

  static final Map<String, Future<Loan?>> _kept = {};

  /// Tests: forgets the loans read by [keptLoan].
  @visibleForTesting
  static void resetKept() {
    _kept.clear();
    _sponsorNames.clear();
    _sponsorTontines.clear();
  }

  static final Map<String, Future<String>> _sponsorNames = {};
  static final Map<String, Future<(String, String)?>> _sponsorTontines = {};

  /// F41: the name of the company or association sponsoring a tontine
  /// ([sponsorId], `tontines/{id}.sponsorId`): its business name
  /// (`users/{uid}.businessProfile.companyName`), else the account's name;
  /// '' without a sponsor or when it cannot be read (a failed read is tried
  /// again next time). Read once per session.
  static Future<String> sponsorName(String? sponsorId) {
    final String id = (sponsorId ?? '').trim();
    if (id.isEmpty) return Future.value('');
    return _sponsorNames[id] ??= () async {
      try {
        final Map<String, dynamic>? m = (await _db.collection('users').doc(id).get().timeout(FinanceLedger.readLimit)).data();
        if (m == null) return '';
        final dynamic profile = m['businessProfile'];
        final String company = profile is Map ? (profile['companyName']?.toString().trim() ?? '') : '';
        if (company.isNotEmpty) return company;
        return '${m['firstName'] ?? ''} ${m['lastName'] ?? ''}'.trim();
      } catch (_) {
        _sponsorNames.remove(id);
        return '';
      }
    }();
  }

  /// F41: for a loan in tontine [groupId], who answers for it when the
  /// tontine asks for no guarantor (a Professional or an Association one):
  /// its type and its sponsor's name ([sponsorName], '' unnamed). Null for a
  /// Group tontine, or when the tontine cannot be read.
  static Future<(String, String)?> sponsorFor(String groupId) => _sponsorTontines[groupId] ??= () async {
        try {
          final Map<String, dynamic>? t = (await _db.collection('tontines').doc(groupId).get().timeout(FinanceLedger.readLimit)).data();
          final String type = t?['type']?.toString().trim() ?? '';
          if (t == null || !LoanChecks.sponsorAnswers(type)) return null;
          return (type, await sponsorName(t['sponsorId']?.toString()));
        } catch (_) {
          _sponsorTontines.remove(groupId);
          return null;
        }
      }();

  /// The balance of the user's Finance wallet in [currency], the one a
  /// guarantor is paid back from (`wallet_{uid}_{CUR}`): 0 without an active one.
  static Future<int> walletBalance(String currency) async {
    final w = await _existing('financial_accounts/${FinanceLedger.walletId(_signedIn(), currency)}');
    return w == null || w['status'] != 'active' ? 0 : _int(w['balance']);
  }

  /// [records] newest first (`createdAt`), one still being written on top.
  static List<Map<String, dynamic>> _newestRecordsFirst(List<Map<String, dynamic>> records) {
    int at(Map<String, dynamic> r) => FinanceGroupService.toDate(r['createdAt'])?.millisecondsSinceEpoch ?? (1 << 62);
    return records..sort((a, b) => at(b).compareTo(at(a)));
  }

  /// A refusal of the security rules as [value] (what the user may not read
  /// is not theirs to see); any other error stays one.
  static StreamTransformer<T, T> _deniedAs<T>(T value) => StreamTransformer<T, T>.fromHandlers(
        handleError: (e, st, sink) {
          if (e is FirebaseException && e.code == 'permission-denied') {
            sink.add(value);
          } else {
            sink.addError(e, st);
          }
        },
      );

  // ── Steps ─────────────────────────────────────────────────────────────

  /// The signed-in member's risk band (F18): their credit score's
  /// (`credit_scores/{uid}`), Poor when they have none. A request's own
  /// assessment does not exist yet when it is made.
  static Future<String> myRiskBand() async {
    // No score yet is Poor; a failed read (offline) is an error, so the
    // form and the request never take the Poor premium by mistake.
    final doc = await _db.collection('credit_scores').doc(_uid).get().timeout(FinanceLedger.readLimit);
    return LoanRisk.bandOf(doc.data());
  }

  /// Spideli's fees on a new request in [config] (F18), for the signed-in
  /// member: what the request form shows and what the request keeps.
  static Future<LoanFees> feesFor(LendingConfig config) async => LoanFees.fromConfig(config, await myRiskBand());

  /// A new id for a request: kept by the screen, so a retry writes the same
  /// request (create-only) instead of a second one.
  static String newLoanId() => _db.collection('loan_applications').doc().id;

  /// Creates the request [loanId] in the tontine [groupId] or Loan Centre (`visibility: "public"`).
  ///
  /// F38: with [terms] the borrower chose the rate, the number of
  /// installments and the day of the last one themselves (where the region
  /// allows it: [BorrowerTerms]); [durationMonths] and [repaymentFrequency]
  /// are then not asked. Without [terms] the request is the region's, as
  /// before.
  static Future<void> apply({
    required String loanId,
    required LendingConfig config,
    required int amount,
    required String currency,
    required String purpose,
    int durationMonths = 0,
    String repaymentFrequency = '',
    String? groupId,
    required String description,
    String visibility = 'group',
    bool anonymous = true,
    double interestPercent = 0.0,
    String? guarantorUserId,
    String? liablePartyId,
    String? scoreBand,
    BorrowerLoanTerms? terms,
  }) => _guard(() => TransactionGuard.run<void>(() async {
    final String uid = _signedIn();
    // The day the request is made on, for the terms the borrower chose (F38).
    final DateTime now = DateTime.now();
    // A retry after a lost answer: the request is there already.
    final existing = await _existing('loan_applications/$loanId');
    if (existing != null) {
      if (existing['borrowerId'] != uid) throw const FinanceException('state_changed');
      return TransactionGuard.after(() => _syncOffer(loanId));
    }
    final bool isPublic = visibility == 'public';
    Map<String, dynamic>? group;
    List<String> members = const [];
    if (!isPublic && (groupId != null && groupId.isNotEmpty)) {
      group = (await _db.collection('tontines').doc(groupId).get().timeout(FinanceLedger.readLimit)).data();
      if (group == null) throw const FinanceException('state_changed');
      members = _strings(group['memberIds']);
    }
    // Client point 41 (F41): an Association or a Professional tontine asks
    // for no guarantor, its sponsor answers for its loans: none is written
    // or invited there, even if one was given (the form shows no field for
    // one). A Group tontine follows its region's tontine settings
    // (`group.guarantorRequired`, missing = true; required while unread).
    final String? tontineType = group?['type']?.toString();
    final bool sponsorAnswers = group != null && LoanChecks.sponsorAnswers(tontineType);
    final String? guarantor = sponsorAnswers ? null : guarantorUserId;
    bool? groupSetting;
    if (group != null && !sponsorAnswers) {
      final String tontineRegion = group['regionId']?.toString() ?? '';
      groupSetting = await FinanceGroupService.groupGuarantorRequired(regionId: tontineRegion.isNotEmpty ? tontineRegion : null);
    }
    final bool guarantorReq = LoanChecks.guarantorRequired(config, isPublic: isPublic, tontineType: tontineType, groupSetting: groupSetting);
    // A Professional tontine: at most a third of the salary its administrator
    // confirmed, read here (the form's figure may be stale or another
    // tontine's); the rules check the same.
    final bool professional = group?['type']?.toString().trim() == 'professional';
    MemberSalary? salary;
    if (professional) {
      final Map<String, dynamic>? s = await _existing('member_salaries/${SalaryWrites.salaryId(groupId!, uid)}');
      salary = s == null ? null : MemberSalary.fromMap(s, FinanceGroupService.toDate);
    }
    final String? salaryWhy = professional ? LoanChecks.salaryProblem(salary, currency) : null;
    final int? cap = professional && salaryWhy == null ? salary!.loanCap : null;
    final FinanceRestrictionInfo? restriction = await _restriction();
    // F73: a listed duration ends that many months after the day it is sent.
    final BorrowerLoanTerms? asked = terms?.on(now, config.borrowerTerms);
    final String? problem = LoanChecks.apply(
      config: config,
      uid: uid,
      memberIds: members,
      amount: amount,
      currency: currency,
      durationMonths: durationMonths,
      frequency: repaymentFrequency,
      restricted: restriction?.covers(FinanceRestriction.loans) ?? false,
      salaryCap: cap,
      guarantorRequired: guarantorReq,
      guarantorUserId: guarantor,
      isPublic: isPublic,
      // F35: a guarantor paid for the user: they pay them back first.
      owesGuarantor: restriction?.isGuarantorPaid ?? false,
      terms: asked,
      now: now,
    );
    if (problem != null) throw FinanceException(problem);
    if (salaryWhy != null) throw FinanceException(salaryWhy);
    final String regionId = await FinanceRegion.require();
    // F36: a new loan request, refused while lending is switched off.
    await FinanceRegion.requireOn(FinanceModules.lending, regionId: regionId);
    final LendingConfig? regional = await FinanceLendingService.config(regionId: regionId);
    if (regional == null || !regional.currencies.contains(currency)) throw const FinanceException('service_unavailable');
    // F38: the limits as the region has them now (the form may have been
    // opened before the admin changed them): the borrower hears which one.
    final BorrowerLoanTerms? sent = terms?.on(now, regional.borrowerTerms);
    final String? outside = sent == null ? null : regional.borrowerTerms.problem(sent, now, sending: true);
    if (outside != null) throw FinanceException(outside);
    // A request without them: the region's durations and frequencies as they
    // are now (the admin may have turned the borrower's terms on since).
    if (sent == null && (!regional.durationsMonths.contains(durationMonths) || !regional.repaymentFrequencies.contains(repaymentFrequency))) {
      throw const FinanceException('state_changed');
    }
    final LoanFees fees = await feesFor(regional);
    await _commit(FinanceRegion.stamp(
      LoanPlans.apply(
        loanId: loanId,
        uid: uid,
        groupId: groupId ?? '',
        groupName: group?['name']?.toString() ?? (isPublic ? 'Loan Centre' : ''),
        memberIds: members,
        amount: amount,
        currency: currency,
        purpose: purpose,
        durationMonths: durationMonths,
        repaymentFrequency: repaymentFrequency,
        description: description,
        visibility: visibility,
        anonymous: anonymous,
        interestPercent: interestPercent,
        salaryCap: cap,
        guarantorUserId: guarantor,
        liablePartyId: liablePartyId,
        scoreBand: scoreBand,
        fees: fees,
        terms: sent,
        now: now,
      ),
      regionId,
    ));
    // Waited for: this is where a request gets its anonymous copy.
    await TransactionGuard.after(() => _syncOffer(loanId));
    if (guarantor != null && guarantor.isNotEmpty) {
      unawaited(_notify('loan_guarantor_request', [guarantor], Loan(
        id: loanId,
        borrowerId: uid,
        groupId: groupId ?? '',
        groupName: group?['name']?.toString() ?? '',
        amount: amount,
        currency: currency,
        purpose: purpose,
        durationMonths: durationMonths,
        frequency: repaymentFrequency,
        status: 'guarantor_pending',
      ), {
        'amount': FinanceMoney.format(amount, currency),
        'borrowerName': anonymous ? 'A member' : await _name(uid),
      }));
    }
  }, scope: 'finance:loan.apply:$loanId', id: loanId, label: 'Request', checks: [GuardCheck('loan_applications/$loanId')], readBack: () {}));

  /// What the invited guarantor reads before answering (F15): the borrower's
  /// name, the account's own name and the note of the loan's region with its
  /// placeholders replaced, exactly as it will be kept.
  /// Never a placeholder in a text someone signs: a name that cannot be
  /// read (offline, a profile without one) fails, and the screen offers
  /// Retry. F35: the region's charge rule ([chargeRule], in the user's
  /// language) is in the note they sign, and shown apart before it: without
  /// the region's settings (missing, or not read) there is no note to sign.
  static Future<({String borrowerName, String myName, String noteText, String chargeRule})> guarantorNote(Loan loan) async {
    final u = (await _db.collection('users').doc(loan.borrowerId).get()).data() ?? const {};
    final String borrower = '${u['firstName'] ?? ''} ${u['lastName'] ?? ''}'.trim();
    final String me = (Constant.userModel?.fullName() ?? '').trim();
    if (borrower.isEmpty || me.isEmpty) throw const FinanceException('guarantor_note_unavailable');
    final LendingConfig? cfg = await config(regionId: _regionOf(loan), underWay: true).catchError((Object _) => null);
    if (cfg == null) throw const FinanceException('guarantor_note_unavailable');
    final String rule = GuarantorNote.chargeRule(cfg.guarantorCharge, borrower: borrower, currency: loan.currency, tr: (key, params) => key.trParams(params));
    return (
      borrowerName: borrower,
      myName: me,
      chargeRule: rule,
      noteText: GuarantorNote.fill(cfg.guarantorNoteText, guarantor: me, borrower: borrower, amount: FinanceMoney.plain(loan.amount, loan.currency), chargeRule: rule),
    );
  }

  /// The invited guarantor accepts (F15) after reading [noteText] (as shown),
  /// typing their full name [signatureName] (it must match the account's,
  /// ignoring case and extra spaces) and drawing their signature [signaturePng]
  /// (uploaded to `loan_guarantors/{loanId}/{uid}/signature.png` first).
  static Future<void> acceptGuarantor(String loanId, {required String noteText, required String signatureName, required Uint8List signaturePng}) => _guard(() async {
    final String uid = _signedIn();
    final loan = await _loanOnce(loanId);
    if (loan == null) throw const FinanceException('state_changed');
    final String? problem = LoanChecks.respondGuarantor(loan, uid);
    if (problem != null) throw FinanceException(problem);
    if (!GuarantorNote.nameMatches(signatureName, Constant.userModel?.fullName() ?? '')) throw const FinanceException('signature_name_mismatch');
    if (noteText.trim().isEmpty || signaturePng.isEmpty) throw const FinanceException('signature_missing');
    // F36: becoming a guarantor, refused while lending is switched off in the
    // loan's region (before the signature is uploaded).
    await FinanceRegion.requireOn(FinanceModules.lending, regionId: _regionOf(loan));
    try {
      await FirebaseStorage.instance
          .ref(GuarantorNote.signaturePath(loanId, uid))
          .putData(signaturePng, SettableMetadata(contentType: 'image/png'))
          .timeout(TransactionGuard.gatewayLimit);
    } on TimeoutException {
      // Nothing was answered yet: only the picture was being sent.
      throw const FinanceException('signature_upload_failed');
    } on FirebaseException catch (e) {
      log('finance: guarantor signature not uploaded (${e.code})');
      throw const FinanceException('signature_upload_failed');
    }
    await _commit(FinanceRegion.stamp(LoanPlans.acceptGuarantor(loanId, uid, noteText: noteText, signatureName: signatureName), _regionOf(loan)));
    unawaited(_syncOffer(loanId));
    unawaited(_notify('loan_guarantor_accepted', [loan.borrowerId], loan, {
      'guarantorName': await _name(uid),
      'amount': FinanceMoney.format(loan.amount, loan.currency),
    }));
  });

  /// The invited guarantor declines, with an optional [reason] (F15); the
  /// borrower is told and can ask someone else.
  static Future<void> declineGuarantor(String loanId, {String reason = ''}) => _guard(() async {
    final String uid = _signedIn();
    final loan = await _loanOnce(loanId);
    if (loan == null) throw const FinanceException('state_changed');
    final String? problem = LoanChecks.respondGuarantor(loan, uid);
    if (problem != null) throw FinanceException(problem);
    await _commit(FinanceRegion.stamp(LoanPlans.declineGuarantor(loanId, reason: reason), _regionOf(loan)));
    unawaited(_syncOffer(loanId));
    unawaited(_notify('loan_guarantor_declined', [loan.borrowerId], loan, {
      'guarantorName': await _name(uid),
      'amount': FinanceMoney.format(loan.amount, loan.currency),
      'reason': reason.trim(),
    }));
  });

  /// The guarantor responds to a guarantee request (accept or decline).
  static Future<void> respondGuarantor(String loanId, bool accept) => _guard(() async {
    final String uid = _signedIn();
    final loan = await _loanOnce(loanId);
    if (loan == null) throw const FinanceException('state_changed');
    final String? problem = LoanChecks.respondGuarantor(loan, uid);
    if (problem != null) throw FinanceException(problem);
    // F36: accepting to be a guarantor, refused while lending is switched off
    // in the loan's region (declining never is).
    if (accept) await FinanceRegion.requireOn(FinanceModules.lending, regionId: _regionOf(loan));
    await _commit(FinanceRegion.stamp(LoanPlans.respondGuarantor(loanId, uid, accept), _regionOf(loan)));
    unawaited(_syncOffer(loanId));
    unawaited(_notify(accept ? 'loan_guarantor_accepted' : 'loan_guarantor_declined', [loan.borrowerId], loan, {
      'guarantorName': await _name(uid),
      'amount': FinanceMoney.format(loan.amount, loan.currency),
    }));
  });

  /// Borrower requests a deadline extension for an installment (spec section 8).
  static Future<void> requestExtension({
    required String loanId,
    required int installmentNumber,
    required int requestedDays,
    required String reason,
    double extraInterestPercent = 0.0,
  }) => _guard(() async {
    final String uid = _signedIn();
    final loan = await _loanOnce(loanId);
    if (loan == null) throw const FinanceException('state_changed');
    if (loan.borrowerId != uid) throw const FinanceException('permission_denied');
    // One request per installment and number of days, kept across retries.
    await FinanceRequestKeys.run<void>('loan.extension:$loanId:$installmentNumber:$requestedDays', (extensionId) async {
      if (await _existing('loan_extension_requests/$extensionId') != null) return;
      await _commit(FinanceRegion.stamp(
        LoanPlans.requestExtension(
          extensionId: extensionId,
          loanId: loanId,
          borrowerId: uid,
          installmentNumber: installmentNumber,
          requestedDays: requestedDays,
          reason: reason,
          extraInterestPercent: extraInterestPercent,
        ),
        _regionOf(loan),
      ));
    }, checks: (extensionId) => [GuardCheck('loan_extension_requests/$extensionId')], label: 'Request');
    unawaited(_notify('loan_extension_requested', [loan.borrowerId], loan, {
      'amount': FinanceMoney.format(loan.amount, loan.currency),
      'installment': installmentNumber.toString(),
      'days': requestedDays.toString(),
    }));
  });

  /// Uploads a supporting photo to `loan_documents/{uid}/{loanId}/` (never
  /// overwritten) and returns its path; [registerDocument] adds it to the loan.
  static Future<String> uploadDocument(String loanId, File file, int number) async {
    final String path = 'loan_documents/${_signedIn()}/$loanId/document-$number-${DateTime.now().millisecondsSinceEpoch}.jpg';
    await FirebaseStorage.instance.ref(path).putFile(file, SettableMetadata(contentType: 'image/jpeg')).timeout(TransactionGuard.gatewayLimit);
    return path;
  }

  /// Adds the uploaded [storagePath] to the request's `documents` (once:
  /// the same entry twice is one entry).
  static Future<void> registerDocument(String loanId, String storagePath, String name) =>
      _guard(() => _commit(LoanPlans.addDocument(loanId, name: name, storagePath: storagePath)));

  /// The borrower withdraws the request (before any money is committed).
  static Future<void> cancel(String loanId) => _guard(() async {
    final String uid = _signedIn();
    final loan = await _loanOnce(loanId);
    if (loan == null) throw const FinanceException('state_changed');
    if (loan.status == 'cancelled') return;
    final String? problem = LoanChecks.cancel(loan, uid);
    if (problem != null) throw FinanceException(problem);
    await _commit(LoanPlans.cancel(loan));
    unawaited(_syncOffer(loanId));
  });

  /// One vote of an eligible member (`loan_votes/{loanId}_{uid}`, once).
  static Future<void> vote(String loanId, bool approve, String comment) => _guard(() async {
    final String uid = _signedIn();
    final String path = 'loan_votes/${LoanPlans.voteId(loanId, uid)}';
    // A vote already recorded (a retry after a lost answer) counts once.
    if (await _existing(path) != null) return;
    final loan = await _loanOnce(loanId);
    if (loan == null) throw const FinanceException('state_changed');
    final String? problem = await _loansRefusal() ?? LoanChecks.vote(loan, uid, now: DateTime.now(), restricted: false);
    if (problem != null) throw FinanceException(problem);
    try {
      await _commit(LoanPlans.vote(loan, uid, approve: approve, comment: comment));
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied' && await _existing(path) != null) return;
      rethrow;
    }
    unawaited(_syncOffer(loanId));
  });

  /// Closes the vote (a participant, once it ended or everyone voted):
  /// `funding` or `rejected`. Returns the loan's status after it.
  static Future<String> closeVote(String loanId) => _guard(() async {
    final String uid = _signedIn();
    final loan0 = await _loanOnce(loanId);
    final cfg = await config(regionId: loan0 == null ? null : _regionOf(loan0), underWay: true);
    if (cfg == null) throw const FinanceException('state_changed');
    final r = await _transaction((tx) async {
      final loan = _parse(await tx.get(_loanRef(loanId)));
      if (loan == null) throw const FinanceException('state_changed');
      // Closed already by another member: nothing to do.
      if (loan.status != 'voting') return (loan, loan.status, false);
      final String? problem = LoanChecks.closeVote(loan, uid, now: DateTime.now());
      if (problem != null) throw FinanceException(problem);
      final plan = LoanPlans.closeVote(loan, quorumPercent: cfg.quorumPercent, approvalPercent: cfg.approvalPercent);
      _write(tx, plan.writes);
      return (loan, plan.status, true);
    });
    unawaited(_syncOffer(loanId));
    if (r.$3) unawaited(_afterVote(r.$1, r.$2, uid));
    return r.$2;
  });

  /// A lender funds [amount] of the loan, paid from their wallet or by the
  /// gateway payment [funding]. [requestKey] (FinanceRequestKeys) makes a
  /// retry of the same request find the funding it already made. The last
  /// funder also issues the agreement. Returns the payment sheet's reply.
  /// [currency] and [regionId] are the loan's, as the lender saw it: a gateway
  /// payment is kept in their wallet even when the loan cannot be read any more.
  static Future<Map<String, dynamic>> fund(
    String loanId,
    int amount,
    FinanceFunding funding,
    String requestKey, {
    required String currency,
    required String regionId,
  }) => _guard(() async {
    final String uid = _signedIn();
    Future<Map<String, dynamic>?> done() async {
      for (final f in await _myFundingsOnce(loanId)) {
        if (f['requestKey'] == requestKey) return {'status': 'succeeded', 'reference': f['reference'] ?? ''};
      }
      return null;
    }

    final before = await done();
    if (before != null) return before;
    Loan? loan0;
    try {
      loan0 = await _openToLenders(() => _loanOnce(loanId));
      if (loan0 == null) throw const FinanceException('state_changed');
      return await _fund(uid, loan0, amount, await FinancePaymentService.payerOf(funding, _existing), requestKey, done);
    } on FinanceException catch (e) {
      if (_final.contains(e.reason)) {
        // The same funding made by a first attempt whose answer was lost.
        final again = await done();
        if (again != null) return again;
        // A gateway payment already taken is never lost: when the loan
        // can no longer take it, it goes to the user's wallet.
        if (funding.isGateway) {
          final String? region = loan0 != null ? _regionOf(loan0) : (regionId.isNotEmpty ? regionId : FinanceRegion.currentId);
          final kept = await _keepInWallet(uid, funding, loan0?.currency ?? currency, amount, 'loan_fundings', loanId, region);
          // F36: lending was switched off once the gateway had taken the money.
          final String? off = e.serviceOffText;
          return off == null ? kept : FinancePaymentService.kept(kept, off);
        }
      }
      rethrow;
    }
  });

  /// [read], of a loan being lent on: a Loan Centre loan is read by everyone only
  /// while it is being funded (F25), so a refusal says that someone else
  /// completed it, or that it ended. That read only: a refused write stays a refusal.
  static Future<T> _openToLenders<T>(Future<T> Function() read) async {
    try {
      return await read();
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') throw const FinanceException('state_changed');
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> _fund(String uid, Loan loan0, int amount, FinanceFunding funding, String requestKey, Future<Map<String, dynamic>?> Function() done) async {
    final String loanId = loan0.id;
    final String? blocked = await _loansRefusal();
    if (blocked != null) throw FinanceException(blocked);
    // F36: lending in a loan, refused while lending is switched off in the
    // loan's region (a gateway payment already taken goes to the wallet: [fund]).
    await FinanceRegion.requireOn(FinanceModules.lending, regionId: _regionOf(loan0));
    final cfg = await config(regionId: _regionOf(loan0), underWay: true);
    if (cfg == null) throw const FinanceException('state_changed');
    final wallet = await FinanceLedger.wallet(uid, loan0.currency, db: _db);
    if (funding.isWallet && !wallet.exists) throw const FinanceException('insufficient_funds');
    // F17: the pocket the lender chose pays instead of the wallet.
    final pocket = funding.isPocket ? await FinancePaymentService.requireSource(funding, loan0.currency, amount) : null;
    final String payer = pocket?.id ?? wallet.id;
    // The lender's next funding of this loan: `{loanId}_{uid}_{n}`.
    final int n = (await _myFundingsOnce(loanId)).length + 1;
    final DateTime now = DateTime.now();
    final ({Loan loan, FinancePosting posting, bool last}) r;
    try {
      r = await _transaction((tx) async {
          final loan = _parse(await _openToLenders(() => tx.get(_loanRef(loanId))));
          if (loan == null) throw const FinanceException('state_changed');
          final int? balance = funding.isWalletMoney ? _int((await tx.get(_db.doc('financial_accounts/$payer'))).data()?['balance']) : null;
          final String? problem = LoanChecks.fund(loan, uid, amount, restricted: false, walletBalance: balance);
          if (problem != null) throw FinanceException(problem);
          final bool last = loan.fundedAmount + amount >= loan.amount;
          final posting = LoanPlans.fund(
            loan: loan,
            uid: uid,
            amount: amount,
            n: n,
            requestKey: requestKey,
            txId: FinancePaymentService.txIdOf(requestKey),
            funding: funding,
            walletId: payer,
            fundingSource: pocket?.fundingSource,
            // Only fundings credit the loan account: none yet = no account yet.
            loanAccountExists: loan.fundedAmount > 0,
            agreement: last ? LoanPlans.agreement(loan, cfg, now) : null,
          );
          _write(tx, FinanceRegion.stamp(posting.writes, _regionOf(loan)));
          return (loan: loan, posting: posting, last: last);
        });
    } on FirebaseException catch (e) {
      // The same funding made by a first attempt whose answer was lost.
      if (e.code == 'permission-denied') {
        final again = await done();
        if (again != null) return again;
        // Completed by someone else between the read and the write: what the
        // loan is now says so. Otherwise the refusal stays one.
        final left = await _openToLenders(() => _loanOnce(loanId));
        final String? problem = left == null ? 'state_changed' : LoanChecks.fund(left, uid, amount, restricted: false);
        if (problem != null) throw FinanceException(problem);
      }
      rethrow;
    }
    if (r.last) {
      unawaited(_afterFunded(r.loan));
      // Waited for: no later step of this lender's would take the copy out of
      // `funding` (the list), should the app be closed now. Not for ever:
      // the loan is funded whatever happens to its copy.
      await TransactionGuard.after(() => _syncOffer(loanId));
    } else {
      unawaited(_syncOffer(loanId));
    }
    return {'status': 'succeeded', 'reference': r.posting.reference};
  }

  /// The borrower accepts the agreement [version] they were shown; the loan
  /// is paid out into their wallet in the same transaction.
  static Future<void> acceptAgreement(String loanId, int version) => _guard(() => FinanceRequestKeys.run<void>(
        'loan.accept:$loanId:$version',
        (key) => _acceptAgreement(loanId, version, FinancePaymentService.txIdOf(key)),
        checks: (key) => [GuardCheck('loan_disbursements/$loanId'), FinanceRequestKeys.posted(key)],
      ));

  static Future<void> _acceptAgreement(String loanId, int version, String txId) async {
    final String uid = _signedIn();
    final String? blocked = await _loansRefusal();
    if (blocked != null) throw FinanceException(blocked);
    final loan0 = await _loanOnce(loanId);
    if (loan0 == null) throw const FinanceException('state_changed');
    // F38: the dates of a loan with the borrower's terms are set now, at
    // least the region's days apart ([LoanPlans.schedule]).
    final int minDays = loan0.termsChosenByBorrower ? await _minDaysBetween(_regionOf(loan0)) : BorrowerTerms.defaultMinDaysBetween;
    final wallet = await FinanceLedger.wallet(uid, loan0.currency, db: _db);
    final r = await _transaction((tx) async {
      final loan = _parse(await tx.get(_loanRef(loanId)));
      final agreement = (await tx.get(_db.collection('loan_agreements').doc(loanId))).data();
      if (loan == null) throw const FinanceException('state_changed');
      // Accepted already (a retry after a lost answer).
      if (loan.status != 'agreement_pending' && agreement?['acceptedAt'] != null && _int(agreement?['version']) == version) return null;
      final String? problem = LoanChecks.accept(loan, uid, agreement, version, restricted: false, loanBalance: loan.fundedAmount);
      if (problem != null) throw FinanceException(problem);
      final posting = LoanPlans.accept(
        loan: loan,
        agreement: agreement!,
        uid: uid,
        walletId: wallet.id,
        walletExists: wallet.exists,
        now: DateTime.now(),
        txId: txId,
        minDaysBetween: minDays,
      );
      _write(tx, FinanceRegion.stamp(posting.writes, _regionOf(loan)));
      return loan;
    });
    unawaited(_syncOffer(loanId));
    if (r != null) unawaited(_notify('loan_disbursed', r.lenderIds, r, {'amount': FinanceMoney.format(r.fundedAmount, r.currency)}, except: uid));
    // The fees kept from the pay-out (F18), each its own posting. The pay-out
    // is done whatever happens here: what is left is posted next time.
    await TransactionGuard.after(() => settleDisbursementFees(loanId));
  }

  /// Posts the fees kept from a loan's pay-out that are not posted yet (F18,
  /// spec section 3): origination fee, insurer's premium, brokerage, one
  /// transaction each, recorded on `loan_disbursements/{loanId}` so none is
  /// ever posted twice. The borrower only; nothing to do for an older loan.
  /// Returns how many were posted.
  static Future<int> settleDisbursementFees(String loanId) => _guard(() async {
    final String uid = _signedIn();
    final loan0 = await _loanOnce(loanId);
    if (loan0 == null || loan0.fees == null || loan0.borrowerId != uid) return 0;
    final ref = _db.collection('loan_disbursements').doc(loanId);
    int posted = 0;
    for (final fee in LoanPlans.disbursementFees) {
      final bool insurer = fee.type == 'loan_insurance_premium';
      // The insurer's account is read outside the transaction, as a wallet is
      // (one the rules do not let the borrower read exists).
      final bool insurerExists = !insurer || await _accountExists(LoanPlans.insurerAccountId(loan0.currency));
      final bool done = await _transaction((tx) async {
        final loan = _parse(await tx.get(_loanRef(loanId)));
        final record = (await tx.get(ref)).data();
        if (loan == null || record == null) return false;
        if (!LoanPlans.pendingFees(record).any((f) => f.type == fee.type)) return false;
        final posting = LoanPlans.disbursementFee(loan: loan, disbursement: record, fee: fee, uid: uid, insurerExists: insurerExists);
        _write(tx, FinanceRegion.stamp(posting.writes, _regionOf(loan)));
        return true;
      });
      if (done) posted++;
    }
    return posted;
  });

  /// Whether the account [id] exists: a missing one reads as missing, one
  /// the rules hide from this user is refused, so it exists.
  static Future<bool> _accountExists(String id) async {
    try {
      return await FinanceLedger.exists(id, db: _db);
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return true;
      rethrow;
    }
  }

  /// The borrower repays [amount] from their wallet or by the gateway
  /// payment [funding] (`loan_repayments/{loanId}_{requestKey}`, once).
  static Future<Map<String, dynamic>> repay(String loanId, int amount, FinanceFunding funding, String requestKey) => _guard(() async {
    final String uid = _signedIn();
    final String path = 'loan_repayments/${LoanPlans.repaymentId(loanId, requestKey)}';
    Future<Map<String, dynamic>?> done() async {
      final d = await _existing(path);
      return d == null ? null : {'status': 'succeeded', 'reference': d['reference'] ?? ''};
    }

    final before = await done();
    if (before != null) return before;
    final loan0 = await _loanOnce(loanId);
    if (loan0 == null) throw const FinanceException('state_changed');
    try {
      return await _repay(uid, loan0, amount, await FinancePaymentService.payerOf(funding, _existing), requestKey, done);
    } on FinanceException catch (e) {
      // A gateway payment already taken is never lost: when the loan
      // can no longer take it, it goes to the user's wallet.
      if (funding.isGateway && _final.contains(e.reason)) {
        // The same repayment made by a first attempt whose answer was lost
        // (it is also why the amount may no longer fit).
        final again = await done();
        if (again != null) return again;
        return _keepInWallet(uid, funding, loan0.currency, amount, 'loan_repayments', loanId, _regionOf(loan0));
      }
      rethrow;
    }
  });

  static Future<Map<String, dynamic>> _repay(String uid, Loan loan0, int amount, FinanceFunding funding, String requestKey, Future<Map<String, dynamic>?> Function() done) async {
    final String loanId = loan0.id;
    final wallet = await FinanceLedger.wallet(uid, loan0.currency, db: _db);
    if (funding.isWallet && !wallet.exists) throw const FinanceException('insufficient_funds');
    // F17: the pocket the borrower chose pays instead of the wallet.
    final pocket = funding.isPocket ? await FinancePaymentService.requireSource(funding, loan0.currency, amount) : null;
    final String payer = pocket?.id ?? wallet.id;
    final ({Loan loan, FinancePosting posting}) r;
    try {
      r = await _transaction((tx) async {
        final loan = _parse(await tx.get(_loanRef(loanId)));
        if (loan == null) throw const FinanceException('state_changed');
        final int? balance = funding.isWalletMoney ? _int((await tx.get(_db.doc('financial_accounts/$payer'))).data()?['balance']) : null;
        final installments = _installments((await tx.get(_db.collection('loan_schedules').doc(loanId))).data());
        final String? problem = LoanChecks.repay(loan, uid, amount, walletBalance: balance);
        if (problem != null) throw FinanceException(problem);
        final posting = LoanPlans.repay(
            loan: loan, uid: uid, amount: amount, requestKey: requestKey, txId: FinancePaymentService.txIdOf(requestKey), funding: funding, walletId: payer, fundingSource: pocket?.fundingSource, installments: installments);
        _write(tx, FinanceRegion.stamp(posting.writes, _regionOf(loan)));
        return (loan: loan, posting: posting);
      });
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') {
        final again = await done();
        if (again != null) return again;
      }
      rethrow;
    }
    unawaited(_syncOffer(loanId));
    unawaited(_afterRepaid(r.loan, amount, uid));
    return {'status': 'succeeded', 'reference': r.posting.reference};
  }

  /// Refusals a retry cannot change (the loan moved on, the amount no
  /// longer fits, the user is restricted).
  /// F36: `service_off` too (lending switched off while a gateway payment was
  /// taken): that payment goes to the wallet.
  static const Set<String> _final = {'state_changed', 'amount_out_of_range', 'finance_restricted', 'guarantor_debt_owed', 'guarantor_cannot_lend', 'service_off'};

  /// The gateway payment [funding] the loan could not take, deposited into
  /// the user's wallet (once per gateway payment: `wallet_operations/{receiptId}`).
  static Future<Map<String, dynamic>> _keepInWallet(String uid, FinanceFunding funding, String currency, int amount, String purposeKind, String purposeId, String? regionId) async {
    final String? id = funding.receiptId;
    if (id == null) throw const FinanceException('state_changed');
    String reference = (await _existing('wallet_operations/$id'))?['reference']?.toString() ?? '';
    if (reference.isEmpty) {
      final wallet = await FinanceLedger.wallet(uid, currency, db: _db);
      final writes = FinanceRegion.stamp(
          FinancePay.gatewayDeposit(
            uid: uid,
            currency: currency,
            walletId: wallet.id,
            walletExists: wallet.exists,
            amount: amount,
            funding: funding,
            purposeKind: purposeKind,
            purposeId: purposeId,
          ),
          regionId);
      await _commit(writes);
      reference = writes.first.data['reference']?.toString() ?? '';
    }
    return {'status': 'succeeded', 'reference': reference, 'instructions': "The loan could no longer take this payment: the money was put in your Spideli Finance wallet.".tr};
  }

  /// The borrower pays their guarantor back [amount] of what they owe on
  /// [loanId] (F35), from their own Finance wallet in the debt's currency,
  /// in ONE transaction ([LoanPlans.reimburseGuarantor]). Read in it: the
  /// debt, the user's wallet, the guarantor's (opened by this credit when
  /// missing; one frozen or closed cannot take it:
  /// `guarantor_wallet_inactive`), the user's restriction and every other
  /// debt of theirs (listed from the server); with the last of what they
  /// owe, a restriction set because a guarantor paid is lifted, never
  /// another. Each payment has its own request key: a lost answer is read
  /// back (the posting, or the debt naming it), never paid twice. The
  /// guarantor is told once. Returns `{status, reference, txId}`.
  static Future<Map<String, dynamic>> reimburseGuarantor(String loanId, int amount) => _guard(() => FinanceRequestKeys.send(
        'loan.guarantor_reimburse',
        loanId,
        amount,
        const {'method': 'wallet'},
        (key) => _reimburseGuarantor(loanId, amount, FinancePaymentService.txIdOf(key)),
        checks: (key) => [
          FinanceRequestKeys.posted(key),
          GuardCheck('loan_guarantor_debts/$loanId', field: 'lastReimbursementTxId', values: [FinancePaymentService.txIdOf(key)]),
        ],
      ));

  static Future<Map<String, dynamic>> _reimburseGuarantor(String loanId, int amount, String txId) async {
    final String uid = _signedIn();
    final String path = 'loan_guarantor_debts/$loanId';
    Map<String, dynamic> reply(String reference) => {'status': 'succeeded', 'reference': reference, 'txId': txId};
    // Made already by this very request (its answer was lost).
    final String? before = await _reimbursed(path, txId);
    if (before != null) {
      _tellReimbursed(loanId, txId, amount);
      return reply(before);
    }
    final GuarantorDebt? debt0 = GuarantorDebt.fromMap(await _existing(path), loanId);
    final String? problem0 = LoanChecks.reimburseGuarantor(debt0, uid, amount);
    if (problem0 != null) throw FinanceException(problem0);
    final GuarantorDebt debt = debt0!;
    // Every other debt of the user: listed here (a query), each read again in
    // the transaction. From the server only: a list from the phone's cache
    // could miss one and lift the restriction too soon. Not read: nothing
    // was sent, and the user tries again.
    final Set<String> others;
    try {
      final listed = await _db.collection('loan_guarantor_debts').where('borrowerId', isEqualTo: uid).get(const GetOptions(source: Source.server)).timeout(FinanceLedger.readLimit);
      others = {for (final d in listed.docs) d.id}..remove(loanId);
    } catch (e) {
      if (TransactionGuard.failureOf(e) == TransactionFailure.unconfirmed) throw const OfflineException();
      rethrow;
    }
    final String mine = FinanceLedger.walletId(uid, debt.currency);
    final String theirs = FinanceLedger.walletId(debt.guarantorId, debt.currency);
    // The rules let only its owner read an existing wallet: the transaction
    // then credits it unread, and a refusal of it is that wallet's.
    bool theirsUnread = false;
    ({GuarantorDebt? after, String reference}) r;
    try {
      r = await _transaction((tx) async {
        final GuarantorDebt? now = GuarantorDebt.fromMap((await tx.get(_db.doc(path))).data(), loanId);
        // Made by an earlier attempt of this request.
        if (now != null && now.lastReimbursementTxId == txId) return (after: now, reference: '');
        final String? problem = LoanChecks.reimburseGuarantor(now, uid, amount);
        if (problem != null) throw FinanceException(problem);
        // The wallets were named for this currency and this guarantor.
        if (now!.currency != debt.currency || now.guarantorId != debt.guarantorId) throw const FinanceException('state_changed');
        final String? poor = LoanChecks.reimbursementWallet((await tx.get(_db.doc('financial_accounts/$mine'))).data(), uid: uid, currency: now.currency, amount: amount);
        if (poor != null) throw FinanceException(poor);
        final w = await _guarantorWalletTx(tx, theirs);
        theirsUnread = w.unread;
        if (w.exists && !w.unread && w.status != 'active') throw const FinanceException('guarantor_wallet_inactive');
        final FinanceRestrictionInfo? restriction = FinanceRestriction.of((await tx.get(_db.collection('users').doc(uid))).data());
        final GuarantorDebt after = now.after(amount);
        final List<GuarantorDebt> debts = [after];
        for (final String id in others) {
          final GuarantorDebt? d = GuarantorDebt.fromMap((await tx.get(_db.doc('loan_guarantor_debts/$id'))).data(), id);
          if (d != null && d.borrowerId == uid) debts.add(d);
        }
        final bool lift = restriction != null && LoanPlans.liftsGuarantorRestriction(source: restriction.source, restrictionLoanId: restriction.loanId, debtsAfter: debts);
        final p = LoanPlans.reimburseGuarantor(debt: now, uid: uid, amount: amount, guarantorWalletExists: w.exists, liftRestriction: lift, txId: txId);
        _write(tx, FinanceRegion.stamp(p.writes, now.regionId.isNotEmpty ? now.regionId : FinanceRegion.currentId));
        return (after: after, reference: p.reference);
      });
    } on FinanceException {
      // A clear refusal: nothing was written.
      rethrow;
    } catch (e) {
      // The answer was lost: the payment may be made. Read it back.
      final String? again = await _reimbursed(path, txId).catchError((Object _) => null);
      if (again == null) {
        // Refused, with everything else read and checked: the guarantor's
        // wallet, which this user cannot read, is frozen or closed.
        if (theirsUnread && e is FirebaseException && e.code == 'permission-denied') throw const FinanceException('guarantor_wallet_inactive');
        throw FinancePaymentService.mapError(e);
      }
      r = (after: null, reference: again);
    }
    _tellReimbursed(loanId, txId, amount, after: r.after);
    return reply(r.reference);
  }

  /// The payments back whose guarantor was told this session: one found
  /// made after a lost answer is told once, never again.
  static final Set<String> _toldReimbursements = {};

  /// Tells the guarantor of the debt of [loanId] that the payment [txId]
  /// gave them [amount] back (`loan_guarantor_reimbursed`), once: [after] is
  /// the debt as it left it, read again when not known (a payment found made).
  static void _tellReimbursed(String loanId, String txId, int amount, {GuarantorDebt? after}) {
    if (!_toldReimbursements.add(txId)) return;
    unawaited(() async {
      final GuarantorDebt? d = after ?? GuarantorDebt.fromMap(await _existing('loan_guarantor_debts/$loanId').catchError((Object _) => null), loanId);
      if (d == null) {
        // Not told: a later read-back of it may.
        _toldReimbursements.remove(txId);
        return;
      }
      await _notifyLoan('loan_guarantor_reimbursed', [d.guarantorId], loanId, {
        'amount': FinanceMoney.format(amount, d.currency),
        'borrowerName': await _name(d.borrowerId),
        'remaining': FinanceMoney.format(d.owed, d.currency),
      });
    }());
  }

  /// The reference of the payment back [txId] when it was made: its
  /// posting's, '' when only the debt at [path] names it; null when it was not.
  static Future<String?> _reimbursed(String path, String txId) async {
    final posting = await _existing('ledger_transactions/$txId');
    if (posting != null) return posting['reference']?.toString() ?? '';
    return (await _existing(path))?['lastReimbursementTxId'] == txId ? '' : null;
  }

  /// The guarantor's wallet [id] as the borrower finds it in the transaction
  /// [tx] (opened by the credit only when nobody opened it meanwhile): one
  /// the rules hide from them ([unread]) exists, and its status is not known.
  static Future<({bool exists, bool unread, String status})> _guarantorWalletTx(Transaction tx, String id) async {
    try {
      final w = await tx.get(_db.doc('financial_accounts/$id'));
      return (exists: w.exists, unread: false, status: (w.data()?['status'] ?? '').toString());
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return (exists: true, unread: true, status: '');
      rethrow;
    }
  }

  /// A lender collects their share of the repayments received so far into
  /// their wallet: one posting per funding (each is checked against its own
  /// share). Returns `{status, reference, amount}`.
  static Future<Map<String, dynamic>> collect(String loanId) => _guard(() async {
    await TransactionGuard.requireOnline();
    final mine = await _myFundingsOnce(loanId);
    return FinanceRequestKeys.run(
      'loan.collect:$loanId',
      (key) => _collect(loanId, FinancePaymentService.txIdOf(key)),
      // The payout of one of the fundings, as they are now.
      checks: (key) => [for (final f in mine) GuardCheck('ledger_transactions/${_collectTxId(FinancePaymentService.txIdOf(key), f, 'payout')}')],
      limit: TransactionGuard.gatewayLimit,
    );
  });

  /// The id of the posting [kind] of funding [f] in the collection [tx]: the
  /// same on a retry, another once the funding's totals moved.
  static String _collectTxId(String tx, Map<String, dynamic> f, String kind) {
    final String n = '${f['id']}'.split('_').last;
    final int before = _int(f[kind == 'commission' ? 'commissionWithheld' : kind == 'late' ? 'lateFeeWithheld' : 'collected']);
    return '${tx}_${kind[0]}${n}_${before.toRadixString(36)}';
  }

  static Future<Map<String, dynamic>> _collect(String loanId, String tx) async {
    final String uid = _signedIn();
    final loan0 = await _loanOnce(loanId);
    if (loan0 == null) throw const FinanceException('state_changed');
    final wallet = await FinanceLedger.wallet(uid, loan0.currency, db: _db);
    bool walletExists = wallet.exists;
    int total = 0;
    String reference = '';
    Object? refused;
    for (final f in await _myFundingsOnce(loanId)) {
      // Spideli's commission and late fee share first (F18), then the payout:
      // one posting each (they all leave the loan account), each worked out
      // again from the funding's totals, so a retry only does what is left.
      for (final kind in const ['commission', 'late', 'payout']) {
        final (int, String)? r;
        try {
          r = await _transaction((t) async {
          final loan = _parse(await t.get(_loanRef(loanId)));
          final snap = await t.get(_db.collection('loan_fundings').doc(f['id'].toString()));
          if (loan == null || snap.data() == null) return null;
          final funding = {...snap.data()!, 'id': snap.id};
          if (funding['lenderId'] != uid || (funding['status'] ?? 'succeeded') != 'succeeded') return null;
          final installments = LenderShare.withholds(loan) ? _installments((await t.get(_db.collection('loan_schedules').doc(loanId))).data()) : null;
          final parts = LenderShare.parts(loan, funding, installments: installments);
          final int amount = switch (kind) {
            'commission' => parts.commissionNow,
            'late' => parts.lateNow,
            _ => parts.payNow,
          };
          if (amount <= 0) return null;
          final posting = kind == 'payout'
              ? LoanPlans.collect(
                  loan: loan, funding: funding, uid: uid, amount: amount, walletId: wallet.id, walletExists: walletExists, txId: _collectTxId(tx, funding, kind))
              : LoanPlans.withhold(loan: loan, funding: funding, uid: uid, kind: kind, amount: amount, txId: _collectTxId(tx, funding, kind));
          _write(t, FinanceRegion.stamp(posting.writes, _regionOf(loan)));
          return (amount, posting.reference);
          });
        } on FirebaseException catch (e) {
          // One part refused: the parts already posted stay, the other
          // fundings are still collected; the refusal is shown only when
          // nothing was paid out.
          if (e.code != 'permission-denied') rethrow;
          refused ??= e;
          log('finance: loan $loanId $kind not collected (${e.code})');
          break;
        }
        if (r != null && kind == 'payout') {
          total += r.$1;
          reference = r.$2;
          walletExists = true;
        }
      }
    }
    if (total == 0 && refused != null) throw const FinanceException('permission_denied');
    if (total == 0) throw const FinanceException('nothing_to_collect');
    return {'status': 'succeeded', 'reference': reference, 'amount': total};
  }

  // ── Notifications (template pushes, `dynamic_notification`) ────────────

  static Future<void> _afterVote(Loan l, String status, String by) async {
    final values = {'amount': FinanceMoney.format(l.amount, l.currency), 'groupName': l.groupName, 'borrowerName': await _name(l.borrowerId)};
    if (status == 'funding') {
      await _notify('loan_approved', [l.borrowerId], l, values, except: by);
      await _notify('loan_funding_open', l.eligibleVoterIds, l, values, except: by);
    } else {
      await _notify('loan_rejected', [l.borrowerId], l, {...values, 'reason': 'vote'}, except: by);
    }
  }

  static Future<void> _afterFunded(Loan l) async {
    final values = {'amount': FinanceMoney.format(l.amount, l.currency)};
    await _notify('loan_funded', [l.borrowerId], l, values);
    await _notify('loan_agreement_ready', [l.borrowerId], l, values);
  }

  static Future<void> _afterRepaid(Loan l, int amount, String by) async {
    final String own = await _name(l.borrowerId);
    // The lenders of an anonymous Loan Centre loan never read who borrowed (F25).
    final String name = l.isLoanCentre && l.anonymous ? 'A member' : own;
    final String paid = FinanceMoney.format(amount, l.currency);
    // The borrower's receipt.
    await _notify('loan_repayment_received', [l.borrowerId], l, {'amount': paid, 'borrowerName': own});
    await _notify('loan_lender_repayment', l.lenderIds, l, {'amount': paid, 'borrowerName': name}, except: by);
    if (l.outstandingAmount - amount <= 0) {
      await _notify('loan_repaid', [l.borrowerId, ...l.lenderIds], l, {'amount': FinanceMoney.format(l.amount, l.currency), 'borrowerName': name}, except: by);
    }
  }

  /// A member's full name (`users/{uid}`), '' when it cannot be read: the
  /// borrower's view of their guarantor (F15).
  static Future<String> nameOf(String uid) => _name(uid);

  static Future<String> _name(String uid) async {
    try {
      final u = (await _db.collection('users').doc(uid).get()).data() ?? const {};
      return '${u['firstName'] ?? ''} ${u['lastName'] ?? ''}'.trim();
    } catch (_) {
      return '';
    }
  }

  /// [type] to each of [to] (but [except]) who has a device and has not
  /// turned loan pushes off (`financeNotificationPrefs.push.loans`). Never fails
  /// the step it follows.
  static Future<void> _notify(String type, Iterable<String> to, Loan l, Map<String, String> values, {String? except}) =>
      _notifyLoan(type, to, l.id, values, except: except);

  /// Tests: told of each push a loan step sends (its type, recipient and values).
  @visibleForTesting
  static void Function(String type, String to, Map<String, String> values)? debugPushed;

  /// [_notify] for the loan [loanId].
  static Future<void> _notifyLoan(String type, Iterable<String> to, String loanId, Map<String, String> values, {String? except}) async {
    for (final id in to.toSet()) {
      if (id.isEmpty || id == except) continue;
      debugPushed?.call(type, id, values);
      try {
        final u = (await _db.collection('users').doc(id).get()).data();
        if (u == null) continue;
        if (!FinanceNotificationPrefs.allows(u, FinanceNotificationPrefs.push, FinanceNotificationPrefs.loans)) continue;
        await SendNotification.sendFcmMessage(
          type,
          (u['fcmToken'] ?? '').toString(),
          {'source': 'finance', 'loanId': loanId},
          recipient: PushRecipient.customer,
          placeholders: values,
        );
      } catch (e) {
        log('finance push "$type" not sent (${e.runtimeType})');
      }
    }
  }

  // ── Helpers ───────────────────────────────────────────────────────────

  static String _signedIn() {
    final String uid = _uid;
    if (uid.isEmpty) throw const FinanceException('sign_in_required');
    return uid;
  }

  static DocumentReference<Map<String, dynamic>> _loanRef(String id) => _db.collection('loan_applications').doc(id);

  static Future<Loan?> _loanOnce(String id) async => _parse(await _loanRef(id).get().timeout(FinanceLedger.readLimit));

  static Future<List<Map<String, dynamic>>> _myFundingsOnce(String loanId) async => (await _myFundingsQuery(loanId).get().timeout(FinanceLedger.readLimit)).docs.map((d) => {...d.data(), 'id': d.id}).toList();

  /// Why the admin's restriction refuses the user's loan steps (apply,
  /// vote, lend, accept the agreement), or null when it does not cover loans.
  /// F35: set because a guarantor paid for them, "Pay your guarantor back first".
  static Future<String?> _loansRefusal() async {
    final FinanceRestrictionInfo? r = await _restriction();
    return (r?.covers(FinanceRestriction.loans) ?? false) ? LoanChecks.restriction(owesGuarantor: r!.isGuarantorPaid) : null;
  }

  /// The admin's restriction of the user (`users/{uid}.financeRestriction`), or null.
  static Future<FinanceRestrictionInfo?> _restriction() async =>
      FinanceRestriction.of((await _db.collection('users').doc(_uid).get().timeout(FinanceLedger.readLimit)).data());

  /// The document at [path], or null when it does not exist (a document the
  /// rules let only its participants read cannot be read before it exists).
  static Future<Map<String, dynamic>?> _existing(String path) async {
    try {
      return (await _db.doc(path).get().timeout(FinanceLedger.readLimit)).data();
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return null;
      rethrow;
    }
  }

  /// Brings the anonymous copy of the loan up to date once a step went
  /// through ([LoanPlans.offerSync]), from the loan as it is then: two
  /// lenders at once never leave an older amount or status behind. A failure
  /// stays here: the step is done.
  static Future<void> _syncOffer(String loanId) async {
    try {
      await FinanceLedger.transaction<void>((tx) async {
        final loan = _parse(await tx.get(_loanRef(loanId)));
        if (loan != null) _write(tx, [LoanPlans.offerSync(loan)]);
      }, db: _db);
    } catch (e) {
      log('finance: loan offer $loanId not updated (${e.runtimeType})');
    }
  }

  /// [writes] all or nothing, online only: never a batch, which would be
  /// queued offline and sent later (F27).
  static Future<void> _commit(List<FinanceWrite> writes) => FinanceLedger.commit(writes, db: _db);

  static void _write(Transaction tx, Iterable<FinanceWrite> writes) => FinanceLedger.applyTx(tx, writes, db: _db);

  /// Runs [body] in a transaction (retried by Firestore when the loan
  /// changed meanwhile); a [FinanceException] it throws comes out as is,
  /// with nothing written.
  static Future<T> _transaction<T>(Future<T> Function(Transaction tx) body) async {
    FinanceException? refused;
    T? result;
    try {
      result = await FinanceLedger.transaction<T?>((tx) async {
        refused = null;
        try {
          return await body(tx);
        } on FinanceException catch (e) {
          refused = e;
          return null;
        }
      }, db: _db);
    } catch (_) {
      // Ending a transaction that wrote nothing can fail too: the refusal is
      // what happened.
      if (refused == null) rethrow;
    }
    if (refused != null) throw refused!;
    return result as T;
  }

  /// [action], with a refusal of the security rules as
  /// `FinanceException('permission_denied')`.
  static Future<T> _guard<T>(Future<T> Function() action) async {
    FinanceException.tellGuard();
    try {
      return await action();
    } on FirebaseException catch (e, st) {
      if (e.code == 'permission-denied') Error.throwWithStackTrace(const FinanceException('permission_denied'), st);
      rethrow;
    }
  }
}
