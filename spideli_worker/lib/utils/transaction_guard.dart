// Spec F27, a connection lost during a transaction. The same file in the
// customer, driver, store, provider and worker apps: keep the five identical.
import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// The device is offline and nothing was sent.
class OfflineException implements Exception {
  const OfflineException();

  @override
  String toString() => 'OfflineException';
}

/// The request was sent and its answer never came: it may have gone through.
class UnconfirmedException implements Exception {
  /// A gateway already took the money: only the record of it is missing, and
  /// the app saves it by itself when the connection is back.
  final bool paid;

  const UnconfirmedException({this.paid = false});

  @override
  String toString() => 'UnconfirmedException(paid: $paid)';
}

/// The same confirmation is being sent already: a second tap, to ignore.
class TransactionBusyException implements Exception {
  const TransactionBusyException();

  @override
  String toString() => 'TransactionBusyException';
}

/// An earlier attempt of the same confirmation went through (only thrown
/// when the caller gave no way to read its result back).
class AlreadyDoneException implements Exception {
  final String id;

  const AlreadyDoneException(this.id);

  @override
  String toString() => 'AlreadyDoneException($id)';
}

/// How a confirmation that threw ended.
enum TransactionFailure {
  /// Nothing was sent.
  offline,

  /// No answer: it may have gone through.
  unconfirmed,

  /// The server (or the app's own check) answered no.
  refused,

  /// A second tap.
  busy,

  /// It had already gone through.
  alreadyDone,
}

/// A document that proves a transaction went through: [path] exists on the
/// server and, when [field] is given, holds one of [values] (as text).
class GuardCheck {
  final String path;
  final String? field;
  final List<String> values;

  const GuardCheck(this.path, {this.field, this.values = const []});

  /// [field] may be nested ("priceProposal.status").
  bool passes(Map<String, dynamic> data) {
    if (field == null) return true;
    Object? v = data;
    for (final String key in field!.split('.')) {
      v = v is Map ? v[key] : null;
    }
    return values.contains('${v ?? ''}');
  }

  Map<String, dynamic> toJson() => {
        'path': path,
        if (field != null) 'field': field,
        if (values.isNotEmpty) 'values': values,
      };

  static GuardCheck? fromJson(Object? json) {
    if (json is! Map || json['path'] is! String) return null;
    return GuardCheck(json['path'] as String,
        field: json['field'] as String?, values: [for (final v in (json['values'] as List? ?? const [])) '$v']);
  }
}

/// One write of a payment the gateway has already taken, kept on the device
/// until it is saved ([TransactionGuard.record]).
class GuardWrite {
  final String path;

  /// 'set' replaces the fields given (others are kept), 'update' needs the
  /// document to exist.
  final String op;
  final Map<String, dynamic> data;

  /// Number fields to add to, e.g. `{'wallet_amount': 500}`.
  final Map<String, num> increments;

  const GuardWrite.set(this.path, this.data, {this.increments = const {}}) : op = 'set';
  const GuardWrite.update(this.path, this.data, {this.increments = const {}}) : op = 'update';
  const GuardWrite._(this.path, this.op, this.data, this.increments);

  /// [stored]: the document as it is. A number saved as text (a hand edit)
  /// would be replaced by an increment instead of added to.
  void applyTo(Transaction t, FirebaseFirestore db, {Map<String, dynamic>? stored}) {
    final ref = db.doc(path);
    final Map<String, dynamic> fields = {...data};
    for (final e in increments.entries) {
      final Object? now = stored?[e.key];
      final num? text = now is String ? num.tryParse(now.trim()) : null;
      fields[e.key] = text == null ? FieldValue.increment(e.value) : text + e.value;
    }
    if (op == 'update') {
      t.update(ref, fields);
    } else {
      t.set(ref, fields, SetOptions(mergeFields: [for (final k in fields.keys) FieldPath([k])]));
    }
  }

  Map<String, dynamic> toJson() => {
        'path': path,
        'op': op,
        'data': encode(data),
        if (increments.isNotEmpty) 'increments': increments,
      };

