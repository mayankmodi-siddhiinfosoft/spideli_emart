import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// Whether the app may be used as it is.
enum UpdateNeed { none, required }

/// The app's latest version in Apple's App Store.
class StoreRelease {
  final String version;
  final String url;

  /// The oldest iOS it runs on ('' when not said).
  final String minimumOs;

  const StoreRelease({required this.version, this.url = '', this.minimumOs = ''});
}

/// The app installed on this phone.
class InstalledApp {
  final String version;
  final String build;

  /// The Android package name or the iOS bundle id.
  final String id;

  const InstalledApp({required this.version, this.build = '', this.id = ''});

  /// "1.0.7 (12)", or "1.0.7" without a build number.
  String get label => build.isEmpty || build == version ? version : '$version ($build)';
}

/// Client point 81 (22 Dec 2026): users must update the app once a newer
/// version is in the store; the store decides, there is nothing to set in
/// the admin panel (whose "App Version" was only ever shown, never compared).
///
/// * Android: Google Play's in-app update. When Play has a newer version,
///   Play's full-screen update starts at once; leaving it, or a failure,
///   keeps the app on the "Update required" screen. A build Play did not
///   install (a test APK) or a phone without Play cannot ask, and opens.
/// * iOS: the App Store's version of this bundle id (Apple's lookup), newer
///   than this one and able to run on this iOS.
///
/// Whatever cannot be read (offline, slow, no store listing) never blocks:
/// the next start asks again. Identical in the five apps (lib/utils).
abstract final class AppUpdate {
  static const Duration readLimit = Duration(seconds: 6);

  /// How long a running app goes without asking again when it comes back to
  /// the front.
  static const Duration recheckAfter = Duration(hours: 6);

  // ---------------------------------------------------------------- seams
  static bool Function() isAndroid = () => Platform.isAndroid;
  static bool Function() isIOS = () => Platform.isIOS;
  static Future<AppUpdateInfo> Function() playCheck = InAppUpdate.checkForUpdate;
  static Future<AppUpdateResult> Function() playUpdate = InAppUpdate.performImmediateUpdate;
  static Future<InstalledApp> Function() installedSource = _installed;
  static Future<StoreRelease?> Function(String bundleId) appStoreRelease = _lookup;

  /// This phone's iOS version ("17.4").
  static String Function() iosVersion = () => _osNumber(Platform.operatingSystemVersion);
  static Future<bool> Function(Uri uri) open = (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);
  static DateTime Function() now = DateTime.now;

  static InstalledApp? _installedApp;
  static StoreRelease? _release;

  /// The store's last answer and when it came (errors and time-outs give
  /// none, so they are asked again).
  static UpdateNeed? _answer;
  static DateTime? _answeredAt;
  static Future<UpdateNeed>? _running;
  static int _screens = 0;

  /// True while the "Update required" screen is shown: notification taps
  /// (and the Driver's incoming offers) open nothing over it.
  static bool get blocking => _screens > 0;

  /// Called by the "Update required" screen.
  static void screenShown() => _screens++;
  static void screenGone() => _screens = _screens > 0 ? _screens - 1 : 0;

  /// The installed app (read once).
  static Future<InstalledApp> installed() async => _installedApp ??= await installedSource();

  /// "1.0.7 (12)": the version shown in the profile screens; '' when it
  /// cannot be read.
  static Future<String> installedLabel() async {
    try {
      return (await installed()).label;
    } catch (e) {
      log('app version: $e');
      return '';
    }
  }

  /// For the first screen, which may run again (offline, a profile that
  /// could not be read): the store's answer of the last [recheckAfter], else
  /// [check].
  static Future<UpdateNeed> atStart({Duration limit = readLimit}) {
    final UpdateNeed? answer = _answer;
    final DateTime? at = _answeredAt;
    if (answer != null && at != null && now().difference(at) < recheckAfter) return Future<UpdateNeed>.value(answer);
    return check(limit: limit);
  }

  /// Whether this version must be updated before the app can be used. On
  /// Android, Play's update has already been offered when this answers
  /// [UpdateNeed.required]. A check already running is shared.
  static Future<UpdateNeed> check({Duration limit = readLimit}) => _running ??= _check(limit).whenComplete(() => _running = null);

  static UpdateNeed _answered(UpdateNeed need) {
    _answer = need;
    _answeredAt = now();
    return need;
  }

