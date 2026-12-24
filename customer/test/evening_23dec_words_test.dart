import 'package:customer/constant/constant.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/screen_ui/subscriptions/one_plan_widgets.dart';
import 'package:customer/service/localization_service.dart';
import 'package:customer/utils/ago_words.dart';
import 'package:customer/utils/customer_notification_record.dart';
import 'package:customer/utils/network_image_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';

/// 23 Dec 2026, evening AVD check, things seen on screen:
/// - Arabic "منذ 9 دقيقة": 3 to 10 minutes (or hours) take the plural.
/// - Store plans: "Prochaine livraison 2026-12-24" (the storage format).
/// - Cards of a store or advert without a picture showed Flutter's error box
///   "No host specified in URI file:///" (empty placeholder setting).
void main() {
  setUpAll(() async {
    await initializeDateFormatting();
    Get.addTranslations(LocalizationService().keys);
  });

  void language(String code, String country) {
    Get.locale = Locale(code, country);
    LocalizationService.followInIntl(Locale(code));
  }

  tearDown(() => language('en', 'US'));

  final DateTime now = DateTime(2026, 12, 23, 20, 0);

  test('Arabic: minutes and hours ago take the plural from 3 to 10', () {
    language('ar', 'AR');
    expect(FinanceUi.ago(now.subtract(const Duration(minutes: 9)), now: now), 'منذ 9 دقائق');
    expect(FinanceUi.ago(now.subtract(const Duration(minutes: 1)), now: now), 'منذ 1 دقيقة');
    expect(FinanceUi.ago(now.subtract(const Duration(minutes: 11)), now: now), 'منذ 11 دقيقة');
    expect(FinanceUi.ago(now.subtract(const Duration(hours: 5)), now: now), 'منذ 5 ساعات');
    expect(FinanceUi.ago(now.subtract(const Duration(hours: 13)), now: now), 'منذ 13 ساعة');
    expect(CustomerNotificationRecord.relativeTime(now.subtract(const Duration(minutes: 4)), now), 'منذ 4 دقائق');
    expect('updated @n mins ago'.trParams({'n': '9'}), 'حُدِّث منذ 9 دقائق');
    expect('updated @n hrs ago'.trParams({'n': '3'}), 'حُدِّث منذ 3 ساعات');
  });

  test('English and French keep their words', () {
    language('en', 'US');
    expect(FinanceUi.ago(now.subtract(const Duration(minutes: 9)), now: now), '9 min ago');
    expect(FinanceUi.ago(now.subtract(const Duration(hours: 5)), now: now), '5 h ago');
    language('fr', 'FR');
    expect(FinanceUi.ago(now.subtract(const Duration(minutes: 9)), now: now), 'Il y a 9 min');
    expect(CustomerNotificationRecord.relativeTime(now.subtract(const Duration(hours: 3)), now), 'Il y a 3 h');
    expect('updated @n mins ago'.trParams({'n': '9'}), 'mis à jour il y a 9 min');
  });

  test('a store plan\'s dates are shown in the app\'s language, not as 2026-12-24', () {
    language('fr', 'FR');
    expect(onePlanDay(DateTime(2026, 12, 24)), allOf(contains('déc.'), contains('24'), isNot(contains('2026-12-24'))));
    language('en', 'US');
    expect(onePlanDay(DateTime(2026, 12, 24)), 'Dec 24, 2026');
  });

  testWidgets('a card without a picture shows a plain box, not Flutter\'s error text', (tester) async {
    final String before = Constant.placeHolderImage;
    Constant.placeHolderImage = '';
    addTearDown(() => Constant.placeHolderImage = before);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Column(children: [
          SizedBox(height: 80, width: 80, child: NetworkImageWidget(imageUrl: '', height: 80, width: 80)),
          SizedBox(height: 80, width: 80, child: NetworkImageWidget(imageUrl: 'file:///', height: 80, width: 80)),
        ]),
      ),
    ));
    await tester.pump();
    expect(find.byIcon(Icons.image_outlined), findsNWidgets(2));
    expect(find.byType(Image), findsNothing);
    expect(find.textContaining('No host specified'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a given error widget still wins', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: NetworkImageWidget(imageUrl: '', errorWidget: Text('own'))));
    expect(find.text('own'), findsOneWidget);
  });

  test('24 Dec: the Finance home\'s "in N days": Arabic 11 to 99 take يومًا (it read "خلال 29 أيام")', () {
    language('ar', 'AR');
    expect('${'In'.tr} 29 ${daysWord(29)}', 'خلال 29 يومًا');
    expect(daysWord(11), 'يومًا');
    expect(daysWord(99), 'يومًا');
    expect(daysWord(7), 'أيام');
    expect(daysWord(10), 'أيام');
    expect(daysWord(120), 'أيام');
    language('fr', 'FR');
    expect(daysWord(29), 'jours');
    language('en', 'US');
    expect(daysWord(29), 'days');
  });
}
