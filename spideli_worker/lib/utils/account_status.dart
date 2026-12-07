// Spideli F33 (APP-SPEC-F33-BADGES.md): the badge after a person's name.
// Green: verified (point 111). Grey: not verified. Black with a cross: the
// account was deleted. Nothing while loading, offline, refused or unknown:
// never "deleted" because of a lost connection or a refused read.
//
// Identical in the five apps (customer, driver, vendor, provider, worker):
// edit one, copy it to the others.

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Which badge shows after a name. [none]: no badge (loading, offline, a
/// refused read, an empty or demo id, an employee).
enum AccountMark {
  none,
  verified,
  unverified,
  deleted;

  /// A flag already loaded: null (not loaded yet) is [none], so nothing shows
  /// while loading; true green, false grey. [deleted] wins.
  static AccountMark flag(bool? verified, {bool deleted = false}) {
    if (deleted) return AccountMark.deleted;
    if (verified == null) return AccountMark.none;
    return verified ? AccountMark.verified : AccountMark.unverified;
  }

  bool get isDeleted => this == AccountMark.deleted;
}

/// The rules of the three marks (F33 section 3), pure. The same rules as
/// point 111's `VerifiedRules` for green.
abstract final class AccountRules {
  /// Customer, and any member on the Finance screens: `kycStatus ==
  /// "approved"`, or `kycLevel` not empty and not "none".
  static bool kyc(Map<String, dynamic> user) {
    final String level = _text(user['kycLevel']);
    return _text(user['kycStatus']) == 'approved' || (level.isNotEmpty && level != 'none');
  }

  /// Driver, company, provider, store owner, worker: `isDocumentVerify == true`.
  static bool documents(Map<String, dynamic> data) => data['isDocumentVerify'] == true;

  /// A profile that is marked deleted (`users.isDeleted == true`).
  static bool markedDeleted(Map<String, dynamic> data) => data['isDeleted'] == true;

  /// A store that is deleted on its own document: `ownerDeleted == true` (F30).
  static bool storeDeleted(Map<String, dynamic> store) => store['ownerDeleted'] == true;

  /// Whether [id] can be looked up: not empty, not a demo account.
  static bool lookable(String? id) {
    final String key = (id ?? '').trim();
    return key.isNotEmpty && !key.toLowerCase().startsWith('demo');
  }

  /// The mark of a `users/{uid}` read: null data = no document = deleted.
  static AccountMark user(Map<String, dynamic>? data, {required bool kycRule}) {
    if (data == null || markedDeleted(data)) return AccountMark.deleted;
    return (kycRule ? kyc(data) : documents(data)) ? AccountMark.verified : AccountMark.unverified;
  }

  static String _text(Object? value) => (value?.toString() ?? '').trim().toLowerCase();
}

/// Reads who is verified or deleted, from the server only (F33 section 4.3),
/// each document once per session, shared by every name on screen.
///
/// A missing document is deleted. A failed read (offline, timeout, refused)
/// answers [AccountMark.none] and is tried again after [retryAfter]; a
/// refusal is kept until [reset].
abstract final class AccountStatus {
  static FirebaseFirestore Function() db = () => FirebaseFirestore.instance;

  /// Whether someone is signed in: `users` and `providers_workers` are not
  /// read for a guest (the rules refuse them).
  static bool Function() signedIn = _firebaseSignedIn;

  /// Longest wait for one read.
  static Duration limit = const Duration(seconds: 10);

  /// A failed read is tried again at most this often.
  static Duration retryAfter = const Duration(seconds: 30);

  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  static const String users = 'users';
  static const String vendors = 'vendors';
  static const String workers = 'providers_workers';

  static final Map<String, Future<_Doc>> _cache = {};
  static final Map<String, DateTime> _failedAt = {};

  /// A customer, or any member on the Finance screens (KYC rule).
  static Future<AccountMark> customer(String? uid) => _user(uid, kycRule: true);

  /// A driver, company, provider or store owner (`isDocumentVerify`).
  static Future<AccountMark> documents(String? uid) => _user(uid, kycRule: false);

  /// A worker (`providers_workers/{id}.isDocumentVerify`).
  static Future<AccountMark> worker(String? id) async {
    if (!AccountRules.lookable(id) || !signedIn()) return AccountMark.none;
    try {
      final _Doc doc = await _read(workers, id!);
      if (!doc.exists) return AccountMark.deleted;
      return AccountRules.documents(doc.data!) ? AccountMark.verified : AccountMark.unverified;
    } catch (_) {
      return AccountMark.none;
    }
  }

  /// A store known by its id: `vendors/{id}` read. Deleted when there is no
  /// document, `ownerDeleted`, or its owner's profile is gone; otherwise its
  /// own `isDocumentVerify`, or its owner's when the store holds none.
  static Future<AccountMark> storeById(String? id) async {
    if (!AccountRules.lookable(id)) return AccountMark.none;
    try {
      final _Doc doc = await _read(vendors, id!);
      if (!doc.exists) return AccountMark.deleted;
      return await store(doc.data!);
    } catch (_) {
      return AccountMark.none;
    }
  }

  /// A store already loaded ([data]: the `vendors` document's fields, at
  /// least `isDocumentVerify`, `ownerDeleted` and `author`). The owner is read
  /// only when the store holds no `isDocumentVerify`.
  static Future<AccountMark> store(Map<String, dynamic> data) async {
    if (AccountRules.storeDeleted(data)) return AccountMark.deleted;
    final Object? flag = data['isDocumentVerify'];
    if (flag is bool) return flag ? AccountMark.verified : AccountMark.unverified;
    final AccountMark owner = await documents(data['author']?.toString());
    // An owner who could not be read: no badge. An owner gone: the store too.
    return owner;
  }

  /// Read again from the server, now, without the cache: before sending
  /// money or inviting (F33 section 4.6). True: deleted. False: there. Null:
  /// not known (offline, refused): let the action go on, the server decides.
  static Future<bool?> isDeletedNow(String? id, {String collection = users}) async {
    if (!AccountRules.lookable(id)) return null;
    try {
      final _Doc doc = await _get(collection, id!.trim());
      _cache['$collection/${id.trim()}'] = Future.value(doc);
      _failedAt.remove('$collection/${id.trim()}');
      if (!doc.exists) return true;
      return collection == users && AccountRules.markedDeleted(doc.data!);
    } catch (_) {
      return null;
    }
  }

  /// The marks of several people at once (a tontine's members): the ids
  /// not yet known are read in groups of 10 (`whereIn` on the id), each
  /// answer kept for the session.
  static Future<Map<String, AccountMark>> customers(Iterable<String> uids) async {
    final List<String> ids = uids.map((e) => e.trim()).where(AccountRules.lookable).toSet().toList();
    if (ids.isEmpty || !signedIn()) return {};
    final List<String> unknown = ids.where((id) => !_fresh('$users/$id')).toList();
    for (int i = 0; i < unknown.length; i += 10) {
      final List<String> part = unknown.sublist(i, i + 10 > unknown.length ? unknown.length : i + 10);
      try {
        final QuerySnapshot<Map<String, dynamic>> snap = await db()
            .collection(users)
            .where(FieldPath.documentId, whereIn: part)
            .get(const GetOptions(source: Source.server))
            .timeout(limit);
        final Map<String, Map<String, dynamic>> found = {for (final d in snap.docs) d.id: d.data()};
        for (final String id in part) {
          _cache['$users/$id'] = Future.value(_Doc(found.containsKey(id), found[id]));
          _failedAt.remove('$users/$id');
        }
      } catch (_) {
        // A refused or failed query: each one is read on its own below.
      }
    }
    final List<AccountMark> marks = await Future.wait(ids.map(customer));
    return {for (int i = 0; i < ids.length; i++) ids[i]: marks[i]};
  }

  /// Forgets every answer: on sign-in, sign-out, and in tests.
  static void reset() {
    _cache.clear();
    _failedAt.clear();
  }

  static Future<AccountMark> _user(String? uid, {required bool kycRule}) async {
    if (!AccountRules.lookable(uid) || !signedIn()) return AccountMark.none;
    try {
      final _Doc doc = await _read(users, uid!);
      return AccountRules.user(doc.data, kycRule: kycRule);
    } catch (_) {
      return AccountMark.none;
    }
  }

  static bool _fresh(String key) {
    if (!_cache.containsKey(key)) return false;
    final DateTime? failed = _failedAt[key];
    return failed == null || now().difference(failed) < retryAfter;
  }

  static Future<_Doc> _read(String collection, String rawId) {
    final String id = rawId.trim();
    final String key = '$collection/$id';
    if (_fresh(key)) return _cache[key]!;
    _failedAt.remove(key);
    late final Future<_Doc> read;
    read = _get(collection, id).catchError((Object error, StackTrace stack) {
      if (identical(_cache[key], read) && !_refused(error)) _failedAt[key] = now();
      Error.throwWithStackTrace(error, stack);
    });
    _cache[key] = read;
    return read;
  }

  static Future<_Doc> _get(String collection, String id) async {
    final DocumentSnapshot<Map<String, dynamic>> snap = await db().collection(collection).doc(id).get(const GetOptions(source: Source.server)).timeout(limit);
    return _Doc(snap.exists, snap.data());
  }

  static bool _refused(Object error) => error is FirebaseException && error.code == 'permission-denied';

  static bool _firebaseSignedIn() {
    try {
      return FirebaseAuth.instance.currentUser != null;
    } catch (_) {
      return true;
    }
  }
}

class _Doc {
  const _Doc(this.exists, this.data);
  final bool exists;
  final Map<String, dynamic>? data;
}

/// The badge itself (F33 section 2). [AccountMark.none]: nothing.
class AccountBadge extends StatelessWidget {
  const AccountBadge({super.key, required this.mark, this.size = 16, this.onDark = false});

  /// Point 111 green, F33 grey and black: the client's exact colours, the
  /// same in light and dark (no design token holds them).
  static const Color green = Color(0xFF0FBF00);
  static const Color grey = Color(0xFF9E9E9E);
  static const Color black = Color(0xFF000000);

  final AccountMark mark;

  /// About the name's font size.
  final double size;

  /// The name is white text over a gradient or a dark photo: the icon sits on
  /// a small white disc.
  final bool onDark;

  /// The badge inside a `Text.rich`, after the name's span.
  static InlineSpan span(AccountMark mark, {double size = 16, bool onDark = false}) => WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    child: mark == AccountMark.none
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsetsDirectional.only(start: 4),
            child: AccountBadge(mark: mark, size: size, onDark: onDark),
          ),
  );

  /// The text for screen readers and a long press.
  static String label(AccountMark mark) => switch (mark) {
    AccountMark.verified => 'Badge: verified'.tr,
    AccountMark.unverified => 'Badge: not verified'.tr,
    AccountMark.deleted => 'Badge: deleted account'.tr,
    AccountMark.none => '',
  };

  @override
  Widget build(BuildContext context) {
    if (mark == AccountMark.none) return const SizedBox.shrink();
    final bool deleted = mark == AccountMark.deleted;
    // Black on a dark background: a white outline (a white disc behind).
    final bool disc = onDark || (deleted && Theme.of(context).brightness == Brightness.dark);
    final Widget icon = Icon(
      deleted ? Icons.cancel : Icons.verified,
      size: disc ? size * 0.86 : size,
      color: switch (mark) {
        AccountMark.verified => green,
        AccountMark.unverified => grey,
        _ => black,
      },
      semanticLabel: label(mark),
    );
    return Tooltip(
      key: ValueKey('${mark.name}-badge'),
      message: label(mark),
      excludeFromSemantics: true,
      child: disc
          ? Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              child: icon,
            )
          : icon,
    );
  }
}