  static Future<UpdateNeed> _check(Duration limit) async {
    try {
      if (isAndroid()) return await _checkPlay(limit);
      if (isIOS()) return await _checkAppStore(limit);
    } catch (e) {
      log('update check: $e');
    }
    return UpdateNeed.none;
  }

  static Future<UpdateNeed> _checkPlay(Duration limit) async {
    final AppUpdateInfo info;
    try {
      info = await playCheck().timeout(limit);
    } catch (e) {
      // Not installed by Play (ERROR_APP_NOT_OWNED), no Play, offline.
      log('Play update check: $e');
      return UpdateNeed.none;
    }
    switch (info.updateAvailability) {
      case UpdateAvailability.updateAvailable:
      case UpdateAvailability.developerTriggeredUpdateInProgress:
        // An update the phone can install, or one already under way (the app
        // was closed during it): Play's full-screen update, at once. The
        // answer is kept first: leaving Play's screen brings the app back
        // to the front, which must not ask again.
        _answered(UpdateNeed.required);
        if (info.immediateUpdateAllowed || info.updateAvailability == UpdateAvailability.developerTriggeredUpdateInProgress) {
          if (await _runPlayUpdate() == AppUpdateResult.success) return _answered(UpdateNeed.none);
        }
        return UpdateNeed.required;
      case UpdateAvailability.updateNotAvailable:
        return _answered(UpdateNeed.none);
      case UpdateAvailability.unknown:
        return UpdateNeed.none;
    }
  }

  /// Play's full-screen update: success when it went through (Play restarts
  /// the app itself, so this rarely answers), userDeniedUpdate when left,
  /// inAppUpdateFailed when it could not run.
  static Future<AppUpdateResult> _runPlayUpdate() async {
    try {
      return await playUpdate();
    } catch (e) {
      log('Play update: $e');
      return AppUpdateResult.inAppUpdateFailed;
    }
  }

  static Future<UpdateNeed> _checkAppStore(Duration limit) async {
    final InstalledApp app = await installed();
    if (app.id.isEmpty || app.version.isEmpty) return UpdateNeed.none;
    final StoreRelease? release = await _within(appStoreRelease(app.id), limit);
    if (release == null) return UpdateNeed.none;
    _release = release;
    return _answered(needsUpdate(installed: app.version, store: release.version, minimumOs: release.minimumOs, os: iosVersion()) ? UpdateNeed.required : UpdateNeed.none);
  }

  /// Whether the [store] version is newer than the [installed] one and runs
  /// on this [os] (an iPhone too old for it keeps its version).
  static bool needsUpdate({required String installed, required String store, String minimumOs = '', String os = ''}) {
    if (installed.trim().isEmpty || store.trim().isEmpty) return false;
    if (compare(store, installed) <= 0) return false;
    if (minimumOs.trim().isNotEmpty && os.trim().isNotEmpty && compare(os, minimumOs) < 0) return false;
    return true;
  }

  /// Compares dotted versions number by number ("1.0.10" > "1.0.9", "1.1" ==
  /// "1.1.0"); a build after '+' and anything not a number are left out.
  static int compare(String a, String b) {
    List<int> parts(String v) => [for (final String p in v.trim().split('+').first.split('.')) int.tryParse(RegExp(r'^\d+').stringMatch(p.trim()) ?? '') ?? 0];
    final List<int> x = parts(a), y = parts(b);
    for (int i = 0; i < (x.length > y.length ? x.length : y.length); i++) {
      final int d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
      if (d != 0) return d.sign;
    }
    return 0;
  }

  /// The "Update" button: Play's update again on Android (left again, the
  /// screen stays), the store's page when that cannot run; the App Store's
  /// page on iOS. False when nothing could be opened.
  static Future<bool> update() async {
    try {
      final InstalledApp app = await installed();
      if (isAndroid()) {
        try {
          final AppUpdateInfo info = await playCheck().timeout(readLimit);
          if (info.updateAvailability == UpdateAvailability.updateAvailable || info.updateAvailability == UpdateAvailability.developerTriggeredUpdateInProgress) {
            final AppUpdateResult result = await _runPlayUpdate();
            if (result != AppUpdateResult.inAppUpdateFailed) return true;
          }
        } catch (e) {
          log('Play update again: $e');
        }
        if (app.id.isEmpty) return false;
        if (await _open(Uri.parse('market://details?id=${app.id}'))) return true;
        return await _open(Uri.https('play.google.com', '/store/apps/details', {'id': app.id}));
      }
      if (isIOS()) {
        final String url = _release?.url ?? '';
        if (url.isNotEmpty && await _open(Uri.parse(url))) return true;
        if (app.id.isEmpty) return false;
        final StoreRelease? release = await _within(appStoreRelease(app.id), readLimit);
        if (release != null && release.url.isNotEmpty) return await _open(Uri.parse(release.url));
      }
    } catch (e) {
      log('update: $e');
    }
    return false;
  }