  static GuardWrite? fromJson(Object? json, FirebaseFirestore db) {
    if (json is! Map || json['path'] is! String) return null;
    final data = decode(json['data'], db);
    return GuardWrite._(json['path'] as String, json['op'] == 'update' ? 'update' : 'set', data is Map<String, dynamic> ? data : {},
        {for (final e in (json['increments'] as Map? ?? const {}).entries) if (e.value is num) '${e.key}': e.value as num});
  }

  /// A Firestore value as JSON.
  static Object? encode(Object? v) {
    if (v == null || v is num || v is String || v is bool) return v;
    if (v is Timestamp) return {r'$t': [v.seconds, v.nanoseconds]};
    if (v is DateTime) return encode(Timestamp.fromDate(v));
    if (v is GeoPoint) return {r'$g': [v.latitude, v.longitude]};
    if (v is DocumentReference) return {r'$r': v.path};
    if (v is FieldValue) {
      if (v == FieldValue.serverTimestamp()) return {r'$now': true};
      throw ArgumentError('A recorded write cannot hold $v: use increments');
    }
    if (v is Map) return {for (final e in v.entries) '${e.key}': encode(e.value)};
    if (v is Iterable) return [for (final e in v) encode(e)];
    throw ArgumentError('A recorded write cannot hold a ${v.runtimeType}');
  }

  static Object? decode(Object? v, FirebaseFirestore db) {
    if (v is List) return [for (final e in v) decode(e, db)];
    if (v is! Map) return v;
    if (v.length == 1) {
      final Object? x = v.values.first;
      switch (v.keys.first) {
        case r'$t' when x is List:
          return Timestamp(x[0] as int, x[1] as int);
        case r'$g' when x is List:
          return GeoPoint((x[0] as num).toDouble(), (x[1] as num).toDouble());
        case r'$r':
          return db.doc('$x');
        case r'$now':
          return FieldValue.serverTimestamp();
      }
    }
    return <String, dynamic>{for (final e in v.entries) '${e.key}': decode(e.value, db)};
  }
}

/// A transaction whose result is not known yet, kept on the device.
class PendingTransaction {
  /// The confirmation it belongs to: what a retry of it has in common.
  final String scope;

  /// Its identifier, the same on every attempt ([AttemptIds]).
  final String id;
  final String uid;

  /// What it is, as a translation key ("Order", "Withdrawal").
  final String label;
  final DateTime startedAt;
  final Duration limit;
  final List<GuardCheck> checks;

  /// What a payment already taken by a gateway still has to write.
  final List<GuardWrite> writes;

  const PendingTransaction({
    required this.scope,
    required this.id,
    required this.uid,
    required this.label,
    required this.startedAt,
    required this.limit,
    this.checks = const [],
    this.writes = const [],
  });

  /// After this the request can no longer reach the server by itself.
  DateTime get deadline => startedAt.add(limit + TransactionGuard.margin);

  bool get paid => writes.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'scope': scope,
        'id': id,
        'uid': uid,
        'label': label,
        'startedAt': startedAt.millisecondsSinceEpoch,
        'limit': limit.inMilliseconds,
        'checks': [for (final c in checks) c.toJson()],
        if (writes.isNotEmpty) 'writes': [for (final w in writes) w.toJson()],
      };

  static PendingTransaction? fromJson(Object? json, FirebaseFirestore Function() db) {
    if (json is! Map || json['scope'] is! String || json['uid'] is! String) return null;
    return PendingTransaction(
      scope: json['scope'] as String,
      id: '${json['id'] ?? ''}',
      uid: json['uid'] as String,
      label: '${json['label'] ?? ''}',
      startedAt: DateTime.fromMillisecondsSinceEpoch((json['startedAt'] as num?)?.toInt() ?? 0),
      limit: Duration(milliseconds: (json['limit'] as num?)?.toInt() ?? 0),
      checks: [for (final c in (json['checks'] as List? ?? const [])) ?GuardCheck.fromJson(c)],
      writes: [for (final w in (json['writes'] as List? ?? const [])) ?GuardWrite.fromJson(w, db())],
    );
  }
}

/// One identifier per attempt: created before the first one and the same on
/// every retry, an app restart included, until the result is known.
abstract final class AttemptIds {
  static const String storeKey = 'transactionAttempts';

  /// An id nobody asked for again: its attempt never ran.
  static const Duration keepFor = Duration(hours: 24);

  static final Map<String, ({String id, int at})> _ids = {};

