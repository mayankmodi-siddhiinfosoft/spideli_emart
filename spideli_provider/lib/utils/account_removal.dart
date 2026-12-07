// Spec F30, deleting an account. The same file in the customer, driver, store,
// provider and worker apps: keep the five identical.
import 'dart:async';
import 'dart:convert';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;

import 'transaction_guard.dart';

/// What the website's `/api/delete-user` came to.
enum RemovalAnswer {
  /// The account is gone: its sign-in and its profile.
  deleted,

  /// It may be deleted ([AccountRemovalResult.reauth]: after signing in again).
  allowed,

  /// No valid session.
  signIn,

  /// Signed in too long ago: sign in again, then send it again.
  reauthRequired,

  /// Not allowed, whoever asks ([AccountRemovalResult.message] says why).
  refused,

  /// Something is unfinished ([AccountRemovalResult.reasons]).
  blocked,

  /// The server did not do it: nothing, or not everything, was deleted.
  tryAgain,

  /// Nothing was sent.
  offline,

  /// No answer: it may be deleted.
  unknown,
}

class AccountRemovalResult {
  final RemovalAnswer answer;

  /// With [RemovalAnswer.allowed].
  final bool reauth;

  /// In the language asked; '' when the server gave none.
  final String message;

  /// What is unfinished, each in the language asked.
  final List<String> reasons;

  const AccountRemovalResult(this.answer, {this.reauth = false, this.message = '', this.reasons = const []});

  /// From the server's [status] and [body], whatever it sent.
  factory AccountRemovalResult.of(int status, String body, {required bool check}) {
    Map<String, dynamic> data = const {};
    try {
      final Object? decoded = jsonDecode(body);
      if (decoded is Map) data = {for (final e in decoded.entries) '${e.key}': e.value};
    } catch (_) {}
    final String code = '${data['code'] ?? ''}';
    final String message = '${data['message'] ?? ''}'.trim();
    if (status == 200) {
      // A page instead of the answer (an older website, a captive portal)
      // says nothing about the account.
      if (data['status'] != 'okay') return AccountRemovalResult(check ? RemovalAnswer.tryAgain : RemovalAnswer.unknown, message: message);
      if (!check) return AccountRemovalResult(RemovalAnswer.deleted, message: message);
      return data['allowed'] == true
          ? AccountRemovalResult(RemovalAnswer.allowed, reauth: data['reauth'] == true, message: message)
          : AccountRemovalResult(RemovalAnswer.tryAgain, message: message);
    }
    return switch (status) {
      401 => AccountRemovalResult(code == 'reauth_required' ? RemovalAnswer.reauthRequired : RemovalAnswer.signIn, message: message),
      403 => AccountRemovalResult(RemovalAnswer.refused, message: message),
      409 => AccountRemovalResult(RemovalAnswer.blocked, message: message, reasons: [
          if (data['blockers'] is List)
            for (final Object? b in data['blockers'] as List)
              if (b is Map && '${b['text'] ?? ''}'.trim().isNotEmpty) '${b['text']}'.trim(),
        ]),
      // Only the website's own answer says nothing was done: a proxy's
      // timeout or error page may come while it goes on deleting.
      _ => AccountRemovalResult(check || code == 'try_again' ? RemovalAnswer.tryAgain : RemovalAnswer.unknown, message: message),
    };
  }
}

/// Accounts are deleted by the website only (`/api/delete-user`): it checks
/// who asks, the sign-in and what is unfinished. An app never deletes a
/// profile, a sign-in, an order or a payment itself.
abstract final class AccountRemoval {
  static const Duration limit = Duration(seconds: 60);

  // Replaced by tests.
  static FirebaseFirestore Function() db = () => FirebaseFirestore.instance;
  static http.Client Function() client = http.Client.new;
  static Future<String?> Function() idToken = _freshToken;

  /// Only a sign-in that no longer exists: a disabled or revoked one is not a
  /// deleted account. Android sometimes gives the reason in the message only.
  static bool _isGone(FirebaseAuthException e) => e.code == 'user-not-found' || (e.message ?? '').contains('USER_NOT_FOUND');

  /// The account the deletion is for, and its last token.
  static ({String uid, String token})? _last;

  /// The account the current flow deletes (its own), set when it starts.
  static String _flowUid = '';

  /// The signed-in account, '' when nobody is.
  static String Function() currentUid = () {
    try {
      return FirebaseAuth.instance.currentUser?.uid ?? '';
    } catch (_) {
      return '';
    }
  };

  static Future<String?> _freshToken() async => FirebaseAuth.instance.currentUser?.getIdToken(true);

  /// `settings/Version.websiteUrl`, '' when the admin set none.
  static Future<String> websiteUrl() async {
    final data = (await db().doc('settings/Version').get().timeout(const Duration(seconds: 15))).data();
    return '${data?['websiteUrl'] ?? ''}'.trim().replaceFirst(RegExp(r'/+$'), '');
  }

  /// The language of the server's messages.
  static String get lang => const ['fr', 'ar'].contains(Get.locale?.languageCode) ? Get.locale!.languageCode : 'en';

