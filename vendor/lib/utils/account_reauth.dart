import 'dart:async';
import 'dart:convert';
import 'dart:developer';

import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/utils/account_removal.dart';

/// Signing in again, in place, before the account is deleted (spec F30): the
/// website accepts a sign-in of less than ten minutes. It never signs anyone
/// out and never leaves the screen.
abstract final class AccountReauth {
  /// The way to sign in again an account has: 'password', 'phone',
  /// 'google.com' or 'apple.com'; null when this app has none for it.
  /// The one they signed in with ([signedInWith], the token's
  /// `sign_in_provider`) first.
  static String? methodFor(Iterable<String> providers, {String? email, String? phone, String? signedInWith}) {
    final String? used = switch (signedInWith) {
      'password' when (email ?? '').isNotEmpty => 'password',
      'phone' when (phone ?? '').isNotEmpty => 'phone',
      'google.com' || 'apple.com' => signedInWith,
      _ => null,
    };
    if (used != null && providers.contains(used)) return used;
    if (providers.contains('password') && (email ?? '').isNotEmpty) return 'password';
    if (providers.contains('phone') && (phone ?? '').isNotEmpty) return 'phone';
    if (providers.contains('google.com')) return 'google.com';
    if (providers.contains('apple.com')) return 'apple.com';
    return null;
  }

  /// True when the person signed in again; false when they gave up or it
  /// could not be done (they are told why).
  static Future<bool> confirm() async {
    final User? user = FirebaseAuth.instance.currentUser;
    String? signedInWith;
    try {
      signedInWith = (await user?.getIdTokenResult().timeout(const Duration(seconds: 10)))?.signInProvider;
    } catch (_) {
      // Unknown: by what the account has.
    }
    final String? method = user == null ? null : methodFor(user.providerData.map((p) => p.providerId), email: user.email, phone: user.phoneNumber, signedInWith: signedInWith);
    if (user == null || method == null) {
      ShowToastDialog.showToast(AccountRemovalFlow.signInText);
      return false;
    }
    try {
      final bool ok = switch (method) {
        'password' => await _password(user),
        'phone' => await _phone(user),
        'google.com' => await _google(user),
        _ => await _apple(user),
      };
      // The token then carries the new sign-in time.
      if (ok) await user.getIdToken(true).timeout(const Duration(seconds: 20));
      return ok;
    } catch (e) {
      ShowToastDialog.closeLoader();
      log('account reauth: ${e.runtimeType}');
      if (!isCancel(e)) ShowToastDialog.showToast(messageOf(e));
      return false;
    }
  }

  /// The person closed the sign-in themselves: nothing to say.
  static bool isCancel(Object e) =>
      (e is GoogleSignInException && e.code == GoogleSignInExceptionCode.canceled) || (e is SignInWithAppleAuthorizationException && e.code == AuthorizationErrorCode.canceled);

  /// What to say about [e] (a translation key).
  static String messageOf(Object e, {bool password = false}) => switch (e is FirebaseAuthException ? e.code : '') {
        'wrong-password' => 'Incorrect password.',
        'invalid-credential' || 'INVALID_LOGIN_CREDENTIALS' when password => 'Incorrect password.',
        'invalid-verification-code' || 'session-expired' || 'code-expired' => 'Invalid Code',
        'user-mismatch' => 'Use the account you are signed in with.',
        'too-many-requests' => 'Too many attempts. Please try again later.',
        'network-request-failed' => AccountRemovalFlow.offlineText,
        _ => e is TimeoutException ? AccountRemovalFlow.offlineText : 'Could not confirm your identity. Please try again.',
      };

  static Future<void> _reauth(User user, AuthCredential credential) => user.reauthenticateWithCredential(credential).timeout(const Duration(seconds: 30));

  static Future<bool> _password(User user) async =>
      await _sheet(
        ReauthSheet(
          text: 'For your security, enter your password.',
          label: 'Password',
          empty: 'Please enter your password.',
          obscure: true,
          submit: (password) => _reauth(user, EmailAuthProvider.credential(email: user.email!, password: password)),
        ),
      ) ==
      true;

  static Future<bool> _phone(User user) async {
    // What comes first: the SMS is sent, Android verified the number itself,
    // or it failed.
    final Completer<String?> started = Completer<String?>();
    final Completer<AuthCredential> retrieved = Completer<AuthCredential>();
    ShowToastDialog.showLoader("Please wait...");
    unawaited(
      FirebaseAuth.instance
          .verifyPhoneNumber(
            phoneNumber: user.phoneNumber!,
            verificationCompleted: (credential) {
              if (!retrieved.isCompleted) retrieved.complete(credential);
              if (!started.isCompleted) started.complete(null);
            },
            verificationFailed: (e) {
              if (!started.isCompleted) started.completeError(e);
            },
            codeSent: (verificationId, _) {
              if (!started.isCompleted) started.complete(verificationId);
            },
            codeAutoRetrievalTimeout: (_) {},
          )
          .catchError((Object e) {
            if (!started.isCompleted) started.completeError(e);
          }),
    );
    final String? verificationId = await started.future.timeout(const Duration(seconds: 90)).whenComplete(ShowToastDialog.closeLoader);
    if (verificationId == null) return _credential(user, await retrieved.future);
    return await _sheet(
          ReauthSheet(
            text: 'Enter the code sent by SMS to @phone',
            textParams: {'phone': user.phoneNumber!},
            label: '6-digit code',
            empty: 'Enter Valid otp',
            code: true,
            submit: (code) => _reauth(user, PhoneAuthProvider.credential(verificationId: verificationId, smsCode: code)),
            // Android read the SMS itself.
            retrieved: retrieved.future.then((credential) => () => _reauth(user, credential)),
          ),
        ) ==
        true;
  }