  static String _key(String scope) => '${TransactionGuard.uid()}|$scope';

  /// The id of [scope]: the open one, else [create]'s.
  static String of(String scope, String Function() create) {
    final found = _ids[_key(scope)];
    if (found != null) return found.id;
    final String id = create();
    _ids[_key(scope)] = (id: id, at: TransactionGuard.now().millisecondsSinceEpoch);
    _save();
    return id;
  }

  /// The open id of [scope], or null.
  static String? open(String scope) => _ids[_key(scope)]?.id;

  /// [scope] has its result: the next one is a new attempt. Also closes the
  /// ids that go with it (`cart#wallet` with `cart`).
  static void done(String scope, {String? uid}) {
    final String key = uid == null ? _key(scope) : '$uid|$scope';
    final int before = _ids.length;
    _ids.removeWhere((k, _) => k == key || k.startsWith('$key#'));
    if (_ids.length != before) _save();
  }

  static Future<void> load() async {
    try {
      final stored = jsonDecode((await SharedPreferences.getInstance()).getString(storeKey) ?? '{}');
      if (stored is! Map) return;
      final int oldest = TransactionGuard.now().subtract(keepFor).millisecondsSinceEpoch;
      for (final e in stored.entries) {
        final v = e.value;
        if (v is! Map || v['id'] is! String || v['at'] is! int || (v['at'] as int) < oldest) continue;
        _ids.putIfAbsent('${e.key}', () => (id: v['id'] as String, at: v['at'] as int));
      }
    } catch (e) {
      log('attempt ids not loaded: $e');
    }
  }

  static void _save() {
    final String text = jsonEncode({for (final e in _ids.entries) e.key: {'id': e.value.id, 'at': e.value.at}});
    SharedPreferences.getInstance().then((p) => p.setString(storeKey, text)).catchError((Object e) {
      log('attempt ids not saved: $e');
      return false;
    });
  }

  @visibleForTesting
  static void reset() => _ids.clear();
}

/// Sends a transaction without ever leaving the user on an endless spinner,
/// calling an unanswered request failed, or paying twice (spec F27).
///
/// "Aborted" is not "failed": a request without an answer may have moved the
/// money, so it stays *pending* on the device until the server says.
abstract final class TransactionGuard {
  /// A Firestore transaction.
  static const Duration firestoreLimit = Duration(seconds: 30);

  /// A request that calls a payment gateway.
  static const Duration gatewayLimit = Duration(seconds: 60);

  /// How long after its limit an attempt may still reach the server (a time
  /// limit does not cancel what the Firestore SDK is already sending).
  static const Duration margin = Duration(seconds: 60);

  static const Duration readLimit = Duration(seconds: 5);

  /// How long the database has to answer before a request is sent.
  static Duration reachLimit = const Duration(seconds: 10);

  /// A payment that cannot be saved is kept this long, then left to support.
  static const Duration keepPaidFor = Duration(days: 7);

  static const String storeKey = 'pendingTransactions';

  /// What logging out must not erase from the preferences.
  static const List<String> keptKeys = [storeKey, AttemptIds.storeKey, 'hostedPayments'];

  static const String offlineMessage = 'You are offline: nothing was sent and nothing was charged.';
  static const String unconfirmedMessage =
      'We could not confirm the result. It may have gone through. Check your orders or your wallet before trying again.';
  static const String paidMessage =
      'Your payment was received but could not be saved yet. It will be saved when the connection is back. Do not pay again.';

  // Replaced by tests.
  static FirebaseFirestore Function() db = () => FirebaseFirestore.instance;
  static DateTime Function() now = DateTime.now;
  static String Function() uid = _currentUid;

  static String _currentUid() {
    try {
      return FirebaseAuth.instance.currentUser?.uid ?? '';
    } catch (_) {
      return '';
    }
  }

  /// The app's own errors that mean "no answer" (its network errors).
  static bool Function(Object error)? unansweredError;

  /// Told when a pending transaction has its result: [done], or it never
  /// reached the server. Added by the flows that have something to finish
  /// (empty the cart, forget a request key). Keyed by the scope's prefix.
  static final Map<String, FutureOr<void> Function(PendingTransaction t, bool done)> settled = {};

  static final List<PendingTransaction> _pending = [];

