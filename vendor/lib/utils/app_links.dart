// Spec F53: "Rate the app" and "Share app" use the store links the admin
// sets in Admin > Settings > App links (Rate / Share), saved in
// settings/appLinks:
//   apps: {customer | driver | store | provider: {playStore, appStore}}
//   shareMessage: {en, fr, ar}
// A link is "" while that app is not on that store; the document may not
// exist yet (no links, the default message).
//
// Kept byte-identical in customer, vendor (the Store app) and driver: edit
// customer's copy, cp it to the other two, check that
// `md5 -q {customer,vendor,driver}/lib/utils/app_links.dart` gives one value.
// Each app's lib/widget/app_link_actions.dart runs the two actions with it.

import 'dart:async';
import 'dart:ui' show Rect;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// One app's store pages and the share message, as the admin saved them.
class AppLinks {
  /// The apps' entries under `apps` (the Store app's is `store`).
  static const String customer = 'customer';
  static const String driver = 'driver';
  static const String store = 'store';
  static const String provider = 'provider';

  static const String settingsDoc = 'appLinks';

  /// The message while the admin has saved none (spec F53 section 1).
  static const String defaultMessage = 'Check out Spideli, the ultimate all-in-one multi-vendor eBusiness platform.';

  // The words of "Share app" and "Rate the app": English keys of the apps'
  // language files.
  static const String notAvailable = 'The store link is not available yet.';
  static const String googlePlayLabel = 'Google Play:';
  static const String appStoreLabel = 'App Store:';
  static const String shareSubject = 'Look what I made!';

  /// The app's Google Play page (`https://play.google.com/store/apps/details?id=<package>`).
  final String playStore;

  /// The app's App Store page (`https://apps.apple.com/[cc/]app/[name/]id<number>`).
  final String appStore;

  /// The admin's message by language code, blank ones left out.
  final Map<String, String> shareMessage;

  const AppLinks({this.playStore = '', this.appStore = '', this.shareMessage = const {}});

  /// [app]'s entry of settings/appLinks ([data] null: no document yet). A
  /// missing entry or link, or one that is not text, is empty.
  factory AppLinks.fromSettings(Map<String, dynamic>? data, String app) {
    final Object? apps = data?['apps'];
    final Object? entry = apps is Map ? apps[app] : null;
    String link(String key) {
      final Object? value = entry is Map ? entry[key] : null;
      return value is String ? value.trim() : '';
    }

    final Object? messages = data?['shareMessage'];
    return AppLinks(
      playStore: link('playStore'),
      appStore: link('appStore'),
      shareMessage: {
        if (messages is Map)
          for (final MapEntry<dynamic, dynamic> e in messages.entries)
            if (e.key is String && e.value is String && (e.value as String).trim().isNotEmpty) (e.key as String): (e.value as String).trim(),
      },
    );
  }

  /// The message in [languageCode], else in English, else the app's own
  /// default in the app's language (spec F53 section 3.2).
  String message(String? languageCode) => shareMessage[languageCode] ?? shareMessage['en'] ?? defaultMessage.tr;

  /// What "Share app" shares: the message, a blank line, then one line per
  /// store the app is on (a store with no link is left out).
  String shareText(String? languageCode) {
    final String stores = [
      if (_web(playStore) != null) '${googlePlayLabel.tr} $playStore',
      if (_web(appStore) != null) '${appStoreLabel.tr} $appStore',
    ].join('\n');
    return stores.isEmpty ? message(languageCode) : '${message(languageCode)}\n\n$stores';
  }

  /// Whether this phone rates on the App Store rather than on Google Play.
  static bool get onIos => defaultTargetPlatform == TargetPlatform.iOS;

  /// What "Rate the app" opens, in order (spec F53 section 3.1): the store
  /// app on the app's page (Google Play's `market://details?id=`, the App
  /// Store's review page), then the same page on the web. Empty when this
  /// platform's link is missing or not an https address.
  List<Uri> rateUris({required bool ios}) {
    final Uri? web = _web(ios ? appStore : playStore);
    if (web == null) return const [];
    if (ios) {
      String? id;
      for (final String segment in web.pathSegments) {
        id = RegExp(r'^id(\d+)$').firstMatch(segment)?.group(1) ?? id;
      }
      return [
        if (id != null && web.host.endsWith('apple.com')) Uri.parse('itms-apps://apps.apple.com/app/id$id?action=write-review'),
        web.replace(queryParameters: {...web.queryParameters, 'action': 'write-review'}),
      ];
    }
    final String package = web.host == 'play.google.com' ? (web.queryParameters['id'] ?? '').trim() : '';
    return [
      if (package.isNotEmpty) Uri(scheme: 'market', host: 'details', queryParameters: {'id': package}),
      web,
    ];
  }

  /// Opens this phone's store page to rate the app; false when there is no
  /// link for it, or nothing could open it.
  Future<bool> rate({bool? ios}) async {
    for (final Uri uri in rateUris(ios: ios ?? onIos)) {
      try {
        if (await open(uri)) return true;
      } catch (_) {
        // No app takes it (no Play Store, a simulator): the next one.
      }
    }
    return false;
  }

  static Uri? _web(String link) {
    final Uri? uri = Uri.tryParse(link);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty ? uri : null;
  }

  // ------------------------------------------------- the phone and Firestore

  static FirebaseFirestore Function() db = () => FirebaseFirestore.instance;

  /// Opens [uri] outside the app (the store app, else the browser).
  static Future<bool> Function(Uri uri) open = (Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

  /// The phone's share menu (WhatsApp, SMS...). [origin]: where it points
  /// from on an iPad.
  static Future<void> Function(String text, Rect? origin) shareMenu = (String text, Rect? origin) async {
    await SharePlus.instance.share(ShareParams(text: text, subject: shareSubject.tr, sharePositionOrigin: origin));
  };

  static Map<String, dynamic>? _data;
  static bool _heard = false;
  static StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _subscription;

  /// Whether the listener has had its first answer (a read now is quick).
  static bool get heard => _heard;

  /// Follows settings/appLinks from the app's start (each app's
  /// FireStoreUtils.getSettings), so a change in the admin shows without
  /// an app update.
  static void listen() {
    _subscription ??= db().collection('settings').doc(settingsDoc).snapshots().listen(
      (DocumentSnapshot<Map<String, dynamic>> snapshot) {
        _data = snapshot.data();
        _heard = true;
      },
      onError: (Object _) {},
    );
  }

  /// [app]'s links: the listener's latest, else read now (a tap before its
  /// first answer); none when that fails.
  static Future<AppLinks> of(String app) async {
    if (_heard) return AppLinks.fromSettings(_data, app);
    try {
      final DocumentSnapshot<Map<String, dynamic>> snapshot = await db().collection('settings').doc(settingsDoc).get().timeout(const Duration(seconds: 10));
      return AppLinks.fromSettings(snapshot.data(), app);
    } catch (_) {
      return const AppLinks();
    }
  }

  @visibleForTesting
  static void reset() {
    _subscription?.cancel();
    _subscription = null;
    _data = null;
    _heard = false;
  }
}