  /// [future]'s value, or null once [limit] has passed.
  static Future<T?> _within<T>(Future<T?> future, Duration limit) async {
    try {
      return await future.timeout(limit);
    } on TimeoutException {
      return null;
    }
  }

  static Future<bool> _open(Uri uri) async {
    try {
      return await open(uri);
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------- while the app runs
  static _Resumed? _watcher;

  /// Asks again when the app comes back to the front after [recheckAfter]
  /// (an app left open for days); [onRequired] shows the "Update required"
  /// screen.
  static void watch(void Function() onRequired) {
    _watcher?.stop();
    _watcher = _Resumed(() async {
      final DateTime? last = _answeredAt;
      if (_running != null || (last != null && now().difference(last) < recheckAfter)) return;
      if (await check() == UpdateNeed.required) onRequired();
    })
      ..start();
  }

  @visibleForTesting
  static void reset() {
    _watcher?.stop();
    _watcher = null;
    _installedApp = null;
    _release = null;
    _answer = null;
    _answeredAt = null;
    _running = null;
    _screens = 0;
    isAndroid = () => Platform.isAndroid;
    isIOS = () => Platform.isIOS;
    playCheck = InAppUpdate.checkForUpdate;
    playUpdate = InAppUpdate.performImmediateUpdate;
    installedSource = _installed;
    appStoreRelease = _lookup;
    iosVersion = () => _osNumber(Platform.operatingSystemVersion);
    open = (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);
    now = DateTime.now;
  }

  @visibleForTesting
  static void resumedForTest() => _watcher?.didChangeAppLifecycleState(AppLifecycleState.resumed);

  // ---------------------------------------------------------------- reads
  static Future<InstalledApp> _installed() async {
    final PackageInfo p = await PackageInfo.fromPlatform();
    return InstalledApp(version: p.version, build: p.buildNumber, id: p.packageName);
  }

  /// The App Store's listing of [bundleId] (Apple's public lookup): the
  /// worldwide store first, then Cameroon's, where the app may be listed
  /// only. Null when it is in neither or cannot be read.
  static Future<StoreRelease?> _lookup(String bundleId) async {
    for (final String country in const ['', 'cm']) {
      try {
        final Uri uri = Uri.https('itunes.apple.com', '/lookup', {'bundleId': bundleId, if (country.isNotEmpty) 'country': country});
        final HttpClient client = HttpClient()..connectionTimeout = readLimit;
        try {
          final HttpClientRequest request = await client.getUrl(uri);
          final HttpClientResponse response = await request.close().timeout(readLimit);
          if (response.statusCode != 200) continue;
          final StoreRelease? release = parseLookup(await response.transform(utf8.decoder).join().timeout(readLimit));
          if (release != null) return release;
        } finally {
          client.close(force: true);
        }
      } catch (e) {
        log('App Store lookup: $e');
      }
    }
    return null;
  }

  /// The first result of Apple's lookup [body]; null without one.
  static StoreRelease? parseLookup(String body) {
    try {
      final Object? json = jsonDecode(body);
      if (json is! Map) return null;
      final Object? results = json['results'];
      if (results is! List || results.isEmpty || results.first is! Map) return null;
      final Map first = results.first as Map;
      final String version = '${first['version'] ?? ''}'.trim();
      if (version.isEmpty) return null;
      return StoreRelease(version: version, url: '${first['trackViewUrl'] ?? ''}'.trim(), minimumOs: '${first['minimumOsVersion'] ?? ''}'.trim());
    } catch (_) {
      return null;
    }
  }

  /// "Version 17.4 (Build 21E213)" -> "17.4".
  static String _osNumber(String raw) => RegExp(r'\d+(\.\d+)*').stringMatch(raw) ?? '';
}

class _Resumed with WidgetsBindingObserver {
  final Future<void> Function() onResumed;

  _Resumed(this.onResumed);

  void start() => WidgetsBinding.instance.addObserver(this);

  void stop() => WidgetsBinding.instance.removeObserver(this);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(onResumed());
  }
}