  /// What is left to do when a pending transaction turns out to be done,
  /// while the app still runs.
  static final Map<PendingTransaction, FutureOr<void> Function()> _late = {};
  static final Set<String> _running = {};

  /// How many confirmations hold a spinner now.
  static int _sending = 0;

  /// A confirmation is being sent.
  static bool get sending => _sending > 0;
  static bool _loaded = false;

  static List<PendingTransaction> get pending => List.unmodifiable(_pending.where((p) => p.uid == uid()));

  /// The pending transaction of [scope], or null.
  static PendingTransaction? pendingOf(String scope) {
    for (final p in _pending) {
      if (p.scope == scope && p.uid == uid()) return p;
    }
    return null;
  }

  // ---------------------------------------------------------------- failures

  static const Set<String> _unanswered = {
    'unavailable',
    'deadline-exceeded',
    'cancelled',
    'unknown',
    'internal',
    'data-loss',
    'network-request-failed',
    'retry-limit-exceeded',
  };

  static TransactionFailure failureOf(Object e) {
    if (e is OfflineException) return TransactionFailure.offline;
    if (e is TransactionBusyException) return TransactionFailure.busy;
    if (e is AlreadyDoneException) return TransactionFailure.alreadyDone;
    if (e is UnconfirmedException || e is TimeoutException || e is IOException || e is http.ClientException) {
      return TransactionFailure.unconfirmed;
    }
    if (e is FirebaseException && _unanswered.contains(e.code)) return TransactionFailure.unconfirmed;
    if (unansweredError?.call(e) ?? false) return TransactionFailure.unconfirmed;
    return TransactionFailure.refused;
  }

  /// What to tell the user about [e] (a translation key), or null for a
  /// refusal (the caller knows the reason) and for a second tap.
  static String? messageOf(Object e) => switch (failureOf(e)) {
        TransactionFailure.offline => offlineMessage,
        TransactionFailure.unconfirmed => e is UnconfirmedException && e.paid ? paidMessage : unconfirmedMessage,
        TransactionFailure.alreadyDone => 'Already done.',
        _ => null,
      };

  /// Tells the user about [e]; [refused] is the reason of a refusal.
  static void show(Object e, {String? refused}) {
    if (failureOf(e) == TransactionFailure.busy) return;
    _say(messageOf(e) ?? refused ?? 'Something went wrong. Please try again.', important: failureOf(e) == TransactionFailure.unconfirmed);
  }