  /// Asks the website to delete [uuid] (the caller without it); with [check],
  /// only whether it may be. Never throws.
  static Future<AccountRemovalResult> ask({String? uuid, required bool check}) async {
    String url = '';
    String? token;
    try {
      await TransactionGuard.requireOnline();
      url = await websiteUrl();
      if (url.isEmpty) return const AccountRemovalResult(RemovalAnswer.tryAgain);
      token = await idToken().timeout(const Duration(seconds: 20));
    } on FirebaseAuthException catch (e) {
      log('account removal: ${e.code}');
      if (e.code == 'network-request-failed') return const AccountRemovalResult(RemovalAnswer.offline);
      // The sign-in is gone and something of the account is left (an earlier
      // try stopped half way): the last token asks the server to finish.
      token = _isGone(e) ? _tokenOfGone() : null;
      if (token == null) return const AccountRemovalResult(RemovalAnswer.signIn);
      url = await websiteUrl().catchError((_) => '');
      if (url.isEmpty) return const AccountRemovalResult(RemovalAnswer.tryAgain);
    } catch (e) {
      log('account removal: $e');
      final TransactionFailure f = TransactionGuard.failureOf(e);
      return AccountRemovalResult(f == TransactionFailure.offline || f == TransactionFailure.unconfirmed ? RemovalAnswer.offline : RemovalAnswer.tryAgain);
    }
    // The sign-in gone, the SDK signs out by itself: the last token finishes.
    if ((token == null || token.isEmpty) && uuid == null) token = _tokenOfGone();
    if (token == null || token.isEmpty) return const AccountRemovalResult(RemovalAnswer.signIn);
    final String me = currentUid();
    if (uuid == null && me.isNotEmpty) _last = (uid: me, token: token);
    final http.Client c = client();
    try {
      final http.Response r = await c
          .post(
            Uri.parse('$url/api/delete-user'),
            headers: {'Authorization': 'Bearer $token', 'Accept': 'application/json', 'Content-Type': 'application/json'},
            body: jsonEncode({'uuid': ?uuid, if (check) 'check': true, 'lang': lang}),
          )
          .timeout(limit);
      log('account removal: ${r.statusCode}');
      return AccountRemovalResult.of(r.statusCode, utf8.decode(r.bodyBytes, allowMalformed: true), check: check);
    } catch (e) {
      log('account removal: ${e.runtimeType}');
      // Asking changes nothing; the deletion may have gone through.
      return AccountRemovalResult(check ? RemovalAnswer.offline : RemovalAnswer.unknown);
    } finally {
      c.close();
    }
  }

  /// The last token of the account being deleted, while nobody else is
  /// signed in on the phone.
  static String? _tokenOfGone() {
    final last = _last;
    final String me = currentUid();
    if (last == null || last.uid != _flowUid || (me.isNotEmpty && me != last.uid)) return null;
    return last.token;
  }

  /// Starts a deletion of the signed-in account.
  static void begin() {
    _flowUid = currentUid();
    if (_last?.uid != _flowUid) _last = null;
  }

  /// The deletion is over (deleted, or the account kept).
  static void end() {
    _last = null;
    _flowUid = '';
  }

  /// After [RemovalAnswer.unknown] for one's own account: whether its sign-in
  /// is gone (true), still there (false), or cannot be told now (null).
  static Future<bool?> signInGone({Future<Object?> Function()? refresh}) async {
    // Signed out by the SDK because the sign-in no longer exists.
    if (_flowUid.isNotEmpty && currentUid().isEmpty) return true;
    try {
      await (refresh ?? idToken)().timeout(const Duration(seconds: 20));
      return false;
    } on FirebaseAuthException catch (e) {
      return _isGone(e) ? true : null;
    } catch (_) {
      return null;
    }
  }
}

/// The steps of a deletion, the same in every app.
abstract final class AccountRemovalFlow {
  static const String offlineText = 'You are offline: nothing was sent and nothing was deleted.';
  static const String unknownText = 'We could not confirm the result: the account may have been deleted. Try again in a moment to check.';
  static const String tryAgainText = 'The account could not be deleted. Please try again.';
  static const String signInText = 'Please sign in again to continue.';
  static const String deletedText = 'Account deleted successfully';

  static bool _running = false;

  /// Deletes the signed-in account: what stops it, the sign-in again
  /// ([reauth], true when done), the confirmation, then the website. [done]
  /// runs once the account is gone, and only then: the panel's login, what
  /// the phone keeps, the first screen.
  static Future<void> own({required Future<bool> Function() reauth, required Future<void> Function() done, Future<void> Function()? before, Future<void> Function()? kept}) =>
      _once(() async {
        AccountRemoval.begin();
        try {
          await _own(reauth: reauth, done: done, before: before, kept: kept);
        } finally {
          AccountRemoval.end();
        }
      });

