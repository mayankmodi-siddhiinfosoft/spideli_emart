import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/utils/business_account.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/service/finance_account_marks.dart';
import 'package:customer/service/finance_ledger.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/push_message.dart';
import 'package:customer/service/send_notification.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_kyc_rules.dart' show KycWrites;
import 'package:customer/utils/finance_pocket_rules.dart' show PocketRules;
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/finance_security_rules.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/verified_rules.dart';
import 'package:customer/utils/deleted_account.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:get/get.dart' show Trans;
import 'package:intl/intl.dart' show DateFormat;

/// Savings goals and tontines for the customer app
/// (.claude/FINANCE-APP-CONTRACT.md sections 8-9). The user's own steps are
/// written to Firestore directly (.claude/FINANCE-DIRECT-FIRESTORE.md 3.6,
/// 3.7) - planned as data by [SavingsWrites] / [TontineWrites], checked by
/// the security rules - and every money movement is a ledger posting in the
/// same batch or transaction. Everything is re-read from the server before it
/// is written, and documents that must exist once have a deterministic id
/// (or a request key, [FinanceRequestKeys]): a retry after a lost answer finds
/// the first result instead of paying twice. Queries are shaped so the
/// security rules can prove the user may read them (each is constrained to
/// the user or to a group the user belongs to).
abstract final class FinanceGroupService {
  static FirebaseFirestore get _db => debugDb ?? FirebaseFirestore.instance;
  static String get _uid => debugUid ?? FinanceService.uid;

  /// Tests: the database and the signed-in user instead of the app's.
  @visibleForTesting
  static FirebaseFirestore? debugDb;
  @visibleForTesting
  static String? debugUid;

  static DateTime? toDate(dynamic v) => v is Timestamp ? v.toDate() : null;

  /// An idempotency key for one confirmed request: a retried or doubled call
  /// with the same key can never pay twice (the first result is found again).
  static String newRequestKey() {
    final r = Random.secure();
    return '${DateTime.now().millisecondsSinceEpoch}-${List.generate(12, (_) => r.nextInt(36).toRadixString(36)).join()}';
  }

  /// The intent of a funded request for [FinanceRequestKeys]: each gateway
  /// payment is its own request (one posting per payment); the wallet and its
  /// pockets are one source (F17, [FinanceFunding.intentMap]).
  static Map<String, dynamic> _intentOf(FinanceFunding f) => f.intentMap;

  /// The funding alone (the pay sheet hands a richer object).
  static FinanceFunding _funding(FinanceFunding f) => f.isWallet
      ? const FinanceFunding.wallet()
      : f.isPocket
          ? FinanceFunding.pocket(f.reference ?? '')
          : FinanceFunding.gateway(f.method, f.reference);

  static String _signedIn() => _uid.isEmpty ? throw const FinanceException('sign_in_required') : _uid;

  static String get _myName => (Constant.userModel?.fullName() ?? '').trim();