  static Future<bool> _google(User user) async {
    final GoogleSignIn google = GoogleSignIn.instance;
    try {
      // The same client as the sign-in (LoginController).
      await google.initialize(serverClientId: '248496578266-almm73oio98umbj2lbalovsemeerpoba.apps.googleusercontent.com');
    } catch (_) {
      // Already initialized
    }
    final GoogleSignInAccount account = await google.authenticate();
    return _credential(user, GoogleAuthProvider.credential(idToken: account.authentication.idToken));
  }

  static Future<bool> _apple(User user) async {
    final String rawNonce = generateNonce();
    final AuthorizationCredentialAppleID apple = await SignInWithApple.getAppleIDCredential(
      scopes: [AppleIDAuthorizationScopes.email, AppleIDAuthorizationScopes.fullName],
      nonce: sha256.convert(utf8.encode(rawNonce)).toString(),
    );
    return _credential(user, OAuthProvider('apple.com').credential(idToken: apple.identityToken, rawNonce: rawNonce, accessToken: apple.authorizationCode));
  }

  static Future<bool> _credential(User user, AuthCredential credential) async {
    ShowToastDialog.showLoader("Please wait...");
    try {
      await _reauth(user, credential);
      return true;
    } finally {
      ShowToastDialog.closeLoader();
    }
  }

  static Future<bool?> _sheet(Widget sheet) => Get.bottomSheet<bool>(sheet, isScrollControlled: true, backgroundColor: Colors.transparent);
}

/// Asks for the password or the SMS code; pops with true once [submit] has
/// accepted it, with nothing when the person closes it.
class ReauthSheet extends StatefulWidget {
  final String text;
  final Map<String, String> textParams;
  final String label;

  /// Said when nothing was typed.
  final String empty;
  final bool obscure;
  final bool code;

  /// Throws when it is refused.
  final Future<void> Function(String value) submit;

  /// The same, without typing.
  final Future<Future<void> Function()>? retrieved;

  const ReauthSheet({super.key, required this.text, this.textParams = const {}, required this.label, required this.empty, this.obscure = false, this.code = false, required this.submit, this.retrieved});

  @override
  State<ReauthSheet> createState() => _ReauthSheetState();
}

class _ReauthSheetState extends State<ReauthSheet> {
  final TextEditingController _entry = TextEditingController();
  bool _busy = false;
  bool _closed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.retrieved?.then((confirm) {
      if (mounted) _run(confirm);
    });
  }

  @override
  void dispose() {
    _entry.dispose();
    super.dispose();
  }

  void _submit() {
    // Trimmed like at sign-up and login.
    final String value = _entry.text.trim();
    if (value.isEmpty || (widget.code && value.length < 6)) {
      setState(() => _error = widget.empty);
      return;
    }
    _run(() => widget.submit(value));
  }

  Future<void> _run(Future<void> Function() confirm) async {
    if (_busy || _closed) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await confirm();
    } catch (e) {
      error = AccountReauth.messageOf(e, password: widget.obscure);
    }
    if (!mounted || _closed) return;
    if (error == null) {
      _closed = true;
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Not while it is being checked: it would be confirmed after "no".
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _closed = true;
      },
      child: DsSheet(
        title: "Confirm it is you".tr,
        subtitle: widget.textParams.isEmpty ? widget.text.tr : widget.text.trParams(widget.textParams),
        showClose: !_busy,
        actions: DsButton.primary(label: "Confirm".tr, expand: true, loading: _busy, onPressed: _busy ? null : _submit),
        child: DsTextField(
          label: widget.label.tr,
          controller: _entry,
          obscurable: widget.obscure,
          obscureText: widget.obscure,
          enabled: !_busy,
          autofocus: true,
          keyboardType: widget.code ? TextInputType.number : null,
          textInputAction: TextInputAction.done,
          inputFormatters: widget.code ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)] : null,
          autofillHints: [widget.code ? AutofillHints.oneTimeCode : AutofillHints.password],
          errorText: _error?.tr,
          onSubmitted: (_) => _submit(),
          bottomSpacing: DsSpace.sm,
        ),
      ),
    );
  }
}
