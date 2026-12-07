import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/mfa_challenge.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

/// Re-authentication before sensitive finance actions (showing card
/// details, deleting a card, withdrawals, limits, two-step verification).
/// The user confirms their identity with the method they signed in with
/// (and the SMS code of two-step verification when it is on); the rules then
/// check the ID token's `auth_time` (.claude/FINANCE-DIRECT-FIRESTORE.md
/// section 2.4).
abstract final class FinanceReauth {
  /// The window the server accepts; the app asks again a little earlier.
  static const Duration fresh = Duration(minutes: 4);

  /// The signed-in user. Replaced by tests.
  static User? Function() currentUser = () => FirebaseAuth.instance.currentUser;

  /// True when the user signed in recently or confirmed their identity now.
  /// [force]: ask even after a recent sign-in (Firebase answered
  /// `requires-recent-login`, or the account is being deleted: the website
  /// said to sign in again). Once confirmed, the ID token is a new one.
  static Future<bool> confirm({bool force = false}) async {
    final user = currentUser();
    if (user == null) return false;
    String? signedInWith;
    try {
      final IdTokenResult token = await user.getIdTokenResult();
      signedInWith = token.signInProvider;
      final DateTime? authTime = token.authTime;
      if (!force && authTime != null && DateTime.now().difference(authTime) < fresh) return true;
    } catch (_) {
      // Unknown: ask.
    }
    final String? how = method(
      signedInWith: signedInWith,
      providers: user.providerData.map((p) => p.providerId).toSet(),
      hasEmail: (user.email ?? '').isNotEmpty,
      hasPhone: (user.phoneNumber ?? '').isNotEmpty,
    );
    try {
      final bool ok;
      if (how == 'password') {
        ok = await _password(user);
      } else if (how == 'phone') {
        ok = await _phone(user);
      } else if (how == 'google.com') {
        ok = await _google(user);
      } else if (how == 'apple.com') {
        ok = await _apple(user);
      } else if (how != null) {
        // LinkedIn (an OpenID Connect provider of Firebase).
        ok = await _provider(user, how);
      } else {
        ShowToastDialog.showToast("Sign in again to continue.".tr);
        return false;
      }
      if (ok) await user.getIdToken(true);
      return ok;
    } on FirebaseAuthException catch (e) {
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast(_message(e.code).tr);
      return false;
    } catch (_) {
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast("Could not confirm your identity.".tr);
      return false;
    }
  }

  /// How the user confirms: the way they signed in this time when the
  /// account still has it (a customer with a password and Google who signed
  /// in with Google may not remember the password), else the first of
  /// password, phone, Google, Apple, LinkedIn the account has. Null: none.
  @visibleForTesting
  static String? method({String? signedInWith, required Set<String> providers, required bool hasEmail, required bool hasPhone}) {
    bool usable(String? p) =>
        p != null &&
        providers.contains(p) &&
        switch (p) {
          'password' => hasEmail,
          'phone' => hasPhone,
          'google.com' || 'apple.com' => true,
          _ => p.startsWith('oidc.'),
        };
    if (usable(signedInWith)) return signedInWith;
    for (final String p in ['password', 'phone', 'google.com', 'apple.com', ...providers.where((p) => p.startsWith('oidc.'))]) {
      if (usable(p)) return p;
    }
    return null;
  }

  static String _message(String code) => switch (code) {
        'wrong-password' || 'invalid-credential' => 'Incorrect password.',
        'invalid-verification-code' => 'Invalid code.',
        'user-mismatch' => 'Use the account you are signed in with.',
        'too-many-requests' => 'Too many attempts. Please try again later.',
        _ => 'Could not confirm your identity.',
      };

  /// The SMS code sheet of two-step verification, in the finance identity.
  static Future<bool?> _financeSheet(Widget child, String title) => finSheet<bool>(title: title, child: child);

  /// Re-authenticates with [credential]; with two-step verification on, the
  /// SMS code is asked too. False when the user closed that step.
  static Future<bool> _reauth(User user, AuthCredential credential) async {
    ShowToastDialog.showLoader("Please wait...".tr);
    try {
      return await MfaChallenge.signIn(() => user.reauthenticateWithCredential(credential), sheet: _financeSheet) != null;
    } finally {
      ShowToastDialog.closeLoader();
    }
  }

  /// Re-authenticates with the provider's own page (LinkedIn), second step included.
  static Future<bool> _provider(User user, String providerId) async {
    final OAuthProvider provider = OAuthProvider(providerId)
      ..addScope('openid')
      ..addScope('email');
    return await MfaChallenge.signIn(() => user.reauthenticateWithProvider(provider), sheet: _financeSheet) != null;
  }