  /// Runs [action]; a write the security rules refuse becomes `permission_denied`.
  static Future<T> _write<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') throw const FinanceException('permission_denied');
      rethrow;
    }
  }

  /// [writes] all or nothing, online only: never a batch, which would be
  /// queued offline and sent later (F27).
  static Future<void> _commit(List<FinanceWrite> writes) => FinanceLedger.commit(writes, db: _db);

  static void _applyTx(Transaction tx, Iterable<FinanceWrite> writes) => FinanceLedger.applyTx(tx, writes, db: _db);

  static Future<T> _transaction<T>(Future<T> Function(Transaction tx) body) => FinanceLedger.transaction(body, db: _db);

  /// A document as stored now, or null when it does not exist - or cannot
  /// be read yet (the rules let a user read a record of theirs, not one
  /// that does not exist): a write that would repeat it is refused anyway.
  static Future<Map<String, dynamic>?> _existing(String path) async {
    try {
      final s = await _db.doc(path).get(const GetOptions(source: Source.server)).timeout(FinanceLedger.readLimit);
      return s.data() == null ? null : {...s.data()!, 'id': s.id};
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied' || e.code == 'not-found') return null;
      rethrow;
    }
  }

  /// Whether the wallet [walletId] (of another user: a payout's
  /// beneficiary) exists, so the posting creates it or credits it. When the
  /// rules let only its owner read an existing wallet, a refusal means it
  /// exists.
  static Future<bool> _walletExists(String walletId) async {
    try {
      return await FinanceLedger.exists(walletId, db: _db);
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return true;
      rethrow;
    }
  }

  /// [_walletExists] inside a transaction: the beneficiary's wallet is opened
  /// only when nobody opened it meanwhile.
  static Future<bool> _walletExistsTx(Transaction tx, String walletId) async {
    try {
      return (await tx.get(_db.doc('financial_accounts/$walletId'))).exists;
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return true;
      rethrow;
    }
  }

  /// How a payment is made: `{ method: 'wallet' }` or
  /// `{ method: 'mobile_money' | 'wave', operator?, number }`.
  static Map<String, dynamic> paymentOf(String method, {String? operator, String? number}) => {
        'method': method,
        if (operator != null && operator.isNotEmpty) 'operator': operator,
        if (number != null && number.isNotEmpty) 'number': number,
      };

  // ── Configuration ─────────────────────────────────────────────────────

  /// The savings settings of [regionId] (a goal's own region), else of the
  /// customer's Finance region (`finance_settings/{regionId}_savings`).
  static Future<SavingsConfig?> savingsConfig({String? regionId}) async => SavingsConfig.parse(await FinanceRegion.settings(FinanceModules.savings, regionId: regionId));

  /// The tontine settings of [regionId] (a tontine's own region), else of
  /// the customer's Finance region (`finance_settings/{regionId}_tontines`).
  static Future<TontineConfig?> tontineConfig({String? regionId}) async => TontineConfig.parse(await FinanceRegion.settings(FinanceModules.tontines, regionId: regionId));

  /// F41: whether a loan in a Group tontine of [regionId] (else the
  /// customer's region) asks for a guarantor: its tontine settings'
  /// `group.guarantorRequired`, missing = true ([TontineConfig.groupGuarantorOf]).
  /// A failed read throws.
  static Future<bool> groupGuarantorRequired({String? regionId}) async =>
      TontineConfig.groupGuarantorOf(await FinanceRegion.settings(FinanceModules.tontines, regionId: regionId));

  /// The region of a stored goal or tontine (its own), else the customer's:
  /// its postings carry it.
  static String? _regionOf(String regionId) => regionId.isNotEmpty ? regionId : FinanceRegion.currentId;

  // ── Savings goals ─────────────────────────────────────────────────────

  static Stream<List<SavingsGoal>> myGoals() => _db
      .collection('savings_goals')
      .where('memberIds', arrayContains: _uid)
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((s) => s.docs.map((d) => SavingsGoal.fromMap({...d.data(), 'id': d.id}, toDate)).toList());

  /// Group goals the user is invited to (still open).
  static Stream<List<SavingsGoal>> goalInvitations() => _db
      .collection('savings_goals')
      .where('invitedIds', arrayContains: _uid)
      .snapshots()
      .map((s) => s.docs.map((d) => SavingsGoal.fromMap({...d.data(), 'id': d.id}, toDate)).where((g) => g.isActive).toList());

  static Stream<SavingsGoal?> goal(String goalId) =>
      _db.collection('savings_goals').doc(goalId).snapshots().map((s) => s.data() == null ? null : SavingsGoal.fromMap({...s.data()!, 'id': s.id}, toDate));

  static Stream<List<Map<String, dynamic>>> goalContributions(String goalId) => _db
      .collection('savings_contributions')
      .where('goalId', isEqualTo: goalId)
      .orderBy('createdAt', descending: true)
      .limit(50)
      .snapshots()
      .map((s) => s.docs.map((d) => d.data()).toList());

  static Stream<List<Map<String, dynamic>>> goalWithdrawals(String goalId) => _db
      .collection('savings_withdrawals')
      .where('goalId', isEqualTo: goalId)
      .orderBy('createdAt', descending: true)
      .limit(20)
      .snapshots()
      .map((s) => s.docs.map((d) => d.data()).toList());

  /// A goal as stored now (members and invitees may read it).
  static Future<SavingsGoal> _goalNow(String goalId) async {
    final g = await _existing('savings_goals/$goalId');
    if (g == null) throw const FinanceException('invalid_state');
    return SavingsGoal.fromMap(g, toDate);
  }

  /// Creates a goal (and its ledger account). Invitations go only to
  /// existing Spideli accounts, found by email: an unknown address is
  /// refused with `recipient_not_found` (details `email`) and nothing is
  /// written. A retry after a lost answer finds the goal it created.
  static Future<String> createGoal({
    required String name,
    required String purpose,
    required String description,
    required int targetAmount,
    required String currency,
    DateTime? deadline,
    String? frequency,
    int? scheduleAmount,
    List<String> inviteEmails = const [],
  }) =>
      _write(() async {
        final String uid = _signedIn();
        // An "all services" restriction (or one naming savings) stops new
        // goals; money already saved stays the user's to add to or withdraw.
        if (FinanceRestriction.blocks(await _me(), 'savings')) throw const FinanceException('finance_restricted');
        final String regionId = await FinanceRegion.require();
        final cfg = await savingsConfig(regionId: regionId);
        if (cfg == null || !cfg.purposes.contains(purpose) || !cfg.currencies.contains(currency)) throw const FinanceException('invalid_state');
        if (targetAmount <= 0 || (scheduleAmount ?? 0) < 0) throw const FinanceException('amount_out_of_range');
        final emails = inviteEmails.map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toSet().toList();
        if (emails.isNotEmpty && !cfg.groupGoals) throw const FinanceException('invalid_state');
        if (emails.length + 1 > cfg.maxMembers) throw const FinanceException('group_full');
        final invitees = <FinancePerson>[];
        for (final e in emails) {
          final p = await FinancePeople.byEmail(e);
          if (p == null) throw FinanceException('recipient_not_found', {'email': e});
          if (p.uid == uid) throw FinanceException('invite_self', {'email': e});
          // F33: read again now: never an account deleted meanwhile.
          await FinanceMarks.requireThere(p.uid, {'email': e});
          invitees.add(p);
        }
        return FinanceRequestKeys.send('savings.create', '$name/$purpose/$currency', targetAmount, {'method': emails.join(',')}, (key) async {
          final String goalId = key;
          final existing = await _existing('savings_goals/$goalId');
          if (existing != null && existing['ownerId'] == uid) return goalId;
          // F36: a new goal, refused while savings are switched off.
          await FinanceRegion.requireOn(FinanceModules.savings, regionId: regionId);
          await _commit(FinanceRegion.stamp(SavingsWrites.create(
            goalId: goalId,
            uid: uid,
            name: name,
            purpose: purpose,
            description: description,
            targetAmount: targetAmount,
            currency: currency,
            deadline: deadline,
            frequency: frequency,
            scheduleAmount: scheduleAmount,
            invitedIds: [for (final p in invitees) p.uid],
            commissionPercent: cfg.commissionPercent,
            // F84: copied only onto a goal with a deadline (SavingsWrites.create).
            commissionBeforeDeadlinePercent: cfg.commissionBeforeDeadlinePercent,
            commissionAfterDeadlinePercent: cfg.commissionAfterDeadlinePercent,
          ), regionId));
          FinancePeople.push('savings_invite', [for (final p in invitees) p.uid], {'goalId': goalId}, {'goalName': name, 'inviterName': _myName});
          return goalId;
        }, checks: (key) => [GuardCheck('savings_goals/$key')], label: 'Request');
      });

  static bool _sameInstant(DateTime a, DateTime? b) => b != null && a.millisecondsSinceEpoch == b.millisecondsSinceEpoch;

  /// The owner's changes (name, description, deadline, schedule).
  static Future<void> updateGoal(String goalId, {String? name, String? description, DateTime? deadline, String? frequency, int? scheduleAmount, bool clearSchedule = false}) =>
      _write(() async {
        final String uid = _signedIn();
        final g = await _goalNow(goalId);
        if (g.ownerId != uid) throw const FinanceException('permission_denied');
        if (!g.isActive) throw const FinanceException('invalid_state');
        // F84: Spideli's commission depends on the deadline of such a goal.
        if (deadline != null && g.hasDeadlineRates && !_sameInstant(deadline, g.deadline)) throw const FinanceException('deadline_fixed');
        await _commit(SavingsWrites.update(goalId,
            name: name, description: description, deadline: deadline, frequency: frequency, scheduleAmount: scheduleAmount, clearSchedule: clearSchedule));
      });

  /// The owner invites the Spideli account of [email] (`invitedIds`).
  static Future<void> inviteToGoal(String goalId, String email) => _write(() async {
        final String uid = _signedIn();
        final g = await _goalNow(goalId);
        // F36: never refused while savings are switched off (neither the spec
        // nor the security rules list it); joining is ([respondToGoalInvite]).
        final cfg = await savingsConfig(regionId: _regionOf(g.regionId));
        if (cfg == null) throw const FinanceException('invalid_state');
        final p = await FinancePeople.byEmail(email);
        if (p == null) throw FinanceException('recipient_not_found', {'email': email});
        final String? blocker = SavingsWrites.inviteBlocker(g, cfg, uid, p.uid);
        if (blocker != null) throw FinanceException(blocker, {'email': email});
        // F33: read again now: never an account deleted meanwhile.
        await FinanceMarks.requireThere(p.uid, {'email': email});
        await _commit(SavingsWrites.invite(goalId, p.uid));
        FinancePeople.push('savings_invite', [p.uid], {'goalId': goalId}, {'goalName': g.name, 'inviterName': _myName});
      });

  /// The invitee joins ([accept]) or declines.
  static Future<void> respondToGoalInvite(String goalId, bool accept) => _write(() async {
        final String uid = _signedIn();
        if (accept && FinanceRestriction.blocks(await _me(), 'savings')) throw const FinanceException('finance_restricted');
        final g = await _goalNow(goalId);
        // Already answered (a retry after a lost answer).
        if (!g.invitedIds.contains(uid) && g.memberIds.contains(uid) == accept) return;
        // F36: joining, refused while savings are switched off in the goal's
        // region (declining never is).
        if (accept) await FinanceRegion.requireOn(FinanceModules.savings, regionId: _regionOf(g.regionId));
        final String? blocker = SavingsWrites.respondBlocker(g, accept ? await savingsConfig(regionId: _regionOf(g.regionId)) : null, uid, accept);
        if (blocker != null) throw FinanceException(blocker);
        await _commit(SavingsWrites.respond(goalId, uid, accept));
      });

  /// Adds [amount] to the goal from the user's wallet, or from a payment a
  /// gateway has just taken ([funding]): the contribution (`succeeded`), its
  /// posting and the goal's `savedAmount`, in one batch. A wallet payment
  /// needs the balance. The contribution's id is the request key: a retry
  /// of the same request finds it instead of paying twice. The reply is the
  /// pay sheet's (`status: succeeded`, `reference`).
  static Future<Map<String, dynamic>> contributeToGoal(String goalId, int amount, FinanceFunding payment) => _write(
        () => FinanceRequestKeys.send('savings.contribute', goalId, amount, _intentOf(payment), (key) async {
          final String uid = _signedIn();
          final done = await _existing('savings_contributions/$key');
          if (done != null) return {'status': 'succeeded', 'reference': done['reference']};
          final FinanceFunding funding = await FinancePaymentService.payerOf(_funding(payment), _existing);
          final g = await _goalNow(goalId);
          final String? blocker = SavingsWrites.contributeBlocker(g, uid, amount);
          if (blocker != null) throw FinanceException(blocker);
          String walletId = FinanceLedger.walletId(uid, g.currency);
          Map<String, dynamic>? fundingSource;
          if (funding.isWallet) {
            final w = await FinanceLedger.wallet(uid, g.currency, db: _db);
            if (!w.exists || w.balance < amount) throw const FinanceException('insufficient_funds');
            walletId = w.id;
          } else if (funding.isPocket) {
            // F17: the pocket the member chose pays instead of the wallet.
            final s = await FinancePaymentService.requireSource(funding, g.currency, amount);
            walletId = s.id;
            fundingSource = s.fundingSource;
          }
          final p = SavingsWrites.contribute(
              goal: g, contributionId: key, uid: uid, amount: amount, walletId: walletId, funding: funding, fundingSource: fundingSource, txId: FinancePaymentService.txIdOf(key));
          await _commit(FinanceRegion.stamp(p.writes, _regionOf(g.regionId)));
          return {'status': 'succeeded', 'reference': p.reference};
        }, charged: payment.isGateway),
      );

  /// Withdraws [amount] to the user's wallet. A solo goal's owner gets it at
  /// once (`completed`); in a group goal the request (`requested`) waits for
  /// the admin, who applies the group's rules. Reply: `status`
  /// (`completed` / `requested`) and `reference`.
  static Future<Map<String, dynamic>> requestWithdrawal(String goalId, int amount, {String? reason}) => _write(
        () => FinanceRequestKeys.send('savings.withdraw', goalId, amount, const {'method': 'wallet'}, (key) async {
          final String uid = _signedIn();
          final done = await _existing('savings_withdrawals/$key');
          if (done != null) return {'status': done['status'], 'reference': done['reference']};
          final g = await _goalNow(goalId);
          final String? blocker = SavingsWrites.withdrawBlocker(g, await savingsConfig(regionId: _regionOf(g.regionId)), uid, amount);
          if (blocker != null) throw FinanceException(blocker);
          final w = await FinanceLedger.wallet(uid, g.currency, db: _db);
          final p = SavingsWrites.withdraw(goal: g, withdrawalId: key, uid: uid, amount: amount, walletId: w.id, walletExists: w.exists, reason: reason ?? '', txId: FinancePaymentService.txIdOf(key));
          await _commit(FinanceRegion.stamp(p.writes, _regionOf(g.regionId)));
          return {'status': g.isSolo ? 'completed' : 'requested', 'reference': p.reference};
        }, checks: (key) => [GuardCheck('savings_withdrawals/$key')], label: 'Withdrawal'),
      );

  /// The owner cancels: a solo goal returns its balance to the owner's
  /// wallet and closes (`cancelled`); a group goal asks the admin
  /// (`cancellation_requested`). Returns the goal's new status.
  static Future<String> cancelGoal(String goalId) => _write(() => FinanceRequestKeys.run('savings.cancel:$goalId', (key) async {
        final String uid = _signedIn();
        final g = await _goalNow(goalId);
        // Already done (a retry after a lost answer).
        if (g.ownerId == uid && (g.status == 'cancelled' || g.status == 'cancellation_requested')) return g.status;
        final String? blocker = SavingsWrites.cancelBlocker(g, uid);
        if (blocker != null) throw FinanceException(blocker);
        final w = await FinanceLedger.wallet(uid, g.currency, db: _db);
        await _commit(FinanceRegion.stamp(
            SavingsWrites.cancel(goal: g, uid: uid, walletId: w.id, walletExists: w.exists, txId: FinancePaymentService.txIdOf(key)).writes, _regionOf(g.regionId)));
        return g.isSolo ? 'cancelled' : 'cancellation_requested';
      }, checks: (_) => [GuardCheck('savings_goals/$goalId', field: 'status', values: const ['cancelled', 'cancellation_requested'])], label: 'Request'));

  // ── Tontines ──────────────────────────────────────────────────────────

  static Stream<List<Tontine>> myTontines() {
    final memberStream = _db
        .collection('tontines')
        .where('memberIds', arrayContains: _uid)
        .snapshots();
    final adminStream = _db
        .collection('tontines')
        .where('adminIds', arrayContains: _uid)
        .snapshots();

    late StreamController<List<Tontine>> controller;
    List<Tontine> memberTontines = [];
    List<Tontine> adminTontines = [];
    StreamSubscription? sub1;
    StreamSubscription? sub2;
    // Only once both queries have answered: one list alone may lack a tontine
    // (a professional tontine's HR administrator is not in memberIds).
    bool memberRead = false, adminRead = false;

    void emit() {
      if (!memberRead || !adminRead) return;
      final map = <String, Tontine>{};
      for (final t in [...memberTontines, ...adminTontines]) {
        map[t.id] = t;
      }
      final list = map.values.toList()
        ..sort((a, b) => (b.startDate ?? DateTime(0)).compareTo(a.startDate ?? DateTime(0)));
      if (!controller.isClosed) controller.add(list);
    }

    controller = StreamController<List<Tontine>>.broadcast(
      onListen: () {
        sub1 = memberStream.listen((s) {
          memberTontines = s.docs.map((d) => Tontine.fromMap({...d.data(), 'id': d.id}, toDate)).toList();
          memberRead = true;
          emit();
        }, onError: (e) {
          if (!controller.isClosed) controller.addError(e);
        });
        sub2 = adminStream.listen((s) {
          adminTontines = s.docs.map((d) => Tontine.fromMap({...d.data(), 'id': d.id}, toDate)).toList();
          adminRead = true;
          emit();
        }, onError: (e) {
          if (!controller.isClosed) controller.addError(e);
        });
      },
      onCancel: () {
        sub1?.cancel();
        sub2?.cancel();
      },
    );
    return controller.stream;
  }

  /// The user's pending invitations (`tontine_members`, status `invited`).
  static Stream<List<Map<String, dynamic>>> tontineInvitations() => _db
      .collection('tontine_members')
      .where('userId', isEqualTo: _uid)
      .where('status', isEqualTo: 'invited')
      .snapshots()
      .map((s) => s.docs.map((d) => d.data()).toList());

  static Stream<Tontine?> tontine(String id) =>
      _db.collection('tontines').doc(id).snapshots().map((s) => s.data() == null ? null : Tontine.fromMap({...s.data()!, 'id': s.id}, toDate));

  static Stream<List<Map<String, dynamic>>> members(String tontineId) => _db
      .collection('tontine_members')
      .where('tontineId', isEqualTo: tontineId)
      .snapshots()
      .map((s) => s.docs.map((d) => d.data()).toList()
        ..sort((a, b) => ((a['payoutPosition'] as num?) ?? 999).compareTo((b['payoutPosition'] as num?) ?? 999)));

  static Stream<List<Map<String, dynamic>>> cycles(String tontineId) => _db
      .collection('tontine_cycles')
      .where('tontineId', isEqualTo: tontineId)
      .orderBy('number')
      .snapshots()
      .map((s) => s.docs.map((d) => {...d.data(), 'id': d.id}).toList());

  static Stream<List<Map<String, dynamic>>> cycleContributions(String tontineId, String cycleId) => _db
      .collection('tontine_contributions')
      .where('tontineId', isEqualTo: tontineId)
      .where('cycleId', isEqualTo: cycleId)
      .snapshots()
      .map((s) => s.docs.map((d) => d.data()).toList());

  /// The user's own late contribution penalties (F23), those still owed
  /// first; [tontineId]: of one tontine. Filtered on userId only: no extra
  /// index, and the rules can prove the user may read them. Client point 69:
  /// never one the member would owe to themself ([TontinePenalty.payableTo]).
  static Stream<List<TontinePenalty>> myPenalties([String? tontineId]) =>
      _db.collection('tontine_penalties').where('userId', isEqualTo: _uid).snapshots().map((s) => TontinePenalty.sorted(TontinePenalty.payableTo([
            for (final d in s.docs)
              if (tontineId == null || d.data()['tontineId'] == tontineId) TontinePenalty.fromMap({...d.data(), 'id': d.id}, toDate),
          ])));

  static Stream<List<Map<String, dynamic>>> payouts(String tontineId) => _db
      .collection('tontine_payouts')
      .where('tontineId', isEqualTo: tontineId)
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((s) => s.docs.map((d) => {...d.data(), 'id': d.id}).toList());

  /// F31: the fund, the balance of the tontine's pot account (every member
  /// and administrator may read it); null when it cannot be read.
  static Stream<int?> potBalance(String tontineId) => _db
      .doc('financial_accounts/${FinanceLedger.tontineAccountId(tontineId)}')
      .snapshots()
      .map<int?>((s) => s.data() == null ? null : FinanceSummary.intOf(s.data()!['balance']))
      .transform(StreamTransformer<int?, int?>.fromHandlers(handleError: (e, s, sink) => sink.add(null)));

  /// F31: the tontine that restarts [tontineId] among the user's own
  /// (members and administrators: its creator always is one), or null.
  /// F32: a deleted restart does not count.
  static Stream<Tontine?> restartOf(String tontineId) =>
      myTontines().map((l) => l.where((t) => t.previousTontineId == tontineId && !t.isCancelled).firstOrNull);

  /// F31: the finished tontine a restart continues, as stored now; null when
  /// the user may not read it (never a member of it) or it is gone.
  static Future<Tontine?> previousOf(String tontineId) async {
    final m = await _existing('tontines/$tontineId');
    return m == null ? null : Tontine.fromMap(m, toDate);
  }

  static Stream<List<Map<String, dynamic>>> disputes(String tontineId) => _db
      .collection('tontine_disputes')
      .where('tontineId', isEqualTo: tontineId)
      .orderBy('createdAt', descending: true)
      .snapshots()
      .map((s) => s.docs.map((d) => d.data()).toList());

  /// The user's salary declaration in [tontineId] (professional tontines, spec section 3).
  static Stream<MemberSalary?> mySalary(String tontineId) => _db
      .collection('member_salaries')
      .doc(SalaryWrites.salaryId(tontineId, _uid))
      .snapshots()
      .map((s) => s.data() == null ? null : MemberSalary.fromMap(s.data()!, toDate));

  /// All salary declarations for a professional tontine (accessible by admins).
  static Stream<List<MemberSalary>> tontineSalaries(String tontineId) => _db
      .collection('member_salaries')
      .where('tontineId', isEqualTo: tontineId)
      .snapshots()
      .map((s) => s.docs.map((d) => MemberSalary.fromMap(d.data(), toDate)).toList());

  /// Blacklisted members of a tontine (spec section 6).
  static Stream<List<TontineBlacklistEntry>> blacklist(String tontineId) => _db
      .collection('tontine_blacklist')
      .where('tontineId', isEqualTo: tontineId)
      .snapshots()
      .map((s) => s.docs.map((d) => TontineBlacklistEntry.fromMap(d.data(), toDate)).toList());

  /// The user's own `users/{uid}` as stored now (its `financeRestriction`).
  static Future<Map<String, dynamic>?> _me() => _existing('users/${_signedIn()}');

  /// A tontine as stored now (its active members may read it).
  static Future<Tontine> _tontineNow(String tontineId) async {
    final t = await _existing('tontines/$tontineId');
    if (t == null) throw const FinanceException('invalid_state');
    return Tontine.fromMap(t, toDate);
  }

  static Future<List<Map<String, dynamic>>> _membersNow(String tontineId) async {
    final s = await _db.collection('tontine_members').where('tontineId', isEqualTo: tontineId).get(const GetOptions(source: Source.server)).timeout(FinanceLedger.readLimit);
    return [for (final d in s.docs) {...d.data(), 'id': d.id}];
  }

  /// Creates a tontine (`forming`), the creator's admin membership and the
  /// pot account. Refused while the user is restricted for tontines. A retry
  /// after a lost answer finds the tontine it created.
  ///
  /// F31: with [potAmount] and [durationCycles] (where the region offers
  /// them), [contributionAmount] must be exactly the pot / the duration.
  /// Client point 69: with fewer places ([membersLimit]) than cycles, the
  /// pot / the places, the cycles a multiple of the places.
  static Future<String> createTontine({
    required String name,
    required String description,
    required String rules,
    required int contributionAmount,
    required String currency,
    required String frequency,
    required int membersLimit,
    required String payoutOrderMethod,
    required DateTime startDate,
    String type = 'group',
    String? sponsorId,
    int penaltyAmount = 0,
    int potAmount = 0,
    int durationCycles = 0,
  }) =>
      _write(() => _create(
            name: name,
            description: description,
            rules: rules,
            contributionAmount: contributionAmount,
            currency: currency,
            frequency: frequency,
            membersLimit: membersLimit,
            payoutOrderMethod: payoutOrderMethod,
            startDate: startDate,
            type: type,
            sponsorId: sponsorId,
            penaltyAmount: penaltyAmount,
            potAmount: potAmount,
            durationCycles: durationCycles,
          ));

  /// [createTontine]; a restart ([previous]) keeps the finished tontine's
  /// region, currency, type and sponsor, with today's settings of that region.
  static Future<String> _create({
    required String name,
    required String description,
    required String rules,
    required int contributionAmount,
    required String currency,
    required String frequency,
    required int membersLimit,
    required String payoutOrderMethod,
    required DateTime startDate,
    String type = 'group',
    String? sponsorId,
    int penaltyAmount = 0,
    int potAmount = 0,
    int durationCycles = 0,
    Tontine? previous,
    int round = 0,
  }) async {
        final String uid = _signedIn();
        final String? restricted = TontineWrites.restrictionBlocker(await _me());
        if (restricted != null) throw FinanceException(restricted);
        if (type == 'professional') {
          // F12: a verified company only, read now (the admin may have just
          // approved or withdrawn it).
          if (!BusinessAccount.isVerifiedCompany(await _me())) throw const FinanceException('professional_tontine_company_only');
        } else if (type == 'association') {
          final me = await _me();
          final bp = me?['businessProfile'];
          if (bp == null || bp['status'] != 'approved' || bp['kind'] != 'association') {
            throw const FinanceException('permission_denied');
          }
        }
        final String regionId = previous != null && previous.regionId.isNotEmpty ? previous.regionId : await FinanceRegion.require();
        final read = await tontineConfig(regionId: regionId);
        _checkSettings(read,
            currency: currency,
            frequency: frequency,
            payoutOrderMethod: payoutOrderMethod,
            membersLimit: membersLimit,
            contributionAmount: contributionAmount,
            potAmount: potAmount,
            durationCycles: durationCycles,
            penaltyAmount: penaltyAmount);
        final TontineConfig cfg = read!;
        // The company that creates a professional tontine is its sponsor (F12); a restart keeps its sponsor (F31).
        final effectiveSponsor = previous != null ? previous.sponsorId : (type == 'professional' ? uid : (sponsorId ?? (type == 'group' ? null : uid)));
        final String target = [
          '$name/$currency/$frequency/$membersLimit${penaltyAmount > 0 ? '/$penaltyAmount' : ''}',
          if (potAmount > 0) 'pot$potAmount:$durationCycles',
          if (previous != null) 'after:${previous.id}:r$round',
        ].join('/');
        // F31: a restart has the id the rules require, one per finished tontine and round.
        String idOf(String key) => previous == null ? key : TontineWrites.restartId(previous.id, round);
        return FinanceRequestKeys.send('tontine.create', target, contributionAmount, {'method': payoutOrderMethod}, (key) async {
          final String tontineId = idOf(key);
          final existing = await _existing('tontines/$tontineId');
          if (existing != null && existing['createdBy'] == uid) return tontineId;
          // F36: a new tontine or a restart (F31), refused while tontines are
          // switched off (a restart: in the finished tontine's region).
          await FinanceRegion.requireOn(FinanceModules.tontines, regionId: regionId);
          await _commit(FinanceRegion.stamp(TontineWrites.create(
            tontineId: tontineId,
            uid: uid,
            displayName: _myName,
            email: Constant.userModel?.email ?? '',
            name: name,
            description: description,
            rules: rules,
            contributionAmount: contributionAmount,
            currency: currency,
            frequency: frequency,
            membersLimit: membersLimit,
            payoutOrderMethod: payoutOrderMethod,
            startDate: startDate,
            type: type,
            sponsorId: effectiveSponsor,
            commissionPercent: cfg.commissionPercent,
            penaltyAmount: penaltyAmount,
            penaltyGraceDays: cfg.penalty.graceDays,
            potAmount: potAmount,
            durationCycles: durationCycles,
            previousTontineId: previous?.id,
            round: previous == null ? 0 : round,
          ), regionId));
          return tontineId;
        }, checks: (key) => [GuardCheck('tontines/${idOf(key)}')], label: 'Request');
  }

  /// The checks of the region's settings [cfg] at creation, and at a change
  /// of the settings (F32): throws the refusal.
  static void _checkSettings(
    TontineConfig? cfg, {
    required String currency,
    required String frequency,
    required String payoutOrderMethod,
    required int membersLimit,
    required int contributionAmount,
    required int potAmount,
    required int durationCycles,
    required int penaltyAmount,
  }) {
    if (cfg == null ||
        !cfg.currencies.contains(currency) ||
        !cfg.frequencies.contains(frequency) ||
        !cfg.payoutOrderMethods.contains(payoutOrderMethod) ||
        membersLimit < cfg.minMembers ||
        membersLimit > cfg.maxMembers) {
      throw const FinanceException('invalid_state');
    }
    if (contributionAmount < cfg.minFor(currency)) throw const FinanceException('below_minimum');
    // F31: both or neither, offered by the region, and a whole contribution
    // (client point 69: of the places, when they are fewer than the cycles).
    if (potAmount > 0 || durationCycles > 0) {
      if (!cfg.potEnabled) throw const FinanceException('invalid_state');
      final String? problem = TontinePlan.problem(pot: potAmount, duration: durationCycles, membersLimit: membersLimit, cfg: cfg, currency: currency);
      if (problem == 'pot_below_minimum') throw const FinanceException('below_minimum');
      if (problem != null || TontinePlan.contribution(potAmount, durationCycles, members: membersLimit) != contributionAmount) {
        throw FinanceException('invalid_state', {'message': TontinePlan.message(problem ?? 'pot_not_whole').trParams(_potParams(cfg, currency, durationCycles, members: membersLimit))});
      }
    }
    // F23: the penalty as the region offers it now.
    final String? penaltyProblem = cfg.penalty.problem(penaltyAmount, currency);
    if (penaltyProblem != null) throw FinanceException(penaltyProblem);
  }

  /// The placeholders of [TontinePlan.message] ([members]: the places, for
  /// [TontinePlan.cyclesNotMultiple]).
  static Map<String, String> _potParams(TontineConfig cfg, String currency, int duration, {int members = 0}) => {
        'max': '${cfg.potMaxCycles ?? ''}',
        'most': '${TontinePlan.maxPerCycle}',
        'min': FinanceMoney.format(cfg.minFor(currency), currency),
        'n': '$duration',
        ...multipleParams(members, maxCycles: cfg.potMaxCycles),
      };

  /// F69 §4.3: the placeholders of [TontinePlan.cyclesNotMultiple] for
  /// [members] places: @m "3" and @list "3, 6, 9 or 12" (up to [maxCycles]).
  static Map<String, String> multipleParams(int members, {int? maxCycles}) {
    final List<String> d = [for (final n in TontinePlan.exampleDurations(members, maxCycles: maxCycles)) '$n'];
    final String list = d.length < 2 ? d.join() : "@list or @last".trParams({'list': d.sublist(0, d.length - 1).join(', '), 'last': d.last});
    return {'m': '$members', 'list': list};
  }

  /// F31: the creator restarts the finished tontine [previousId] as a new one
  /// (`forming`, its own pot account, `previousTontineId` and `round`), with
  /// the settings chosen now, and invites [invitees] (uid -> name and email;
  /// never the creator). Same region, currency, type and sponsor; the region's
  /// settings of today. Nothing of the finished one is copied or changed.
  /// Returns the new tontine and the people who could not be invited (they
  /// can be invited from its Members tab); [already]: it was restarted
  /// before (its id is `{previousId}_r{round}`), that one is returned and
  /// nobody is invited.
  static Future<({String id, List<String> notInvited, bool already})> restartTontine({
    required String previousId,
    required String name,
    required String description,
    required String rules,
    required int contributionAmount,
    required String frequency,
    required int membersLimit,
    required String payoutOrderMethod,
    required DateTime startDate,
    int penaltyAmount = 0,
    int potAmount = 0,
    int durationCycles = 0,
    required Map<String, ({String name, String email})> invitees,
  }) =>
      _write(() async {
        final String uid = _signedIn();
        final old = await _tontineNow(previousId);
        // The new one keeps the region: an older tontine without one cannot be restarted.
        if (!old.isCompleted || !old.isCreator(uid) || old.regionId.isEmpty) throw const FinanceException('invalid_state');
        if ((await tontineConfig(regionId: old.regionId))?.restartEnabled != true) throw const FinanceException('invalid_state');
        // The first round whose id is free: a deleted restart (F32) keeps its id.
        int round = TontineRestart.nextRound(old);
        for (int i = 0; i < 50; i++, round++) {
          final found = await _existing('tontines/${TontineWrites.restartId(old.id, round)}');
          if (found == null) break;
          if (found['status'] == 'cancelled') continue;
          if (found['createdBy'] == uid) return (id: TontineWrites.restartId(old.id, round), notInvited: const <String>[], already: true);
          throw const FinanceException('invalid_state');
        }
        final String id = await _create(
          name: name,
          description: description,
          rules: rules,
          contributionAmount: contributionAmount,
          currency: old.currency,
          frequency: frequency,
          membersLimit: membersLimit,
          payoutOrderMethod: payoutOrderMethod,
          startDate: startDate,
          type: old.type,
          sponsorId: old.sponsorId,
          penaltyAmount: penaltyAmount,
          potAmount: potAmount,
          durationCycles: durationCycles,
          previous: old,
          round: round,
        );
        // The tontine exists from here: a failed invitation is only reported.
        final notInvited = <String>[];
        Tontine? t;
        List<Map<String, dynamic>> members = const [];
        try {
          t = await _tontineNow(id);
          members = await _membersNow(id);
        } catch (_) {}
        for (final e in invitees.entries.where((e) => e.key != uid)) {
          final String status = (members.where((m) => m['userId'] == e.key).firstOrNull?['status'] ?? '').toString();
          // Invited already (a retry).
          if (status == 'invited' || status == 'active') continue;
          try {
            if (t == null) throw const FinanceException('invalid_state');
            await _inviteOne(t, members, FinancePerson(uid: e.key, name: e.value.name, email: e.value.email, token: ''));
            members = [...members, {'userId': e.key, 'status': 'invited'}];
          } catch (_) {
            notInvited.add(e.value.name.isNotEmpty ? e.value.name : e.value.email);
          }
        }
        return (id: id, notInvited: notInvited, already: false);
      });

  /// An admin invites the Spideli account of [email]: its member document
  /// (`invited`) carries the tontine's terms.
  static Future<void> invite(String tontineId, String email) => _write(() async {
        _signedIn();
        final t = await _tontineNow(tontineId);
        final members = await _membersNow(tontineId);
        final p = await FinancePeople.byEmail(email);
        if (p == null) throw FinanceException('recipient_not_found', {'email': email});
        await _inviteOne(t, members, p, email: email);
      });

  /// Invites [p] to [t] ([members]: its member documents now).
  static Future<void> _inviteOne(Tontine t, List<Map<String, dynamic>> members, FinancePerson p, {String? email}) async {
    final String uid = _signedIn();
    // F36: inviting, refused while tontines are switched off in its region.
    await FinanceRegion.requireOn(FinanceModules.tontines, regionId: _regionOf(t.regionId));
    final String? blocker = TontineWrites.inviteBlocker(t, uid, p.uid, members);
    if (blocker != null) throw FinanceException(blocker, {'email': email ?? p.email});
    // F33: read again now: never an account deleted meanwhile.
    await FinanceMarks.requireThere(p.uid, {'email': email ?? p.email});
    final bool again = members.any((m) => m['userId'] == p.uid);
    await _commit(TontineWrites.invite(t: t, inviterUid: uid, inviterName: _myName, inviteeUid: p.uid, inviteeName: p.name, inviteeEmail: p.email, again: again));
    FinancePeople.push('tontine_invite', [p.uid], {'tontineId': t.id}, {'tontineName': t.name, 'inviterName': _myName});
  }

  /// The penalty a member agrees to by joining (F23), shown before they do:
  /// the tontine's own while the invitee may read it, else the one the
  /// invitation carries. Null without one.
  static Future<TontinePenaltyTerms?> penaltyTerms(Map<String, dynamic> invitation) async {
    final t = await _existing('tontines/${invitation['tontineId']}');
    return TontinePenaltyTerms.of(t ?? invitation);
  }

  /// F31: the finished tontine an invitation to a restart continues, as
  /// stored now (the invitee may read it when they were a member), so the
  /// changes are shown before joining; null otherwise.
  static Future<Map<String, dynamic>?> previousTerms(Map<String, dynamic> invitation) async {
    final String id = (invitation['previousTontineId'] ?? '').toString();
    return id.isEmpty ? null : _existing('tontines/$id');
  }

  /// The invitee joins ([accept]: own membership `active`, `memberIds` +=
  /// self) or declines. Joining is refused while restricted for tontines,
  /// and once the tontine is full or has started (`invitation_closed`).
  ///
  /// F32: [termsVersion], the version of the terms the invitee was shown
  /// (missing = 1): refused when the creator has changed them since.
  static Future<void> respondToInvite(String tontineId, bool accept, {int? termsVersion}) => _write(() async {
        final String uid = _signedIn();
        if (accept) {
          final String? restricted = TontineWrites.restrictionBlocker(await _me());
          if (restricted != null) throw FinanceException(restricted);
        }
        final m = await _existing('tontine_members/${TontineWrites.memberId(tontineId, uid)}');
        // Already answered (a retry after a lost answer).
        if (m != null && m['status'] == (accept ? 'active' : 'declined')) return;
        if (m == null || m['status'] != 'invited') throw const FinanceException('invalid_state');
        if (accept && termsVersion != null && _version(m['termsVersion']) != _version(termsVersion)) {
          throw const FinanceException('invalid_state', {'message': TontineChangeText.stale});
        }
        // F36: joining, refused while tontines are switched off; declining never is.
        final bool regionKnown = !accept || await requireJoinOn(tontineId, m);
        try {
          await _commit(TontineWrites.respond(tontineId, uid, accept));
        } on FirebaseException catch (e) {
          if (accept && e.code == 'permission-denied') {
            // F32: refused because the terms changed meanwhile (the invitation was renewed): say so.
            final again = await _existing('tontine_members/${TontineWrites.memberId(tontineId, uid)}').catchError((Object _) => null);
            final bool renewed = again != null &&
                (_version(again['termsVersion']) != _version(termsVersion ?? m['termsVersion']) || '${again['reinvitedAt']}' != '${m['reinvitedAt']}');
            if (renewed) throw const FinanceException('invalid_state', {'message': TontineChangeText.stale});
            if (regionKnown) {
              // F36: tontines switched off in its region since it was asked: said so.
              try {
                await requireJoinOn(tontineId, m);
              } on FinanceException {
                rethrow;
              } catch (_) {
                // Not read: the refusal is said as it is.
              }
            }
            // The invitee cannot read the tontine: a refusal of the join means
            // it is full or has started. An invitation sent before F36 does
            // not name the tontine's region, whose switch may be the reason.
            throw FinanceException(regionKnown ? 'invitation_closed' : 'invitation_unavailable');
          }
          rethrow;
        }
      });

  /// F36: refuses joining [tontineId] while tontines are switched off in the
  /// tontine's region, the one the security rules ask: read from the tontine
  /// when the invitee may read it, else from [invitation] (their member
  /// document, which carries it since F36). True when that region is known
  /// (a tontine without a region: no switch applies, as in the rules); false
  /// when it is not (an invitation sent before F36): nothing is refused here
  /// then, and the request itself is still checked.
  static Future<bool> requireJoinOn(String tontineId, [Map<String, dynamic>? invitation]) async {
    final t = await _existing('tontines/$tontineId').catchError((Object _) => null);
    final String region = ((t ?? invitation)?['regionId'] ?? '').toString().trim();
    if (region.isEmpty) return t != null;
    await FinanceRegion.requireOn(FinanceModules.tontines, regionId: region);
    return true;
  }

  /// A terms version as stored (missing or below 1 = 1).
  static int _version(dynamic v) => FinanceSummary.intOf(v) < 1 ? 1 : FinanceSummary.intOf(v);

  // ── F32: modify or delete before the first cycle ──────────────────────

  /// Refused unless [t] can still be changed by [uid]: its creator, forming, never started.
  static void _editable(Tontine t, String uid) {
    if (!t.isCreator(uid)) throw const FinanceException('permission_denied');
    if (t.isCancelled) throw const FinanceException('invalid_state', {'message': TontineChangeText.deleted});
    if (TontineWrites.editBlocker(t, uid) != null) throw const FinanceException('invalid_state', {'message': TontineWrites.startedText});
  }

  /// The changes whose members were told this session (a read-back tells them once).
  static final Set<String> _toldChanges = {};

  /// Refused (`state_changed`) when the member documents of [tontineId] are
  /// no longer those read first ([before]): one was added meanwhile (an
  /// invitation by another administrator).
  static Future<void> _sameMembers(String tontineId, List<Map<String, dynamic>> before) async {
    final now = await _membersNow(tontineId);
    final Set<String> known = {for (final m in before) m['id'].toString()};
    if (now.any((m) => !known.contains(m['id'].toString()))) throw const FinanceException('state_changed');
  }

  /// A short, stable fingerprint of [text] (the intent of a change).
  static String _fingerprint(String text) {
    int h = 0x811c9dc5;
    for (final c in text.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(36);
  }

  /// The creator changes the settings of the forming tontine [tontineId]
  /// (F32), in ONE transaction that reads it and its member documents
  /// again: the tontine (only what changed), one `tontine_changes`, and when
  /// a term changed every member but the creator invited again. The same
  /// checks as at creation; the currency, region, type and sponsor never
  /// change, nor whether it has a pot. Nothing changed = nothing written.
  static Future<({bool changed, bool terms, int reinvited})> modifyTontine(
    String tontineId, {
    required String name,
    required String description,
    required String rules,
    required int contributionAmount,
    required String frequency,
    required int membersLimit,
    required String payoutOrderMethod,
    required DateTime startDate,
    int penaltyAmount = 0,
    int potAmount = 0,
    int durationCycles = 0,
  }) =>
      _write(() async {
        final String uid = _signedIn();
        final before0 = await _existing('tontines/$tontineId');
        if (before0 == null) throw const FinanceException('invalid_state');
        final t0 = Tontine.fromMap(before0, toDate);
        _editable(t0, uid);
        if (t0.hasPot != (potAmount > 0 || durationCycles > 0)) throw const FinanceException('invalid_state');
        final next = <String, dynamic>{
          'name': name,
          'description': description,
          if (t0.hasPot) ...{'potAmount': potAmount, 'durationCycles': durationCycles},
          'contributionAmount': contributionAmount,
          'frequency': frequency,
          'startDate': DateTime(startDate.year, startDate.month, startDate.day),
          'payoutOrderMethod': payoutOrderMethod,
          'penaltyAmount': penaltyAmount,
          'rules': rules,
          'membersLimit': membersLimit,
        };
        const nothing = (changed: false, terms: false, reinvited: 0);
        if (TontineWrites.changesOf(before0, next).isEmpty) return nothing;
        // The region's settings, on the changed values only (as the rules check them).
        final cfg = await tontineConfig(regionId: _regionOf(t0.regionId));
        final String? problem = TontineWrites.changeProblem(cfg, t0, next);
        if (problem != null && problem.startsWith('pot_')) {
          throw FinanceException('invalid_state', {'message': TontinePlan.message(problem).trParams(_potParams(cfg!, t0.currency, durationCycles, members: membersLimit))});
        }
        if (problem != null) throw FinanceException(problem);
        final members0 = await _membersNow(tontineId);
        void roomFor(Tontine t, List<Map<String, dynamic>> members) {
          final int seats = TontineWrites.seatsNow(t, members);
          if (membersLimit < seats) throw FinanceException('invalid_state', {'message': TontineChangeText.seats.trParams({'n': '$seats'})});
        }

        roomFor(t0, members0);
        final String intent = 'tontine.modify:$tontineId:${_fingerprint([for (final e in next.entries) '${e.key}=${e.value}'].join('|'))}';
        return FinanceRequestKeys.run<({bool changed, bool terms, int reinvited})>(intent, (key) async {
          // Saved already (its answer was lost): the members are told now, once.
          final saved = await _existing('tontine_changes/$key');
          if (saved != null) {
            final bool terms = saved['termsChanged'] == true;
            if (_toldChanges.add(key)) {
              unawaited(TransactionGuard.after(() async {
                final t = await _tontineNow(tontineId);
                final members = await _membersNow(tontineId);
                final reinvited = [
                  for (final m in members)
                    if (terms && m['userId'] != uid && m['status'] == 'invited' && _version(m['termsVersion']) == t.termsVersion) (m['userId'] ?? '').toString(),
                ];
                _pushChanged(t, t.name, [for (final c in (saved['changes'] as List? ?? const [])) if (c is Map) Map<String, dynamic>.from(c)], terms, reinvited, members);
              }, limit: const Duration(seconds: 15)));
            }
            return (changed: true, terms: terms, reinvited: 0);
          }
          final r = await _transaction((tx) async {
            // An invitation made meanwhile would keep the old terms: start again.
            await _sameMembers(tontineId, members0);
            final ts = await tx.get(_db.doc('tontines/$tontineId'));
            final docs = [for (final m in members0) await tx.get(_db.doc('tontine_members/${TontineWrites.memberId(tontineId, m['userId'].toString())}'))];
            if (ts.data() == null) throw const FinanceException('invalid_state');
            final before = {...ts.data()!, 'id': ts.id};
            final t = Tontine.fromMap(before, toDate);
            // Started on another phone meanwhile.
            _editable(t, uid);
            final members = [for (final d in docs) if (d.data() != null) {...d.data()!, 'id': d.id}];
            roomFor(t, members);
            final p = TontineWrites.modify(before: before, next: next, members: members, uid: uid, changeId: key, toDate: toDate);
            _applyTx(tx, p.writes);
            return (p: p, t: t, members: members);
          });
          final p = r.p;
          if (p.changes.isEmpty) return nothing;
          _toldChanges.add(key);
          unawaited(TransactionGuard.after(() async => _pushChanged(r.t, name, p.changes, p.terms, p.reinvited, r.members), limit: const Duration(seconds: 15)));
          return (changed: true, terms: p.terms, reinvited: p.reinvited.length);
        }, checks: (key) => [GuardCheck('tontine_changes/$key')], label: 'Request');
      });

  /// Tells the members of a change (F32): those invited again
  /// (`tontine_terms_changed`, what changed), else the members and the people
  /// invited (`tontine_updated`: the name or the description).
  static void _pushChanged(Tontine t, String name, List<Map<String, dynamic>> changes, bool terms, List<String> reinvited, List<Map<String, dynamic>> members) {
    final String creator = _myName;
    final String what = [for (final (label, value) in changeLines(changes, t.currency)) '$label $value'].join(', ');
    if (terms) {
      FinancePeople.push('tontine_terms_changed', reinvited, {'tontineId': t.id}, {'creatorName': creator, 'tontineName': name, 'changes': what},
          fallback: (title: name, body: TontineChangeText.termsPush.trParams({'creator': creator, 'tontine': name, 'changes': what})));
      return;
    }
    final people = [for (final m in members) if (m['status'] == 'active' || m['status'] == 'invited') (m['userId'] ?? '').toString()];
    FinancePeople.push('tontine_updated', people, {'tontineId': t.id}, {'creatorName': creator, 'tontineName': name, 'changes': what},
        fallback: (title: name, body: TontineChangeText.updatedPush.trParams({'creator': creator, 'tontine': name, 'changes': what})));
  }

  /// What changed, in words: ("Contribution", "1,000 → 1,500"), one per change ([changes] as `tontine_changes` keeps them).
  static List<(String, String)> changeLines(List<Map<String, dynamic>> changes, String currency) {
    String value(String field, dynamic v) {
      if (v == null) return "None".tr;
      final int n = FinanceSummary.intOf(v);
      return switch (field) {
        'potAmount' || 'contributionAmount' || 'penaltyAmount' => n > 0 ? FinanceMoney.format(n, currency) : "None".tr,
        'durationCycles' => '$n ${(n == 1 ? "cycle" : "cycles").tr}',
        'membersLimit' => '$n',
        'frequency' => Frequency.label(v.toString()).tr,
        'payoutOrderMethod' => (const {'fixed': 'An order set by the administrator', 'random': 'A random draw when the tontine starts'}[v] ?? v.toString()).tr,
        'startDate' => v is Timestamp ? DateFormat('dd MMM yyyy').format(v.toDate()) : '-',
        'name' => v.toString(),
        _ => '',
      };
    }

    return [
      for (final c in changes)
        if (c['field'] case final String f)
          (TontineChangeText.label(f).tr, const {'rules', 'description'}.contains(f) ? "Changed".tr : ltr('${value(f, c['from'])} → ${value(f, c['to'])}')),
    ];
  }

  /// F32: what changed in the terms since the invitee last saw them
  /// ([invitation]: their member document, invited again): the changes of
  /// the terms after their last answer, one line per setting (first value
  /// → last). Empty when there is none, or it cannot be read.
  static Future<List<Map<String, dynamic>>> changesSince(Map<String, dynamic> invitation) async {
    if (invitation['reinvitedAt'] == null) return const [];
    // Since the latest of their answer and their invitation.
    final dates = [for (final k in const ['joinedAt', 'respondedAt', 'invitedAt']) ?toDate(invitation[k])]..sort();
    final DateTime? since = dates.lastOrNull;
    try {
      final s = await _db.collection('tontine_changes').where('tontineId', isEqualTo: invitation['tontineId']).get().timeout(FinanceLedger.readLimit);
      final saves = [
        for (final d in s.docs)
          if (d.data()['termsChanged'] == true && (since == null || (toDate(d.data()['createdAt'])?.isAfter(since) ?? true))) d.data(),
      ]..sort((a, b) => (toDate(a['createdAt']) ?? DateTime(0)).compareTo(toDate(b['createdAt']) ?? DateTime(0)));
      final merged = <String, Map<String, dynamic>>{};
      for (final save in saves) {
        for (final c in (save['changes'] as List? ?? const [])) {
          if (c is! Map) continue;
          final String f = (c['field'] ?? '').toString();
          merged[f] = {'field': f, 'from': merged[f]?['from'] ?? c['from'], 'to': c['to']};
        }
      }
      return [for (final c in merged.values) if (c['from'] != c['to']) c];
    } catch (_) {
      return const [];
    }
  }

  /// The creator deletes the forming tontine [tontineId] (F32) in ONE
  /// transaction: never started, nothing in its pot account; it becomes
  /// `cancelled` (with the optional [reason]) and its open invitations
  /// `removed`. Nothing is deleted. The members and the people invited are told.
  static Future<void> cancelTontine(String tontineId, {String reason = ''}) => _write(() async {
        final String uid = _signedIn();
        final t0 = await _tontineNow(tontineId);
        if (t0.isCancelled && t0.isCreator(uid)) return;
        _editable(t0, uid);
        final members0 = await _membersNow(tontineId);
        await FinanceRequestKeys.run<void>('tontine.cancel:$tontineId', (key) async {
          final ({Tontine t, List<Map<String, dynamic>> members})? r = await _transaction((tx) async {
            // An invitation made meanwhile would stay open on a deleted tontine: start again.
            await _sameMembers(tontineId, members0);
            final ts = await tx.get(_db.doc('tontines/$tontineId'));
            if (ts.data() == null) throw const FinanceException('invalid_state');
            final t = Tontine.fromMap({...ts.data()!, 'id': ts.id}, toDate);
            // Deleted by this very request (its answer was lost).
            if (t.isCancelled && t.isCreator(uid)) return null;
            _editable(t, uid);
            final pot = await tx.get(_db.doc('financial_accounts/${(ts.data()!['potAccountId'] ?? t.potAccountId).toString()}'));
            if (FinanceSummary.intOf(pot.data()?['balance']) != 0) throw const FinanceException('invalid_state', {'message': TontineChangeText.potNotEmpty});
            final docs = [for (final m in members0) await tx.get(_db.doc('tontine_members/${TontineWrites.memberId(tontineId, m['userId'].toString())}'))];
            final members = [for (final d in docs) if (d.data() != null) {...d.data()!, 'id': d.id}];
            _applyTx(tx, TontineWrites.cancel(t: t, uid: uid, members: members, reason: reason));
            return (t: t, members: members);
          });
          if (r == null) return;
          final people = [for (final m in r.members) if (m['status'] == 'active' || m['status'] == 'invited') (m['userId'] ?? '').toString()];
          final String creator = _myName;
          unawaited(TransactionGuard.after(
              () async => FinancePeople.push('tontine_cancelled', people, {'tontineId': tontineId}, {'creatorName': creator, 'tontineName': r.t.name},
                  fallback: (title: r.t.name, body: TontineChangeText.cancelledPush.trParams({'creator': creator, 'tontine': r.t.name}))),
              limit: const Duration(seconds: 15)));
        }, checks: (_) => [GuardCheck('tontines/$tontineId', field: 'status', values: const ['cancelled'])], label: 'Request');
      });

  /// The admin's payout order (fixed order, while forming): exactly the active members.
  static Future<void> setPayoutOrder(String tontineId, List<String> order) => _write(() async {
        final String uid = _signedIn();
        final t = await _tontineNow(tontineId);
        if (!t.isAdmin(uid)) throw const FinanceException('permission_denied');
        if (!t.isForming || t.payoutOrderMethod != 'fixed') throw const FinanceException('invalid_state');
        if (order.length != t.memberIds.length || !t.memberIds.every(order.contains)) throw const FinanceException('invalid_state');
        await _commit(TontineWrites.payoutOrder(tontineId, order));
      });

  /// An admin starts the tontine: the order (saved, or drawn now for a
  /// random one), `active`, and every cycle. Members, amount and order are
  /// then fixed. F31, with a pot: the cycles of its duration, planned over
  /// the active members; refused with fewer active members than cycles.
  /// Client point 69: with fewer places than cycles, refused until every
  /// place is taken; the order is then repeated every round.
  static Future<void> start(String tontineId) => _write(() async {
        final String uid = _signedIn();
        final t = await _tontineNow(tontineId);
        final cfg = await tontineConfig(regionId: _regionOf(t.regionId));
        if (cfg == null) throw const FinanceException('invalid_state');
        // Already started (a retry after a lost answer).
        if (t.isAdmin(uid) && t.isActive) return;
        final active = (await _membersNow(tontineId)).where((m) => m['status'] == 'active' && t.memberIds.contains(m['userId'])).toList();
        final bool random = t.payoutOrderMethod == 'random';
        final positioned = active.where((m) => m['payoutPosition'] is num).toList()..sort((a, b) => (a['payoutPosition'] as num).compareTo(b['payoutPosition'] as num));
        // F31: the plan, its sizes and every cycle's expected amount count
        // memberIds (as the rules do): each must have an active membership.
        if (t.hasPot && !t.memberIds.every((uid) => active.any((m) => m['userId'] == uid))) {
          throw FinanceException('invalid_state', {'message': TontinePlan.inactiveMember});
        }
        final List<String> order = random ? TontineWrites.draw(t.memberIds) : [for (final m in positioned) m['userId'].toString()];
        final String? blocker = TontineActions.startBlocker(t, uid, cfg, order) ??
            (t.repeatsTurns && order.length != t.membersLimit ? TontinePlan.allMembersNeeded : null) ??
            (t.hasPot && !t.repeatsTurns && order.length < t.durationCycles ? TontinePlan.tooFewMembers : null) ??
            (t.hasPot && TontinePlan.tooMany(order.length, t.durationCycles) ? TontinePlan.tooManyPerCycle : null);
        if (blocker == TontinePlan.tooFewMembers || blocker == TontinePlan.tooManyPerCycle || blocker == TontinePlan.allMembersNeeded || blocker == TontinePlan.cyclesNotMultiple) {
          final int n = blocker == TontinePlan.allMembersNeeded ? t.membersLimit : t.durationCycles;
          throw FinanceException('invalid_state', {
            'message': blocker!.trParams({'n': '$n', 'most': '${TontinePlan.maxPerCycle}', ...multipleParams(t.membersLimit, maxCycles: cfg.potMaxCycles)}),
          });
        }
        if (blocker != null) throw const FinanceException('invalid_state');
        // Positions 1..n in the order the cycles follow (drawn, or a saved order with gaps).
        final bool rewrite = random || [for (final (i, m) in positioned.indexed) (m['payoutPosition'] as num).toInt() == i + 1].contains(false);
        final now = DateTime.now();
        await _commit(TontineWrites.start(t: t, order: order, now: now, drawn: rewrite));
        final first = TontineWrites.firstDue(t, now);
        FinancePeople.push('tontine_started', t.memberIds, {'tontineId': tontineId}, {'tontineName': t.name, 'firstDueDate': DateFormat('dd MMM yyyy', 'en_US').format(first)});
      });

  /// Pays the member's contribution to the collecting cycle [cycleId] from
  /// the wallet, or from a payment a gateway has just taken ([funding]), in
  /// one transaction: the contribution `{cycleId}_{uid}` (once per cycle
  /// and member), its posting and the cycle's `collectedAmount` - and, when
  /// it completes the pot, the payout awaiting the admins' approval. A retry
  /// finds the contribution instead of paying twice.
  static Future<Map<String, dynamic>> contributeToTontine(String tontineId, String cycleId, FinanceFunding payment) => _write(() => FinanceRequestKeys.run(
        'tontine.contribute:$_uid/$cycleId',
        (key) => _contributeToTontine(tontineId, cycleId, payment, FinancePaymentService.txIdOf(key)),
        charged: payment.isGateway,
      ));

  /// The result of a contribution already paid ([c], as stored), by hand or
  /// by the daily job (F29); null when there is none to find. One whose
  /// payment is being confirmed is refused: paying now would pay twice.
  static Map<String, dynamic>? _alreadyContributed(Map<String, dynamic>? c) {
    if (c == null) return null;
    if (c['status'] == 'paid') return {'status': 'succeeded', 'reference': c['reference']};
    if (TontineWrites.contributionStarted(c)) {
      throw FinanceException('invalid_state', {'message': TontineAutopayRules.pendingContribution.tr});
    }
    return null;
  }

  static Future<Map<String, dynamic>> _contributeToTontine(String tontineId, String cycleId, FinanceFunding payment, String txId) async {
        final String uid = _signedIn();
        final String id = TontineWrites.contributionId(cycleId, uid);
        final done = await _existing('tontine_contributions/$id');
        final already = _alreadyContributed(done);
        if (already != null) return already;
        final FinanceFunding funding = await FinancePaymentService.payerOf(_funding(payment), _existing);
        final t0 = await _tontineNow(tontineId);
        String walletId = FinanceLedger.walletId(uid, t0.currency);
        Map<String, dynamic>? fundingSource;
        if (funding.isWallet) {
          final w = await FinanceLedger.wallet(uid, t0.currency, db: _db);
          if (!w.exists || w.balance < t0.contributionAmount) throw const FinanceException('insufficient_funds');
          walletId = w.id;
        } else if (funding.isPocket) {
          // F17: the pocket the member chose pays instead of the wallet.
          final s = await FinancePaymentService.requireSource(funding, t0.currency, t0.contributionAmount);
          walletId = s.id;
          fundingSource = s.fundingSource;
        }
        try {
          final r = await _transaction((tx) async {
            final ts = await tx.get(_db.doc('tontines/$tontineId'));
            final cs = await tx.get(_db.doc('tontine_cycles/$cycleId'));
            // F29: the daily job may have paid it meanwhile, or made the
            // cycle's payout: read here, so neither is ever written twice.
            final ds = await tx.get(_db.doc('tontine_contributions/$id'));
            final ps = await tx.get(_db.doc('tontine_payouts/${TontineWrites.payoutId(cycleId)}'));
            if (ts.data() == null || cs.data() == null) throw const FinanceException('invalid_state');
            final t = Tontine.fromMap({...ts.data()!, 'id': ts.id}, toDate);
            final cycle = {...cs.data()!, 'id': cs.id};
            // F31: one payout per beneficiary; those the job made are left as they are.
            final existing = <String>{};
            if (t.hasPot) {
              for (final b in TontineWrites.beneficiariesOf(cycle)) {
                final String pid = TontineWrites.potPayoutId(cycleId, b);
                if ((await tx.get(_db.doc('tontine_payouts/$pid'))).exists) existing.add(pid);
              }
            }
            final paid = _alreadyContributed(ds.data());
            if (paid != null) return (reference: paid['reference']?.toString() ?? '', created: const <String>[], t: t, cycle: cycle);
            final String? blocker = TontineWrites.contributeBlocker(t, cycle, uid);
            if (blocker != null) throw FinanceException(blocker);
            final p = TontineWrites.contribute(
                t: t, cycle: cycle, uid: uid, walletId: walletId, funding: funding, fundingSource: fundingSource, payoutExists: ps.exists, existingPayouts: existing, txId: txId);
            _applyTx(tx, FinanceRegion.stamp(p.writes, _regionOf(t.regionId)));
            // Told only of the payouts this contribution created (F31: one per beneficiary).
            final List<String> created = [
              for (final w in p.writes)
                if (w.path.startsWith('tontine_payouts/') && w.op == 'create') (w.data['beneficiaryUserId'] ?? '').toString(),
            ];
            return (reference: p.reference, created: created, t: t, cycle: cycle);
          });
          if (r.created.isNotEmpty) {
            final int amount = r.t.hasPot ? r.t.potAmount : FinanceSummary.intOf(r.cycle['expectedAmount']);
            for (final beneficiary in r.created) {
              unawaited(TransactionGuard.after(() async {
                final b = await FinancePeople.byId(beneficiary);
                FinancePeople.push('tontine_payout_pending_approval', r.t.adminIds.where((a) => a != beneficiary), {'tontineId': tontineId, 'cycleId': cycleId}, {
                  'tontineName': r.t.name,
                  'beneficiaryName': b?.name ?? '',
                  'amount': FinanceMoney.format(amount, r.t.currency),
                });
              }, limit: const Duration(seconds: 15)));
            }
          }
          return {'status': 'succeeded', 'reference': r.reference};
        } on FirebaseException catch (e) {
          // Refused because it was already paid (a lost answer): that payment is the result.
          if (e.code == 'permission-denied') {
            final again = await _existing('tontine_contributions/$id');
            if (again != null && again['status'] == 'paid') return {'status': 'succeeded', 'reference': again['reference']};
          }
          rethrow;
        }
      }

  /// An admin approves a payout awaiting approval: the pot pays the
  /// beneficiary's wallet, the cycle is paid and the next one opens (or the
  /// tontine completes), in one transaction. The beneficiary never approves
  /// their own payout (`payout_self_approval`): another admin does, or
  /// Spideli when they are the only one.
  static Future<void> approvePayout(String payoutId) => _write(() => FinanceRequestKeys.run<void>(
        'tontine.payout:$payoutId',
        (key) => _approvePayout(payoutId, FinancePaymentService.txIdOf(key)),
        checks: (key) => [FinanceRequestKeys.posted(key), GuardCheck('tontine_payouts/$payoutId', field: 'status', values: const ['paid'])],
      ));

  static Future<void> _approvePayout(String payoutId, String txId) async {
        final String uid = _signedIn();
        final p0 = await _existing('tontine_payouts/$payoutId');
        if (p0 == null) throw const FinanceException('invalid_state');
        // Already paid (a retry after a lost answer, or another admin approved it).
        if (p0['status'] == 'paid') return;
        final String tontineId = p0['tontineId'].toString();
        final t0 = await _tontineNow(tontineId);
        final String? blocker0 = TontineWrites.approveBlocker(t0, p0, uid);
        if (blocker0 != null) throw FinanceException(blocker0);
        if (t0.hasPot) return _approvePotPayout(t0, p0, txId);
        final String beneficiary = p0['beneficiaryUserId'].toString();
        final int number = FinanceSummary.intOf(p0['cycleNumber']);
        final cycles = await _db.collection('tontine_cycles').where('tontineId', isEqualTo: tontineId).get(const GetOptions(source: Source.server)).timeout(FinanceLedger.readLimit);
        final next = cycles.docs.where((d) => FinanceSummary.intOf(d.data()['number']) == number + 1).firstOrNull;
        final String walletId = FinanceLedger.walletId(beneficiary, t0.currency);
        final bool walletExists = await _walletExists(walletId);
        final r = await _transaction((tx) async {
          final ps = await tx.get(_db.doc('tontine_payouts/$payoutId'));
          final ts = await tx.get(_db.doc('tontines/$tontineId'));
          final ns = next == null ? null : await tx.get(next.reference);
          if (ps.data() == null || ts.data() == null) throw const FinanceException('invalid_state');
          final t = Tontine.fromMap({...ts.data()!, 'id': ts.id}, toDate);
          final payout = {...ps.data()!, 'id': ps.id};
          final String? blocker = TontineWrites.approveBlocker(t, payout, uid);
          if (blocker != null) throw FinanceException(blocker);
          if (FinanceSummary.intOf(payout['cycleNumber']) != t.currentCycle) throw const FinanceException('invalid_state');
          final p = TontineWrites.approvePayout(
            t: t,
            payout: payout,
            nextCycle: ns?.data() == null ? null : {...ns!.data()!, 'id': ns.id},
            approverUid: uid,
            walletId: walletId,
            walletExists: walletExists,
            txId: txId,
          );
          _applyTx(tx, FinanceRegion.stamp(p.writes, _regionOf(t.regionId)));
          return (t: t, split: TontineCommission.split(FinanceSummary.intOf(payout['amount']), t.commissionPercent));
        });
        FinancePeople.push('tontine_payout_paid', [beneficiary], {'tontineId': tontineId, 'payoutId': payoutId}, TontinePayoutText.placeholders(r.t.name, number, r.split, r.t.currency));
      }

  /// F31: one payout of a tontine with a pot ([p0] as read first), in ONE
  /// transaction that reads the tontine, the cycle, every payout of the cycle
  /// (ids from its beneficiaries), the pot account, the wallet and the next
  /// cycle: the pot pays [Tontine.potAmount] (F21 commission as before),
  /// never more than it holds; the cycle is paid, and the next one opens (or
  /// the tontine completes), only with its last payout.
  static Future<void> _approvePotPayout(Tontine t0, Map<String, dynamic> p0, String txId) async {
    final String uid = _signedIn();
    final String payoutId = p0['id'].toString();
    final String tontineId = t0.id;
    final String cycleId = (p0['cycleId'] ?? '').toString();
    final String beneficiary = p0['beneficiaryUserId'].toString();
    final int number = FinanceSummary.intOf(p0['cycleNumber']);
    final String walletId = FinanceLedger.walletId(beneficiary, t0.currency);
    final r = await _transaction((tx) async {
      final ps = await tx.get(_db.doc('tontine_payouts/$payoutId'));
      final ts = await tx.get(_db.doc('tontines/$tontineId'));
      final cs = await tx.get(_db.doc('tontine_cycles/$cycleId'));
      if (ps.data() == null || ts.data() == null || cs.data() == null) throw const FinanceException('invalid_state');
      final t = Tontine.fromMap({...ts.data()!, 'id': ts.id}, toDate);
      final payout = {...ps.data()!, 'id': ps.id};
      final cycle = {...cs.data()!, 'id': cs.id};
      final payouts = <String, Map<String, dynamic>?>{};
      for (final b in TontineWrites.beneficiariesOf(cycle)) {
        final String pid = TontineWrites.potPayoutId(cycleId, b);
        payouts[pid] = pid == payoutId ? payout : (await tx.get(_db.doc('tontine_payouts/$pid'))).data();
      }
      final pot = await tx.get(_db.doc('financial_accounts/${t.potAccountId}'));
      final bool walletExists = await _walletExistsTx(tx, walletId);
      final ns = await tx.get(_db.doc('tontine_cycles/${TontineWrites.cycleId(tontineId, number + 1)}'));
      final String? blocker = t.hasPot
          ? TontineWrites.potApproveBlocker(t, cycle, payout, uid, FinanceSummary.intOf(pot.data()?['balance']))
          : 'invalid_state';
      if (blocker != null) throw FinanceException(blocker);
      final p = TontineWrites.approvePayout(
        t: t,
        payout: payout,
        nextCycle: ns.data() == null ? null : {...ns.data()!, 'id': ns.id},
        approverUid: uid,
        walletId: walletId,
        walletExists: walletExists,
        closesCycle: TontineWrites.lastOfCycle(cycle, payoutId, payouts),
        txId: txId,
      );
      _applyTx(tx, FinanceRegion.stamp(p.writes, _regionOf(t.regionId)));
      return (t: t, split: TontineCommission.split(t.potAmount, t.commissionPercent));
    });
    FinancePeople.push('tontine_payout_paid', [beneficiary], {'tontineId': tontineId, 'payoutId': payoutId}, TontinePayoutText.placeholders(r.t.name, number, r.split, r.t.currency));
  }

  /// An active member raises a dispute (`open`) for the admins.
  static Future<void> raiseDispute(String tontineId, {required String subject, required String description, String? againstUserId}) => _write(() async {
        final String uid = _signedIn();
        final t = await _tontineNow(tontineId);
        if (!t.memberIds.contains(uid)) throw const FinanceException('permission_denied');
        await FinanceRequestKeys.send('tontine.dispute', '$tontineId/${againstUserId ?? ''}/$subject', description.length, const {'method': 'dispute'}, (key) async {
          if (await _existing('tontine_disputes/$key') != null) return;
          await _commit(TontineWrites.dispute(disputeId: key, tontineId: tontineId, uid: uid, subject: subject, description: description, againstUserId: againstUserId));
          FinancePeople.push('tontine_dispute_raised', t.adminIds, {'tontineId': tontineId, 'disputeId': key}, {'tontineName': t.name, 'subject': subject});
        }, checks: (key) => [GuardCheck('tontine_disputes/$key')], label: 'Request');
      });

  /// An association or tontine admin removes a member (`tontine_members/{tid}_{uid}.status = 'removed'`).
  static Future<void> removeMember(String tontineId, String memberUid) => _write(() async {
        final String uid = _signedIn();
        // One transaction, never a queued batch: a member who became an
        // administrator meanwhile leaves adminIds too.
        await _transaction<void>((tx) async {
          final ts = await tx.get(_db.doc('tontines/$tontineId'));
          if (ts.data() == null) throw const FinanceException('invalid_state');
          final t = Tontine.fromMap({...ts.data()!, 'id': ts.id}, toDate);
          final String? blocker = TontineWrites.removeBlocker(t, uid, memberUid);
          if (blocker != null) throw FinanceException(blocker);
          _applyTx(tx, TontineWrites.removeMember(tontineId, memberUid, admin: t.isAdmin(memberUid)));
        });
      });

  /// The tontine's creator makes the active member [memberUid] an
  /// administrator ([admin]) or removes that role (F23): `adminIds` and the
  /// member document's role in one write. The new administrator is told.
  static Future<void> setAdministrator(String tontineId, String memberUid, bool admin) => _write(() async {
        final String uid = _signedIn();
        // One transaction, never a queued batch: checked on what is stored now.
        final ({Tontine t, bool done}) r = await _transaction((tx) async {
          final ts = await tx.get(_db.doc('tontines/$tontineId'));
          final ms = await tx.get(_db.doc('tontine_members/${TontineWrites.memberId(tontineId, memberUid)}'));
          if (ts.data() == null) throw const FinanceException('invalid_state');
          final t = Tontine.fromMap({...ts.data()!, 'id': ts.id}, toDate);
          final members = [if (ms.data() != null) {...ms.data()!, 'id': ms.id}];
          final String? blocker = TontineWrites.adminBlocker(t, uid, memberUid, admin, members);
          if (blocker != null) throw FinanceException(blocker);
          // Already done (a retry after a lost answer).
          if (t.isAdmin(memberUid) == admin && (members.first['role'] == 'admin') == admin) return (t: t, done: true);
          _applyTx(tx, TontineWrites.setAdmin(tontineId, memberUid, admin));
          return (t: t, done: false);
        });
        if (r.done) return;
        final t = r.t;
        if (admin) {
          FinancePeople.push('tontine_admin_added', [memberUid], {'tontineId': tontineId}, {'tontineName': t.name, 'inviterName': _myName},
              fallback: (title: t.name, body: "You are now an administrator of @tontine.".trParams({'tontine': t.name})));
        }
      });

  /// The member pays their own late contribution penalty (F23, spec section
  /// 4) from their Finance wallet, in ONE transaction: the penalty (still
  /// owed), both wallets, the posting, then the penalty `paid`. Amount and
  /// beneficiary are the penalty's. The posting's id comes from the request
  /// key: a retry after a lost answer finds the payment instead of paying
  /// twice. Payable after the cycle or the tontine has ended.
  static Future<Map<String, dynamic>> payPenalty(String penaltyId) => _write(() => FinanceRequestKeys.send(
        'tontine.penalty',
        '${_signedIn()}/$penaltyId',
        0,
        const {'method': 'wallet'},
        (key) => _payPenalty(penaltyId, FinancePaymentService.txIdOf(key)),
        checks: (key) => [GuardCheck('tontine_penalties/$penaltyId', field: 'txId', values: [FinancePaymentService.txIdOf(key)])],
      ));

  static Future<Map<String, dynamic>> _payPenalty(String penaltyId, String txId) async {
        final String uid = _signedIn();
        final String path = 'tontine_penalties/$penaltyId';
        // Paid by this very request (its answer was lost).
        bool mine(Map<String, dynamic>? m) => m != null && m['userId'] == uid && m['status'] == 'paid' && m['txId'] == txId;
        ({String reference, TontinePenalty penalty}) done(Map<String, dynamic> m) {
          final p = TontinePenalty.fromMap({...m, 'id': penaltyId}, toDate);
          return (reference: p.reference, penalty: p);
        }

        ({String reference, TontinePenalty penalty}) r;
        try {
          // The wallet as it is found everywhere (an older active wallet keeps
          // its id): a query, so before the transaction, which reads it again.
          final p0 = await _existing(path);
          if (mine(p0)) {
            r = done(p0!);
          } else {
            final String? blocker0 = TontineWrites.penaltyBlocker(p0, uid);
            if (blocker0 != null) throw FinanceException(blocker0);
            final String walletId = (await FinanceLedger.wallet(uid, p0!['currency'].toString(), db: _db)).id;
            r = await _transaction((tx) async {
              final ps = await tx.get(_db.doc(path));
              final now = ps.data();
              if (mine(now)) return done(now!);
              final String? blocker = TontineWrites.penaltyBlocker(now, uid);
              if (blocker != null) throw FinanceException(blocker);
              final penalty = TontinePenalty.fromMap({...now!, 'id': penaltyId}, toDate);
              // The currency is the one the wallet was found in, or it changed.
              if (penalty.currency != p0['currency']) throw const FinanceException('state_changed');
              final ws = await tx.get(_db.doc('financial_accounts/$walletId'));
              final String? poor = TontineWrites.penaltyWalletBlocker(ws.data(), uid: uid, currency: penalty.currency, amount: penalty.amount);
              if (poor != null) throw FinanceException(poor);
              final String theirs = FinanceLedger.walletId(penalty.beneficiaryUserId, penalty.currency);
              final bool theirsExists = await _walletExistsTx(tx, theirs);
              final p = TontineWrites.payPenalty(
                penalty: penalty,
                walletId: walletId,
                beneficiaryWalletId: theirs,
                beneficiaryWalletExists: theirsExists,
                txId: txId,
              );
              _applyTx(tx, FinanceRegion.stamp(p.writes, _regionOf(penalty.regionId)));
              return (reference: p.reference, penalty: penalty);
            });
          }
        } on FinanceException {
          // A clear refusal: nothing was written.
          rethrow;
        } catch (e) {
          // The answer was lost: the payment may be made. Read it back.
          final again = await _existing(path).catchError((Object _) => null);
          if (!mine(again)) throw FinancePaymentService.mapError(e);
          r = done(again!);
        }
        final p = r.penalty;
        final String amount = FinanceMoney.format(p.amount, p.currency);
        FinancePeople.push(
          'tontine_penalty_received',
          [p.beneficiaryUserId],
          {'tontineId': p.tontineId, 'penaltyId': penaltyId},
          {'amount': amount, 'memberName': _myName, 'tontineName': p.tontineName, 'cycle': '${p.cycleNumber}'},
          fallback: (
            title: p.tontineName,
            body: "@amount received: late penalty of @member in @tontine".trParams({'amount': amount, 'member': _myName, 'tontine': p.tontineName}),
          ),
        );
        return {'status': 'succeeded', 'reference': r.reference, 'txId': txId};
      }

  /// F31: several penalties of one late contribution (one per beneficiary of
  /// the cycle), paid one after the other, each its own guarded payment
  /// ([payPenalty]); stops at the first that fails. Never throws: what was
  /// paid, and why the next one was not.
  static Future<({List<String> paid, Object? error})> payPenaltiesInTurn(List<String> penaltyIds) async {
    final paid = <String>[];
    for (final id in penaltyIds) {
      try {
        await payPenalty(id);
        paid.add(id);
      } catch (e) {
        return (paid: paid, error: e);
      }
    }
    return (paid: paid, error: null);
  }

  /// A member declares their monthly salary in a professional tontine (`member_salaries/{tid}_{uid}`).
  static Future<void> declareSalary({required String tontineId, required int monthlySalary, required String currency}) => _write(() async {
        final String uid = _signedIn();
        final t = await _tontineNow(tontineId);
        if (!t.memberIds.contains(uid)) throw const FinanceException('permission_denied');
        if (monthlySalary <= 0) throw const FinanceException('amount_out_of_range');
        await _commit(SalaryWrites.declare(
          tontineId: tontineId,
          uid: uid,
          monthlySalary: monthlySalary,
          currency: currency,
        ));
      });

  /// An HR admin confirms an employee's declared salary in a professional tontine.
  static Future<void> confirmSalary({required String tontineId, required String employeeUid}) => _write(() async {
        final String uid = _signedIn();
        final t = await _tontineNow(tontineId);
        // Never their own: an employee can be an administrator too (F23).
        if (!t.isAdmin(uid) || employeeUid == uid) throw const FinanceException('permission_denied');
        await _commit(SalaryWrites.confirm(
          tontineId: tontineId,
          uid: employeeUid,
          adminUid: uid,
        ));
      });
}