/// [child] (the name widget) followed by its badge; the name alone for
/// [AccountMark.none]. The name shrinks, the badge stays whole. Put it in the
/// `Expanded` / `Flexible` the name had.
class AccountName extends StatelessWidget {
  const AccountName({super.key, required this.child, required this.mark, this.size = 16, this.onDark = false, this.gap = 4});

  final Widget child;
  final AccountMark mark;
  final double size;
  final bool onDark;
  final double gap;

  @override
  Widget build(BuildContext context) {
    if (mark == AccountMark.none) return child;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: child),
        SizedBox(width: gap),
        AccountBadge(mark: mark, size: size, onDark: onDark),
      ],
    );
  }
}

/// [AccountName] once [future] answers; the name alone until then.
class FutureAccountName extends StatelessWidget {
  const FutureAccountName({super.key, required this.child, required this.future, this.size = 16, this.onDark = false, this.gap = 4});

  final Widget child;
  final Future<AccountMark>? future;
  final double size;
  final bool onDark;
  final double gap;

  @override
  Widget build(BuildContext context) => FutureBuilder<AccountMark>(
    future: future,
    builder: (context, snapshot) => AccountName(mark: snapshot.data ?? AccountMark.none, size: size, onDark: onDark, gap: gap, child: child),
  );
}

/// [AccountBadge] once [future] answers; nothing until then.
class FutureAccountBadge extends StatelessWidget {
  const FutureAccountBadge({super.key, required this.future, this.size = 16, this.onDark = false});

  final Future<AccountMark>? future;
  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) => FutureBuilder<AccountMark>(
    future: future,
    builder: (context, snapshot) => AccountBadge(mark: snapshot.data ?? AccountMark.none, size: size, onDark: onDark),
  );
}