  static Future<bool> _password(User user) async {
    final ctrl = TextEditingController();
    final String? password = await finSheet<String>(
      title: "Confirm it is you".tr,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text("For your security, enter your password.".tr, style: DsTypography.body),
          const DsGap(DsSpace.md),
          DsTextField(label: "Password".tr, controller: ctrl, obscurable: true, obscureText: true, autofocus: true),
          // Trimmed, as the login screen does.
          DsButton.primary(label: "Confirm".tr, expand: true, onPressed: () => Get.back(result: ctrl.text.trim())),
        ],
      ),
    );
    if (password == null || password.isEmpty) return false;
    return _reauth(user, EmailAuthProvider.credential(email: user.email!, password: password));
  }

  static Future<String?> _askCode(String phone) {
    final ctrl = TextEditingController();
    return finSheet<String>(
      title: "Confirm it is you".tr,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text("${"Enter the code sent by SMS to".tr} $phone", style: DsTypography.body),
          const DsGap(DsSpace.md),
          DsTextField(label: "Code".tr, controller: ctrl, keyboardType: TextInputType.number, autofocus: true),
          DsButton.primary(label: "Confirm".tr, expand: true, onPressed: () => Get.back(result: ctrl.text.trim())),
        ],
      ),
    );
  }

  static Future<bool> _phone(User user) async {
    final done = Completer<bool>();
    bool asking = false;
    bool sent = false;
    void finish(bool ok) {
      if (done.isCompleted) return;
      done.complete(ok);
    }

    ShowToastDialog.showLoader("Please wait...".tr);
    await FirebaseAuth.instance.verifyPhoneNumber(
      phoneNumber: user.phoneNumber!,
      verificationCompleted: (credential) async {
        // Android read the SMS itself.
        try {
          final bool ok = await MfaChallenge.signIn(() => user.reauthenticateWithCredential(credential), sheet: _financeSheet) != null;
          if (asking) Get.back();
          finish(ok);
        } catch (e) {
          // The user can still type the code, when one was sent.
          if (!sent && !done.isCompleted) done.completeError(e);
        } finally {
          // Verified without a code: the sheet that would close it never opens.
          ShowToastDialog.closeLoader();
        }
      },
      verificationFailed: (e) {
        ShowToastDialog.closeLoader();
        if (!done.isCompleted) done.completeError(e);
      },
      codeSent: (verificationId, _) async {
        sent = true;
        ShowToastDialog.closeLoader();
        if (done.isCompleted) return;
        asking = true;
        final code = await _askCode(user.phoneNumber!);
        asking = false;
        if (done.isCompleted) return;
        if (code == null || code.isEmpty) return finish(false);
        try {
          finish(await _reauth(user, PhoneAuthProvider.credential(verificationId: verificationId, smsCode: code)));
        } catch (e) {
          if (!done.isCompleted) done.completeError(e);
        }
      },
      codeAutoRetrievalTimeout: (_) {},
    );
    return done.future;
  }

  static Future<bool> _google(User user) async {
    final g = GoogleSignIn.instance;
    try {
      await g.initialize(
        serverClientId: '248496578266-almm73oio98umbj2lbalovsemeerpoba.apps.googleusercontent.com',
      );
    } catch (_) {
      // Already initialised.
    }
    final account = await g.authenticate();
    return _reauth(user, GoogleAuthProvider.credential(idToken: account.authentication.idToken));
  }

  static Future<bool> _apple(User user) async {
    final rawNonce = generateNonce();
    final apple = await SignInWithApple.getAppleIDCredential(scopes: const [], nonce: sha256.convert(utf8.encode(rawNonce)).toString());
    return _reauth(user, OAuthProvider('apple.com').credential(idToken: apple.identityToken, rawNonce: rawNonce, accessToken: apple.authorizationCode));
  }
}

/// Hides sensitive data from screenshots, screen recording and the
/// recent-apps preview while it is on screen: Android FLAG_SECURE; on iOS a
/// plain cover in the app switcher (AppDelegate.swift).
abstract final class FinanceSecureScreen {
  static const MethodChannel _channel = MethodChannel('spideli/secure_screen');

  static Future<void> enable() => _invoke('enable');

  static Future<void> disable() => _invoke('disable');

  static Future<void> _invoke(String method) async {
    try {
      await _channel.invokeMethod(method);
    } on MissingPluginException {
      // Other platforms: nothing to set.
    } on PlatformException {
      // Best effort.
    }
  }
}