/// The automatic payment of a member's tontine contribution (F29,
/// APP-SPEC-F29-TONTINE-AUTOPAY): the member authorizes it, changes it and
/// stops it here (`tontine_autopay/{tontineId}_{uid}`); the admin's daily job
/// makes the payments. No money moves here.
abstract final class FinanceTontineAutopay {
  static FirebaseFirestore get _db => FinanceGroupService._db;
  static String get _uid => FinanceGroupService._uid;

  static String _path(String docId) => '${TontineAutopayRules.collection}/$docId';

  /// The user's authorization in [tontineId], live; null without one (or
  /// when the rules do not know the collection yet).
  static Stream<TontineAutopay?> record(String tontineId) => _db
      .doc(_path(TontineAutopayRules.id(tontineId, _uid)))
      .snapshots()
      .map<TontineAutopay?>((s) => s.data() == null ? null : TontineAutopay.fromMap({...s.data()!, 'id': s.id}, FinanceGroupService.toDate))
      .transform(StreamTransformer<TontineAutopay?, TontineAutopay?>.fromHandlers(handleError: (e, s, sink) {
        if (e is FirebaseException && e.code == 'permission-denied') {
          sink.add(null);
        } else {
          sink.addError(e, s);
        }
      }));

  /// What the region of [t] offers (its own, else the customer's).
  static Future<TontineAutopayConfig> config(Tontine t) async =>
      (await FinanceGroupService.tontineConfig(regionId: FinanceGroupService._regionOf(t.regionId)))?.autopay ?? TontineAutopayConfig.off;

