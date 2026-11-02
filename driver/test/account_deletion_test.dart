import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuthException;
import 'package:driver/lang/app_ar.dart';
import 'package:driver/lang/app_de.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:driver/lang/app_hi.dart';
import 'package:driver/lang/app_ja.dart';
import 'package:driver/lang/app_pt.dart';
import 'package:driver/lang/app_ru.dart';
import 'package:driver/lang/app_zh.dart';
import 'package:driver/utils/account_deletion.dart';

/// Deleting an account deletes its Firebase sign-in too, so its email can be
/// used for a new account. The sign-in must be recent, and the account is
/// reported deleted only when the sign-in is really gone.
void main() {
  const Map<String, Map<String, String>> maps = {'en': enUS, 'ar': lnAr, 'de': deGR, 'fr': trFR, 'hi': hiIN, 'ja': jaJP, 'pt': ptPO, 'ru': ruRU, 'zh': zhCH};

  final DateTime signedIn = DateTime.utc(2026, 10, 30, 17, 0);

  group('isRecent (the sign-in Firebase will still delete)', () {
    test('a sign-in a minute old, or just under the limit', () {
      expect(AccountDeletion.isRecent(authTime: signedIn, issuedAt: signedIn.add(const Duration(minutes: 1))), isTrue);
      expect(AccountDeletion.isRecent(authTime: signedIn, issuedAt: signedIn.add(const Duration(minutes: 2, seconds: 59))), isTrue);
      expect(AccountDeletion.isRecent(authTime: signedIn, issuedAt: signedIn), isTrue);
    });

    test('from the limit on, sign in again first', () {
      expect(AccountDeletion.isRecent(authTime: signedIn, issuedAt: signedIn.add(AccountDeletion.maxSignInAge)), isFalse);
      expect(AccountDeletion.isRecent(authTime: signedIn, issuedAt: signedIn.add(const Duration(days: 3))), isFalse);
    });

    test('leaves time before Firebase refuses, at five minutes', () {
      expect(AccountDeletion.maxSignInAge, lessThan(const Duration(minutes: 5)));
    });

    test('nothing to go by, or times that make no sense: not recent', () {
      expect(AccountDeletion.isRecent(authTime: null, issuedAt: signedIn), isFalse);
      expect(AccountDeletion.isRecent(authTime: signedIn, issuedAt: null), isFalse);
      expect(AccountDeletion.isRecent(authTime: signedIn, issuedAt: signedIn.subtract(const Duration(seconds: 1))), isFalse);
    });
  });

  group('deleteSignInWith (true only when the sign-in is really gone)', () {
    test('Firebase deletes it: the fallback is not called', () async {
      int fallbacks = 0;
      final bool gone = await AccountDeletion.deleteSignInWith(delete: () async {}, fallback: () async => ++fallbacks > 0);
      expect(gone, isTrue);
      expect(fallbacks, 0);
    });

    test('removed already, on a server: deleted, and the fallback is not called', () async {
      int fallbacks = 0;
      final bool gone = await AccountDeletion.deleteSignInWith(
        delete: () async => throw FirebaseAuthException(code: 'user-not-found'),
        fallback: () async => ++fallbacks < 0,
      );
      expect(gone, isTrue);
      expect(fallbacks, 0);
    });

    test('Firebase refuses: the Cloud Function decides', () async {
      Future<void> refuse() async => throw FirebaseAuthException(code: 'requires-recent-login');
      expect(await AccountDeletion.deleteSignInWith(delete: refuse, fallback: () async => true), isTrue);
      expect(await AccountDeletion.deleteSignInWith(delete: refuse, fallback: () async => false), isFalse);
    });

    test('Firebase refuses and there is no way round it: not deleted', () async {
      Future<void> refuse() async => throw Exception('requires-recent-login');
      expect(await AccountDeletion.deleteSignInWith(delete: refuse), isFalse);
      expect(await AccountDeletion.deleteSignInWith(delete: refuse, fallback: () async => throw Exception('not-found')), isFalse);
    });
  });

  group('the outcome', () {
    test('the account is gone once its data is (sign-in removed or not)', () {
      expect(AccountDeletion.accountGone(AccountDeletionOutcome.deleted), isTrue);
      expect(AccountDeletion.accountGone(AccountDeletionOutcome.signInKept), isTrue);
      expect(AccountDeletion.accountGone(AccountDeletionOutcome.failed), isFalse);
      expect(AccountDeletion.accountGone(AccountDeletionOutcome.signInAgain), isFalse);
    });

    test('says what happened, and never "deleted" when the sign-in stayed', () {
      expect(AccountDeletion.messageFor(AccountDeletionOutcome.deleted), 'Account deleted successfully');
      expect(AccountDeletion.messageFor(AccountDeletionOutcome.signInKept), contains('contact support'));
      expect(AccountDeletion.messageFor(AccountDeletionOutcome.signInAgain), contains('Nothing has been deleted'));
      expect(AccountDeletion.messageFor(AccountDeletionOutcome.failed), contains('try again'));
    });

    test('every message is translated', () {
      final List<String> messageKeys = [
        for (final AccountDeletionOutcome o in AccountDeletionOutcome.values) AccountDeletion.messageFor(o),
        'Sign in again to delete your account',
        'Sign in again',
      ];
      for (final MapEntry<String, Map<String, String>> map in maps.entries) {
        for (final String key in messageKeys) {
          expect(map.value[key], isNotNull, reason: '${map.key}: $key');
          expect(map.value[key]!.trim(), isNotEmpty, reason: '${map.key}: $key');
        }
      }
    });
  });
}
