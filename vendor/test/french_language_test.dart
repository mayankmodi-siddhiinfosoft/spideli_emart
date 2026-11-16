import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:vendor/lang/app_en.dart';
import 'package:vendor/lang/app_fr.dart';
import 'package:vendor/service/localization_service.dart';
import 'package:vendor/utils/pdf_latin1.dart';

/// French is one of the app's languages, never its default. Its file comes from
/// a translator, so it is checked the way a screen would use it.
void main() {
  // `name@example.com` is an address, not a placeholder.
  final RegExp placeholder = RegExp(r'(?<![\w.])@[A-Za-z_]\w*|\{\d*\}|%s');
  List<String> placeholdersOf(String text) => placeholder.allMatches(text).map((m) => m[0]!).toList()..sort();

  test('every English word has its French', () {
    final List<String> missing = enUS.keys.where((key) => !trFR.containsKey(key)).toList();
    expect(missing, isEmpty, reason: 'Missing from lib/lang/app_fr.dart:\n${missing.join('\n')}');
  });

  test('a French word keeps the placeholders of its English', () {
    final List<String> wrong = trFR.keys.where((key) => enUS.containsKey(key) && !listEquals(placeholdersOf(trFR[key]!), placeholdersOf(enUS[key]!))).toList();
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('no French word shows a backslash on the screen', () {
    final List<String> wrong = trFR.keys.where((key) => trFR[key]!.contains(r'\')).toList();
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('no French word kept its English, or the broken spelling of a machine pass', () {
    final RegExp english = RegExp(r"\b(the|your|you|with|will|this|that|please|have|has|been|should|and|for|are|was|not|can|than|their|our|from|when|after|before|must)\b", caseSensitive: false);
    final RegExp broken = RegExp(r"ouder|passwoud|effoutless|perfoum|platfoum|categouy|inventouy|foumat|foumule|empouter|impout|expout|\bfou\b|\bmoue\b|\bwouk\b|\bAutal\b|\bAuus\b|Envoyering|Fermerd|Publierd|Renouvelered|Taxees|enregistrerd|modifierd|Google Lecture|App Établissement");
    // A placeholder (@from) is not a word.
    bool isWrong(String text) {
      final String words = text.replaceAll(RegExp(r'@\w+'), '');
      return english.hasMatch(words) || broken.hasMatch(words);
    }

    final List<String> wrong = trFR.keys.where((key) => trFR[key] != key && isWrong(trFR[key]!)).toList();
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('a word used as a status reads as a status', () {
    // The store's hours: open or closed, not the action of opening.
    expect(trFR['Open'], 'Ouvert');
    expect(trFR['Closed'], 'Fermé');
    expect(trFR['Close'], 'Fermer');
  });

  test('the language chosen in the app shows French, and English stays the default', () {
    expect(LocalizationService.locale, const Locale('en', 'US'));
    Get.addTranslations(LocalizationService().keys);
    Get.fallbackLocale = LocalizationService.locale;
    // The chooser passes the slug of `settings/languages`.
    Get.locale = const Locale('fr');
    expect('Cancel'.tr, 'Annuler');
    Get.locale = const Locale('en');
    expect('Cancel'.tr, 'Cancel');
    Get.locale = LocalizationService.locale;
    expect('Cancel'.tr, 'Cancel');
  });

  test('French punctuation reaches the PDF fonts, Arabic is left to the caller', () {
    expect(pdfLatin1('Date d’expiration…'), "Date d'expiration...");
    expect(pdfLatin1('Œuvre – cœur — “oui”'), 'OEuvre - coeur - "oui"');
    expect(pdfLatin1('Numéro de téléphone « été »'), 'Numéro de téléphone « été »');
    expect(pdfLatin1('شكرا'), 'شكرا');
  });

  test('the saved language comes back at start-up, one without words does not', () {
    final _RecordingService service = _RecordingService();
    service.restoreSaved('');
    service.restoreSaved(null);
    service.restoreSaved('xx');
    expect(service.changed, isEmpty);
    service.restoreSaved('fr');
    expect(service.changed, ['fr']);
  });
}

class _RecordingService extends LocalizationService {
  final List<String> changed = [];

  @override
  void changeLocale(String lang) => changed.add(lang);
}