  /// Whether the user has paid [cycleId], or their payment is being
  /// confirmed (the job then does nothing for it), live.
  static Stream<bool> settledIn(String cycleId) => _db
      .doc('tontine_contributions/${TontineWrites.contributionId(cycleId, _uid)}')
      .snapshots()
      .map((s) => const {'paid', 'pending'}.contains(s.data()?['status']));

  /// The due date of the next contribution the job can pay, or null.
  static Future<DateTime?> nextDue(Tontine t, {DateTime? now}) async {
    if (t.isForming) return TontineAutopayRules.nextDue(t, const [], const {}, FinanceGroupService.toDate, now ?? DateTime.now());
    final s = await _db.collection('tontine_cycles').where('tontineId', isEqualTo: t.id).get().timeout(FinanceLedger.readLimit);
    final cycles = [for (final d in s.docs) {...d.data(), 'id': d.id}];
    final settled = <String>{};
    for (final c in cycles.where((c) => c['status'] == 'collecting')) {
      final String id = c['id'].toString();
      final mine = await FinanceGroupService._existing('tontine_contributions/${TontineWrites.contributionId(id, _uid)}');
      if (const {'paid', 'pending'}.contains(mine?['status'])) settled.add(id);
    }
    return TontineAutopayRules.nextDue(t, cycles, settled, FinanceGroupService.toDate, now ?? DateTime.now());
  }

