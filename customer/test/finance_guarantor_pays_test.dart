// ignore_for_file: subtype_of_sealed_class
// F35 (APP-SPEC-F35-GUARANTOR-PAYS): the guarantor pays when the borrower does
// not. The admin's daily job takes a late instalment from the guarantor's
// Finance wallet (never the app); the app shows it to both of them, and the
// borrower pays the guarantor back in ONE transaction, which lifts the
// restriction the payment set once every guarantor is paid back.
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/lang/app_ar.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_restriction.dart';
import 'package:customer/screen_ui/finance/finance_widgets.dart';
import 'package:customer/screen_ui/finance/guarantor_screens.dart';
import 'package:customer/screen_ui/finance/lending_screens.dart';
import 'package:customer/screen_ui/finance/transactions_screen.dart';
import 'package:customer/service/finance_account_marks.dart';
import 'package:customer/service/finance_group_service.dart';
import 'package:customer/service/finance_lending_service.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/account_status.dart';
import 'package:customer/utils/finance_lending_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [real], whose transactions reach the server but whose answer is lost while
/// [loseAnswer] (and nothing can be read back while [offline]).
class _LossyDb extends Fake implements FirebaseFirestore {
  _LossyDb(this.real);

  final FakeFirebaseFirestore real;
  bool loseAnswer = false;
  bool goOffline = false;
  bool offline = false;
  int transactions = 0;

  /// Where each list of the user's debts was read from; it fails while [debtListFails].
  final List<Source?> debtLists = [];
  bool debtListFails = false;

  /// The wallets the user cannot read (the rules let only their owner):
  /// a transaction then runs as the server's, and one crediting such a
  /// wallet that is not active is refused at its end, nothing written.
  Set<String> unreadable = const {};

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      path == 'loan_guarantor_debts' ? _DebtsCollection(real.collection(path), this) : real.collection(path);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => offline ? _OfflineDoc() : real.doc(path);

  @override
  Future<T> runTransaction<T>(TransactionHandler<T> transactionHandler, {Duration timeout = const Duration(seconds: 30), int maxAttempts = 5}) async {
    transactions++;
    final T r = unreadable.isEmpty
        ? await real.runTransaction(transactionHandler)
        : await () async {
            final tx = _ServerTx(real, unreadable);
            final T out = await transactionHandler(tx);
            await tx.end();
            return out;
          }();
    await pumpEventQueue();
    if (loseAnswer) {
      loseAnswer = false;
      offline = goOffline;
      throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    }
    return r;
  }
}

class _OfflineDoc extends Fake implements DocumentReference<Map<String, dynamic>> {
  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) =>
      Future.error(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
}

/// [real], where the regions' Finance settings cannot be read (offline).
class _NoSettings extends Fake implements FirebaseFirestore {
  _NoSettings(this.real);

  final FakeFirebaseFirestore real;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => path == 'finance_settings' ? _OfflineCollection() : real.collection(path);
}

class _OfflineCollection extends Fake implements CollectionReference<Map<String, dynamic>> {
  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => _OfflineDoc();
}

/// `loan_guarantor_debts`, whose lists say where they are read from ([_LossyDb.debtLists]).
class _DebtsCollection extends Fake implements CollectionReference<Map<String, dynamic>> {
  _DebtsCollection(this.inner, this.db);

  final CollectionReference<Map<String, dynamic>> inner;
  final _LossyDb db;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => inner.doc(path);

  @override
  Query<Map<String, dynamic>> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) =>
      _DebtsQuery(inner.where(field, isEqualTo: isEqualTo), db);
}

class _DebtsQuery extends Fake implements Query<Map<String, dynamic>> {
  _DebtsQuery(this.inner, this.db);

  final Query<Map<String, dynamic>> inner;
  final _LossyDb db;

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) {
    db.debtLists.add(options?.source);
    return db.debtListFails ? Future.error(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable')) : inner.get(options);
  }

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({bool includeMetadataChanges = false, ListenSource source = ListenSource.defaultSource}) => inner.snapshots();
}

/// A transaction as the server runs it: the documents in [unreadable] are
/// refused to the user once they exist, the writes wait for its end, and
/// there a write to one of them that is not active is refused: nothing is written.
class _ServerTx implements Transaction {
  _ServerTx(this.real, this.unreadable);

  final FakeFirebaseFirestore real;
  final Set<String> unreadable;
  final List<(String, Future<void> Function())> _writes = [];

  static FirebaseException get _denied => FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(DocumentReference<T> ref) async {
    final snap = await ref.get();
    if (unreadable.contains(ref.path) && snap.exists) throw _denied;
    return snap;
  }

  @override
  Transaction set<T>(DocumentReference<T> ref, T data, [SetOptions? options]) {
    _writes.add((ref.path, () => ref.set(data, options)));
    return this;
  }

  @override
  Transaction update(DocumentReference ref, Map<Object, Object?> data) {
    _writes.add((ref.path, () => ref.update(data)));
    return this;
  }

  @override
  Transaction delete(DocumentReference ref) {
    _writes.add((ref.path, () => ref.delete()));
    return this;
  }

  Future<void> end() async {
    for (final (path, _) in _writes) {
      if (unreadable.contains(path) && (await real.doc(path).get()).data()?['status'] != 'active') throw _denied;
    }
    for (final (_, write) in _writes) {
      await write();
    }
  }
}

Matcher _reason(String reason) => throwsA(isA<FinanceException>().having((e) => e.reason, 'reason', reason));

DateTime? _d(dynamic v) => v is Timestamp ? v.toDate() : (v is DateTime ? v : null);

Timestamp _ts(DateTime d) => Timestamp.fromDate(d);

/// The day the examples happen.
final DateTime _now = DateTime(2026, 12, 4, 10);

const Map<String, dynamic> _settings = {
  'currencies': ['XAF'],
  'durationsMonths': [6],
  'repaymentFrequencies': ['monthly'],
  'interest': {'method': 'flat', 'annualPercent': 12},
  'voting': {'quorumPercent': 50, 'approvalPercent': 60, 'durationHours': 48},
  'paymentMethods': ['wallet'],
};

/// What Awa (b) owes Binta (g), who paid 1,100 XAF of the loan l1 for her.
Map<String, dynamic> _debt([Map<String, dynamic> extra = const {}]) => {
      'id': 'l1',
      'loanId': 'l1',
      'borrowerId': 'b',
      'guarantorId': 'g',
      'regionId': 'yde',
      'currency': 'XAF',
      'amount': 1100,
      'repaidAmount': 0,
      'status': 'owed',
      'lastTxId': 'tx_admin_1',
      'lastChargedAt': _ts(DateTime(2026, 11, 27, 6)),
      'createdAt': _ts(DateTime(2026, 11, 27, 6)),
      'updatedAt': _ts(DateTime(2026, 11, 27, 6)),
      ...extra,
    };

GuarantorDebt _debtOf([Map<String, dynamic> extra = const {}]) => GuarantorDebt.fromMap(_debt(extra), '${extra['id'] ?? 'l1'}')!;

/// The restriction the admin's job set when Binta paid for Awa.
Map<String, dynamic> _restriction([Map<String, dynamic> extra = const {}]) => {
      'status': 'restricted',
      'scopes': ['loans'],
      'source': 'guarantor_paid',
      'loanId': 'l1',
      'reason': 'Your guarantor paid a late instalment of your loan.',
      'since': _ts(DateTime(2026, 11, 27, 6)),
      'by': 'system',
      ...extra,
    };

/// Awa's loan, which Binta guarantees.
Loan _loan([Map<String, dynamic> extra = const {}]) => Loan.fromMap({
      'id': 'l1',
      'borrowerId': 'b',
      'borrowerName': 'Awa Ndiaye',
      'status': 'overdue',
      'currency': 'XAF',
      'amount': 100000,
      'outstandingAmount': 60000,
      'durationMonths': 6,
      'repaymentFrequency': 'monthly',
      'purpose': 'business',
      'regionId': 'yde',
      'visibility': 'public',
      'guarantor': {'userId': 'g', 'status': 'accepted', 'signatureName': 'Binta Diallo'},
      'guarantorPaidAmount': 1100,
      'createdAt': _ts(DateTime(2026, 6, 1)),
      ...extra,
    }, _d);

/// Awa's schedule on 4 December 2026 ([_now]).
final List<Map<String, dynamic>> _installments = [
  // Paid: never late.
  {'number': 1, 'dueDate': _ts(DateTime(2026, 11, 1)), 'amount': 1000, 'paidAmount': 1000, 'status': 'paid'},
  // Due 20 November, unpaid, with its penalty: late.
  {'number': 2, 'dueDate': _ts(DateTime(2026, 11, 20)), 'amount': 1000, 'penalty': 100, 'paidAmount': 0, 'status': 'overdue'},
  // Due 25 November, part paid (the app's own status for it): late for the rest.
  {'number': 3, 'dueDate': _ts(DateTime(2026, 11, 25)), 'amountDue': 1100, 'paidAmount': 300, 'status': 'partially_paid'},
  // Due 2 December: late from the 5th only.
  {'number': 4, 'dueDate': _ts(DateTime(2026, 12, 2)), 'amount': 1000, 'paidAmount': 0, 'status': 'pending'},
];

/// The admin's job took 1,100 XAF from Binta's wallet for Awa's loan.
Map<String, dynamic> _payment() => {
      'id': 'tx_admin_1',
      'type': 'loan_repayment',
      'status': 'posted',
      'reference': 'SPL-GUA-0001',
      'currency': 'XAF',
      'lines': [
        {'accountId': 'wallet_g_XAF', 'direction': 'debit', 'amount': 1100},
        {'accountId': 'loan_l1', 'direction': 'credit', 'amount': 1100},
      ],
      'userIds': ['g', 'b'],
      'source': {'kind': 'loan_guarantor_debts', 'id': 'l1'},
      'funding': 'wallet',
      'description': 'Guarantor payment of a late loan instalment',
      'createdBy': 'admin:1',
      'createdAt': _ts(DateTime(2026, 11, 27, 6)),
    };

/// Awa paid Binta back 600 XAF.
Map<String, dynamic> _reimbursement() => {
      ...LoanPlans.reimburseGuarantor(debt: _debtOf(), uid: 'b', amount: 600, guarantorWalletExists: true, liftRestriction: false, txId: 'tx_k1', reference: 'SPL-REI-0001')
          .writes
          .first
          .data,
      'createdAt': _ts(DateTime(2026, 12, 1)),
    };

