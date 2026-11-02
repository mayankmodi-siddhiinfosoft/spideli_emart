/// What the website's `/api/delete-user` came to (client point 84).
enum WebsiteDeletion {
  /// The website deleted the profile and the sign-in: the app only signs out.
  deleted,

  /// The ID token was refused (401): sign in again. Nothing was deleted.
  signInAgain,

  /// Not done: no website, no answer, another error, or an older website
  /// that deletes only its own records. The app deletes the account itself.
  notDone,
}

/// Deleting the customer's account through the website (client point 84):
/// called with the customer's Firebase ID token, `/api/delete-user` deletes
/// `users/{uid}` and the Firebase sign-in itself, so the email can sign up
/// again, and the app must not delete them too.
abstract final class WebsiteAccountDeletion {
  /// The answer to the call: 200 deleted, 401 sign in again, anything else
  /// (403, 500, ...) not done.
  static WebsiteDeletion fromStatus(int status) => switch (status) {
    200 => WebsiteDeletion.deleted,
    401 => WebsiteDeletion.signInAgain,
    _ => WebsiteDeletion.notDone,
  };

  /// After a 200: whether the sign-in is really gone, by refreshing its token
  /// with [refreshToken] - a deleted account's no longer refreshes. A website
  /// not yet updated answers 200 having deleted only its own records; the
  /// sign-in then still refreshes, and the app deletes the account itself.
  static Future<bool> signInGone(Future<Object?> Function() refreshToken) async {
    try {
      await refreshToken();
      return false;
    } catch (_) {
      return true;
    }
  }

  /// A profile the admin marked deleted before customers were deleted
  /// outright (30 Oct 2026, `isDeleted: true`): read as no profile, as the
  /// website's sign-up, login and look-ups do.
  static bool isMarkedDeleted(Map<String, dynamic>? profile) => profile?['isDeleted'] == true;
}