  /// [tontineId] when its automatic payment can be proposed to the user now:
  /// offered by its region and not already on. Null otherwise, or when it
  /// cannot be read (nothing is then proposed).
  static Future<Tontine?> toPropose(String tontineId) async {
    try {
      final String uid = _uid;
      if (uid.isEmpty) return null;
      final t = await FinanceGroupService._tontineNow(tontineId);
      if (!t.memberIds.contains(uid) || (!t.isForming && !t.isActive) || !(await config(t)).enabled) return null;
      // Nothing left to pay automatically (the last cycle).
      if (t.isActive && await nextDue(t) == null) return null;
      if (TontineWrites.restrictionBlocker(await FinanceGroupService._me()) != null) return null;
      final m = await FinanceGroupService._existing('tontine_members/${TontineWrites.memberId(tontineId, uid)}');
      if (m?['status'] != 'active') return null;
      final r = await FinanceGroupService._existing(_path(TontineAutopayRules.id(tontineId, uid)));
      // On for these very terms: nothing to propose. Another amount (F32: the terms changed): authorize the new one.
      final bool current = r?['enabled'] == true && FinanceSummary.intOf(r?['amount']) == t.contributionAmount && r?['currency'] == t.currency;
      return current ? null : t;
    } catch (_) {
      return null;
    }
  }

