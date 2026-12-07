import 'dart:convert';
import 'dart:developer';

import 'package:crypto/crypto.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/account_removal.dart';
import 'package:driver/utils/login_validation.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:get/get.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

/// How the account signs in again.
enum ReauthMethod {
  password,
  phone,
  google,
  apple,

  /// None this app knows.
  none,
}

/// Signing in again in place before deleting the account (spec F30): the
/// server accepts a sign-in of less than 10 minutes. Nothing here navigates
/// away or signs out. The app's sign-in has no two-step verification, so
/// neither has this.
abstract final class AccountReauth {
  /// The method of an account with [providers]: the one it is signed in with
  /// now ([signedInWith], the token's `sign_in_provider`) when it can be asked
  /// again, else the first this app knows.
  static ReauthMethod methodOf(Iterable<String> providers, {String? email, String? phone, String? signedInWith}) {
    final Map<String, ReauthMethod> known = {
      if (providers.contains('password') && (email ?? '').isNotEmpty) 'password': ReauthMethod.password,
      if (providers.contains('phone') && (phone ?? '').isNotEmpty) 'phone': ReauthMethod.phone,
      if (providers.contains('google.com')) 'google.com': ReauthMethod.google,
      if (providers.contains('apple.com')) 'apple.com': ReauthMethod.apple,
    };
    return known[signedInWith] ?? known.values.firstOrNull ?? ReauthMethod.none;
  }

  /// The message (a translation key) for a failed sign-in with [method]; null
  /// when the person closed it themselves.
  static String? messageOf(Object error, ReauthMethod method) {
    if (error is GoogleSignInException && error.code == GoogleSignInExceptionCode.canceled) return null;
    if (error is SignInWithAppleAuthorizationException && error.code == AuthorizationErrorCode.canceled) return null;
    if (error is! FirebaseAuthException) return LoginValidation.genericError;
    const Set<String> code = {'invalid-verification-code', 'invalid-verification-id', 'session-expired', 'invalid-credential'};
    if (error.code == 'user-mismatch') return 'Use the account you are signed in with.';
    if (method == ReauthMethod.phone && code.contains(error.code)) return 'Invalid Code';
    final String message = LoginValidation.authErrorMessage(error.code);
    return method != ReauthMethod.password && message == LoginValidation.invalidCredentials ? LoginValidation.genericError : message;
  }

  /// True once the person signed in again and the token carries it; false
  /// when they gave up or it failed (they were told why).
  static Future<bool> confirm() async {
    final User? user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      ShowToastDialog.showToast(AccountRemovalFlow.signInText.tr);
      return false;
    }
    final ReauthMethod method = methodOf(
      user.providerData.map((p) => p.providerId),
      email: user.email,
      phone: user.phoneNumber,
      signedInWith: await _signedInWith(user),
    );
    try {
      final bool ok = switch (method) {
        ReauthMethod.password => await _sheet(
          ReauthPasswordSheet(
            email: user.email!,
            submit: (password) => user.reauthenticateWithCredential(EmailAuthProvider.credential(email: user.email!, password: password)),
          ),
        ),
        ReauthMethod.phone => await _sheet(ReauthPhoneSheet(phone: user.phoneNumber!, submit: user.reauthenticateWithCredential)),
        ReauthMethod.google => await _google(user),
        ReauthMethod.apple => await _apple(user),
        ReauthMethod.none => throw StateError('no known provider'),
      };
      if (ok) await _loading(() => user.getIdToken(true));
      return ok;
    } catch (e) {
      log('account reauth: ${e is FirebaseAuthException ? e.code : e}');
      final String? message = messageOf(e, method);
      if (message != null) ShowToastDialog.showToast(message.tr);
      return false;
    }
  }

  static Future<String?> _signedInWith(User user) async {
    try {
      return (await user.getIdTokenResult().timeout(const Duration(seconds: 5))).signInProvider;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _sheet(Widget sheet) async =>
      await Get.bottomSheet<bool>(
        sheet,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
        barrierColor: DsColors.resolve(Get.isDarkMode).scrim,
      ) ==
      true;

  static Future<void> _loading(Future<void> Function() run) async {
    ShowToastDialog.showLoader("Please wait".tr);
    try {
      await run();
    } finally {
      // Gone before anything is asked or said next.
      await EasyLoading.dismiss().timeout(const Duration(seconds: 1)).catchError((Object _) {});
    }
  }

  /// As [LoginController.signInWithGoogle].
  static Future<bool> _google(User user) async {
    ShowToastDialog.showToast(AccountRemovalFlow.signInText.tr);
    final GoogleSignIn google = GoogleSignIn.instance;
    try {
      await google.initialize(serverClientId: '248496578266-almm73oio98umbj2lbalovsemeerpoba.apps.googleusercontent.com');
    } catch (_) {
      // Already initialized
    }
    final GoogleSignInAccount account = await google.authenticate();
    await _loading(() => user.reauthenticateWithCredential(GoogleAuthProvider.credential(idToken: account.authentication.idToken)));
    return true;
  }

  /// As [LoginController.signInWithApple].
  static Future<bool> _apple(User user) async {
    ShowToastDialog.showToast(AccountRemovalFlow.signInText.tr);
    final String rawNonce = generateNonce();
    final AuthorizationCredentialAppleID apple = await SignInWithApple.getAppleIDCredential(
      scopes: [AppleIDAuthorizationScopes.email, AppleIDAuthorizationScopes.fullName],
      nonce: sha256.convert(utf8.encode(rawNonce)).toString(),
    );
    await _loading(
      () => user.reauthenticateWithCredential(
        OAuthProvider("apple.com").credential(idToken: apple.identityToken, rawNonce: rawNonce, accessToken: apple.authorizationCode),
      ),
    );
    return true;
  }
}

/// Closes the sheet itself, never the page under it.
void _pop(BuildContext context) {
  if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.of(context).pop(true);
}

/// Asks the password of [email]; closes with true once [submit] accepted it.
class ReauthPasswordSheet extends StatefulWidget {
  final String email;
  final Future<void> Function(String password) submit;

  const ReauthPasswordSheet({super.key, required this.email, required this.submit});

  @override
  State<ReauthPasswordSheet> createState() => _ReauthPasswordSheetState();
}

class _ReauthPasswordSheetState extends State<ReauthPasswordSheet> {
  final TextEditingController _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy) return;
    // Trimmed, as at the sign-in.
    final String password = _password.text.trim();
    final String? invalid = LoginValidation.passwordError(password);
    setState(() {
      _error = invalid;
      _busy = invalid == null;
    });
    if (invalid != null) return;
    String? error;
    try {
      await widget.submit(password);
    } catch (e) {
      log('account reauth: ${e is FirebaseAuthException ? e.code : e}');
      error = AccountReauth.messageOf(e, ReauthMethod.password);
    }
    if (!mounted) return;
    if (error == null) return _pop(context);
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return DsSheet(
      title: "Sign in again".tr,
      subtitle: widget.email,
      showClose: true,
      actions: DsButton.primary(label: "Confirm".tr, expand: true, loading: _busy, onPressed: _busy ? null : _confirm),
      child: DsTextField(
        label: "Password".tr,
        controller: _password,
        obscurable: true,
        autofocus: true,
        errorText: _error?.tr,
        autofillHints: const [AutofillHints.password],
        textInputAction: TextInputAction.done,
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _confirm(),
      ),
    );
  }
}