List<Map<String, dynamic>> _linesOf(Map<String, dynamic> tx) => [for (final l in tx['lines'] as List) Map<String, dynamic>.from(l as Map)];

void main() {
  group('the rule the guarantor signs (A)', () {
    test('the region\'s setting: blank is 7 days and a warning 3 days before; never under 3 days; at most 90 and 30', () {
      (bool, int, int) of(Object? raw) {
        final c = GuarantorCharge.parse(raw);
        return (c.autoCharge, c.chargeAfterDays, c.warnDaysBefore);
      }

      expect(of(null), (false, 7, 3));
      expect(of(const {}), (false, 7, 3));
      expect(of('not a map'), (false, 7, 3));
      expect(of({'autoCharge': true, 'chargeAfterDays': '', 'warnDaysBefore': null}), (true, 7, 3));
      expect(of({'autoCharge': true, 'chargeAfterDays': 1, 'warnDaysBefore': 0}), (true, 3, 0), reason: 'late 3 days after the due date: never sooner');
      expect(of({'autoCharge': true, 'chargeAfterDays': 0}), (true, 3, 3));
      expect(of({'autoCharge': 'true', 'chargeAfterDays': '10', 'warnDaysBefore': '5'}), (true, 10, 5));
      expect(of({'autoCharge': false, 'chargeAfterDays': 120, 'warnDaysBefore': 45}), (false, 90, 30));
      expect(of({'autoCharge': 'yes', 'chargeAfterDays': -4, 'warnDaysBefore': -1}), (false, 3, 0));
      expect(of({'chargeAfterDays': 7.0, 'warnDaysBefore': 'soon'}), (false, 7, 3));
    });

    test('read with the rest of the lending settings, next to the note', () {
      final c = LendingConfig.parse({
        ..._settings,
        'guarantor': {'noteText': 'Je garantis {amount}. {chargeRules}', 'autoCharge': true, 'chargeAfterDays': 10, 'warnDaysBefore': 2},
      })!;
      expect((c.guarantorCharge.autoCharge, c.guarantorCharge.chargeAfterDays, c.guarantorCharge.warnDaysBefore), (true, 10, 2));
      expect(c.guarantorNoteText, 'Je garantis {amount}. {chargeRules}');
      final none = LendingConfig.parse(_settings)!.guarantorCharge;
      expect((none.autoCharge, none.chargeAfterDays, none.warnDaysBefore), (false, 7, 3));
    });

    test('the rule: taken after N days, warned first; or "may take it" when the region does not charge automatically', () {
      const on = GuarantorCharge(autoCharge: true, chargeAfterDays: 7, warnDaysBefore: 3);
      expect(GuarantorNote.chargeRule(on, borrower: ' Awa Ndiaye ', currency: 'XAF'),
          'If Awa Ndiaye does not pay an instalment within 7 days of its due date, Spideli takes it, with its late penalty, from your Finance wallet in XAF. '
          'You are warned 3 days before.');
      expect(GuarantorNote.chargeRule(const GuarantorCharge(autoCharge: true, chargeAfterDays: 10, warnDaysBefore: 1), borrower: 'Awa', currency: 'XAF'),
          endsWith('within 10 days of its due date, Spideli takes it, with its late penalty, from your Finance wallet in XAF. You are warned 1 day before.'));
      expect(GuarantorNote.chargeRule(const GuarantorCharge(autoCharge: true, warnDaysBefore: 0), borrower: 'Awa', currency: 'XAF'), isNot(contains('warned')));
      expect(GuarantorNote.chargeRule(const GuarantorCharge(), borrower: 'Awa', currency: 'EUR'),
          'If Awa does not pay an instalment, Spideli may take it, with its late penalty, from your Finance wallet in EUR.');
      // In the user's language, sentence by sentence.
      final asked = <String>[];
      final String said = GuarantorNote.chargeRule(on, borrower: 'Awa', currency: 'XAF', tr: (key, params) {
        asked.add(key);
        return '[${params.values.join('|')}]';
      });
      expect(asked, [GuarantorNote.ruleAutomatic, GuarantorNote.ruleWarnedDays]);
      expect(said, '[Awa|7|XAF] [3]');
    });

    test('the note signed carries the rule: where the admin put {chargeRules}, else after the text', () {
      const rule = 'If Awa does not pay an instalment, Spideli may take it, with its late penalty, from your Finance wallet in XAF.';
      expect(
          GuarantorNote.fill('I, {guarantor}, guarantee {amount} for {borrower}.\n{chargeRules}\nSigned freely.',
              guarantor: 'Binta', borrower: 'Awa', amount: '100 000 XAF', chargeRule: rule),
          'I, Binta, guarantee 100 000 XAF for Awa.\n$rule\nSigned freely.');
      expect(GuarantorNote.fill('I, {guarantor}, guarantee {amount} for {borrower}.', guarantor: 'Binta', borrower: 'Awa', amount: '100 000 XAF', chargeRule: rule),
          'I, Binta, guarantee 100 000 XAF for Awa.\n\n$rule');
      final byDefault = GuarantorNote.fill(' ', guarantor: 'Binta', borrower: 'Awa', amount: '100 000 XAF', chargeRule: rule);
      expect(byDefault, startsWith('I, Binta, agree to be the guarantor of the loan of 100 000 XAF requested by Awa'));
      expect(byDefault, endsWith('I have read this note and I sign it freely.\n\n$rule'));
      // Without a rule: as before.
      expect(GuarantorNote.fill('Je garantis {amount}.', guarantor: 'B', borrower: 'A', amount: '5 XAF'), 'Je garantis 5 XAF.');
      expect(GuarantorNote.fill('Je garantis {amount}. {chargeRules}', guarantor: 'B', borrower: 'A', amount: '5 XAF', chargeRule: '  '), 'Je garantis 5 XAF.');
    });

    test('the note the guarantor reads and signs is made with the loan region\'s rule', () async {
      final real = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = real;
      FinanceLendingService.debugDb = real;
      Constant.userModel = UserModel(id: 'g', firstName: 'Binta', lastName: 'Diallo');
      addTearDown(() {
        FinanceLendingService.debugDb = null;
        Constant.userModel = null;
      });
      await real.doc('users/b').set({'firstName': 'Awa', 'lastName': 'Ndiaye'});
      await real.doc('finance_settings/yde_lending').set({
        ..._settings,
        'regionId': 'yde',
        'module': 'lending',
        'guarantor': {'autoCharge': true, 'chargeAfterDays': 7, 'warnDaysBefore': 3, 'noteText': 'I, {guarantor}, guarantee {amount} for {borrower}. {chargeRules}'},
      });
      final n = await FinanceLendingService.guarantorNote(_loan({'status': 'guarantor_pending', 'guarantor': {'userId': 'g', 'status': 'invited'}}));
      expect(n.chargeRule,
          'If Awa Ndiaye does not pay an instalment within 7 days of its due date, Spideli takes it, with its late penalty, from your Finance wallet in XAF. '
          'You are warned 3 days before.');
      expect(n.noteText, 'I, Binta Diallo, guarantee ${FinanceMoney.plain(100000, 'XAF')} for Awa Ndiaye. ${n.chargeRule}');
    });

    test('without the region\'s settings (none, or not read) there is no note to sign: never a rule the region did not set', () async {
      final real = FakeFirebaseFirestore();
      FireStoreUtils.fireStore = real;
      FinanceLendingService.debugDb = real;
      Constant.userModel = UserModel(id: 'g', firstName: 'Binta', lastName: 'Diallo');
      addTearDown(() {
        FireStoreUtils.fireStore = real;
        FinanceLendingService.debugDb = null;
        Constant.userModel = null;
      });
      await real.doc('users/b').set({'firstName': 'Awa', 'lastName': 'Ndiaye'});
      final Loan loan = _loan({'status': 'guarantor_pending', 'guarantor': {'userId': 'g', 'status': 'invited'}});
      await expectLater(FinanceLendingService.guarantorNote(loan), _reason('guarantor_note_unavailable'), reason: 'none');
      await real.doc('finance_settings/yde_lending').set({..._settings, 'regionId': 'yde', 'module': 'lending'});
      FireStoreUtils.fireStore = _NoSettings(real);
      await expectLater(FinanceLendingService.guarantorNote(loan), _reason('guarantor_note_unavailable'), reason: 'not read');
      FireStoreUtils.fireStore = real;
      final n = await FinanceLendingService.guarantorNote(loan);
      expect(n.chargeRule, 'If Awa Ndiaye does not pay an instalment, Spideli may take it, with its late penalty, from your Finance wallet in XAF.',
          reason: 'read: this region does not charge automatically');
      expect(n.noteText, endsWith(n.chargeRule));
    });
  });

  group('what is late (B, C)', () {
    test('an instalment is late 3 days after its due date (or marked overdue), for what is left of it with its penalty', () {
      expect(GuarantorLate.overdue(_installments, _now), 1100 + 800);
      expect(GuarantorLate.isLate(_installments[3], DateTime(2026, 12, 4, 23, 59)), isFalse);
      expect(GuarantorLate.isLate(_installments[3], DateTime(2026, 12, 5)), isTrue);
      expect(GuarantorLate.isLate(_installments[0], _now), isFalse, reason: 'paid');
      expect(GuarantorLate.overdue([{'status': 'overdue', 'amount': 500}], _now), 500, reason: 'the admin marked it');
      expect(GuarantorLate.overdue(const [], _now), 0);
    });

    test('the next possible charge: the oldest late instalment\'s due date + the region\'s days, today once passed', () {
      const on = GuarantorCharge(autoCharge: true, chargeAfterDays: 7);
      expect(GuarantorLate.nextCharge(_installments, on, _now), DateTime(2026, 12, 4), reason: '27 November has passed: the job tries each day');
      expect(GuarantorLate.nextCharge(_installments, const GuarantorCharge(autoCharge: true, chargeAfterDays: 30), _now), DateTime(2026, 12, 20));
      expect(GuarantorLate.nextCharge(_installments, const GuarantorCharge(chargeAfterDays: 30), _now), isNull, reason: 'not automatic');
      expect(GuarantorLate.nextCharge([{'status': 'overdue', 'amount': 500}], on, _now), isNull, reason: 'no due date');
      expect(GuarantorLate.nextCharge([_installments[3]], on, _now), isNull, reason: 'nothing late yet');
    });

    test('by the day on the phone, never the hour: due late on the 1st, late from midnight on the 4th, charged on the 8th', () {
      final Map<String, dynamic> evening = {'dueDate': _ts(DateTime(2026, 12, 1, 23, 30)), 'amount': 1000, 'paidAmount': 0, 'status': 'pending'};
      expect(GuarantorLate.isLate(evening, DateTime(2026, 12, 3, 23, 59)), isFalse);
      expect(GuarantorLate.isLate(evening, DateTime(2026, 12, 4, 0, 1)), isTrue, reason: 'the 4th, not 23:30 on the 4th');
      const on = GuarantorCharge(autoCharge: true, chargeAfterDays: 7);
      expect(GuarantorLate.nextCharge([evening], on, DateTime(2026, 12, 4, 0, 1)), DateTime(2026, 12, 8));
      expect(GuarantorLate.nextCharge([evening], on, DateTime(2026, 12, 8, 23, 59)), DateTime(2026, 12, 8));
      expect(GuarantorLate.nextCharge([evening], on, DateTime(2026, 12, 9, 0, 1)), DateTime(2026, 12, 9), reason: 'passed: today');
    });

    test('a due date kept as a Timestamp, a date, ISO text or milliseconds; anything else is no date', () {
      final DateTime at = DateTime(2026, 11, 20, 9, 15);
      final List<Object> kinds = [_ts(at), at, at.toUtc(), at.toIso8601String(), at.toUtc().toIso8601String(), at.millisecondsSinceEpoch, at.millisecondsSinceEpoch.toDouble()];
      for (final Object v in kinds) {
        expect(GuarantorLate.dayOf(v), DateTime(2026, 11, 20), reason: '$v');
        final List<Map<String, dynamic>> one = [{'dueDate': v, 'amount': 1000, 'status': 'pending'}];
        expect((GuarantorLate.overdue(one, DateTime(2026, 11, 22, 23, 59)), GuarantorLate.overdue(one, DateTime(2026, 11, 23))), (0, 1000), reason: '$v');
      }
      expect(GuarantorLate.dayOf(' 2026-11-20 '), DateTime(2026, 11, 20));
      for (final Object? v in [null, '', 'soon', true, const {}, double.nan, double.infinity, 1e20]) {
        expect(GuarantorLate.dayOf(v), isNull, reason: '$v');
      }
    });
  });

  group('the loan and the debt', () {
    test('the loan keeps the borrower\'s name and what the guarantor paid (the admin\'s)', () {
      expect((_loan().borrowerName, _loan().guarantorPaidAmount), ('Awa Ndiaye', 1100));
      final older = _loan({'borrowerName': null, 'guarantorPaidAmount': null});
      expect((older.borrowerName, older.guarantorPaidAmount), ('', 0));
      expect(_loan({'guarantorPaidAmount': -5}).guarantorPaidAmount, 0);
    });

    test('its guarantor: accepted, and never its borrower', () {
      expect(LoanActions.isAcceptedGuarantor(_loan(), 'g'), isTrue);
      expect(LoanActions.isAcceptedGuarantor(_loan(), 'b'), isFalse);
      expect(LoanActions.isAcceptedGuarantor(_loan(), 'x'), isFalse);
      expect(LoanActions.isAcceptedGuarantor(_loan(), ''), isFalse);
      expect(LoanActions.isAcceptedGuarantor(_loan({'guarantor': {'userId': 'g', 'status': 'invited'}}), 'g'), isFalse);
      expect(LoanActions.isAcceptedGuarantor(_loan({'guarantor': {'userId': 'b', 'status': 'accepted'}}), 'b'), isFalse);
    });

    test('what the borrower owes: its amount less what was paid back, while owed', () {
      expect(GuarantorDebt.fromMap(null, 'l1'), isNull);
      final d = _debtOf({'repaidAmount': 500});
      expect((d.id, d.borrowerId, d.guarantorId, d.currency, d.regionId, d.amount, d.repaidAmount, d.status, d.owed), ('l1', 'b', 'g', 'XAF', 'yde', 1100, 500, 'owed', 600));
      final part = d.after(100);
      expect((part.repaidAmount, part.status, part.owed), (600, 'owed', 500));
      final all = d.after(600);
      expect((all.repaidAmount, all.status, all.owed, all.isRepaid), (1100, 'repaid', 0, true));
      expect(_debtOf({'status': 'repaid', 'repaidAmount': 0}).owed, 0, reason: 'the admin closed it');
      expect(_debtOf({'amount': -3, 'repaidAmount': -1}).owed, 0);
      expect(
          GuarantorDebt.owedByCurrency([
            _debtOf({'id': 'l1', 'repaidAmount': 600}),
            _debtOf({'id': 'l2', 'amount': 300}),
            _debtOf({'id': 'l3', 'currency': 'EUR', 'amount': 20}),
            _debtOf({'id': 'l4', 'status': 'repaid', 'repaidAmount': 1100}),
          ]),
          {'XAF': 800, 'EUR': 20});
    });

    test('the restriction says why and which loan', () {
      final r = FinanceRestriction.of({'financeRestriction': _restriction()})!;
      expect((r.isGuarantorPaid, r.source, r.loanId, r.covers('loans'), r.covers('tontines')), (true, 'guarantor_paid', 'l1', true, false));
      final admin = FinanceRestriction.of({
        'financeRestriction': {'status': 'restricted', 'scopes': ['loans'], 'reason': 'Under review'},
      })!;
      expect((admin.isGuarantorPaid, admin.source, admin.loanId), (false, '', ''));
    });

    test('a new loan while restricted because a guarantor paid: "Pay your guarantor back first"', () {
      final c = LendingConfig.parse(_settings)!;
      String? apply({required bool restricted, bool owes = false}) => LoanChecks.apply(
          config: c, uid: 'b', memberIds: const [], amount: 50000, currency: 'XAF', durationMonths: 6, frequency: 'monthly', restricted: restricted, isPublic: true, owesGuarantor: owes);
      expect(apply(restricted: true, owes: true), 'guarantor_debt_owed');
      expect(apply(restricted: true), 'finance_restricted');
      expect(apply(restricted: false, owes: true), isNull, reason: 'the restriction decides: once lifted, the request goes');
      expect(FinanceErrors.messageKey('guarantor_debt_owed'), 'Pay your guarantor back first.');
      expect(FinanceErrors.messageKey('guarantor_debt_repaid'), 'Your guarantor is already paid back.');
    });

    test('every loan step the restriction blocks: "Pay your guarantor back first" when a guarantor paid, else the restriction\'s own words', () {
      final Loan voting = _loan({'status': 'voting', 'eligibleVoterIds': ['x']});
      expect(LoanChecks.vote(voting, 'x', now: _now, restricted: true, owesGuarantor: true), 'guarantor_debt_owed');
      expect(LoanChecks.vote(voting, 'x', now: _now, restricted: true), 'finance_restricted');
      final Loan funding = _loan({'status': 'funding'});
      expect(LoanChecks.fund(funding, 'x', 1000, restricted: true, owesGuarantor: true), 'guarantor_debt_owed');
      expect(LoanChecks.fund(funding, 'x', 1000, restricted: true), 'finance_restricted');
      final Loan pending = _loan({'status': 'agreement_pending'});
      expect(LoanChecks.accept(pending, 'b', const {'version': 1}, 1, restricted: true, owesGuarantor: true, loanBalance: 0), 'guarantor_debt_owed');
      expect(LoanChecks.accept(pending, 'b', const {'version': 1}, 1, restricted: true, loanBalance: 0), 'finance_restricted');
      expect((LoanChecks.restriction(), LoanChecks.restriction(owesGuarantor: true)), ('finance_restricted', 'guarantor_debt_owed'));
    });
  });

  group('paying the guarantor back: the checks and the writes (E)', () {
    test('only the borrower, while owed, more than 0 and at most what is owed', () {
      final d = _debtOf({'repaidAmount': 500});
      expect(LoanChecks.reimburseGuarantor(null, 'b', 100), 'state_changed');
      expect(LoanChecks.reimburseGuarantor(d, 'g', 100), 'permission_denied', reason: 'the guarantor never pays it');
      expect(LoanChecks.reimburseGuarantor(d, '', 100), 'permission_denied');
      expect(LoanChecks.reimburseGuarantor(d, 'b', 0), 'amount_out_of_range');
      expect(LoanChecks.reimburseGuarantor(d, 'b', -5), 'amount_out_of_range');
      expect(LoanChecks.reimburseGuarantor(d, 'b', 601), 'amount_out_of_range');
      expect(LoanChecks.reimburseGuarantor(d, 'b', 600), isNull);
      expect(LoanChecks.reimburseGuarantor(d, 'b', 1), isNull);
      expect(LoanChecks.reimburseGuarantor(_debtOf({'status': 'repaid', 'repaidAmount': 1100}), 'b', 1), 'guarantor_debt_repaid');
      expect(LoanChecks.reimburseGuarantor(_debtOf({'status': 'repaid', 'repaidAmount': 500}), 'b', 1), 'guarantor_debt_repaid', reason: 'the admin closed it');
      expect(LoanChecks.reimburseGuarantor(_debtOf({'repaidAmount': 1100}), 'b', 1), 'guarantor_debt_repaid', reason: 'nothing left');
    });

    test('from the borrower\'s own active Finance wallet in the debt\'s currency, holding the amount', () {
      Map<String, dynamic> w([Map<String, dynamic> e = const {}]) => {'userId': 'b', 'kind': 'wallet', 'currency': 'XAF', 'status': 'active', 'balance': 1000, ...e};
      expect(LoanChecks.reimbursementWallet(w(), uid: 'b', currency: 'XAF', amount: 1000), isNull);
      expect(LoanChecks.reimbursementWallet(w(), uid: 'b', currency: 'XAF', amount: 1001), 'finance_wallet_insufficient');
      expect(LoanChecks.reimbursementWallet(null, uid: 'b', currency: 'XAF', amount: 1), 'finance_wallet_insufficient');
      expect(LoanChecks.reimbursementWallet(w({'status': 'frozen'}), uid: 'b', currency: 'XAF', amount: 1), 'finance_wallet_inactive');
      expect(LoanChecks.reimbursementWallet(w({'userId': 'g'}), uid: 'b', currency: 'XAF', amount: 1), 'invalid_state');
      expect(LoanChecks.reimbursementWallet(w(), uid: 'b', currency: 'EUR', amount: 1), 'invalid_state');
    });

    test('part of it: one posting wallet to wallet, and the debt naming it; the restriction stays', () {
      final p = LoanPlans.reimburseGuarantor(debt: _debtOf(), uid: 'b', amount: 600, guarantorWalletExists: true, liftRestriction: false, txId: 'tx_k1');
      expect(p.txId, 'tx_k1');
      expect([for (final w in p.writes) '${w.op} ${w.path}'], [
        'create ledger_transactions/tx_k1',
        'update financial_accounts/wallet_b_XAF',
        'update financial_accounts/wallet_g_XAF',
        'update loan_guarantor_debts/l1',
      ]);
      final t = p.writes.first.data;
      expect((t['type'], t['status'], t['currency'], t['funding'], t['description'], t['createdBy']),
          ('guarantor_reimbursement', 'posted', 'XAF', 'wallet', 'Guarantor reimbursement', 'b'));
      expect(t['userIds'], ['b', 'g'], reason: 'the borrower first, as the rules want');
      expect(t['source'], {'kind': 'loan_guarantor_debts', 'id': 'l1'});
      expect(t['lines'], [
        {'accountId': 'wallet_b_XAF', 'direction': 'debit', 'amount': 600},
        {'accountId': 'wallet_g_XAF', 'direction': 'credit', 'amount': 600},
      ]);
      expect(t['accountIds'], ['wallet_b_XAF', 'wallet_g_XAF']);
      expect(t.containsKey('gateway'), isFalse);
      // The balances move by the posting's lines (an increment: see the database tests).
      expect(p.writes[1].data['balance'], isA<FieldValue>());
      expect(p.writes[2].data['balance'], isA<FieldValue>());
      expect((p.writes[1].data['lastTxId'], p.writes[2].data['lastTxId']), ('tx_k1', 'tx_k1'));
      final d = p.writes.last.data;
      expect(d.keys.toSet(), {'repaidAmount', 'status', 'updatedAt', 'lastReimbursementTxId'}, reason: 'the rules accept these only');
      expect((d['repaidAmount'], d['status'], d['lastReimbursementTxId'], d['updatedAt']), (600, 'owed', 'tx_k1', FieldValue.serverTimestamp()));
    });

    test('the rest of it, to a guarantor without a wallet yet: opened by this credit; the debt repaid; the restriction deleted', () {
      final p = LoanPlans.reimburseGuarantor(debt: _debtOf({'repaidAmount': 500}), uid: 'b', amount: 600, guarantorWalletExists: false, liftRestriction: true, txId: 'tx_k2');
      expect([for (final w in p.writes) '${w.op} ${w.path}'], [
        'create ledger_transactions/tx_k2',
        'update financial_accounts/wallet_b_XAF',
        'create financial_accounts/wallet_g_XAF',
        'update loan_guarantor_debts/l1',
        'update users/b',
      ]);
      final w = p.writes[2].data;
      expect((w['userId'], w['kind'], w['currency'], w['balance'], w['status'], w['lastTxId']), ('g', 'wallet', 'XAF', 600, 'active', 'tx_k2'));
      expect((p.writes[3].data['repaidAmount'], p.writes[3].data['status']), (1100, 'repaid'));
      expect(p.writes.last.data, {'financeRestriction': FieldValue.delete()}, reason: 'deleted, never set to null, and alone');
      // Never the admin's part: the loan, its repayments and schedule, what the guarantor paid, a debt.
      for (final x in p.writes) {
        expect(['loan_applications/', 'loan_repayments/', 'loan_schedules/'].any(x.path.startsWith), isFalse, reason: x.path);
        expect(x.data.containsKey('guarantorPaidAmount'), isFalse);
        expect(x.op == 'create' && x.path.startsWith('loan_guarantor_debts/'), isFalse);
      }
    });

    test('the restriction is lifted only with the last debt paid back, and only the one a guarantor\'s payment set', () {
      GuarantorDebt d(String id, String status) => _debtOf({'id': id, 'status': status, 'repaidAmount': status == 'repaid' ? 1100 : 0});
      bool lifts(List<GuarantorDebt> after, {String source = 'guarantor_paid', String loanId = 'l1'}) =>
          LoanPlans.liftsGuarantorRestriction(source: source, restrictionLoanId: loanId, debtsAfter: after);
      expect(lifts([d('l1', 'repaid')]), isTrue);
      expect(lifts([d('l1', 'owed')]), isFalse);
      expect(lifts([d('l1', 'repaid'), d('l2', 'owed')]), isFalse, reason: 'another guarantor is still owed');
      expect(lifts([d('l1', 'repaid'), d('l2', 'repaid')]), isTrue);
      expect(lifts([d('l2', 'repaid')]), isFalse, reason: 'the rules read the debt the restriction names');
      expect(lifts([d('l1', 'repaid')], source: ''), isFalse, reason: 'the admin\'s own restriction');
      expect(lifts([d('l1', 'repaid')], source: 'kyc'), isFalse);
      expect(lifts([d('l1', 'repaid')], loanId: ''), isFalse);
    });
  });

  group('the history (D)', () {
    test('the guarantor\'s payment: "Guarantee paid for" the borrower; for the borrower "Paid by your guarantor", for information', () {
      final t = _payment();
      final int forG = LedgerView.signedAmount(_linesOf(t), const {}, uid: 'g');
      final int forB = LedgerView.signedAmount(_linesOf(t), const {}, uid: 'b');
      expect((forG, forB), (-1100, 0), reason: 'none of the borrower\'s money');
      expect(LedgerView.isGuarantorPayment(t), isTrue);
      expect(LedgerView.guarantorLine(t, forG, 'g'), (named: 'Guarantee paid for @name', unnamed: 'Guarantee paid', otherUid: 'b', info: false));
      expect(LedgerView.guarantorLine(t, forB, 'b'), (named: 'Paid by your guarantor', unnamed: 'Paid by your guarantor', otherUid: '', info: true));
      expect(LedgerView.descriptionFor(t), '', reason: 'the admin\'s English is not shown');
      expect((LedgerView.infoAmountFor(t, forB), LedgerView.infoAmountFor(t, forG)), (1100, null));
      expect(LedgerView.infoNoteFor(t, forB), "Paid from your guarantor's Finance wallet: not from yours.");
      expect(LedgerView.infoNoteFor(t, forG), isNull);
      expect(LedgerView.typeLabel('loan_repayment'), 'Loan repayment');
    });

    test('a payment back: "Paid back to" the guarantor, "Paid back by" the borrower', () {
      final t = _reimbursement();
      expect(LedgerView.signedAmount(_linesOf(t), const {}, uid: 'b'), -600);
      expect(LedgerView.signedAmount(_linesOf(t), const {}, uid: 'g'), 600);
      expect(LedgerView.isGuarantorPayment(t), isFalse);
      expect(LedgerView.guarantorLine(t, -600, 'b'), (named: 'Paid back to @name', unnamed: 'Paid back to your guarantor', otherUid: 'g', info: false));
      expect(LedgerView.guarantorLine(t, 600, 'g'), (named: 'Paid back by @name', unnamed: 'Paid back by the borrower', otherUid: 'b', info: false));
      expect(LedgerView.descriptionFor(t), '');
      expect(LedgerView.typeLabel('guarantor_reimbursement'), 'Guarantor reimbursement');
      expect(LedgerView.infoAmountFor(t, -600), isNull);
    });

    test('any other repayment reads as before', () {
      final t = {
        ..._payment(),
        'source': {'kind': 'loan_applications', 'id': 'l1'},
        'userIds': ['b'],
        'description': 'Loan repayment',
        'lines': [
          {'accountId': 'wallet_b_XAF', 'direction': 'debit', 'amount': 1000},
          {'accountId': 'loan_l1', 'direction': 'credit', 'amount': 1000},
        ],
      };
      expect(LedgerView.isGuarantorPayment(t), isFalse);
      expect(LedgerView.guarantorLine(t, -1000, 'b'), isNull);
      expect(LedgerView.infoAmountFor(t, 0), isNull);
      expect(LedgerView.descriptionFor(t), 'Loan repayment');
    });

    test('the statement: the guarantor\'s payment printed for information on the borrower\'s, and counted on the guarantor\'s', () {
      final b = FinanceStatement.rows([_reimbursement(), _payment()], const {'wallet_b_XAF': 'credit'}, _d);
      expect([for (final r in b) (r.type, r.signedAmount, r.infoAmount)], [('loan_repayment', 0, 1100), ('guarantor_reimbursement', -600, null)]);
      expect(FinanceStatement.totals(b)['XAF'], (moneyIn: 0, moneyOut: 600));
      final g = FinanceStatement.rows([_payment(), _reimbursement()], const {'wallet_g_XAF': 'credit'}, _d);
      expect([for (final r in g) (r.signedAmount, r.infoAmount)], [(-1100, null), (600, null)]);
      expect(FinanceStatement.totals(g)['XAF'], (moneyIn: 600, moneyOut: 1100));
    });
  });

  group('paying the guarantor back, against a database', () {
    late FakeFirebaseFirestore real;
    late _LossyDb db;
    // The pushes sent: (type, to, amount, remaining).
    final List<(String, String, String?, String?)> pushes = [];
    Future<Map<String, dynamic>> read(String path) async => (await real.doc(path).get()).data() ?? const {};
    Future<List<Map<String, dynamic>>> ledger() async => [for (final d in (await real.collection('ledger_transactions').get()).docs) d.data()];
    Future<int?> balance(String uid) async => ((await read('financial_accounts/wallet_${uid}_XAF'))['balance'] as num?)?.toInt();
    Future<void> wallet(String uid, int balance, {String status = 'active'}) => real.doc('financial_accounts/wallet_${uid}_XAF').set({
          'id': 'wallet_${uid}_XAF', 'userId': uid, 'kind': 'wallet', 'currency': 'XAF', 'status': status, 'balance': balance, //
        });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      real = FakeFirebaseFirestore();
      db = _LossyDb(real);
      TransactionGuard.reset();
      TransactionGuard.db = () => db;
      TransactionGuard.uid = () => 'b';
      FinanceLendingService.debugDb = db;
      FinanceLendingService.debugUid = 'b';
      FinancePeople.debugDb = db;
      FinancePeople.reset();
      pushes.clear();
      FinanceLendingService.debugPushed = (type, to, values) => pushes.add((type, to, values['amount'], values['remaining']));
      await real.doc('loan_guarantor_debts/l1').set(_debt());
      await wallet('b', 5000);
      await wallet('g', 100);
      // Binta has no profile here: nobody to send a push to.
      await real.doc('users/b').set({'id': 'b', 'firstName': 'Awa', 'lastName': 'Ndiaye', 'financeRestriction': _restriction()});
    });

    tearDown(() {
      TransactionGuard.reset();
      FinanceLendingService.debugDb = null;
      FinanceLendingService.debugUid = null;
      FinanceLendingService.debugPushed = null;
      FinancePeople.debugDb = null;
      FinancePeople.reset();
    });

    test('part of it: Awa -600, Binta +600, one posting; the debt names it; the restriction stays', () async {
      final r = await FinanceLendingService.reimburseGuarantor('l1', 600);
      await pumpEventQueue();
      final t = (await ledger()).single;
      expect((r['status'], r['reference'], r['txId']), ('succeeded', t['reference'], t['id']));
      expect((await balance('b'), await balance('g')), (4400, 700));
      expect((t['type'], t['funding'], t['currency'], t['createdBy'], t['regionId'], t['description']),
          ('guarantor_reimbursement', 'wallet', 'XAF', 'b', 'yde', 'Guarantor reimbursement'));
      expect(t['userIds'], ['b', 'g']);
      expect(t['source'], {'kind': 'loan_guarantor_debts', 'id': 'l1'});
      expect(t['lines'], [
        {'accountId': 'wallet_b_XAF', 'direction': 'debit', 'amount': 600},
        {'accountId': 'wallet_g_XAF', 'direction': 'credit', 'amount': 600},
      ]);
      final d = await read('loan_guarantor_debts/l1');
      expect((d['repaidAmount'], d['status'], d['lastReimbursementTxId'], d['amount'], d['lastTxId']), (600, 'owed', t['id'], 1100, 'tx_admin_1'));
      expect((await read('users/b'))['financeRestriction'], _restriction());
    });

    test('all of it: the debt repaid and the restriction deleted, nothing else of the profile', () async {
      await FinanceLendingService.reimburseGuarantor('l1', 1100);
      await pumpEventQueue();
      final d = await read('loan_guarantor_debts/l1');
      expect((d['repaidAmount'], d['status']), (1100, 'repaid'));
      final u = await read('users/b');
      expect(u.containsKey('financeRestriction'), isFalse);
      expect((u['firstName'], u['lastName']), ('Awa', 'Ndiaye'));
      expect((await balance('b'), await balance('g')), (3900, 1200));
    });

    test('three payments, one request each (the same amount twice too): the last clears it', () async {
      for (final int amount in [500, 500, 100]) {
        await FinanceLendingService.reimburseGuarantor('l1', amount);
        await pumpEventQueue();
      }
      final txs = await ledger();
      expect(txs, hasLength(3));
      expect(txs.map((t) => t['id']).toSet(), hasLength(3));
      final d = await read('loan_guarantor_debts/l1');
      expect((d['repaidAmount'], d['status']), (1100, 'repaid'));
      expect((await read('users/b')).containsKey('financeRestriction'), isFalse);
      expect((await balance('b'), await balance('g')), (3900, 1200));
    });

    test('another guarantor still owed: the restriction stays until that one is paid back too (their wallet opened by it)', () async {
      await real.doc('loan_guarantor_debts/l2').set(_debt({'id': 'l2', 'loanId': 'l2', 'guarantorId': 'h', 'amount': 400}));
      await FinanceLendingService.reimburseGuarantor('l1', 1100);
      await pumpEventQueue();
      expect((await read('loan_guarantor_debts/l1'))['status'], 'repaid');
      expect((await read('users/b'))['financeRestriction'], _restriction());
      await FinanceLendingService.reimburseGuarantor('l2', 400);
      await pumpEventQueue();
      expect((await read('loan_guarantor_debts/l2'))['status'], 'repaid');
      expect((await read('users/b')).containsKey('financeRestriction'), isFalse);
      final h = await read('financial_accounts/wallet_h_XAF');
      expect((h['userId'], h['kind'], h['currency'], h['balance'], h['status']), ('h', 'wallet', 'XAF', 400, 'active'));
    });

    test('a restriction the admin set for another reason is never touched', () async {
      final admin = _restriction({'source': '', 'loanId': '', 'reason': 'Under review', 'by': 'admin:1'});
      await real.doc('users/b').update({'financeRestriction': admin});
      await FinanceLendingService.reimburseGuarantor('l1', 1100);
      await pumpEventQueue();
      expect((await read('loan_guarantor_debts/l1'))['status'], 'repaid');
      expect((await read('users/b'))['financeRestriction'], admin);
    });

    test('no restriction any more (the admin lifted it): nothing to delete', () async {
      await real.doc('users/b').set({'id': 'b', 'firstName': 'Awa'});
      await FinanceLendingService.reimburseGuarantor('l1', 1100);
      await pumpEventQueue();
      expect((await read('loan_guarantor_debts/l1'))['status'], 'repaid');
      expect(await read('users/b'), {'id': 'b', 'firstName': 'Awa'});
    });

    test('refused, nothing written: more than owed, 0, not enough money, a frozen wallet, already paid back, not mine, no debt', () async {
      Future<void> refused(String reason, {String loanId = 'l1', int amount = 600, Map<String, dynamic>? debt, Map<String, dynamic>? mine, String uid = 'b'}) async {
        await real.doc('loan_guarantor_debts/l1').set(_debt(debt ?? const {}));
        await wallet('b', 5000);
        if (mine != null) await real.doc('financial_accounts/wallet_b_XAF').update(mine);
        FinanceLendingService.debugUid = uid;
        TransactionGuard.uid = () => uid;
        await expectLater(FinanceLendingService.reimburseGuarantor(loanId, amount), _reason(reason));
        FinanceLendingService.debugUid = 'b';
        TransactionGuard.uid = () => 'b';
        await pumpEventQueue();
        expect(await ledger(), isEmpty, reason: reason);
        expect((await balance('b'), await balance('g')), ((mine?['balance'] as int?) ?? 5000, 100), reason: reason);
        expect((await read('loan_guarantor_debts/l1')).containsKey('lastReimbursementTxId'), isFalse, reason: reason);
        expect((await read('users/b'))['financeRestriction'], _restriction(), reason: reason);
      }

      await refused('amount_out_of_range', amount: 1101);
      await refused('amount_out_of_range', amount: 0);
      await refused('amount_out_of_range', debt: {'repaidAmount': 600});
      await refused('finance_wallet_insufficient', mine: {'balance': 599});
      await refused('finance_wallet_inactive', mine: {'status': 'frozen'});
      await refused('guarantor_debt_repaid', debt: {'status': 'repaid', 'repaidAmount': 1100});
      await refused('permission_denied', uid: 'g');
      await refused('state_changed', loanId: 'l9');
    });

    test('a lost answer is read back: paid once', () async {
      db.loseAnswer = true;
      final r = await FinanceLendingService.reimburseGuarantor('l1', 600);
      await pumpEventQueue();
      expect(r['status'], 'succeeded');
      expect(r['reference'], (await ledger()).single['reference']);
      expect(db.transactions, 1);
      expect((await balance('b'), await balance('g')), (4400, 700));
      expect((await read('loan_guarantor_debts/l1'))['repaidAmount'], 600);
    });

    test('a lost connection, then Try again: the first payment is found, never a second one', () async {
      db.loseAnswer = true;
      db.goOffline = true;
      // F27: no answer is not a failure, and the payment stays pending.
      await expectLater(FinanceLendingService.reimburseGuarantor('l1', 600), throwsA(isA<UnconfirmedException>()));
      expect(TransactionGuard.pending, hasLength(1));
      db.offline = false;
      final r = await FinanceLendingService.reimburseGuarantor('l1', 600);
      await pumpEventQueue();
      expect(r['status'], 'succeeded');
      expect(r['reference'], (await ledger()).single['reference']);
      expect(db.transactions, 1);
      expect((await balance('b'), await balance('g')), (4400, 700));
      expect((await read('loan_guarantor_debts/l1'))['repaidAmount'], 600);
    });

    test('Binta is told once per payment back: when it is made, or once it is found made after a lost answer', () async {
      String xaf(int v) => FinanceMoney.format(v, 'XAF');
      await FinanceLendingService.reimburseGuarantor('l1', 300);
      await pumpEventQueue();
      expect(pushes, [('loan_guarantor_reimbursed', 'g', xaf(300), xaf(800))]);
      // The answer lost, the payment read back at once: told once.
      db.loseAnswer = true;
      await FinanceLendingService.reimburseGuarantor('l1', 200);
      await pumpEventQueue();
      expect(pushes.last, ('loan_guarantor_reimbursed', 'g', xaf(200), xaf(600)));
      expect(pushes, hasLength(2));
      // Lost, and nothing can be read back: not told yet; Try again finds it and tells her, once.
      db.loseAnswer = true;
      db.goOffline = true;
      await expectLater(FinanceLendingService.reimburseGuarantor('l1', 100), throwsA(isA<UnconfirmedException>()));
      await pumpEventQueue();
      expect(pushes, hasLength(2));
      db.offline = false;
      await FinanceLendingService.reimburseGuarantor('l1', 100);
      await pumpEventQueue();
      expect(pushes.last, ('loan_guarantor_reimbursed', 'g', xaf(100), xaf(500)));
      expect(pushes, hasLength(3));
      // A refusal tells nobody.
      await expectLater(FinanceLendingService.reimburseGuarantor('l1', 501), _reason('amount_out_of_range'));
      await pumpEventQueue();
      expect(pushes, hasLength(3));
      expect(await ledger(), hasLength(3));
    });

    test('every other debt is listed from the server; not read, nothing is sent (offline) and Try again pays', () async {
      db.debtListFails = true;
      await expectLater(FinanceLendingService.reimburseGuarantor('l1', 1100), throwsA(isA<OfflineException>()));
      await pumpEventQueue();
      expect(FinancePaymentService.mapError(const OfflineException()).reason, 'offline');
      expect(TransactionGuard.pending, isEmpty, reason: 'nothing was sent');
      expect(db.transactions, 0);
      expect(await ledger(), isEmpty);
      expect((await read('users/b'))['financeRestriction'], _restriction(), reason: 'never lifted on a list that was not read');
      expect(pushes, isEmpty);
      db.debtListFails = false;
      await FinanceLendingService.reimburseGuarantor('l1', 1100);
      await pumpEventQueue();
      expect((await read('loan_guarantor_debts/l1'))['status'], 'repaid');
      expect((await read('users/b')).containsKey('financeRestriction'), isFalse);
      expect(db.debtLists, [Source.server, Source.server], reason: 'never the phone\'s cache');
    });

    test('Binta\'s wallet frozen or closed: "Your guarantor\'s wallet cannot receive money now", nothing written, whether Awa can read it or not', () async {
      Future<void> refused(String why) async {
        await expectLater(FinanceLendingService.reimburseGuarantor('l1', 600), _reason('guarantor_wallet_inactive'), reason: why);
        await pumpEventQueue();
        expect(await ledger(), isEmpty, reason: why);
        expect((await balance('b'), await balance('g')), (5000, 100), reason: why);
        expect((await read('loan_guarantor_debts/l1'))['repaidAmount'], 0, reason: why);
        expect(TransactionGuard.pending, isEmpty, reason: why);
      }

      await wallet('g', 100, status: 'frozen');
      await refused('read in the transaction');
      // The rules let only its owner read it: credited unread, refused at the end.
      db.unreadable = {'financial_accounts/wallet_g_XAF'};
      await wallet('g', 100, status: 'closed');
      await refused('not readable');
      expect(FinanceErrors.messageKey('guarantor_wallet_inactive'), "Your guarantor's wallet cannot receive money now. Contact support.");
      expect(pushes, isEmpty);
      // Active again: paid, still unread.
      await wallet('g', 100);
      await FinanceLendingService.reimburseGuarantor('l1', 600);
      await pumpEventQueue();
      expect((await balance('b'), await balance('g')), (4400, 700));
      expect((await read('loan_guarantor_debts/l1'))['repaidAmount'], 600);
      expect(pushes, hasLength(1));
    });

    test('every loan step the restriction blocks says "Pay your guarantor back first"; the admin\'s own restriction, its own words (F)', () async {
      await real.doc('loan_applications/l7').set({
        'borrowerId': 'x', 'status': 'voting', 'currency': 'XAF', 'amount': 50000, 'regionId': 'yde', 'eligibleVoterIds': ['b'], 'createdAt': _ts(DateTime(2026, 11, 1)), //
      });
      Future<void> steps(String reason) async {
        await expectLater(FinanceLendingService.vote('l7', true, ''), _reason(reason), reason: 'vote');
        await expectLater(FinanceLendingService.fund('l7', 1000, const FinanceFunding.wallet(), 'k-$reason', currency: 'XAF', regionId: 'yde'), _reason(reason), reason: 'lend');
        await expectLater(FinanceLendingService.acceptAgreement('l7', 1), _reason(reason), reason: 'accept the agreement');
      }

      await steps('guarantor_debt_owed');
      await real.doc('users/b').update({'financeRestriction': _restriction({'source': '', 'loanId': ''})});
      await steps('finance_restricted');
      expect((await real.collection('loan_votes').get()).docs, isEmpty);
      expect((await real.collection('loan_fundings').get()).docs, isEmpty);
      expect(await ledger(), isEmpty);
    });

    test('what each of them reads: the loans Binta guarantees, the debt, her payments; Awa\'s debts and wallet', () async {
      Map<String, dynamic> loan(String id, String status, DateTime at, {String guarantor = 'g', String answer = 'accepted'}) => {
            'id': id, 'borrowerId': 'b', 'status': status, 'currency': 'XAF', 'amount': 100000, 'guarantor': {'userId': guarantor, 'status': answer}, 'createdAt': _ts(at), //
          };
      await real.doc('loan_applications/l1').set(loan('l1', 'overdue', DateTime(2026, 9, 1)));
      await real.doc('loan_applications/l2').set(loan('l2', 'active', DateTime(2026, 10, 1)));
      await real.doc('loan_applications/l3').set(loan('l3', 'guarantor_pending', DateTime(2026, 11, 1), answer: 'invited'));
      await real.doc('loan_applications/l4').set(loan('l4', 'active', DateTime(2026, 11, 2), guarantor: 'h'));
      Map<String, dynamic> repayment(String id, String funding, String payer, DateTime at) => {
            'id': id, 'loanId': 'l1', 'borrowerId': 'b', 'payerId': payer, 'amount': 1100, 'currency': 'XAF', 'status': 'succeeded', 'funding': funding, 'createdAt': _ts(at), //
          };
      await real.doc('loan_repayments/l1_guarantor-tx1').set(repayment('l1_guarantor-tx1', 'guarantor', 'g', DateTime(2026, 11, 27)));
      await real.doc('loan_repayments/l1_guarantor-tx2').set(repayment('l1_guarantor-tx2', 'guarantor', 'g', DateTime(2026, 12, 1)));
      await real.doc('loan_repayments/l1_k1').set(repayment('l1_k1', 'wallet', 'b', DateTime(2026, 11, 2)));
      await real.doc('loan_guarantor_debts/l5').set(_debt({'id': 'l5', 'loanId': 'l5', 'borrowerId': 'x'}));

      FinanceLendingService.debugUid = 'g';
      expect((await FinanceLendingService.guaranteed().first).map((l) => l.id), ['l2', 'l1']);
      expect((await FinanceLendingService.guarantorDebt('l1').first)?.owed, 1100);
      expect(await FinanceLendingService.guarantorDebt('none').first, isNull);
      expect((await FinanceLendingService.myGuarantorPayments('l1').first).map((p) => p['id']), ['l1_guarantor-tx2', 'l1_guarantor-tx1']);
      expect(await FinanceLendingService.myGuarantorDebts().first, isEmpty, reason: 'Binta owes nobody');

      FinanceLendingService.debugUid = 'b';
      expect((await FinanceLendingService.myGuarantorDebts().first).map((d) => d.id), ['l1']);
      expect(await FinanceLendingService.walletBalance('XAF'), 5000);
      expect(await FinanceLendingService.walletBalance('EUR'), 0);
      await wallet('b', 5000, status: 'frozen');
      expect(await FinanceLendingService.walletBalance('XAF'), 0);
    });

    test('a new loan is refused while a guarantor is owed: "Pay your guarantor back first" (F)', () async {
      final c = LendingConfig.parse(_settings)!;
      Future<void> apply() => FinanceLendingService.apply(
          loanId: 'new1', config: c, amount: 50000, currency: 'XAF', purpose: 'business', durationMonths: 6, repaymentFrequency: 'monthly', description: 'Stock', visibility: 'public');
      await expectLater(apply(), _reason('guarantor_debt_owed'));
      await real.doc('users/b').update({'financeRestriction': _restriction({'source': '', 'loanId': ''})});
      await expectLater(apply(), _reason('finance_restricted'));
      expect((await real.collection('loan_applications').get()).docs, isEmpty);
    });
  });

  group('the screens', () {
    late FakeFirebaseFirestore real;

    Widget host(Widget home, {Locale locale = const Locale('en', 'US'), double scale = 1}) => GetMaterialApp(
          theme: DsTheme.light(),
          translationsKeys: {'en_US': enUS, 'ar_AR': arAR},
          locale: locale,
          builder: EasyLoading.init(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: Directionality(textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr, child: child!),
            ),
          ),
          home: home,
        );

    Widget page(List<Widget> children) => Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: children));

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    void sized(WidgetTester tester, Size size) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(Get.reset);
    }

    Finder has(String text) => find.textContaining(text, findRichText: true);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      TransactionGuard.reset();
      EasyLoading.instance.animationDuration = Duration.zero;
      real = FakeFirebaseFirestore();
      FinanceService.debugUid = 'g';
      FinanceLendingService.debugDb = real;
      FinanceLendingService.debugUid = 'g';
      AccountStatus.db = () => real;
      AccountStatus.signedIn = () => true;
      AccountStatus.reset();
      FinanceMarks.reset();
      FinancePeople.debugDb = real;
      FinancePeople.reset();
      FinanceLendingService.resetKept();
      await real.doc('users/b').set({'firstName': 'Awa', 'lastName': 'Ndiaye', 'kycStatus': 'approved'});
      await real.doc('users/g').set({'firstName': 'Binta', 'lastName': 'Diallo'});
      // 'gone': no profile any more (a deleted account).
    });

    tearDown(() {
      FinanceService.debugUid = null;
      FinanceLendingService.debugDb = null;
      FinanceLendingService.debugUid = null;
      AccountStatus.reset();
      AccountStatus.db = () => FirebaseFirestore.instance;
      FinanceMarks.reset();
      FinancePeople.reset();
      FinancePeople.debugDb = null;
      FinanceLendingService.resetKept();
    });

    testWidgets('Guaranteed: each loan with what is late now, what Binta paid and what is owed back to her', (tester) async {
      sized(tester, const Size(420, 1200));
      final DateTime today = DateTime.now();
      await real.doc('loan_applications/l1').set({
        'borrowerId': 'b', 'borrowerName': 'Awa Ndiaye', 'status': 'overdue', 'currency': 'XAF', 'amount': 100000, 'purpose': 'business', //
        'guarantor': {'userId': 'g', 'status': 'accepted'}, 'guarantorPaidAmount': 1100, 'createdAt': _ts(DateTime(2026, 6, 1)),
      });
      await real.doc('loan_schedules/l1').set({
        'installments': [
          {'number': 1, 'dueDate': _ts(today.subtract(const Duration(days: 40))), 'amount': 1000, 'penalty': 100, 'paidAmount': 1100, 'status': 'paid'},
          {'number': 2, 'dueDate': _ts(today.subtract(const Duration(days: 10))), 'amount': 1000, 'penalty': 100, 'paidAmount': 0, 'status': 'overdue'},
          {'number': 3, 'dueDate': _ts(today.add(const Duration(days: 20))), 'amount': 1000, 'paidAmount': 0, 'status': 'pending'},
        ],
      });
      await real.doc('loan_guarantor_debts/l1').set(_debt({'repaidAmount': 500}));
      // Not paid out yet (nothing can be late), and its borrower's account was deleted.
      await real.doc('loan_applications/l2').set({
        'borrowerId': 'gone', 'status': 'funding', 'currency': 'XAF', 'amount': 50000, 'purpose': 'education', //
        'guarantor': {'userId': 'g', 'status': 'accepted'}, 'createdAt': _ts(DateTime(2026, 11, 1)),
      });
      await tester.pumpWidget(host(const Scaffold(body: SingleChildScrollView(child: GuaranteedList()))));
      await settle(tester);
      expect(has('Awa Ndiaye'), findsOneWidget);
      expect(has('Deleted account'), findsOneWidget);
      expect(has('Overdue now'), findsOneWidget);
      expect(has(FinanceMoney.format(1100, 'XAF')), findsNWidgets(2), reason: 'late now, and paid by Binta');
      expect(has('Paid by you'), findsOneWidget);
      expect(has('Owed back to you'), findsOneWidget);
      expect(has(FinanceMoney.format(600, 'XAF')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Guaranteed, none: said so', (tester) async {
      sized(tester, const Size(420, 900));
      await tester.pumpWidget(host(const Scaffold(body: GuaranteedList())));
      await settle(tester);
      expect(has('You do not guarantee any loan.'), findsOneWidget);
    });

    testWidgets('the guarantor\'s card: late now, the next possible charge, paid, owed back, paid back, and her payments', (tester) async {
      sized(tester, const Size(420, 1600));
      await tester.pumpWidget(host(page([
        GuaranteeCard(
          loan: _loan(),
          borrowerName: 'Awa Ndiaye',
          installments: _installments,
          charge: const GuarantorCharge(autoCharge: true, chargeAfterDays: 30, warnDaysBefore: 3),
          debt: _debtOf({'repaidAmount': 500}),
          payments: [
            {'id': 'l1_guarantor-tx1', 'amount': 1100, 'status': 'succeeded', 'reference': 'SPL-GUA-0001', 'createdAt': _ts(DateTime(2026, 11, 27, 6))},
          ],
          now: _now,
        ),
      ])));
      await settle(tester);
      expect(has('YOUR GUARANTEE'), findsOneWidget);
      expect(has(FinanceMoney.format(1900, 'XAF')), findsOneWidget);
      expect(has('Next possible charge'), findsOneWidget);
      expect(has('20 Dec 2026'), findsOneWidget);
      expect(has('Paid by you'), findsOneWidget);
      expect(has('Owed back to you'), findsOneWidget);
      expect(has(FinanceMoney.format(600, 'XAF')), findsOneWidget);
      expect(has('Paid back to you'), findsOneWidget);
      expect(has(FinanceMoney.format(500, 'XAF')), findsOneWidget);
      expect(has('If Awa Ndiaye does not pay an installment within 30 days of its due date'), findsOneWidget);
      expect(has('YOUR PAYMENTS'), findsOneWidget);
      expect(has(FinanceMoney.signed(-1100, 'XAF')), findsOneWidget);
      expect(has('27 Nov 2026'), findsOneWidget);
      // Never a borrower's action.
      expect(has('Repay'), findsNothing);
      expect(has('Pay my guarantor back'), findsNothing);
    });

    testWidgets('the card when the region does not charge automatically: no date, "may take it"', (tester) async {
      sized(tester, const Size(420, 1200));
      await tester.pumpWidget(host(page([
        GuaranteeCard(loan: _loan({'guarantorPaidAmount': 0}), borrowerName: 'Awa Ndiaye', installments: _installments, charge: const GuarantorCharge(), now: _now),
      ])));
      await settle(tester);
      expect(has('Next possible charge'), findsNothing);
      expect(has('Spideli may take it'), findsOneWidget);
      expect(has('Owed back to you'), findsNothing);
      expect(has('YOUR PAYMENTS'), findsNothing);
    });

    testWidgets('the card never says "0" late before the schedule is read, says a failed read with Retry, and no rule before the region\'s settings', (tester) async {
      sized(tester, const Size(420, 1800));
      int retried = 0;
      final Loan loan = _loan({'guarantorPaidAmount': 0});
      await tester.pumpWidget(host(page([
        GuaranteeCard(key: const ValueKey('reading'), loan: loan, borrowerName: 'Awa Ndiaye', installments: null, charge: const GuarantorCharge(autoCharge: true), now: _now),
        GuaranteeCard(
            key: const ValueKey('failed'),
            loan: loan,
            borrowerName: 'Awa Ndiaye',
            installments: null,
            scheduleFailed: true,
            onRetrySchedule: () => retried++,
            charge: const GuarantorCharge(autoCharge: true),
            now: _now),
        GuaranteeCard(key: const ValueKey('no settings'), loan: loan, borrowerName: 'Awa Ndiaye', installments: _installments, charge: null, now: _now),
      ])));
      await settle(tester);
      Finder inCard(String key, Finder f) => find.descendant(of: find.byKey(ValueKey(key)), matching: f);
      final String zero = FinanceMoney.format(0, 'XAF');
      // Being read: "Overdue now" waits for it.
      expect(inCard('reading', has('Overdue now')), findsOneWidget);
      expect(inCard('reading', find.byType(DsSkeleton)), findsOneWidget);
      expect(inCard('reading', find.text(zero)), findsOneWidget, reason: 'only "Paid by you"');
      expect(inCard('reading', has('Next possible charge')), findsNothing);
      // Not read: said, and read again on Retry.
      expect(inCard('failed', has('Overdue now')), findsNothing);
      expect(inCard('failed', has('Could not load this.')), findsOneWidget);
      expect(inCard('failed', has('Next possible charge')), findsNothing);
      await tester.tap(inCard('failed', find.text('Retry')));
      await tester.pump();
      expect(retried, 1);
      // The region's settings not read yet: what is late, but neither its rule nor a date.
      expect(inCard('no settings', has(FinanceMoney.format(1900, 'XAF'))), findsOneWidget);
      expect(inCard('no settings', has('Next possible charge')), findsNothing);
      expect(inCard('no settings', has('Spideli may take it')), findsNothing);
      expect(inCard('no settings', has('Spideli takes it')), findsNothing);
    });

    testWidgets('Guaranteed: a loan paid out while the list is open shows what is late from then on', (tester) async {
      sized(tester, const Size(420, 900));
      await real.doc('loan_applications/l1').set({
        'borrowerId': 'b', 'borrowerName': 'Awa Ndiaye', 'status': 'agreement_pending', 'currency': 'XAF', 'amount': 100000, 'purpose': 'business', //
        'guarantor': {'userId': 'g', 'status': 'accepted'}, 'createdAt': _ts(DateTime(2026, 6, 1)),
      });
      await tester.pumpWidget(host(const Scaffold(body: SingleChildScrollView(child: GuaranteedList()))));
      await settle(tester);
      expect(has('Awa Ndiaye'), findsOneWidget);
      expect(has('Overdue now'), findsNothing);
      // Paid out, and its first instalment already late.
      await real.doc('loan_schedules/l1').set({
        'installments': [
          {'number': 1, 'dueDate': _ts(DateTime.now().subtract(const Duration(days: 10))), 'amount': 1000, 'penalty': 100, 'paidAmount': 0, 'status': 'overdue'},
        ],
      });
      await real.doc('loan_applications/l1').update({'status': 'active'});
      await settle(tester);
      expect(has('Overdue now'), findsOneWidget);
      expect(has(FinanceMoney.format(1100, 'XAF')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the borrower: "You owe ... to Binta Diallo" while owed, and "Pay my guarantor back"', (tester) async {
      sized(tester, const Size(420, 1200));
      int paid = 0;
      await tester.pumpWidget(host(page([
        GuarantorDebtBanner(debt: _debtOf({'repaidAmount': 500}), guarantorName: 'Binta Diallo', onPay: () => paid++),
        GuarantorDebtBanner(debt: _debtOf({'id': 'l2'}), onPay: () {}),
        GuarantorDebtBanner(debt: _debtOf({'id': 'l3', 'status': 'repaid', 'repaidAmount': 1100}), guarantorName: 'Binta Diallo'),
      ])));
      await settle(tester);
      expect(has('You owe ${FinanceMoney.format(600, 'XAF')} to Binta Diallo'), findsOneWidget);
      expect(has('You owe ${FinanceMoney.format(1100, 'XAF')} to your guarantor'), findsOneWidget);
      expect(has('You owe'), findsNWidgets(2), reason: 'nothing once repaid');
      await tester.tap(find.text('Pay my guarantor back').first);
      await tester.pump();
      expect(paid, 1);
    });

    testWidgets('the amount to pay back: what is owed, at most the wallet\'s balance, never 0; Continue gives it', (tester) async {
      sized(tester, const Size(420, 1000));
      int? result;
      await tester.pumpWidget(host(Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async => result = await finSheet<int>(
              title: 'Pay my guarantor back',
              child: const GuarantorPayBackSheet(owed: 1100, balance: 5000, currency: 'XAF', guarantorName: 'Binta Diallo'),
            ),
            child: const Text('Open'),
          ),
        ),
      )));
      await tester.tap(find.text('Open'));
      await settle(tester);
      DsButton next() => tester.widget<DsButton>(find.widgetWithText(DsButton, 'Continue'));
      TextField field() => tester.widget<TextField>(find.byType(TextField));
      expect(has('Binta Diallo'), findsOneWidget);
      expect(has('Still to pay back'), findsOneWidget);
      expect(field().controller!.text, FinanceAmount.input(1100, 'XAF'), reason: 'all of it by default');
      expect(next().onPressed, isNotNull);
      await tester.enterText(find.byType(TextField), '0');
      await tester.pump();
      expect(next().onPressed, isNull);
      await tester.enterText(find.byType(TextField), '1101');
      await tester.pump();
      expect(next().onPressed, isNull, reason: 'more than owed');
      await tester.enterText(find.byType(TextField), '700');
      await tester.pump();
      await tester.tap(find.widgetWithText(DsButton, 'Continue'));
      await settle(tester);
      expect(result, 700);
    });

    testWidgets('the amount, with less in the wallet than owed: the balance at most; with nothing, said so', (tester) async {
      sized(tester, const Size(420, 1400));
      await tester.pumpWidget(host(page([
        const GuarantorPayBackSheet(key: ValueKey('some'), owed: 1100, balance: 300, currency: 'XAF'),
        const GuarantorPayBackSheet(key: ValueKey('none'), owed: 1100, balance: 0, currency: 'XAF'),
      ])));
      await settle(tester);
      Finder inSheet(String key, Finder f) => find.descendant(of: find.byKey(ValueKey(key)), matching: f);
      final some = inSheet('some', find.byType(TextField));
      expect(tester.widget<TextField>(some).controller!.text, FinanceAmount.input(300, 'XAF'));
      await tester.enterText(some, '400');
      await tester.pump();
      expect(tester.widget<DsButton>(inSheet('some', find.widgetWithText(DsButton, 'Continue'))).onPressed, isNull, reason: 'more than the wallet holds');
      expect(inSheet('none', has('Not enough money in your Finance wallet')), findsOneWidget);
      expect(tester.widget<TextField>(inSheet('none', find.byType(TextField))).controller!.text, isEmpty);
      expect(tester.widget<DsButton>(inSheet('none', find.widgetWithText(DsButton, 'Continue'))).onPressed, isNull);
    });

    testWidgets('the repayments: the guarantor\'s without a sign, the borrower\'s own out of their wallet', (tester) async {
      sized(tester, const Size(420, 900));
      Map<String, dynamic> r(String funding, String payer) => {
            'loanId': 'l1', 'amount': 1100, 'status': 'succeeded', 'funding': funding, 'payerId': payer, 'reference': 'SPL-GUA-0001', 'createdAt': _ts(DateTime(2026, 11, 27, 6)), //
          };
      await tester.pumpWidget(host(page([
        LoanRepaymentTile(repayment: r('guarantor', 'g'), currency: 'XAF', borrower: true),
        LoanRepaymentTile(repayment: r('wallet', 'b'), currency: 'XAF', borrower: true),
        LoanRepaymentTile(repayment: r('guarantor', 'g'), currency: 'XAF', borrower: false),
      ])));
      await settle(tester);
      expect(has('Paid by your guarantor'), findsOneWidget);
      expect(has('Paid by the guarantor'), findsOneWidget);
      expect(has(FinanceMoney.format(1100, 'XAF')), findsNWidgets(2), reason: 'not the borrower\'s money');
      expect(has(FinanceMoney.signed(-1100, 'XAF')), findsOneWidget, reason: 'the borrower\'s own payment');
    });

    testWidgets('the history: "Guarantee paid for Awa Ndiaye", "Paid by your guarantor", "Paid back to / by", a deleted account', (tester) async {
      sized(tester, const Size(420, 900));
      final pay = _payment();
      final back = _reimbursement();
      Widget title(Map<String, dynamic> t, int signed, String uid) =>
          GuarantorLedgerTitle(line: LedgerView.guarantorLine(t, signed, uid)!, builder: (context, s) => Text(s));
      await tester.pumpWidget(host(page([
        title(pay, -1100, 'g'),
        title(pay, 0, 'b'),
        title(back, -600, 'b'),
        title(back, 600, 'g'),
        title({...back, 'userIds': ['b', 'gone']}, -600, 'b'),
      ])));
      await settle(tester);
      expect(find.text('Guarantee paid for Awa Ndiaye'), findsOneWidget);
      expect(find.text('Paid by your guarantor'), findsOneWidget);
      expect(find.text('Paid back to Binta Diallo'), findsOneWidget);
      expect(find.text('Paid back by Awa Ndiaye'), findsOneWidget);
      expect(find.text('Paid back to Deleted account'), findsOneWidget);
    });

    testWidgets('the history: the name the loan keeps first (its borrower\'s, the one its guarantor signed with), else the person\'s', (tester) async {
      sized(tester, const Size(420, 900));
      // l1: its borrower's account was deleted, the loan keeps her name.
      await real.doc('loan_applications/l1').set({'borrowerId': 'gone', 'borrowerName': 'Awa N.', 'status': 'active', 'guarantor': {'userId': 'g', 'status': 'accepted'}});
      // l2: the guarantor signed as "Binta D.".
      await real.doc('loan_applications/l2').set({'borrowerId': 'b', 'status': 'active', 'guarantor': {'userId': 'g', 'status': 'accepted', 'signatureName': 'Binta D.'}});
      // l3: keeps no name.
      await real.doc('loan_applications/l3').set({'borrowerId': 'b', 'status': 'active', 'guarantor': {'userId': 'g', 'status': 'accepted'}});
      Widget title(Map<String, dynamic> t, int signed, String uid, String loanId) =>
          GuarantorLedgerTitle(line: LedgerView.guarantorLine(t, signed, uid)!, loanId: loanId, builder: (context, s) => Text(s));
      await tester.pumpWidget(host(page([
        title({..._payment(), 'userIds': ['g', 'gone']}, -1100, 'g', 'l1'),
        title(_reimbursement(), -600, 'b', 'l2'),
        title(_payment(), -1100, 'g', 'l3'),
        title(_payment(), -1100, 'g', 'unreadable'),
      ])));
      await settle(tester);
      expect(find.text('Guarantee paid for Awa N.'), findsOneWidget);
      expect(find.text('Guarantee paid for Deleted account'), findsNothing);
      expect(find.text('Paid back to Binta D.'), findsOneWidget);
      expect(find.text('Guarantee paid for Awa Ndiaye'), findsNWidgets(2), reason: 'no name kept, or no loan to read: the person\'s');
    });

    testWidgets('before signing: the rule in its own box; the restriction: what is owed, since when, the loan to pay back', (tester) async {
      sized(tester, const Size(420, 1200));
      int opened = 0;
      final String rule = GuarantorNote.chargeRule(const GuarantorCharge(autoCharge: true), borrower: 'Awa Ndiaye', currency: 'XAF');
      await tester.pumpWidget(host(page([
        GuarantorChargeRuleBox(rule: rule),
        const GuarantorChargeRuleBox(rule: ' '),
        GuarantorPaidNotice(owed: const {'XAF': 1100, 'EUR': 20}, since: DateTime(2026, 11, 27), onPay: () => opened++),
        const GuarantorPaidNotice(),
      ])));
      await settle(tester);
      expect(has('If the borrower does not pay'), findsOneWidget);
      expect(has(rule), findsOneWidget);
      expect(has('Pay your guarantor back first'), findsNWidgets(2));
      expect(has('${FinanceMoney.format(1100, 'XAF')} + ${FinanceMoney.format(20, 'EUR')}'), findsOneWidget);
      expect(has('27 Nov 2026'), findsOneWidget);
      expect(find.text('Pay my guarantor back'), findsOneWidget, reason: 'only with a loan to open');
      await tester.tap(find.text('Pay my guarantor back'));
      await tester.pump();
      expect(opened, 1);
    });

    testWidgets('the restriction notice reads what is owed; on that loan\'s own screen its banner says it instead', (tester) async {
      sized(tester, const Size(420, 1000));
      FinanceService.debugUid = 'b';
      FinanceLendingService.debugUid = 'b';
      await real.doc('loan_guarantor_debts/l1').set(_debt({'repaidAmount': 500}));
      final profile = {'financeRestriction': _restriction()};
      await tester.pumpWidget(host(page([
        FinanceRestrictionNotice.of(profile, scope: FinanceRestriction.loans),
        FinanceRestrictionNotice.of(profile, scope: FinanceRestriction.loans, loanId: 'l1'),
      ])));
      await settle(tester);
      expect(has('Pay your guarantor back first'), findsOneWidget);
      expect(has(FinanceMoney.format(600, 'XAF')), findsOneWidget);
      expect(find.text('Pay my guarantor back'), findsOneWidget);
    });

    for (final (Locale locale, double scale) in const [(Locale('en', 'US'), 1.5), (Locale('ar', 'AR'), 1.5), (Locale('ar', 'AR'), 1.0)]) {
      testWidgets('fits a small phone: $locale, text $scale', (tester) async {
        sized(tester, const Size(320, 640));
        const String long = 'Awa Ndiaye Diop Sow of the family of Bastos';
        const String other = 'Binta Diallo Sow of the family of Mokolo';
        final Loan loan = _loan({'borrowerName': long, 'amount': 150000000, 'guarantorPaidAmount': 987654321});
        await tester.pumpWidget(host(
            page([
              GuarantorChargeRuleBox(
                  rule: GuarantorNote.chargeRule(const GuarantorCharge(autoCharge: true), borrower: long, currency: 'XAF', tr: (key, params) => key.trParams(params))),
              GuaranteeTile(loan: loan, borrowerName: long, mark: AccountMark.verified, overdue: 123456789, debt: _debtOf({'amount': 987654321})),
              GuaranteeCard(
                loan: loan,
                borrowerName: long,
                installments: _installments,
                charge: const GuarantorCharge(autoCharge: true),
                debt: _debtOf({'amount': 987654321, 'repaidAmount': 500}),
                payments: [
                  {'amount': 123456789, 'status': 'succeeded', 'reference': 'SPL-GUA-000123456', 'createdAt': _ts(DateTime(2026, 11, 27))},
                ],
                now: _now,
              ),
              // Its schedule being read, then not read; the region's settings not read.
              GuaranteeCard(loan: loan, borrowerName: long, installments: null, charge: null, now: _now),
              GuaranteeCard(loan: loan, borrowerName: long, installments: null, scheduleFailed: true, onRetrySchedule: () {}, charge: null, now: _now),
              GuarantorDebtBanner(debt: _debtOf({'amount': 987654321}), guarantorName: other, onPay: () {}),
              LoanRepaymentTile(
                repayment: {'amount': 123456789, 'status': 'succeeded', 'funding': 'guarantor', 'reference': 'SPL-GUA-000123456', 'createdAt': _ts(DateTime(2026, 11, 27))},
                currency: 'XAF',
                borrower: true,
              ),
              GuarantorPaidNotice(owed: const {'XAF': 987654321, 'EUR': 123456}, since: DateTime(2026, 11, 27), onPay: () {}),
              const GuarantorPayBackSheet(owed: 987654321, balance: 123456789, currency: 'XAF', guarantorName: other),
              GuarantorLedgerTitle(
                line: LedgerView.guarantorLine(_payment(), -1100, 'g')!,
                builder: (context, title) => FinListTile(icon: Icons.north_east_rounded, title: title, subtitle: 'Loan repayment', amount: FinanceMoney.signed(-1100, 'XAF')),
              ),
            ]),
            locale: locale,
            scale: scale));
        await settle(tester);
        for (int i = 0; i < 18; i++) {
          await tester.drag(find.byType(ListView).first, const Offset(0, -300));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(tester.takeException(), isNull);
      });
    }
  });
}