  /// The user authorizes the job to take [amount] from the wallet (or the
  /// pocket [pocketId]) [daysBefore] days before each due date, having
  /// accepted [consentText]: a first authorization, or a new one replacing
  /// the one stored. Everything is read again in the transaction.
  static Future<void> authorize({
    required String tontineId,
    required int daysBefore,
    required int amount,
    required String currency,
    String? pocketId,
    required String consentText,
  }) =>
      FinanceGroupService._write(() async {
        final String uid = FinanceGroupService._signedIn();
        final me = await FinanceGroupService._me();
        final String? restricted = TontineWrites.restrictionBlocker(me);
        if (restricted != null) throw FinanceException(restricted);
        // As paying by hand: a verified identity.
        if (!KycLevels.verified(me) && !await _kycApproved(uid)) throw const FinanceException('autopay_unverified');
        final String text = consentText.trim();
        if (text.isEmpty || text.length > TontineAutopayRules.consentMax) throw const FinanceException('invalid_state');
        final String path = _path(TontineAutopayRules.id(tontineId, uid));
        final before = await FinanceGroupService._existing(path);
        final t0 = await FinanceGroupService._tontineNow(tontineId);
        // An old tontine without a region: the customer's, as its postings.
        final String regionId = t0.regionId.isNotEmpty ? t0.regionId : await FinanceRegion.require();
        final GuardCheck check = proof(path, before, daysBefore: daysBefore, amount: amount, pocketId: pocketId, consentText: text);
        await FinanceRequestKeys.run<void>(
          'tontine.autopay:$uid/$tontineId:$daysBefore:$amount:$currency:${pocketId ?? 'wallet'}',
          (_) => _authorize(path, uid: uid, tontineId: tontineId, regionId: regionId, daysBefore: daysBefore, amount: amount, currency: currency, pocketId: pocketId, text: text),
          checks: (_) => [check],
          label: 'Request',
        );
      });

