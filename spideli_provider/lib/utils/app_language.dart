import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/localization_service.dart';
import 'package:spideliprovider/services/preferences.dart';
import 'package:spideliprovider/utils/default_language.dart';

/// The language of this start (spec F26), decided in `main()` before the first
/// screen and never changed under an open screen. The rule is [DefaultLanguage].
///
/// Only the language screen saves a choice (`Preferences.languageKey`). The
/// admin's default is never saved as one: it is kept apart
/// (`Preferences.languageSettingsKey`), for a start without a connection.
class AppLanguage {
  AppLanguage._();

  /// How long the first screen waits for `settings/languages`.
  static const Duration readLimit = Duration(seconds: 3);

  /// The locale the app opens in.
  static Locale startLocale = LocalizationService.locale;

  /// The slug in use now: the language screen shows it as selected.
  static String get inUse => (Get.locale ?? startLocale).languageCode;

  /// The slugs this app has words for.
  static Set<String> get texts => {for (final String key in LocalizationService().keys.keys) key.split('_').first};

  /// Sets [startLocale]. Waits for the settings (at most [limit]), also with a
  /// choice: it counts only while it is active now. Not read in time, the last
  /// ones read decide. What is read is kept for the next start, also when it
  /// comes too late for this one. Never throws.
  static Future<void> prepare({Future<Object?> Function()? read, Duration limit = readLimit}) async {
    Locale locale = LocalizationService.locale;
    try {
      final Set<String> words = texts;
      final String? chosen = DefaultLanguage.chosen(Preferences.getString(Preferences.languageKey));
      final DefaultLanguage? last = DefaultLanguage.decode(Preferences.getString(Preferences.languageSettingsKey));
      final DefaultLanguage? settings = await _refresh(read ?? _read).timeout(limit, onTimeout: () => null) ?? last;
      final String? slug = DefaultLanguage.resolve(chosen: chosen, settings: settings, texts: words);
      if (slug != null) locale = Locale(slug);
    } catch (e) {
      debugPrint('Default language: $e');
    }
    startLocale = locale;
  }

  /// The settings as read now, kept for the next start; null when not read.
  static Future<DefaultLanguage?> _refresh(Future<Object?> Function() read) async {
    try {
      final DefaultLanguage settings = DefaultLanguage.fromData(await read());
      await Preferences.setString(Preferences.languageSettingsKey, settings.encode());
      return settings;
    } catch (e) {
      debugPrint('Default language not read: $e');
      return null;
    }
  }

  static Future<Object?> _read() async {
    final snapshot = await FireStoreUtils.firestore.collection(Setting).doc('languages').get();
    // Offline, "missing" only means never read: what was kept stays.
    if (!snapshot.exists && snapshot.metadata.isFromCache) throw StateError('settings/languages: offline');
    return snapshot.data();
  }
}