/// Sends a code to [phone] and asks it; closes with true once [submit]
/// accepted it (also the one Android read by itself).
class ReauthPhoneSheet extends StatefulWidget {
  final String phone;
  final Future<void> Function(AuthCredential credential) submit;

  const ReauthPhoneSheet({super.key, required this.phone, required this.submit});

  @override
  State<ReauthPhoneSheet> createState() => _ReauthPhoneSheetState();
}

class _ReauthPhoneSheetState extends State<ReauthPhoneSheet> {
  final TextEditingController _code = TextEditingController();
  String? _verificationId;
  int? _resendToken;
  bool _sending = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _send();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending || _busy) return;
    _sending = true;
    _error = null;
    if (_verificationId != null) setState(() {});
    void failed(Object e) {
      log('account reauth: ${e is FirebaseAuthException ? e.code : e}');
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = AccountReauth.messageOf(e, ReauthMethod.phone);
      });
    }

    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: widget.phone,
        forceResendingToken: _resendToken,
        verificationCompleted: (PhoneAuthCredential credential) => _submit(credential, typed: false),
        verificationFailed: failed,
        codeSent: (String verificationId, int? resendToken) {
          if (!mounted) return;
          setState(() {
            _sending = false;
            _verificationId = verificationId;
            _resendToken = resendToken;
          });
        },
        codeAutoRetrievalTimeout: (_) {},
      );
    } catch (e) {
      failed(e);
    }
  }

  void _confirm() {
    final String? id = _verificationId;
    if (id == null || _busy) return;
    final String code = _code.text.trim();
    if (code.length != 6) return setState(() => _error = "Enter Valid otp");
    _submit(PhoneAuthProvider.credential(verificationId: id, smsCode: code), typed: true);
  }

  Future<void> _submit(AuthCredential credential, {required bool typed}) async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    bool ok = false;
    String? error;
    try {
      await widget.submit(credential);
      ok = true;
    } catch (e) {
      log('account reauth: ${e is FirebaseAuthException ? e.code : e}');
      // The code Android read was refused: it can still be typed.
      if (typed) error = AccountReauth.messageOf(e, ReauthMethod.phone);
    }
    if (!mounted) return;
    if (ok) return _pop(context);
    setState(() {
      _busy = false;
      _sending = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool ready = _verificationId != null;
    return DsSheet(
      title: "Verify Your Mobile Number".tr,
      subtitle: widget.phone,
      showClose: true,
      actions: DsButton.primary(
        label: "Confirm".tr,
        expand: true,
        loading: _busy || (_sending && !ready),
        onPressed: ready && !_busy ? _confirm : null,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text("Enter the OTP sent to your mobile number to verify and secure your account.".tr, style: context.dsText.body),
          const DsGap(DsSpace.lg),
          DsTextField(
            controller: _code,
            hint: '------',
            errorText: _error?.tr,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
            autofillHints: const [AutofillHints.oneTimeCode],
            autofocus: true,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _confirm(),
          ),
          DsButton.ghost(label: "Send Again".tr, loading: _sending && ready, onPressed: _sending || _busy ? null : _send),
        ],
      ),
    );
  }
}
