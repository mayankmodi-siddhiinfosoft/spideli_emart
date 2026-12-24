import 'dart:async';

import 'package:customer/lang/app_ar.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/screen_ui/notification_center/notification_bell.dart';
import 'package:customer/screen_ui/travel/travel_widgets.dart';
import 'package:customer/service/localization_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/count_words.dart';
import 'package:customer/widget/live_unread_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// Counted nouns in the app's language (23 Dec 2026): Arabic takes the
/// singular after 11 to 99 ("12 دورة", not "12 دورات"), French after 0 and 1,
/// English after 1; and the words that use it.
void main() {
  setUpAll(() => Get.addTranslations(LocalizationService().keys));
  tearDown(() => Get.locale = const Locale('en', 'US'));

  String plain(String s) => s.replaceAll(RegExp('[\u2066-\u2069]'), '');

  test('which numbers take the singular, per language', () {
    List<int> singulars(String lang) => [for (final int n in [0, 1, 2, 3, 10, 11, 12, 99, 100, 101, 102, 103, 110, 111, 1000]) if (CountWords.singular(n, lang)) n];
    expect(singulars('en'), [1]);
    expect(singulars('fr'), [0, 1]);
    expect(singulars('ar'), [1, 11, 12, 99, 100, 101, 102, 111, 1000]);
    expect([CountWords.singular(1.5, 'en'), CountWords.singular(1.5, 'fr'), CountWords.singular(12.5, 'ar')], [false, true, false]);
  });

  group('Finance: "12 دورة", not "12 دورات" (23 Dec 2026)', () {
    test('FinanceUi.count takes each language\'s form', () {
      expect([FinanceUi.count(1, 'cycle', 'cycles'), FinanceUi.count(12, 'cycle', 'cycles')], ['1 cycle', '12 cycles']);
      Get.locale = const Locale('fr', 'FR');
      expect([FinanceUi.count(0, 'cycle', 'cycles'), FinanceUi.count(1, 'cycle', 'cycles'), FinanceUi.count(12, 'cycle', 'cycles')], ['0 cycle', '1 cycle', '12 cycles']);
      Get.locale = const Locale('ar', 'AR');
      expect([FinanceUi.count(1, 'cycle', 'cycles'), FinanceUi.count(5, 'cycle', 'cycles'), FinanceUi.count(10, 'cycle', 'cycles'), FinanceUi.count(12, 'cycle', 'cycles'), FinanceUi.count(100, 'cycle', 'cycles')],
          ['1 دورة', '5 دورات', '10 دورات', '12 دورة', '100 دورة']);
      expect([FinanceUi.count(24, 'month', 'months'), FinanceUi.count(15, 'member', 'members'), FinanceUi.count(3, 'member', 'members')], ['24 شهر', '15 عضو', '3 أعضاء']);
    });

    test('the tontine sentences with a count read right for any number in Arabic (no noun after the number)', () {
      for (final String key in [
        '@paid of @total members have paid',
        '@n members receive this cycle',
        'Shared between @n members',
        'At most @max cycles.',
        'At least @n members are needed for @n cycles',
        'Each member receives the pot @k times.',
        // F69 (23 Dec 2026): the refusal's example and the plan line.
        'With more cycles than members, the duration must be a multiple of the number of members (e.g. @m members: @list cycles).',
        '@m members · @d cycles · @r rounds: each member receives @amount @r times',
      ]) {
        final String value = arAR[key]!;
        expect(RegExp(r'@\w+ (دورات|أعضاء|مرات)').hasMatch(value), isFalse, reason: '$key: $value');
      }
    });
  });

  group('unread counts: "1 notification non lue", not "1 notifications non lues"', () {
    test('the bell\'s label', () {
      expect([NotificationBell.unreadLabel(1), NotificationBell.unreadLabel(3)], ['1 unread notification', '3 unread notifications']);
      Get.locale = const Locale('fr', 'FR');
      expect([NotificationBell.unreadLabel(1), NotificationBell.unreadLabel(3)], ['1 notification non lue', '3 notifications non lues']);
      Get.locale = const Locale('ar', 'AR');
      expect([NotificationBell.unreadLabel(1), NotificationBell.unreadLabel(5), NotificationBell.unreadLabel(12)], ['1 إشعار غير مقروء', '5 إشعارات غير مقروءة', '12 إشعار غير مقروء']);
    });

    for (final (int count, String french) in [(1, '1 non lu'), (4, '4 non lus'), (150, '99+ non lus')]) {
      testWidgets('a live badge of $count reads "$french" in French, no "(s)"', (tester) async {
        final StreamController<int> counts = StreamController<int>();
        addTearDown(counts.close);
        await tester.pumpWidget(GetMaterialApp(
          theme: DsTheme.light(),
          translations: LocalizationService(),
          locale: const Locale('fr', 'FR'),
          home: Scaffold(body: LiveUnreadBadge(streamKey: 'k', create: () => counts.stream)),
        ));
        counts.add(count);
        await tester.pump();
        await tester.pump();
        expect(find.bySemanticsLabel(french), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp(r'\(s\)')), findsNothing);
      });
    }
  });

  group('Travel: the arrival shows the real day offset', () {
    test('English and French: +1, +2, +3', () {
      expect(plain(trArrival('07:00', 270)), 'arrives 11:30');
      expect(plain(trArrival('21:45', 150)), 'arrives 00:15 (+1)');
      expect(plain(trArrival('22:30', 27 * 60 + 30)), 'arrives 02:00 (+2)');
      expect(plain(trArrival('23:00', 49 * 60)), 'arrives 00:00 (+3)');
      Get.locale = const Locale('fr', 'FR');
      expect(plain(trArrival('22:30', 27 * 60 + 30)), 'arrivée à 02:00 (+2)');
      expect(plain(trArrival('23:00', 49 * 60)), 'arrivée à 00:00 (+3)');
    });

    test('Arabic writes the days out: the next day, two days, 3 days, 11 days', () {
      Get.locale = const Locale('ar', 'AR');
      expect(plain(trArrival('21:45', 150)), 'الوصول 00:15 (اليوم التالي)');
      expect(plain(trArrival('22:30', 27 * 60 + 30)), 'الوصول 02:00 (بعد يومين)');
      expect(plain(trArrival('23:00', 49 * 60)), 'الوصول 00:00 (بعد 3 أيام)');
      expect(plain(trArrival('08:00', 11 * 24 * 60)), 'الوصول 08:00 (بعد 11 يومًا)');
    });
  });
}
