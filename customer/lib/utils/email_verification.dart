// Spec F39: an account a person creates with an e-mail and a password
// confirms the address before it works, while the admin asks it for that kind
// of account (settings/email_verification). Firebase sends the link and keeps
// whether the address is confirmed (user.emailVerified); the profile only
// records, once, that this account must confirm it (emailVerificationRequired).
//
// The same file in the customer, store and provider apps: each passes its
// own kind (customers, stores, providers).
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class EmailVerification {
  EmailVerification._();

  static const String customers = 'customers';
  static const String stores = 'stores';
  static const String providers = 'providers';

  /// The profile's mark, written at sign-up only.
  static const String profileField = 'emailVerificationRequired';

  // Translation keys. "@email" is the address.
  static const String title = 'Confirm your e-mail';
  static const String linkSent = 'We sent a link to @email: click it to confirm your e-mail, then sign in. Check your spam folder too.';
  static const String linkNotSent = 'The confirmation e-mail could not be sent now. Go to sign in and use Resend the e-mail.';
  static const String notConfirmed = 'Your e-mail is not confirmed yet. Click the link we sent to @email, then sign in again.';
  static const String resend = 'Resend the e-mail';
  static const String resent = 'Sent again. Check your inbox and your spam folder.';
  static const String resendFailed = 'The e-mail could not be sent now. Try again in a few minutes.';
  static const String goToSignIn = 'Go to sign in';
  static const String close = 'Close';

  /// Whether new e-mail accounts of [kind] must confirm. A missing document
  /// or field is off.
  static bool requiredBy(Map<String, dynamic>? settings, String kind) => settings?[kind] == true;

  /// Whether a signed-in account must be stopped: marked at sign-up and not
  /// confirmed yet. Accounts without the mark are never stopped.
  static bool blocks({required bool marked, required bool emailVerified}) => marked && !emailVerified;

  /// The admin's setting for [kind], read at sign-up. Unreadable = off.
  static Future<bool> requiredAtSignUp(String kind) async {
    try {
      final snap = await FirebaseFirestore.instance.collection('settings').doc('email_verification').get().timeout(const Duration(seconds: 10));
      return requiredBy(snap.data(), kind);
    } catch (e) {
      debugPrint("E-mail verification setting not read: ${e.runtimeType}");
      return false;
    }
  }

  /// Firebase's verification e-mail, in the app's language. False when it
  /// could not be sent (Firebase limits how often).
  static Future<bool> sendLink(User user) async {
    try {
      final String? language = Get.locale?.languageCode;
      if (language != null && language.isNotEmpty) await FirebaseAuth.instance.setLanguageCode(language);
      await user.sendEmailVerification().timeout(const Duration(seconds: 20));
      return true;
    } catch (e) {
      debugPrint("Verification e-mail not sent: ${e.runtimeType}");
      return false;
    }
  }

  /// Whether Firebase says the address is confirmed now. Offline, the last
  /// known answer.
  static Future<bool> confirmedNow(User user) async {
    try {
      await user.reload().timeout(const Duration(seconds: 10));
    } catch (e) {
      debugPrint("Account not reloaded: ${e.runtimeType}");
    }
    return FirebaseAuth.instance.currentUser?.emailVerified ?? user.emailVerified;
  }

  /// After sign-up: the link was sent (or not), the account is signed out.
  static Future<void> showLinkSent(String email, {required bool sent}) {
    return Get.dialog(
      AlertDialog(
        title: Text(title.tr),
        content: Text(sent ? linkSent.trParams({'email': email}) : linkNotSent.tr),
        actions: [TextButton(onPressed: () => Get.back(), child: Text(goToSignIn.tr))],
      ),
      barrierDismissible: false,
    );
  }

  /// At sign-in, while the account is still signed in so [resendLink] can
  /// send the link again. The caller signs out once this closes.
  static Future<void> showNotConfirmed(String email, Future<bool> Function() resendLink) {
    bool sending = false;
    String? note;
    return Get.dialog(
      StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(title.tr),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(notConfirmed.trParams({'email': email})),
              if (note != null) ...[const SizedBox(height: 12), Text(note!.tr, style: const TextStyle(fontWeight: FontWeight.w600))],
            ],
          ),
          actions: [
            TextButton(
              onPressed: sending
                  ? null
                  : () async {
                      setState(() => sending = true);
                      final bool sent = await resendLink();
                      if (!context.mounted) return;
                      setState(() {
                        sending = false;
                        note = sent ? resent : resendFailed;
                      });
                    },
              child: Text(resend.tr),
            ),
            TextButton(onPressed: () => Get.back(), child: Text(close.tr)),
          ],
        ),
      ),
    );
  }
}
