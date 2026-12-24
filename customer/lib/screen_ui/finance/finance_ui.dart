import 'package:customer/utils/ago_words.dart';
import 'dart:async';
import 'dart:developer' show log;
import 'dart:ui' as ui show TextDirection;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/utils/count_words.dart';
import 'package:customer/utils/finance_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

/// Shared bits of the Spideli Finance screens.
abstract final class FinanceUi {
  static DsTone tone(String key) {
    switch (key) {
      case 'success':
        return DsTone.success;
      case 'warning':
        return DsTone.warning;
      case 'danger':
        return DsTone.danger;
      case 'info':
        return DsTone.info;
    }
    return DsTone.neutral;
  }

  static Widget kycBadge(String? status) => DsBadge(label: KycStatus.label(status).tr, tone: tone(KycStatus.tone(status)));

  /// A Firestore timestamp (or a DateTime: totals worked out on the device)
  /// as a DateTime, or null.
  static DateTime? toDate(dynamic value) => value is Timestamp ? value.toDate() : (value is DateTime ? value : null);

  /// Date and time: "05 Oct 2026, 14:30", from a Timestamp or a DateTime.
  /// How long ago [at] was: "Just now", "12 min ago", "5 h ago" (up to 48 h),
  /// then the date and time ([date]). Spec F47: a rate's age next to its
  /// source.
  static String ago(DateTime? at, {DateTime? now}) {
    if (at == null) return '-';
    final Duration age = (now ?? DateTime.now()).difference(at);
    if (age.inMinutes < 1) return 'Just now'.tr;
    if (age.inMinutes < 60) return agoKey(age.inMinutes, '@n min ago', '@n mins ago').trParams({'n': '${age.inMinutes}'});
    if (age.inHours < 48) return agoKey(age.inHours, '@n h ago', '@n hrs ago').trParams({'n': '${age.inHours}'});
    return date(at);
  }

  static String date(dynamic value) {
    final DateTime? d = value is DateTime ? value : toDate(value);
    if (d == null) return '-';
    return ltr(DateFormat('dd MMM yyyy, HH:mm').format(d));
  }

  /// The day only: "05 Oct 2026", from a Timestamp or a DateTime.
  static String day(dynamic value) {
    final DateTime? d = value is DateTime ? value : toDate(value);
    if (d == null) return '-';
    return ltr(DateFormat('dd MMM yyyy').format(d));
  }

  /// "1 day", "3 days": [n] with the singular or plural key, as the
  /// language counts: Arabic takes the singular after 11 to 99 ("12 دورة",
  /// not "12 دورات"), French after 0 and 1 ([CountWords]).
  static String count(num n, String one, String many) => '$n ${CountWords.pick(n, one, many)}';

  /// How long a step with files to send may take (each has its own limit).
  static const Duration uploadLimit = Duration(minutes: 3);

  /// A step's own 30 seconds, with the checks before it and after it.
  static const Duration stepLimit = Duration(seconds: 40);

  static int _steps = 0;

  /// Runs [action] behind the loader and says how it ended (F27): offline
  /// (nothing was sent), not confirmed (it may have gone through), or the
  /// reason of a refusal ([refusal], else the shared messages). The loader
  /// always ends, and Back leaves it. True when it went through and the
  /// customer is still on the screen. [read]: it only reads, so without an
  /// answer nothing "may have gone through".
  static Future<bool> run(Future<void> Function() action,
      {String? success, Duration limit = stepLimit, String Function(Object error)? refusal, bool read = false}) async {
    FinanceException.tellGuard();
    final int mark = TransactionGuard.mark();
    ShowToastDialog.showLoader("Please wait...".tr);
    Object? failed;
    try {
      // What the step writes has its own guard (FinanceRequestKeys): this
      // one ends the loader, and tells a late answer.
      if (read) {
        await TransactionGuard.requireOnline();
        await action().timeout(limit);
      } else {
        // A scope of its own for ever: a step of an earlier run of the app
        // may still be kept.
        final String scope = 'financeStep:${DateTime.now().microsecondsSinceEpoch}-${_steps++}';
        await TransactionGuard.run<void>(action, scope: scope, id: '', label: 'Request', limit: limit);
      }
    } catch (e) {
      failed = e;
    }
    // Back already ended the loader: this one may be another step's.
    final bool left = TransactionGuard.leftSince(mark);
    if (!left) ShowToastDialog.closeLoader();
    if (failed != null && read && TransactionGuard.failureOf(failed) == TransactionFailure.unconfirmed) {
      ShowToastDialog.showToast("Could not reach Spideli Finance. Check your connection and try again.".tr);
      return false;
    }
    if (failed != null) {
      showError(failed, refusal: refusal);
      return false;
    }
    if (success != null) ShowToastDialog.showToast(success.tr);
    return !left;
  }

  /// Says how [e] ended a step, in the words of F27.
  static void showError(Object e, {String Function(Object error)? refusal}) {
    // F36: a service switched off says the admin's words exactly as written.
    if (sayServiceOff(e)) return;
    if (e is! FinanceException) debugPrint('finance: a step failed: ${e is FirebaseException ? e.code : e.runtimeType}');
    TransactionGuard.show(
      e is FinanceException && e.reason == 'offline' ? const OfflineException() : e,
      refused: refusal?.call(e) ?? FinanceErrors.messageKey(e is FinanceException ? e.reason : null),
    );
  }

  /// F36: true when [module] is open to new requests where this one is made
  /// ([regionId], a record's own region; else the customer's). [viaWallet]:
  /// the request adds a gateway payment to the wallet first, so the wallet
  /// must be on too. Otherwise says why (the admin's words, or the standard
  /// text) and returns false: every "new" button of a service asks this on
  /// tap. A failed read says so as well (nothing was sent).
  static Future<bool> serviceOn(String module, {String? regionId, bool viaWallet = false}) =>
      run(() => FinanceRegion.requireOn(module, regionId: regionId, viaWallet: viaWallet), read: true);

  /// F36: shows a `service_off` refusal [e] (the module was switched off):
  /// the admin's words exactly as written, never through `.tr`, else the
  /// standard text. False, showing nothing, for any other error.
  static bool sayServiceOff(Object? e) {
    final String? text = FinanceException.serviceOffOf(e);
    if (text == null) return false;
    say(text);
    return true;
  }

  /// A toast of [text] exactly as given (already translated, or the admin's
  /// own words), read to screen-reader users too.
  static void say(String text) {
    if (text.isEmpty) return;
    try {
      unawaited(EasyLoading.showToast(text, duration: const Duration(seconds: 5), toastPosition: EasyLoadingToastPosition.top)
          .catchError((Object e) => log('not shown: $text ($e)')));
    } catch (e) {
      log('not shown: $text ($e)');
    }
    try {
      final binding = WidgetsBinding.instance;
      final view = binding.platformDispatcher.implicitView;
      if (!binding.platformDispatcher.accessibilityFeatures.accessibleNavigation || view == null) return;
      final ctx = Get.context;
      SemanticsService.sendAnnouncement(view, text, (ctx != null ? Directionality.maybeOf(ctx) : null) ?? ui.TextDirection.ltr);
    } catch (_) {
      // Announcements are best effort only.
    }
  }
}