  /// What proves that a consent reached the server: a term it changes on
  /// [before], the record stored. With every term the same, the record being
  /// on says all there is to prove.
  @visibleForTesting
  static GuardCheck proof(String path, Map<String, dynamic>? before, {required int daysBefore, required int amount, required String? pocketId, required String consentText}) {
    if (before == null) return GuardCheck(path);
    final Object? source = before['source'];
    // Two pockets may have the same name, so the same sentence.
    final String stored = source is Map ? '${source['pocketId'] ?? ''}' : '';
    if (stored != (pocketId ?? '')) return GuardCheck(path, field: 'source.pocketId', values: [pocketId ?? '']);
    if (before['consentText'] != consentText) return GuardCheck(path, field: 'consentText', values: [consentText]);
    if (before['daysBefore'] != daysBefore) return GuardCheck(path, field: 'daysBefore', values: ['$daysBefore']);
    if (before['amount'] != amount) return GuardCheck(path, field: 'amount', values: ['$amount']);
    return GuardCheck(path, field: 'enabled', values: const ['true']);
  }

  /// The user's latest identity verification is approved (the profile may
  /// not say so yet).
  static Future<bool> _kycApproved(String uid) async {
    final s = await _db.collection('kyc_applications').where('userId', isEqualTo: uid).get().timeout(FinanceLedger.readLimit);
    return KycLevels.verified({'kycStatus': KycWrites.latestStatus([for (final d in s.docs) d.data()])});
  }

  static Future<void> _authorize(String path,
          {required String uid,
          required String tontineId,
          required String regionId,
          required int daysBefore,
          required int amount,
          required String currency,
          required String? pocketId,
          required String text}) =>
      FinanceGroupService._transaction<void>((tx) async {
        final ts = await tx.get(_db.doc('tontines/$tontineId'));
        final ms = await tx.get(_db.doc('tontine_members/${TontineWrites.memberId(tontineId, uid)}'));
        final cs = await tx.get(_db.doc('${FinanceRegionRules.settingsCollection}/${FinanceRegionRules.settingsId(regionId, FinanceModules.tontines)}'));
        final rs = await tx.get(_db.doc(path));
        final accounts = pocketId == null ? null : await tx.get(_db.doc('financial_accounts/${FinanceLedger.pocketAccountId(pocketId)}'));
        final names = pocketId == null ? null : await tx.get(_db.doc('${PocketRules.collection}/$pocketId'));
        if (ts.data() == null) throw const FinanceException('invalid_state');
        final t = Tontine.fromMap({...ts.data()!, 'id': ts.id}, FinanceGroupService.toDate);
        final String? blocker = TontineAutopayRules.blocker(
          t: t,
          uid: uid,
          member: ms.data(),
          config: TontineAutopayConfig.parse(cs.data()?['autopay']),
          daysBefore: daysBefore,
          amount: amount,
          currency: currency,
        );
        if (blocker != null) throw FinanceException(blocker);
        if (pocketId != null && !PocketRules.usable(uid, currency, accounts?.data(), names?.data())) throw const FinanceException('pocket_unavailable');
        FinanceGroupService._applyTx(
          tx,
          TontineAutopayRules.authorize(
            exists: rs.exists,
            t: t,
            uid: uid,
            regionId: regionId,
            daysBefore: daysBefore,
            amount: amount,
            currency: currency,
            source: TontineAutopayRules.source(pocketId: pocketId, pocketName: (names?.data()?['name'] ?? '').toString()),
            consentText: text,
          ),
        );
      });

  /// The user stops it, at once; allowed whatever became of the tontine.
  static Future<void> stop(String tontineId) => FinanceGroupService._write(() async {
        final String path = _path(TontineAutopayRules.id(tontineId, FinanceGroupService._signedIn()));
        await FinanceRequestKeys.run<void>(
          'tontine.autopay.stop:$path',
          (_) => _stop(path),
          checks: (_) => [GuardCheck(path, field: 'enabled', values: const ['false'])],
          label: 'Request',
        );
      });

  static Future<void> _stop(String path) => FinanceGroupService._transaction<void>((tx) async {
        final s = await tx.get(_db.doc(path));
        // Stopped already (a retry after a lost answer).
        if (s.data()?['enabled'] != true) return;
        FinanceGroupService._applyTx(tx, [TontineAutopayRules.stop(s.id)]);
      });

  /// The user's enabled automatic payments that [pocketId] pays.
  static Future<List<TontineAutopay>> paidFromPocket(String pocketId) async =>
      [for (final a in await _enabled()) if (a.pocketId == pocketId) a];

  /// The user's enabled automatic payments; none while the rules do not
  /// know the collection yet.
  static Future<List<TontineAutopay>> _enabled() async {
    final String uid = _uid;
    if (uid.isEmpty) return const [];
    try {
      final s = await _db
          .collection(TontineAutopayRules.collection)
          .where('userId', isEqualTo: uid)
          .get(const GetOptions(source: Source.server))
          .timeout(FinanceLedger.readLimit);
      return [
        for (final d in s.docs)
          if (d.data()['enabled'] == true) TontineAutopay.fromMap({...d.data(), 'id': d.id}, FinanceGroupService.toDate),
      ];
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return const [];
      rethrow;
    }
  }

  /// The users whose automatic payments were looked through this session.
  static final Set<String> _tidied = {};

  /// The records looked at again this session ([stopIfEnded]), once each.
  static final Set<String> _checked = {};

  /// Tests: forgets what this session did.
  @visibleForTesting
  static void reset() {
    _tidied.clear();
    _checked.clear();
    _automatic.clear();
  }

  /// Stops, quietly and once per session, the user's automatic payments whose
  /// tontine ended or that they are no longer in (spec 5.7). Never fails.
  static Future<void> tidy() async {
    String uid = '';
    try {
      uid = _uid;
      if (uid.isEmpty || !_tidied.add(uid)) return;
      for (final a in (await _enabled()).take(20)) {
        if (a.tontineId.isEmpty) continue;
        if (await _endedNow(a.tontineId, uid)) await _stop(_path(a.id));
      }
    } catch (_) {
      // Offline...: the next opening looks again.
      _tidied.remove(uid);
    }
  }

