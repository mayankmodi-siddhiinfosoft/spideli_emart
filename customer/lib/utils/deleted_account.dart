import 'package:get/get.dart';

/// Accounts that no longer exist (spec F30). Their history stays, with the old
/// uid: a line about one shows the name saved with it, or [label].
abstract final class DeletedAccount {
  static String get label => 'Deleted account'.tr;

  /// [saved] (the name kept in the order), else [label].
  static String nameOf(String? saved) {
    final String name = (saved ?? '').trim();
    return name.isEmpty || name == 'null' ? label : name;
  }

  /// A profile the admin marked deleted before customers were deleted
  /// outright (30 Oct 2026, `isDeleted: true`): read as no profile, as the
  /// website's sign-up, login and look-ups do.
  static bool isMarked(Map<String, dynamic>? profile) => profile?['isDeleted'] == true;
}