  static void _say(String text, {bool important = false}) {
    try {
      if (important && Get.overlayContext != null) {
        Get.dialog<void>(Builder(
          builder: (context) => AlertDialog(
            content: Text(text.tr),
            actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text('OK'.tr))],
          ),
        ));
      } else {
        unawaited(EasyLoading.showToast(text.tr, duration: const Duration(seconds: 5), toastPosition: EasyLoadingToastPosition.top)
            .catchError((Object e) => log('not shown: $text ($e)')));
      }
    } catch (e) {
      log('not shown: $text ($e)');
    }
  }

  // ----------------------------------------------------------------- sending

  /// Fails with [OfflineException] when the server cannot be reached.
  static Future<void> requireOnline() async {
    if (!await NetworkMonitor.check()) throw const OfflineException();
  }

  /// Sends one confirmation.
  ///
  /// [send] must be one transaction that either wholly happens or does not,
  /// and write the [checks] documents with the same id on every attempt
  /// ([AttemptIds.of] with the same [scope]). It gets [limit]; its spinner
  /// always ends.
  ///
  /// Throws [OfflineException] (nothing sent), [UnconfirmedException] (kept
  /// pending, its result is looked for and told later), or [send]'s own
  /// error: a refusal. An earlier attempt of [scope] that went through is
  /// not sent again: [readBack] gives its result.
  ///
  /// [onLate]: what the caller does after a success (pushes, emails), run
  /// when the success only becomes known later, the app still running.
  static Future<T> run<T>(
    Future<T> Function() send, {
    required String scope,
    required String id,
    required String label,
    List<GuardCheck> checks = const [],
    Duration limit = firestoreLimit,
    FutureOr<T> Function()? readBack,
    List<GuardWrite> writes = const [],
    bool precheck = true,
    FutureOr<void> Function()? onLate,
  }) async {
    final String key = '${uid()}|$scope';
    if (!_running.add(key)) throw const TransactionBusyException();
    _sending++;
    try {
      if (precheck) await requireOnline();
      await _load();
      final PendingTransaction? earlier = pendingOf(scope);
      if (earlier != null && !earlier.paid) {
        final bool? exists = await _exists(earlier);
        if (exists == true) {
          _forget(earlier, finished: true);
          return await _result(readBack, earlier.id);
        }
        // Not there, or not known: it may still arrive until its deadline.
        if (now().isBefore(earlier.deadline) || (exists == null && earlier.checks.isNotEmpty && now().difference(earlier.startedAt) < AttemptIds.keepFor)) throw const UnconfirmedException();
        _forget(earlier);
      }
      final p = PendingTransaction(
          scope: scope, id: id, uid: uid(), label: label, startedAt: now(), limit: limit, checks: checks, writes: writes);
      // Nothing is sent before the database itself answers: just after a lost
      // connection its own client can still be waiting, and would fail at once
      // a request whose result would then be unknown.
      if (precheck) await _reach(checks);
      await _remember(p);
      if (onLate != null) _late[p] = onLate;
      return await _attempt(p, send, readBack);
    } finally {
      _sending--;
      _running.remove(key);
    }
  }

  /// Fails with [OfflineException] when the database does not answer within
  /// [reachLimit]. What it answers does not matter here.
  static Future<void> _reach(List<GuardCheck> checks) async {
    if (checks.isEmpty) return;
    final Stopwatch clock = Stopwatch()..start();
    while (true) {
      try {
        await db().doc(checks.first.path).get(const GetOptions(source: Source.server)).timeout(readLimit);
        return;
      } catch (e) {
        if (failureOf(e) != TransactionFailure.unconfirmed) return;
        if (clock.elapsed >= reachLimit) throw const OfflineException();
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
  }

  static Future<T> _attempt<T>(PendingTransaction p, Future<T> Function() send, FutureOr<T> Function()? readBack) async {
    // Past its limit, and the caller was told "could not confirm".
    bool late = false;
    // What [send] answered, if it has.
    ({T result})? answer;
    Object? refusal;
    bool timedOut = false;
    final Future<T> sent = Future<T>.sync(send);
    // The answer may still come after the limit: it is then told as a late
    // result instead of being lost.
    sent.then((result) {
      answer = (result: result);
      if (late) _settle(p, true);
    }, onError: (Object e) {
      if (failureOf(e) != TransactionFailure.refused) return;
      refusal = e;
      if (late && !p.paid) _settle(p, false);
    });
    try {
      final T result = await sent.timeout(p.limit, onTimeout: () {
        timedOut = true;
        throw TimeoutException('transaction', p.limit);
      });
      _forget(p, finished: true);
      return result;
    } catch (e) {
      final TransactionFailure failure = failureOf(e);
      if (failure == TransactionFailure.refused) {
        // An "already exists" or a rule's refusal can be this very
        // transaction, done by an earlier attempt.
        if (e is FirebaseException && p.checks.isNotEmpty && await _exists(p) == true) {
          _forget(p, finished: true);
          return _result(readBack, p.id);
        }
        // Paid and refused: kept, to be saved at the next start.
        if (!p.paid) _forget(p);
        rethrow;
      }
      if (failure != TransactionFailure.unconfirmed) {
        // A payment already taken is never forgotten.
        if (!p.paid) _forget(p);
        rethrow;
      }
      final bool? exists = await _exists(p);
      if (timedOut) {
        // It answered while the server was asked.
        final done = answer;
        if (done != null) {
          _forget(p, finished: true);
          return done.result;
        }
        final Object? no = refusal;
        if (no != null && exists != true) {
          if (!p.paid) _forget(p);
          throw no;
        }
      }
      if (exists == true) {
        _forget(p, finished: true);
        return _result(readBack, p.id);
      }
      late = true;
      _watch();
      throw UnconfirmedException(paid: p.paid);
    }
  }

  static Future<T> _result<T>(FutureOr<T> Function()? readBack, String id) async {
    if (readBack != null) return await readBack();
    if (null is T) return null as T;
    throw AlreadyDoneException(id);
  }

  /// Saves a payment a gateway has ALREADY taken: [writes], all or nothing,
  /// once ([guard] is a document they create; for a document that is already
  /// there, [check] says what they change on it, e.g. `paymentStatus` true).
  /// The payment is kept on the device first, so a lost connection or a killed app does not lose it.
  ///
  /// Throws [UnconfirmedException] with `paid`: never ask to pay again.
  static Future<void> record({
    required String scope,
    required String id,
    required String label,
    String? guard,
    GuardCheck? check,
    required List<GuardWrite> writes,
  }) {
    final GuardCheck proof = check ?? GuardCheck(guard ?? writes.first.path);
    return run<void>(() => _commit(proof, writes),
        // One record per payment: another payment of the same screen must
        // not replace one that is still to be saved.
        scope: '$scope|$id',
        id: id,
        label: label,
        checks: [proof],
        writes: writes,
        precheck: false);
  }

  static Future<void> _commit(GuardCheck proof, List<GuardWrite> writes) async {
    Future<void> attempt({required bool proofRead, required bool storedRead}) => db().runTransaction<void>((t) async {
          if (proofRead) {
            final data = (await t.get(db().doc(proof.path))).data();
            if (data != null && proof.passes(data)) return;
          }
          final stored = <String, Map<String, dynamic>>{
            if (storedRead)
              for (final w in writes)
                if (w.increments.isNotEmpty) w.path: (await t.get(db().doc(w.path))).data() ?? const {},
          };
          for (final w in writes) {
            w.applyTo(t, db(), stored: stored[w.path]);
          }
        }, timeout: firestoreLimit, maxAttempts: 3);
    // The rules can refuse to read a proof that does not exist yet, or an
    // account that is not the user's (the platform's): the write is then
    // tried without that read, and is theirs to refuse.
    for (final (proofRead, storedRead) in const [(true, true), (true, false), (false, true), (false, false)]) {
      try {
        return await attempt(proofRead: proofRead, storedRead: storedRead);
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied' || (!proofRead && !storedRead)) rethrow;
      }
    }
  }

  /// A step after a transaction that went through (a push, an email, the
  /// region of the user): neither its failure nor a lost connection holds the
  /// spinner or turns the success into an error.
  static Future<void> after(Future<void> Function() step, {Duration limit = const Duration(seconds: 8)}) async {
    try {
      await Future<void>.sync(step).timeout(limit);
    } catch (e) {
      log('after a transaction: $e');
    }
  }

  /// A request to a payment gateway that takes no money by itself (opening
  /// a checkout, a status): never sent offline, never waited for endlessly.
  static Future<T> gateway<T>(Future<T> Function() send) async {
    await requireOnline();
    return Future<T>.sync(send).timeout(gatewayLimit);
  }

  // ----------------------------------------------------------------- pending

  /// True: it went through. False: it is not on the server. Null: not known.
  static Future<bool?> _exists(PendingTransaction p) async {
    bool known = true;
    for (final c in p.checks) {
      try {
        final snap = await db().doc(c.path).get(const GetOptions(source: Source.server)).timeout(readLimit);
        final data = snap.data();
        if (snap.exists && data != null && c.passes(data)) return true;
      } on FirebaseException catch (e) {
        // The rules let a user read a record of theirs, not a missing one.
        if (e.code != 'permission-denied' && e.code != 'not-found') known = false;
      } catch (_) {
        known = false;
      }
    }
    return known && p.checks.isNotEmpty ? false : null;
  }

  static bool _settling = false;

  /// Looks for the result of every pending transaction of the user: at the
  /// start of the app, when the connection is back, and while one is pending.
  static Future<void> settlePending() async {
    if (_settling) return;
    _settling = true;
    try {
      await _load();
      for (final p in pending) {
        if (_running.contains('${p.uid}|${p.scope}')) continue;
        final bool? exists = await _exists(p);
        if (exists == true) {
          await _settle(p, true);
        } else if (p.paid) {
          if (exists == false || p.checks.isEmpty) await _resave(p);
        } else if (p.checks.isEmpty) {
          // Nothing can tell: the user was told to check.
          if (now().isAfter(p.deadline)) _forget(p);
        } else if (exists == false && now().isAfter(p.deadline)) {
          await _settle(p, false);
        }
      }
    } finally {
      _settling = false;
      if (pending.isEmpty) _stopWatching();
    }
  }

  static Future<void> _resave(PendingTransaction p) async {
    final String key = '${p.uid}|${p.scope}';
    if (!_running.add(key)) return;
    try {
      await _commit(p.checks.first, p.writes).timeout(firestoreLimit);
      await _settle(p, true);
    } catch (e) {
      log('a paid transaction is not saved yet: $e');
      if (failureOf(e) == TransactionFailure.refused && now().difference(p.startedAt) > keepPaidFor) {
        _forget(p);
        _say('Your payment could not be saved. Contact the support with this reference: @id'.trParams({'id': p.id}), important: true);
      }
    } finally {
      _running.remove(key);
    }
  }

  static Future<void> _settle(PendingTransaction p, bool done) async {
    final late = _late[p];
    if (!_forget(p, finished: done)) return;
    const Duration most = Duration(seconds: 15);
    if (done && late != null) await after(() async => await late(), limit: most);
    for (final e in [...settled.entries]) {
      if (p.scope.startsWith(e.key)) await after(() async => await e.value(p, done), limit: most);
    }
    if (p.uid != uid()) return;
    final String label = p.label.tr;
    _say(done ? 'Confirmed: @label'.trParams({'label': label}) : 'Not done: @label. Nothing was charged; you can try again.'.trParams({'label': label}));
  }

  static bool _forget(PendingTransaction p, {bool finished = false}) {
    if (finished) {
      AttemptIds.done(p.scope, uid: p.uid);
      // A recorded payment ([record]) carries the id in its own scope.
      if (p.scope.endsWith('|${p.id}')) AttemptIds.done(p.scope.substring(0, p.scope.length - p.id.length - 1), uid: p.uid);
    }
    _late.remove(p);
    final bool removed = _pending.remove(p);
    if (removed) _save();
    return removed;
  }

  static Future<void> _remember(PendingTransaction p) async {
    _pending.removeWhere((o) => o.scope == p.scope && o.uid == p.uid);
    _pending.add(p);
    await _save();
  }

  static Future<void> _save() async {
    try {
      final List<Object> all = [];
      for (final p in _pending) {
        try {
          jsonEncode(p.toJson());
          all.add(p.toJson());
        } catch (e) {
          // It must not cost the others their record.
          log('${p.scope} cannot be kept on the device: $e');
        }
      }
      final String text = jsonEncode(all);
      await (await SharedPreferences.getInstance()).setString(storeKey, text);
    } catch (e) {
      log('pending transactions not saved: $e');
    }
  }

  /// Reads what an earlier run of the app left.
  static Future<void> load() async {
    await AttemptIds.load();
    await _load();
  }

  static Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final stored = jsonDecode((await SharedPreferences.getInstance()).getString(storeKey) ?? '[]');
      if (stored is! List) return;
      for (final s in stored) {
        final p = PendingTransaction.fromJson(s, db);
        if (p != null && !_pending.any((o) => o.scope == p.scope && o.uid == p.uid)) _pending.add(p);
      }
    } catch (e) {
      log('pending transactions not loaded: $e');
    }
  }

  static Timer? _timer;

  static void _watch() {
    if (!NetworkMonitor.started) return;
    _timer ??= Timer.periodic(const Duration(seconds: 10), (_) => settlePending());
  }

  static void _stopWatching() {
    _timer?.cancel();
    _timer = null;
  }

  // ------------------------------------------------------------ leaving

  static int _left = 0;

  /// Ends the spinner when the user leaves the screen during a transaction,
  /// which goes on by itself. Add it to the app's `navigatorObservers`.
  static final NavigatorObserver observer = _GuardObserver();

  /// Note it before a transaction; after it, [leftSince] says whether the
  /// user went back meanwhile (then the code must not close or open a page).
  static int mark() => _left;

  static bool leftSince(int mark) => _left != mark;

  @visibleForTesting
  static void reset() {
    _pending.clear();
    _late.clear();
    _running.clear();
    _loaded = false;
    _settling = false;
    _left = 0;
    _sending = 0;
    _stopWatching();
    AttemptIds.reset();
    settled.clear();
    unansweredError = null;
  }
}

