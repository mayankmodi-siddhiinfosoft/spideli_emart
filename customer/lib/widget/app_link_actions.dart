import 'dart:ui' show Offset, Rect;

import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/app_links.dart';
import 'package:get/get.dart';

/// "Share app" and "Rate the app" (spec F53) with this app's store links
/// (settings/appLinks, `apps.customer`). The Store and Driver apps have the
/// same file but for its imports and [_app].
abstract final class AppLinkActions {
  static const String _app = AppLinks.customer;

  /// The phone's share menu with the text to share (the admin's message and
  /// the store links); the menu has its own copy button.
  static Future<void> share() async {
    final AppLinks links = await _links();
    await AppLinks.shareMenu(links.shareText(Get.locale?.languageCode), _screenMiddle());
  }

  /// This phone's store page, to rate the app; a message while the admin
  /// has not set it.
  static Future<void> rate() async {
    final AppLinks links = await _links();
    if (!await links.rate()) ShowToastDialog.showToast(AppLinks.notAvailable.tr);
  }

  /// The links, with the loader while they are read (before the listener's
  /// first answer).
  static Future<AppLinks> _links() async {
    if (AppLinks.heard) return AppLinks.of(_app);
    ShowToastDialog.showLoader('Please wait...'.tr);
    try {
      return await AppLinks.of(_app);
    } finally {
      ShowToastDialog.closeLoader();
    }
  }

  /// Where the share menu points from on an iPad (the rows do not pass
  /// where they are): the middle of the screen.
  static Rect _screenMiddle() => Rect.fromCenter(center: Get.size.center(Offset.zero), width: 1, height: 1);
}
