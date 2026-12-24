import 'dart:io';

import 'package:driver/app/widgets/order_ui.dart';
import 'package:driver/services/localization_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// French words seen on the emulator (22-23 Dec 2026): the history tabs read
/// "Terminées" beside "Annulé", and the parcel and rental pages said "le prix
/// de la course" (a ride).
void main() {
  setUpAll(() {
    Get.addTranslations(LocalizationService().keys);
    Get.fallbackLocale = LocalizationService.locale;
  });
  tearDown(() => Get.locale = LocalizationService.locale);

  // The tabs of the cab and rental histories and the company owner's cab,
  // rental and store order lists; the export sheet's headings too.
  const List<String> tabs = ['On Going', 'Completed', 'Cancelled'];

  test('French: the tabs agree with the rides, rentals and orders they list', () {
    Get.locale = const Locale('fr');
    expect(tabs.map(OrderUi.tabLabel), ['En cours d’exécution', 'Terminées', 'Annulées']);
    // "Cancelled" alone names one parcel or project, and the parcel tabs
    // ("Livré à destination"): it stays as it was.
    expect('Cancelled'.tr, 'Annulé');
    expect('Delivered'.tr, 'Livré à destination');
  });

  test('Arabic: the tabs agree too', () {
    Get.locale = const Locale('ar');
    expect(tabs.map(OrderUi.tabLabel), ['جارية', 'مكتملة', 'ملغاة']);
  });

  test('English is unchanged', () {
    Get.locale = const Locale('en', 'US');
    expect(tabs.map(OrderUi.tabLabel), tabs);
  });

  test('French: the commission note names a shipment on parcel pages and a rental on rental pages', () {
    Get.locale = const Locale('fr');
    String note(String path) {
      final String source = File(path).readAsStringSync();
      final Match? m = RegExp(r'"(Note ?: Admin commission will be debited[^"]*)"\.tr').firstMatch(source);
      expect(m, isNotNull, reason: path);
      // The key as Dart reads the literal.
      return m![1]!.replaceAll(r'\n', '\n');
    }

    final String parcel = note('lib/app/parcel_screen/parcel_order_details.dart').tr;
    final String rental = note('lib/app/rental_service/rental_order_details_screen.dart').tr;
    final String ride = note('lib/app/cab_screen/cab_order_details.dart').tr;
    expect(parcel, contains('le prix de l’envoi'));
    expect(rental, contains('le prix de la location'));
    expect(ride, contains('le prix de la course'));
    expect(parcel, isNot(contains('course')));
    expect(rental, isNot(contains('course')));

    Get.locale = const Locale('ar');
    expect(note('lib/app/parcel_screen/parcel_order_details.dart').tr, contains('سعر الشحن'));
    expect(note('lib/app/rental_service/rental_order_details_screen.dart').tr, contains('سعر الإيجار'));
  });

  test('every history tab bar beside "Completed" draws its titles with OrderUi.tabLabel', () {
    for (final String path in const [
      'lib/app/cab_screen/cab_order_list_screen.dart',
      'lib/app/rental_service/rental_order_list_screen.dart',
      'lib/app/owner_screen/owner_order_list.dart',
    ]) {
      final String source = File(path).readAsStringSync();
      final List<String> bars = RegExp(r'tabs: controller\.(\w+)\.map\((.*?)\)\.toList\(\)').allMatches(source).map((m) => '${m[1]} ${m[2]}').toList();
      for (final String bar in bars) {
        expect(bar.contains('parcel') || bar.endsWith('OrderUi.tabLabel'), isTrue, reason: '$path: $bar');
      }
      expect(bars, isNotEmpty, reason: path);
    }
    expect(File('lib/app/widgets/export_orders_pdf_button.dart').readAsStringSync(), isNot(contains('choice.key.tr')));
  });
}