class _GuardObserver extends NavigatorObserver {
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is! PageRoute || TransactionGuard._sending == 0) return;
    TransactionGuard._left++;
    unawaited(EasyLoading.dismiss().catchError((Object e) => log('spinner: $e')));
  }
}

/// Whether the server can be reached. "Connected" is not "online": with the
/// data plan used up the Wi-Fi or mobile data is on and nothing passes, so
/// this asks the server instead of the phone.
abstract final class NetworkMonitor {
  static final ValueNotifier<bool> offline = ValueNotifier<bool>(false);

  /// Long enough for a 2G network to answer.
  static const Duration probeLimit = Duration(seconds: 8);

  /// A small request to the server. Replaced by tests.
  static Future<bool> Function() probe = _ask;

  static Future<bool> _ask() {
    // The website or Firestore: either answering is being online (a website
    // that is down must not stop every transaction of the apps).
    final done = Completer<bool>();
    int left = 2;
    for (final url in const ['https://spideli.com/robots.txt', 'https://firestore.googleapis.com/']) {
      http.head(Uri.parse(url)).timeout(probeLimit).then((_) {
        if (!done.isCompleted) done.complete(true);
      }, onError: (_) {
        if (--left == 0 && !done.isCompleted) done.complete(false);
      });
    }
    return done.future;
  }

