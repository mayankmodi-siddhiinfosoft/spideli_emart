import 'package:customer/models/vendor_subscription_model.dart';
import 'package:customer/screen_ui/subscriptions/store_plans_section.dart';
import 'package:customer/service/localization_service.dart';
import 'package:customer/utils/store_subscription_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';

/// 23 Dec 2026 (AVD, PLAN_114 PS-SP-1): a store plan's card and sheet in
/// French showed "5000 FCFA / 7 days", "Validité 7 days" and
/// "Quotidien · Mon, Tue, Wed…": the plan's length in days and its delivery
/// days had no words in French or Arabic.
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

  VendorSubscriptionPlanModel plan(Map<String, dynamic> extra) =>
      VendorSubscriptionPlanModel.fromJson({'id': 'p', 'title': 'Bread basket', 'price': '5000', 'expiryDay': '7', ...extra});

  test('a plan of 7 days: its length in the app\'s language', () {
    language('en', 'US');
    expect(StoreSubscriptionService.periodLabel('7').tr, '7 days');
    expect(StoreSubscriptionService.periodLabel('1').tr, '1 day');
    language('fr', 'FR');
    expect(StoreSubscriptionService.periodLabel('7').tr, '7 jours');
    expect(StoreSubscriptionService.periodLabel('30').tr, 'Mensuel');
    language('ar', 'AR');
    expect(StoreSubscriptionService.periodLabel('7').tr, '7 أيام');
    expect(StoreSubscriptionService.periodLabel('14').tr, '14 يوم');
  });

  test('the delivery days in the app\'s language', () {
    final VendorSubscriptionPlanModel p = plan({'frequency': 'daily', 'deliveryDays': ['Monday', 'Tuesday', 'Saturday']});
    language('en', 'US');
    expect(storePlanScheduleText(p), 'Daily  ·  Mon, Tue, Sat');
    language('fr', 'FR');
    expect(storePlanScheduleText(p), 'Quotidien  ·  lun., mar., sam.');
    language('ar', 'AR');
    expect(storePlanScheduleText(p), allOf(contains('الاثنين'), contains('الثلاثاء'), contains('السبت'), isNot(contains('Mon'))));
  });

  test('the sheet\'s "Delivery days": whole day names in the app\'s language', () {
    language('en', 'US');
    expect(VendorSubscriptionPlanModel.weekdays.map(storePlanDayName).join(', '), 'Monday, Tuesday, Wednesday, Thursday, Friday, Saturday, Sunday');
    language('fr', 'FR');
    expect(['Monday', 'Sunday'].map(storePlanDayName).toList(), ['lundi', 'dimanche']);
    language('ar', 'AR');
    expect(storePlanDayName('Friday'), 'الجمعة');
    expect(storePlanDayName('Someday'), 'Someday');
  });
}
