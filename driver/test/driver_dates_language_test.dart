import 'package:driver/constant/constant.dart';
import 'package:driver/lang/app_fr.dart';
import 'package:driver/services/localization_service.dart';
import 'package:driver/utils/order_history_export.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

/// 23 Dec 2026, evening AVD check: in French the Driver's order cards read
/// "23 Dec 2026, 06:57 PM" (the app never told intl its language, unlike the
/// Provider and Worker apps), and a completed cab ride read "Livraison
/// clôturée".
void main() {
  setUpAll(() async => initializeDateFormatting());
  tearDown(() => Intl.defaultLocale = null);

  final DateTime at = DateTime(2026, 12, 23, 18, 57);

  test('dates follow the app\'s language', () {
    LocalizationService.followInIntl(const Locale('fr'));
    expect(DateFormat('dd MMM yyyy, hh:mm a').format(at), allOf(contains('déc.'), isNot(contains('Dec'))));
    LocalizationService.followInIntl(const Locale('en'));
    expect(DateFormat('dd MMM yyyy, hh:mm a').format(at), '23 Dec 2026, 06:57 PM');
  });

  test('a language intl does not know stays English', () {
    LocalizationService.followInIntl(const Locale('xx'));
    expect(Intl.defaultLocale, isNull);
    expect(DateFormat('dd MMM yyyy').format(at), '23 Dec 2026');
  });

  test('file names and stored times stay in Latin digits and English', () {
    LocalizationService.followInIntl(const Locale('ar'));
    expect(orderExportFileName(ExportDateRange(DateTime(2026, 12, 1), at)), 'orders_2026-12-01_2026-12-23.pdf');
    final DateTime t = Constant.stringToDate('09:30 AM');
    expect([t.hour, t.minute], [9, 30]);
  });

  test('French: a completed order of any kind (a cab ride too) reads "Terminée"', () {
    expect(trFR['Order Completed'], 'Terminée');
  });
}
