import 'package:customer/utils/website_account_deletion.dart';
import 'package:flutter_test/flutter_test.dart';

/// Deleting the account through the website (client point 84): with the ID
/// token, `/api/delete-user` deletes the profile and the sign-in itself.
void main() {
  group('the answer', () {
    test('200 deleted, 401 sign in again, anything else not done', () {
      expect(WebsiteAccountDeletion.fromStatus(200), WebsiteDeletion.deleted);
      expect(WebsiteAccountDeletion.fromStatus(401), WebsiteDeletion.signInAgain);
      for (final int status in [0, 403, 404, 500, 503]) {
        expect(WebsiteAccountDeletion.fromStatus(status), WebsiteDeletion.notDone, reason: '$status');
      }
    });
  });

  group('after a 200, the sign-in is checked', () {
    test("a deleted account's token no longer refreshes: gone", () async {
      expect(await WebsiteAccountDeletion.signInGone(() async => throw Exception('user-not-found')), isTrue);
    });

    test('a website not yet updated left the sign-in: it still refreshes, so not gone', () async {
      expect(await WebsiteAccountDeletion.signInGone(() async => 'token'), isFalse);
    });
  });

  test('a profile the admin marked deleted reads as none', () {
    expect(WebsiteAccountDeletion.isMarkedDeleted({'isDeleted': true}), isTrue);
    expect(WebsiteAccountDeletion.isMarkedDeleted({'isDeleted': false}), isFalse);
    expect(WebsiteAccountDeletion.isMarkedDeleted({'firstName': 'Ama'}), isFalse);
    expect(WebsiteAccountDeletion.isMarkedDeleted(null), isFalse);
  });
}