  /// Whether the server says the user is no longer in [tontineId], or that it ended.
  static Future<bool> _endedNow(String tontineId, String uid) async {
    const server = GetOptions(source: Source.server);
    bool readable = true;
    Tontine? t;
    try {
      final s = await _db.doc('tontines/$tontineId').get(server).timeout(FinanceLedger.readLimit);
      t = s.data() == null ? null : Tontine.fromMap({...s.data()!, 'id': s.id}, FinanceGroupService.toDate);
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      readable = false;
    }
    final m = await _db.doc('tontine_members/${TontineWrites.memberId(tontineId, uid)}').get(server).timeout(FinanceLedger.readLimit);
    return TontineAutopayRules.ended(tontine: t, readable: readable, member: m.data(), uid: uid);
  }

  /// A screen, whose data may be the device's copy, says [a] has lost its
  /// reason: stopped without a word if the server says so too. Once per session.
  static Future<void> stopIfEnded(TontineAutopay a) async {
    if (a.tontineId.isEmpty || !_checked.add(a.id)) return;
    try {
      if (await _endedNow(a.tontineId, _uid)) await _stop(_path(a.id));
    } catch (_) {
      // The job pays nothing for it anyway.
    }
  }

  /// Contribution id -> paid by the job, once known (it never changes).
  static final Map<String, bool> _automatic = {};

  /// Those of the user's contributions [ids] the job paid. One query of the
  /// user's automatic contributions, only for ids not known yet.
  static Future<Set<String>> automatic(Iterable<String> ids) async {
    final asked = ids.where((i) => i.isNotEmpty).toSet();
    final unknown = asked.where((i) => !_automatic.containsKey(i)).toList();
    if (unknown.isNotEmpty) {
      try {
        final String uid = FinanceGroupService._signedIn();
        final s = await _db.collection('tontine_contributions').where('userId', isEqualTo: uid).where('autopay', isEqualTo: true).get().timeout(FinanceLedger.readLimit);
        for (final d in s.docs) {
          _automatic[d.id] = true;
        }
        // The device's copy (offline) may lack the newest ones.
        if (!s.metadata.isFromCache) {
          for (final i in unknown) {
            _automatic.putIfAbsent(i, () => false);
          }
        }
      } catch (_) {
        // The line keeps its ordinary title.
      }
    }
    return {for (final i in asked) if (_automatic[i] == true) i};
  }
}

/// A Spideli account as the finance groups need it: found by email, named,
/// reached by push (`users/{uid}`, readable by signed-in users).
class FinancePerson {
  final String uid;
  final String name;
  final String email;
  final String token;

  /// The account's Finance KYC is approved ([VerifiedRules.customerOf]: the
  /// `kycStatus` / `kycLevel` of `users/{uid}`, read only): the green badge
  /// after their name (client point 111). Never written anywhere.
  final bool verified;

  const FinancePerson({required this.uid, required this.name, required this.email, required this.token, this.verified = false});

  static FinancePerson of(String uid, Map<String, dynamic> m) {
    final String name = '${m['firstName'] ?? ''} ${m['lastName'] ?? ''}'.trim();
    final String email = (m['email'] ?? '').toString().trim();
    return FinancePerson(
      uid: uid,
      name: name.isNotEmpty ? name : email,
      email: email,
      token: (m['fcmToken'] ?? '').toString(),
      verified: VerifiedRules.customerOf(m),
    );
  }
}

/// People lookups and pushes for savings goals, tontines and their chats.
abstract final class FinancePeople {
  static FirebaseFirestore get _db => debugDb ?? FirebaseFirestore.instance;

  /// Tests: the database to read instead of the app's.
  @visibleForTesting
  static FirebaseFirestore? debugDb;

  /// Tests: forgets every account read.
  @visibleForTesting
  static void reset() {
    _cache.clear();
    _reading.clear();
    _missing.clear();
  }
  static final Map<String, FinancePerson> _cache = {};

  /// One answer per account for the session (rows rebuilt get the same
  /// Future): the reads in flight, the accounts found, and those the server
  /// said do not exist (F33: deleted accounts are not read again on every
  /// rebuild). A failed read is forgotten.
  static final Map<String, Future<FinancePerson?>> _reading = {};

  /// Accounts the server said do not exist.
  static final Set<String> _missing = {};

  static final Future<FinancePerson?> _nobody = Future.value(null);

  /// The Spideli account of [email] (a customer account first), or null.
  static Future<FinancePerson?> byEmail(String email) async {
    final String e = email.trim().toLowerCase();
    if (e.isEmpty) return null;
    final s = await _db.collection('users').where('email', isEqualTo: e).limit(5).get().timeout(FinanceLedger.readLimit);
    // Never a profile the admin marked deleted (client point 84).
    final docs = s.docs.where((d) => !DeletedAccount.isMarked(d.data())).toList();
    if (docs.isEmpty) return null;
    final d = docs.where((d) => (d.data()['role'] ?? 'customer') == 'customer').firstOrNull ?? docs.first;
    final FinancePerson found = _cache[d.id] = FinancePerson.of(d.id, d.data());
    _missing.remove(d.id);
    _reading[d.id] = Future.value(found);
    return found;
  }

  /// The account [uid] (cached for the session), or null: the same Future
  /// for every call until the session ends ([reset]) or the read failed.
  static Future<FinancePerson?> byId(String uid) {
    if (uid.isEmpty) return _nobody;
    final known = _reading[uid];
    if (known != null) return known;
    final cached = _cache[uid];
    if (cached != null) return _reading[uid] = Future.value(cached);
    final Future<FinancePerson?> read = _read(uid);
    _reading[uid] = read;
    // A failed read (offline, refused) is tried again next time.
    unawaited(read.then((p) {
      if (p == null && !_missing.contains(uid) && identical(_reading[uid], read)) _reading.remove(uid);
    }));
    return read;
  }

  /// One read of `users/{uid}`; null when it does not exist (remembered when
  /// the server says so) or fails (not remembered).
  static Future<FinancePerson?> _read(String uid) async {
    try {
      final s = await _db.collection('users').doc(uid).get().timeout(FinanceLedger.readLimit);
      final data = s.data();
      if (data == null) {
        // The device's copy may just lack it: only the server's answer is kept.
        if (!s.metadata.isFromCache) _missing.add(uid);
        return null;
      }
      return _cache[uid] = FinancePerson.of(uid, data);
    } catch (_) {
      return null;
    }
  }

  /// The name of [uid] when already known (no read).
  static String? cachedName(String uid) => _cache[uid]?.name;

  /// The account [uid] when already known (no read).
  static FinancePerson? cachedPerson(String uid) => _cache[uid];

  /// [uid]'s Finance KYC is approved ([FinancePerson.verified]), from the
  /// session cache or one read; false for an empty id, an unknown account or
  /// a failed read.
  static Future<bool> verifiedOf(String? uid) async => (await byId(uid ?? ''))?.verified ?? false;

  /// The admin has a `dynamic_notification` template of [type]; true when it
  /// cannot be read (the send then says what it can).
  static Future<bool> _hasTemplate(String type) async {
    try {
      // Without one, the app's placeholder template has no type.
      return ((await FireStoreUtils.getNotificationContent(type))?.type ?? '').isNotEmpty;
    } catch (_) {
      return true;
    }
  }

  /// Sends the `dynamic_notification` template [type] to each of [uids]
  /// (never the user themselves). Best effort: a missing token or a failed
  /// send is only logged.
  /// [fallback]: what is sent while the admin has no template of [type] yet.
  static void push(String type, Iterable<String> uids, Map<String, dynamic> payload, Map<String, String> placeholders,
      {({String title, String body})? fallback}) {
    final String me = FinanceGroupService._uid;
    final targets = uids.where((u) => u.isNotEmpty && u != me).toSet();
    unawaited(Future.wait([
      for (final u in targets)
        () async {
          try {
            final p = await byId(u);
            if (p == null || p.token.isEmpty) return;
            if (fallback != null && !await _hasTemplate(type)) {
              await SendNotification.sendOneNotification(
                  token: p.token, title: fallback.title, body: fallback.body, payload: {'type': type, ...payload}, recipient: PushRecipient.customer);
              return;
            }
            await SendNotification.sendFcmMessage(type, p.token, {'type': type, ...payload}, recipient: PushRecipient.customer, placeholders: placeholders);
          } catch (_) {}
        }(),
    ]));
  }
}

/// One idempotency key per intended operation. A retry of the SAME request
/// (same action, target, amount and payment) - after a lost answer, a
/// timeout, an app restart - reuses the key until the request succeeds
/// (kept on the device, F27), so the server can never run it twice; any
/// other request gets a new key. [intent] names the request, e.g.
/// `savings.contribute:<goalId>:<amount>:<method>:<number>`.
abstract final class FinanceRequestKeys {
  /// What the guard's scopes of Finance start with.
  static const String prefix = 'finance:';

  static String scopeOf(String intent) => '$prefix$intent';

  /// The key for [intent]: that of its request without an answer yet, else
  /// the open one, else a new one.
  static String of(String intent) => TransactionGuard.pendingOf(scopeOf(intent))?.id ?? AttemptIds.of(scopeOf(intent), FinanceGroupService.newRequestKey);

  /// Runs [step] with the keys of its requests kept in [keys] (intent ->
  /// key) while a screen offers to try it again: a request found done
  /// meanwhile closes its key, and trying again must find that very request.
  static Future<T> holding<T>(Map<String, String> keys, Future<T> Function() step) => runZoned(step, zoneValues: {#financeKeys: keys});

  /// Whether a request of [intent] (a whole one, or its first parts) waits
  /// for its answer.
  static PendingTransaction? waiting(String intent) {
    final String scope = scopeOf(intent);
    return TransactionGuard.pending.where((p) => p.scope == scope || p.scope.startsWith('$scope:')).firstOrNull;
  }

  /// Fails while a request of [intent] waits for its answer (a gateway must
  /// not be paid for it meanwhile), or when it turns out to be done.
  static Future<void> requireSettled(String? intent) async {
    final PendingTransaction? before = intent == null ? null : waiting(intent);
    if (before == null) return;
    await TransactionGuard.settlePending();
    if (waiting(intent!) != null) throw const UnconfirmedException();
    // Its result closed its key.
    if (AttemptIds.open(before.scope) == null) throw AlreadyDoneException(before.id);
  }

  /// [intent] succeeded: a later request of it is a new operation.
  static void done(String intent) => AttemptIds.done(scopeOf(intent));

  /// Sends [send] with the key of its intent (action, target, amount,
  /// payment): a retry of the same request reuses the key until the server
  /// has answered, so it can never be paid twice. See [run].
  static Future<T> send<T>(String action, String target, int amount, Map<String, dynamic> payment, Future<T> Function(String key) send,
          {List<GuardCheck> Function(String key)? checks, String label = 'Payment', bool charged = false}) =>
      run(intentOf(action, target, amount, payment), send, checks: checks, label: label, charged: charged);

  /// Sends [send] with the key of [intent] through the guard (F27): never
  /// offline, at most 30 seconds, and without an answer it stays pending
  /// until the server says whether it went through.
  ///
  /// [send] must first look whether its request was made already (and then
  /// give its result), and write it with the key. [checks] are the documents
  /// that prove it; by default the posting `tx_{key}`.
  ///
  /// [charged]: a gateway has already taken the money, and the pay sheet
  /// holds the guard (FinancePaymentService.recordCharged).
  static Future<T> run<T>(
    String intent,
    Future<T> Function(String key) send, {
    List<GuardCheck> Function(String key)? checks,
    String label = 'Payment',
    bool charged = false,
    Duration limit = TransactionGuard.firestoreLimit,
  }) async {
    FinanceException.tellGuard();
    final held = Zone.current[#financeKeys] as Map<String, String>?;
    final String key = held?[intent] ?? of(intent);
    held?[intent] = key;
    // Open until its result, also when the held one was closed meanwhile.
    AttemptIds.of(scopeOf(intent), () => key);
    if (charged) {
      final T reply = await send(key);
      held?.remove(intent);
      done(intent);
      return reply;
    }
    final T reply = await TransactionGuard.run<T>(
      () => send(key),
      scope: scopeOf(intent),
      id: key,
      label: label,
      checks: checks?.call(key) ?? [posted(key)],
      limit: limit,
      readBack: () => _readBack(key, send),
    );
    held?.remove(intent);
    done(intent);
    return reply;
  }

  /// The posting of a request.
  static GuardCheck posted(String key) => GuardCheck('ledger_transactions/${FinancePaymentService.txIdOf(key)}');

  /// The result of a request the server says went through: [send] finds it.
  static Future<T> _readBack<T>(String key, Future<T> Function(String key) send) async {
    try {
      return await send(key).timeout(FinanceLedger.readLimit);
    } catch (_) {
      // Done; only its details could not be read.
      final Object reply = <String, dynamic>{'status': 'succeeded', 'reference': ''};
      if (reply is T) return reply as T;
      if (key is T) return key as T;
      if (null is T) return null as T;
      throw AlreadyDoneException(key);
    }
  }

  /// The intent of a payment step: [action], its [target], [amount] and the
  /// chosen [payment] (method and number).
  static String intentOf(String action, String target, int amount, Map<String, dynamic> payment) =>
      '$action:$target:$amount:${payment['method'] ?? ''}:${payment['number'] ?? ''}';
}