  static Future<void> _own({required Future<bool> Function() reauth, required Future<void> Function() done, Future<void> Function()? before, Future<void> Function()? kept}) async {
        final AccountRemovalResult check = await _loading(() => AccountRemoval.ask(check: true));
        if (check.answer == RemovalAnswer.reauthRequired || (check.answer == RemovalAnswer.allowed && check.reauth)) {
          if (!await reauth()) return;
        } else if (check.answer == RemovalAnswer.signIn && await _loading(() => AccountRemoval.signInGone()) == true) {
          // Deleted by an earlier try whose answer was lost.
          toast(deletedText.tr);
          return done();
        } else if (check.answer != RemovalAnswer.allowed) {
          return _tell(check, checking: true);
        }
        if (!await _confirm('Delete Account', 'Are you sure you want to delete your account? This cannot be undone. The history of your orders and payments is kept.')) return;
        await before?.call();
        bool gone = false;
        Future<AccountRemovalResult> delete() => _loading(() async {
              final AccountRemovalResult r = await AccountRemoval.ask(check: false);
              gone = r.answer == RemovalAnswer.deleted;
              // The sign-in tells the truth when the answer is lost, also when
              // the session is what the server no longer accepts.
              if (r.answer == RemovalAnswer.unknown || r.answer == RemovalAnswer.signIn) gone = await AccountRemoval.signInGone() == true;
              return r;
            });
        AccountRemovalResult r = await delete();
        if (r.answer == RemovalAnswer.reauthRequired && await reauth()) r = await delete();
        if (!gone) {
          await kept?.call();
          return _tell(r);
        }
        toast(r.answer == RemovalAnswer.deleted && r.message.isNotEmpty ? r.message : deletedText.tr);
        await done();
  }

  /// An owner deletes one of theirs (employee, delivery man, driver, worker).
  static Future<void> staff({required String uuid, required String title, required String question, required Future<void> Function() done}) => _once(() async {
        // Without an account, the website deletes the caller's own.
        final String id = uuid.trim();
        if (id.isEmpty || id == AccountRemoval.currentUid()) return _tell(const AccountRemovalResult(RemovalAnswer.refused));
        uuid = id;
        final AccountRemovalResult check = await _loading(() => AccountRemoval.ask(uuid: uuid, check: true));
        if (check.answer != RemovalAnswer.allowed) return _tell(check, checking: true);
        if (!await _confirm(title, question)) return;
        final AccountRemovalResult r = await _loading(() => AccountRemoval.ask(uuid: uuid, check: false));
        if (r.answer != RemovalAnswer.deleted) {
          await _tell(r);
          // It may be gone: the list shows what is there.
          if (r.answer == RemovalAnswer.unknown) await done();
          return;
        }
        toast(r.message.isNotEmpty ? r.message : deletedText.tr);
        await done();
      });

  /// One deletion at a time, whatever the taps.
  static Future<void> _once(Future<void> Function() steps) async {
    if (_running) return;
    _running = true;
    try {
      await steps();
    } finally {
      _running = false;
    }
  }

  static Future<T> _loading<T>(Future<T> Function() ask) async {
    try {
      unawaited(EasyLoading.show(status: 'Please wait...'.tr, dismissOnTap: false, maskType: EasyLoadingMaskType.clear).catchError(_ignore));
      return await ask();
    } finally {
      // Gone before anything is asked: it would take the taps.
      await EasyLoading.dismiss().timeout(const Duration(seconds: 1)).catchError(_ignore);
    }
  }

  static void _ignore(Object e) => log('account removal: $e');

  static void toast(String text) => unawaited(EasyLoading.showToast(text, duration: const Duration(seconds: 4), toastPosition: EasyLoadingToastPosition.top).catchError(_ignore));

  /// What to say about [r] (its title, its text).
  static ({String text, List<String> reasons}) wordsOf(AccountRemovalResult r, {bool checking = false}) => switch (r.answer) {
        RemovalAnswer.blocked => (text: r.message.isNotEmpty ? r.message : 'This account cannot be deleted yet.'.tr, reasons: r.reasons),
        RemovalAnswer.refused => (text: r.message.isNotEmpty ? r.message : 'This account cannot be deleted.'.tr, reasons: const []),
        RemovalAnswer.signIn || RemovalAnswer.reauthRequired => (text: r.message.isNotEmpty ? r.message : signInText.tr, reasons: const []),
        RemovalAnswer.offline => (text: offlineText.tr, reasons: const []),
        RemovalAnswer.unknown => (text: unknownText.tr, reasons: const []),
        _ => (text: r.message.isNotEmpty ? r.message : tryAgainText.tr, reasons: const []),
      };

  static Future<void> _tell(AccountRemovalResult r, {bool checking = false}) async {
    final words = wordsOf(r, checking: checking);
    await Get.dialog<void>(Builder(
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Delete Account'.tr),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(words.text),
            for (final String reason in words.reasons)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(padding: EdgeInsets.only(top: 7), child: Icon(Icons.circle, size: 6)),
                    const SizedBox(width: 10),
                    Expanded(child: Text(reason)),
                  ],
                ),
              ),
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text('OK'.tr))],
      ),
    ));
  }

  static Future<bool> _confirm(String title, String question) async =>
      await Get.dialog<bool>(Builder(
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title.tr),
          content: Text(question.tr),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text('Cancel'.tr)),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
              child: Text('Delete'.tr),
            ),
          ],
        ),
      )) ==
      true;
}
