import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:driver/services/localization_service.dart';
import 'package:driver/utils/pdf_latin1.dart';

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

  test('a word used in several places says what those places mean', () {
    // A driver's status and a count, not a kind of payment or a list's title.
    expect(trFR['Online'], 'En ligne');
    expect(trFR['Drivers'], 'Chauffeurs');
    // Orders and settlements are rejected too, not only documents.
    expect(trFR['Rejected'], 'Rejeté');
    expect(trFR['Verified'], 'Vérifié');
    expect(trFR['Pending'], 'En attente');
    // Short enough for the report's period buttons.
    expect(trFR['Daily'], 'Quotidien');
    expect(trFR['Monthly'], 'Mensuel');
    expect(trFR['Yearly'], 'Annuel');
    // A label says one thing, not two choices for the reader.
    for (final String key in const ['Cab', 'Store', 'Worker', 'Route', 'Free', 'Discount', 'Variants', 'Individual', 'Company', 'Proof of delivery']) {
      expect(trFR[key], isNot(contains(' / ')), reason: key);
    }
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
}
