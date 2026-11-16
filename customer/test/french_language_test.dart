import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:customer/lang/app_en.dart';
import 'package:customer/lang/app_fr.dart';
import 'package:customer/models/language_model.dart';
import 'package:customer/service/localization_service.dart';
import 'package:customer/utils/address_type_label.dart';
import 'package:customer/utils/pdf_latin1.dart';

/// French is one of the app's languages, never its default. Its file comes from
/// a translator, so it is checked the way a screen would use it.
void main() {
  // `name@example.com` is an address, not a placeholder.
  final RegExp placeholder = RegExp(r'(?<![\w.])@[A-Za-z_]\w*|\{\d*\}|%s');
  List<String> placeholdersOf(String text) => placeholder.allMatches(text).map((m) => m[0]!).toList()..sort();

  test('every English word has its French', () {
    final List<String> missing = enUS.keys.where((key) => !frFR.containsKey(key)).toList();
    expect(missing, isEmpty, reason: 'Missing from lib/lang/app_fr.dart:\n${missing.join('\n')}');
  });

  test('a French word keeps the placeholders of its English', () {
    final List<String> wrong = frFR.keys.where((key) => enUS.containsKey(key) && !listEquals(placeholdersOf(frFR[key]!), placeholdersOf(enUS[key]!))).toList();
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('no French word shows a backslash on the screen', () {
    final List<String> wrong = frFR.keys.where((key) => frFR[key]!.contains(r'\')).toList();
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

    final List<String> wrong = frFR.keys.where((key) => frFR[key] != key && isWrong(frFR[key]!)).toList();
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('a status saved on a record stays in English: the panels and other apps read it', () {
    final RegExp translated = RegExp(r'''(paymentStatus|couponType\.value)\s*[:=]\s*['"][^'"]+['"]\s*\.tr''');
    final List<String> found = [
      for (final File file in Directory('lib').listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart'))
          for (final String line in file.readAsLinesSync())
            if (!line.trimLeft().startsWith('//') && translated.hasMatch(line)) '${file.path}: ${line.trim()}',
    ];
    expect(found, isEmpty, reason: found.join('\n'));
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

  test('a word with two meanings has a key for each, so French can tell them apart', () {
    expect(frFR['Home'], 'Accueil');
    expect(frFR['Home address'], 'Domicile');
    expect(frFR['Off'], 'De réduction');
    expect(frFR['Turned off'], 'Désactivé');
    expect(frFR['Rate'], 'Tarif');
    expect(frFR['Exchange rate'], 'Taux');
    // English reads the same as it always did.
    expect(enUS['Home address'], 'Home');
    expect(enUS['Turned off'], 'Off');
    expect(enUS['Exchange rate'], 'Rate');
    final RegExp discountWordOnASetting = RegExp(r'''['"]On['"]\.tr\s*:\s*['"]Off['"]\.tr''');
    final List<String> found = [
      for (final File file in Directory('lib').listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart'))
          for (final String line in file.readAsLinesSync())
            if (discountWordOnASetting.hasMatch(line)) '${file.path}: ${line.trim()}',
    ];
    expect(found, isEmpty, reason: found.join('\n'));
  });

  test('a saved address shows its type in the chosen language, whichever way it was saved', () {
    Get.addTranslations(LocalizationService().keys);
    Get.fallbackLocale = LocalizationService.locale;
    Get.locale = const Locale('fr');
    expect(addressTypeLabel('Home'), 'Domicile');
    expect(addressTypeLabel('Work'), 'Travail');
    expect(addressTypeLabel('other'), 'Autre');
    expect(addressTypeLabel('Other'), 'Autre');
    expect(addressTypeLabel('Grandma'), 'Grandma');
    Get.locale = LocalizationService.locale;
    expect(addressTypeLabel('Home'), 'Home');
    expect(addressTypeLabel('other'), 'Other');
    expect(addressTypeLabel(null), '');
  });

  test('the language chooser reads the flag the admin panel saves', () {
    expect(LanguageModel.fromJson({'slug': 'fr', 'flag': 'flag.png'}).image, 'flag.png');
    expect(LanguageModel.fromJson({'slug': 'fr', 'image': 'image.png', 'flag': 'flag.png'}).image, 'image.png');
  });

  test('French punctuation reaches the PDF fonts, Arabic is left to the caller', () {
    expect(pdfLatin1('Date d’expiration…'), "Date d'expiration...");
    expect(pdfLatin1('Œuvre – cœur — “oui”'), 'OEuvre - coeur - "oui"');
    expect(pdfLatin1('Numéro de téléphone « été »'), 'Numéro de téléphone « été »');
    expect(pdfLatin1('شكرا'), 'شكرا');
  });
}