  /// Asks the server now, and shows or removes the banner.
  static Future<bool> check() async {
    bool online;
    try {
      online = await probe();
    } catch (_) {
      online = false;
    }
    final bool back = online && offline.value;
    offline.value = !online;
    if (back) unawaited(TransactionGuard.settlePending());
    return online;
  }

  static Timer? _timer;
  static bool _checking = false;

  static bool get started => _timer != null;

  /// Watches the connection while the app is in front.
  static void start() {
    stop();
    _timer = Timer.periodic(const Duration(seconds: 10), (t) => _tick(t.tick));
    unawaited(check().then((online) {
      if (online) return TransactionGuard.settlePending();
    }));
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    TransactionGuard._stopWatching();
  }

  static Future<void> _tick(int n) async {
    if (_checking) return;
    _checking = true;
    try {
      if (offline.value) {
        await check();
      } else if (n % 3 == 0 && !await _reachable()) {
        await check();
      }
      if (!offline.value && TransactionGuard.pending.isNotEmpty) TransactionGuard._watch();
    } finally {
      _checking = false;
    }
  }

  /// Costs a few hundred bytes, for a check every 30 seconds: only when it
  /// fails is the server really asked.
  static Future<bool> _reachable() async {
    try {
      (await Socket.connect('spideli.com', 443, timeout: probeLimit)).destroy();
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// The whole app, with a banner while offline. Goes in the app's `builder`;
/// also watches the connection and looks for pending results.
class OfflineBanner extends StatefulWidget {
  final Widget child;

  const OfflineBanner({super.key, required this.child});

  @override
  State<OfflineBanner> createState() => _OfflineBannerState();
}

class _OfflineBannerState extends State<OfflineBanner> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(TransactionGuard.load());
    NetworkMonitor.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) NetworkMonitor.start();
    if (state == AppLifecycleState.paused) NetworkMonitor.stop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    NetworkMonitor.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(child: widget.child),
        ValueListenableBuilder<bool>(
          valueListenable: NetworkMonitor.offline,
          builder: (context, offline, _) => !offline
              ? const SizedBox.shrink()
              : Material(
                  color: const Color(0xFF3A3A3C),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Row(
                      children: [
                        const Icon(Icons.wifi_off, size: 18, color: Colors.white),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Semantics(
                            liveRegion: true,
                            child: Text('You are offline.'.tr, style: const TextStyle(color: Colors.white, fontSize: 13, decoration: TextDecoration.none)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

/// Shown over a page of a web view that could not load.
class ConnectionLostPanel extends StatelessWidget {
  /// Loads the same address again.
  final VoidCallback onRetry;

  const ConnectionLostPanel({super.key, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.scaffoldBackgroundColor,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wifi_off, size: 48, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(height: 16),
              Text('Connection lost'.tr, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text('The page could not be loaded. Check your connection and try again.'.tr,
                  style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
              const SizedBox(height: 20),
              FilledButton(onPressed: onRetry, child: Text('Try again'.tr)),
            ],
          ),
        ),
      ),
    );
  }
}
