// Spideli F33 (APP-SPEC-F33-BADGES.md) in Spideli Finance: the badge after a
// member's name. On the Finance screens every person is a customer (the KYC
// rule): green verified, grey not verified, black deleted, nothing while
// loading or when it could not be read.

import 'dart:async';

import 'package:customer/service/finance_service.dart';
import 'package:customer/utils/account_status.dart';

/// The marks of Finance members, one [Future] per person for the session, so
/// a row rebuilt keeps its answer. A screen with a list asks [batch] once
/// (one `whereIn` read per 10 people); its rows then share those answers
/// through [of].
abstract final class FinanceMarks {
  static final Future<AccountMark> _none = Future.value(AccountMark.none);

  static final Map<String, Future<AccountMark>> _futures = {};
  static final Map<String, AccountMark> _known = {};

  /// The mark of [uid] when already answered (no read): green, grey or
  /// black; null while unknown.
  static AccountMark? known(String? uid) => _known[(uid ?? '').trim()];

  /// The mark of the member [uid] ([AccountStatus.customer]). An empty or
  /// demo id: none, without a read.
  static Future<AccountMark> of(String? uid) {
    final String id = (uid ?? '').trim();
    if (!AccountRules.lookable(id)) return _none;
    return _futures[id] ??= _keep(id, AccountStatus.customer(id));
  }

  /// The marks of [uids] (a tontine's members), read together: the people
  /// not asked yet in groups of 10 ([AccountStatus.customers]).
  static Future<Map<String, AccountMark>> batch(Iterable<String> uids) {
    final List<String> ids = uids.map((e) => e.trim()).where(AccountRules.lookable).toSet().toList();
    final List<String> fresh = ids.where((id) => !_futures.containsKey(id)).toList();
    if (fresh.isNotEmpty) {
      final Future<Map<String, AccountMark>> all = AccountStatus.customers(fresh);
      for (final String id in fresh) {
        _futures[id] = _keep(id, all.then((m) => m[id] ?? AccountMark.none));
      }
    }
    return Future.wait([for (final String id in ids) _futures[id]!]).then((marks) => {for (int i = 0; i < ids.length; i++) ids[i]: marks[i]});
  }

  /// How many of [uids] are deleted in [marks].
  static int deletedAmong(Map<String, AccountMark> marks, Iterable<String> uids) =>
      uids.map((e) => e.trim()).toSet().where((id) => marks[id] == AccountMark.deleted).length;

  /// Reads [uid] again now, before money is sent to them or they are
  /// invited (F33 section 4.6): true when the account is deleted. Offline or
  /// refused: false (the action goes on; the server decides).
  static Future<bool> isDeletedNow(String? uid) async {
    final String id = (uid ?? '').trim();
    final bool? deleted = await AccountStatus.isDeletedNow(id);
    if (deleted == true) {
      _known[id] = AccountMark.deleted;
      _futures[id] = Future.value(AccountMark.deleted);
      return true;
    }
    return false;
  }

  /// [isDeletedNow] for a service step: a deleted account stops it with
  /// `account_deleted` ("This account was deleted"), [details] attached.
  static Future<void> requireThere(String? uid, [Map<String, dynamic> details = const {}]) async {
    if (await isDeletedNow(uid)) throw FinanceException('account_deleted', details);
  }

  /// Forgets every answer: on sign-in and sign-out ([VerifiedSelf]), and in tests.
  static void reset() {
    _futures.clear();
    _known.clear();
  }

  /// [read], remembered once it answers. Not known (offline, refused, an
  /// error): forgotten, so the next screen asks again.
  static Future<AccountMark> _keep(String id, Future<AccountMark> read) {
    late final Future<AccountMark> kept;
    kept = read.catchError((Object _) => AccountMark.none).then((mark) {
      if (mark == AccountMark.none) {
        if (identical(_futures[id], kept)) _futures.remove(id);
      } else {
        _known[id] = mark;
      }
      return mark;
    });
    return kept;
  }
}
