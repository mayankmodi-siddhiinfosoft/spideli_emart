import 'dart:async';
import 'dart:convert';
import 'dart:developer';

import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:get/get.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/utils/login_validation.dart';

enum ReauthMethod { password, phone, google, apple, none }

/// Signing in again, in place, before the account is deleted (spec F30), the
/// way the account signs in: its password, a new SMS code, Google or Apple.
/// Never navigates and never signs out.
abstract final class AccountReauth {
  static const Duration limit = Duration(seconds: 60);

  /// How long the SMS code may take to be sent.
  static const Duration smsLimit = Duration(seconds: 90);

  /// True once signed in again; false when the user gave up or it failed
  /// (said to the user).
  static Future<bool> confirm() async {
    final User? user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      _say('Please sign in again to continue.');
      return false;
    }
    try {
      String? signedInWith;
      try {
        signedInWith = (await user.getIdTokenResult().timeout(const Duration(seconds: 10))).signInProvider;
      } catch (e) {
        log('account reauth: ${e.runtimeType}');
      }
      final bool ok = await switch (methodOf(user.providerData.map((p) => p.providerId), email: user.email, phone: user.phoneNumber, signedInWith: signedInWith)) {
        ReauthMethod.password => _password(user),
        ReauthMethod.phone => _phone(user),
        ReauthMethod.google => _google(user),
        ReauthMethod.apple => _apple(user),
        ReauthMethod.none => Future<bool>.error(FirebaseAuthException(code: 'no-method')),
      };
      if (!ok) return false;
      // The token that carries the new sign-in time; the deletion asks for a
      // new one anyway.
      await user.getIdToken(true).timeout(const Duration(seconds: 20)).then<void>((_) {}, onError: (Object e) => log('account reauth: $e'));
      return true;
    } on FirebaseAuthException catch (e) {
      await _hide();
      log('account reauth: ${e.code}');
      _say(messageOf(e.code));
    } on GoogleSignInException catch (e) {
      await _hide();
      log('account reauth: ${e.code}');
      if (e.code != GoogleSignInExceptionCode.canceled) _say(failed);
    } on SignInWithAppleAuthorizationException catch (e) {
      await _hide();
      log('account reauth: ${e.code}');
      if (e.code != AuthorizationErrorCode.canceled) _say(failed);
    } catch (e) {
      await _hide();
      log('account reauth: ${e.runtimeType}');
      _say(failed);
    }
    return false;
  }

  static const String failed = 'Could not confirm your identity.';

  /// How the account with these [providers] signs in again: the way it
  /// signed in this time ([signedInWith], the token's `sign_in_provider`)
  /// first.
  static ReauthMethod methodOf(Iterable<String> providers, {String? email, String? phone, String? signedInWith}) {
    final Set<String> linked = providers.toSet();
    for (final String id in [?signedInWith, 'password', 'phone', 'google.com', 'apple.com']) {
      if (!linked.contains(id)) continue;
      switch (id) {
        case 'password' when (email ?? '').isNotEmpty:
          return ReauthMethod.password;
        case 'phone' when (phone ?? '').isNotEmpty:
          return ReauthMethod.phone;
        case 'google.com':
          return ReauthMethod.google;
        case 'apple.com':
          return ReauthMethod.apple;
      }
    }
    return ReauthMethod.none;
  }

  /// The message for a Firebase error [code] (a translation key).
  static String messageOf(String code) => switch (code.toLowerCase().replaceAll('_', '-')) {
    'wrong-password' => 'Incorrect password.',
    'invalid-verification-code' => 'Invalid code.',
    'user-mismatch' => 'Use the account you are signed in with.',
    'too-many-requests' => LoginValidation.tooManyAttempts,
    'network-request-failed' => LoginValidation.noConnection,
    'no-method' || 'user-token-expired' => 'Please sign in again to continue.',
    _ => failed,
  };

  static const Set<String> _wrongPassword = {'wrong-password', 'invalid-credential', 'invalid-login-credentials'};

  static Future<bool> _reauth(User user, AuthCredential credential) async {
    _show();
    try {
      await user.reauthenticateWithCredential(credential).timeout(limit);
      return true;
    } finally {
      await _hide();
    }
  }

  static Future<bool> _password(User user) async {
    String? error;
    while (true) {
      final String? password = await ask(text: 'For your security, enter your password.'.tr, label: 'Password'.tr, secret: true, error: error);
      if (password == null) return false;
      try {
        // Trimmed, as at sign-in.
        return await _reauth(user, EmailAuthProvider.credential(email: user.email!, password: password.trim()));
      } on FirebaseAuthException catch (e) {
        if (!_wrongPassword.contains(e.code.toLowerCase().replaceAll('_', '-'))) rethrow;
        error = messageOf('wrong-password').tr;
      }
    }
  }

  static Future<bool> _phone(User user) async {
    final Completer<bool> done = Completer<bool>();
    // The code was read by the phone itself: nothing left to type.
    final Completer<void> read = Completer<void>();
    done.future.ignore();
    void fail(Object e) {
      if (!done.isCompleted) done.completeError(e);
    }

    bool asked = false;
    final Timer noCode = Timer(smsLimit, () {
      if (!asked) fail(TimeoutException('no SMS code', smsLimit));
    });
    _show();
    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: user.phoneNumber!,
        verificationCompleted: (PhoneAuthCredential credential) async {
          try {
            await user.reauthenticateWithCredential(credential).timeout(limit);
            if (!done.isCompleted) done.complete(true);
            if (!read.isCompleted) read.complete();
          } catch (e) {
            // The code can still be typed.
            log('account reauth: ${e.runtimeType}');
          }
        },
        verificationFailed: fail,
        codeSent: (String verificationId, int? _) async {
          if (asked) return;
          asked = true;
          await _hide();
          String? error;
          while (!done.isCompleted) {
            final String? code = await ask(text: '${'Enter the code sent by SMS to'.tr} ${user.phoneNumber}', label: 'Code'.tr, number: true, error: error, close: read.future);
            if (done.isCompleted) return;
            if (code == null) return done.complete(false);
            try {
              final bool ok = await _reauth(user, PhoneAuthProvider.credential(verificationId: verificationId, smsCode: code));
              if (!done.isCompleted) done.complete(ok);
            } on FirebaseAuthException catch (e) {
              if (e.code != 'invalid-verification-code') return fail(e);
              error = messageOf(e.code).tr;
            } catch (e) {
              return fail(e);
            }
          }
        },
        codeAutoRetrievalTimeout: (_) {},
      );
      return await done.future;
    } finally {
      noCode.cancel();
      await _hide();
    }
  }

  static Future<bool> _google(User user) async {
    final GoogleSignIn google = GoogleSignIn.instance;
    try {
      await google.initialize(serverClientId: '248496578266-almm73oio98umbj2lbalovsemeerpoba.apps.googleusercontent.com');
    } catch (_) {
      // Already initialised.
    }
    final GoogleSignInAccount account = await google.authenticate();
    return _reauth(user, GoogleAuthProvider.credential(idToken: account.authentication.idToken));
  }

  static Future<bool> _apple(User user) async {
    final String rawNonce = generateNonce();
    final apple = await SignInWithApple.getAppleIDCredential(scopes: const [], nonce: sha256.convert(utf8.encode(rawNonce)).toString());
    return _reauth(user, OAuthProvider('apple.com').credential(idToken: apple.identityToken, rawNonce: rawNonce, accessToken: apple.authorizationCode));
  }

  /// What the user types, null when they cancel. [close] closes it by itself.
  @visibleForTesting
  static Future<String?> ask({required String text, required String label, bool secret = false, bool number = false, String? error, Future<void>? close}) =>
      Get.dialog<String>(_Ask(text: text, label: label, secret: secret, number: number, error: error, close: close), barrierDismissible: false);

  static void _show() => unawaited(EasyLoading.show(status: 'Please wait...'.tr, dismissOnTap: false, maskType: EasyLoadingMaskType.clear).catchError(_ignore));

  /// Awaited: the loader would take the taps of what is asked next.
  static Future<void> _hide() => EasyLoading.dismiss().timeout(const Duration(seconds: 1)).catchError(_ignore);

  static void _say(String key) => unawaited(EasyLoading.showToast(key.tr, duration: const Duration(seconds: 4), toastPosition: EasyLoadingToastPosition.top).catchError(_ignore));

  static void _ignore(Object e) => log('account reauth: $e');
}

class _Ask extends StatefulWidget {
  final String text;
  final String label;
  final bool secret;
  final bool number;
  final String? error;
  final Future<void>? close;

  const _Ask({required this.text, required this.label, required this.secret, required this.number, this.error, this.close});

  @override
  State<_Ask> createState() => _AskState();
}

class _AskState extends State<_Ask> {
  final TextEditingController _typed = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.close?.then((_) {
      // Only while it is the one in front: it never pops a screen.
      if (mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
    });
  }

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  void _confirm() {
    if (_typed.text.trim().isEmpty) return;
    Navigator.of(context).pop(_typed.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return DsDialog(
      title: 'Confirm it is you'.tr,
      message: widget.text,
      icon: Icons.lock_outline_rounded,
      content: DsTextField(
        label: widget.label,
        controller: _typed,
        errorText: widget.error,
        obscurable: widget.secret,
        obscureText: widget.secret,
        keyboardType: widget.number ? TextInputType.number : null,
        autofocus: true,
        onSubmitted: (_) => _confirm(),
      ),
      primaryLabel: 'Confirm'.tr,
      onPrimary: _confirm,
      secondaryLabel: 'Cancel'.tr,
      onSecondary: () => Navigator.of(context).pop(),
    );
  }
}
