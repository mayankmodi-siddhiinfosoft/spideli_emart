import 'package:spideliprovider/utils/count_words.dart';
import 'dart:developer';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/constant/show_toast_dialog.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/currency_model.dart';
import 'package:spideliprovider/model/provider_subscription_model.dart';
import 'package:spideliprovider/model/provider_subscription_payment_model.dart';
import 'package:spideliprovider/model/provider_subscription_plan_model.dart';
import 'package:spideliprovider/payment/hosted_gateway/hosted_gateways.dart';
import 'package:spideliprovider/services/provider_subscription_service.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/profile/edit_profile_screen.dart';

/// Backs "Client Subscriptions" (client point 114, APP-SPEC-114 §4.1): the
/// plans the provider sells to their own clients, their subscribers and their
/// payments, the three tabs of the provider panel.
class ProviderSubscriptionsController extends GetxController {
  RxBool isLoading = true.obs;
  RxBool plansFailed = false.obs;
  RxBool subscriptionsFailed = false.obs;
  RxBool paymentsFailed = false.obs;

  RxList<ProviderSubscriptionPlanModel> plans = <ProviderSubscriptionPlanModel>[].obs;
  RxList<ProviderSubscriptionModel> subscriptions = <ProviderSubscriptionModel>[].obs;
  RxList<ProviderSubscriptionPaymentModel> payments = <ProviderSubscriptionPaymentModel>[].obs;

  /// Active subscribers per plan id ([ProviderSubscriptionModel.isActiveAt]).
  RxMap<String, int> activeCounts = <String, int>{}.obs;

  /// The provider's `users.regionId` as last read.
  RxString regionId = ''.obs;

  String get providerId => MyAppState.currentUser?.id ?? '';

  /// The provider's zone is a published region: plans can be created
  /// (APP-SPEC-114 §8).
  bool get hasZone => RegionService.isPublished(regionId.value);

  @override
  void onInit() {
    super.onInit();
    load();
  }

  /// Everything the three tabs show, each list on its own: one that cannot
  /// be read does not hide the others.
  Future<void> load() async {
    await RegionService.ensureLoaded();
    await Future.wait([loadZone(), loadPlans(), _loadSubscriptions(), _loadPayments()]);
    isLoading.value = false;
  }

  Future<void> loadZone() async {
    try {
      regionId.value = (await ProviderSubscriptionService.providerZone(providerId)).regionId;
    } catch (e) {
      log('Client subscriptions: zone not read: $e');
      regionId.value = MyAppState.currentUser?.regionId ?? '';
    }
  }

  Future<void> loadPlans() async {
    try {
      plans.value = await ProviderSubscriptionService.plansOf(providerId);
      plansFailed.value = false;
    } catch (e) {
      log('Client subscriptions: plans not read: $e');
      plansFailed.value = true;
    }
  }

  Future<void> _loadSubscriptions() async {
    try {
      subscriptions.value = await ProviderSubscriptionService.subscriptionsOf(providerId);
      activeCounts.value = ProviderSubscriptionModel.activeCountByPlan(subscriptions, DateTime.now());
      subscriptionsFailed.value = false;
    } catch (e) {
      log('Client subscriptions: subscribers not read: $e');
      subscriptionsFailed.value = true;
    }
  }

  Future<void> _loadPayments() async {
    try {
      payments.value = await ProviderSubscriptionService.paymentsOf(providerId);
      paymentsFailed.value = false;
    } catch (e) {
      log('Client subscriptions: payments not read: $e');
      paymentsFailed.value = true;
    }
  }

  /// Offers the plan to clients or stops offering it ([value]); put back
  /// when the write fails.
  Future<void> setEnabled(ProviderSubscriptionPlanModel plan, bool value) async {
    final bool previous = plan.isEnable;
    plan.isEnable = value;
    plans.refresh();
    try {
      await ProviderSubscriptionService.setPlanEnabled(plan.id, value);
    } catch (e) {
      log('Client subscriptions: plan ${plan.id} not switched: $e');
      plan.isEnable = previous;
      plans.refresh();
      ShowToastDialog.showToast('Something went wrong'.tr);
    }
  }

  Future<void> delete(ProviderSubscriptionPlanModel plan) async {
    ShowToastDialog.showLoader('Please wait'.tr);
    try {
      await ProviderSubscriptionService.deletePlan(plan.id);
      plans.remove(plan);
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast('Plan deleted'.tr);
    } catch (e) {
      log('Client subscriptions: plan ${plan.id} not deleted: $e');
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast('Something went wrong'.tr);
    }
  }

  // ---------------------------------------------------------------- Shared with the plan form

  /// Asks the provider to choose their management zone on the profile, as
  /// the provider panel does (APP-SPEC-114 §8). True when they went there.
  static Future<bool> askForZone() async {
    final bool open = await DsDialog.confirm(
      title: 'Choose your management zone'.tr,
      message: 'Your plans are sold in your management zone, in its currency. Choose it on your profile before you create a plan.'.tr,
      confirmLabel: 'Edit Profile'.tr,
      icon: Icons.map_outlined,
    );
    if (open) await openProfile();
    return open;
  }

  /// The profile form, where the provider chooses their management zone.
  static Future<void> openProfile() async {
    await Get.to(() => EditProfileScreen());
  }

  /// The currency of a plan, subscription or payment of [regionId]; the
  /// provider's live currency when that region has none.
  static CurrencyModel? currencyOf(String regionId) => RegionService.currencyForRegion(regionId) ?? RegionService.liveCurrency;

  /// [amount] in the currency of [regionId] ([currencyOf]).
  static String money(num amount, String regionId) => amountShow(amount: amount.toString(), currency: currencyOf(regionId));

  // ---------------------------------------------------------------- Labels

  static String periodLabel(String expiryDay) {
    if (expiryDay == ProviderSubscriptionPlanModel.monthly) return 'Monthly'.tr;
    if (expiryDay == ProviderSubscriptionPlanModel.annual) return 'Annual'.tr;
    final int days = int.tryParse(expiryDay) ?? 0;
    return days > 0 ? '@days days'.trParams({'days': '$days'}) : '-';
  }

  // French takes the singular for 0 ("0 abonné actif"), Arabic for 11 and more (23 Dec 2026).
  static String subscribersLabel(int count) {
    if (count == 1) return '1 active subscriber'.tr;
    return (CountWords.singular(count) ? '@count active subscriber' : '@count active subscribers').trParams({'count': '$count'});
  }

  /// A subscription's status ([ProviderSubscriptionModel.statusAt]) as shown.
  static String statusLabel(String status) {
    switch (status) {
      case ProviderSubscriptionModel.active:
        return 'Active'.tr;
      case ProviderSubscriptionModel.expired:
        return 'Expired'.tr;
      case ProviderSubscriptionModel.cancelled:
        return 'Cancelled'.tr;
      default:
        return status.isEmpty ? '-' : status.capitalizeString();
    }
  }

  static DsTone statusTone(String status) {
    switch (status) {
      case ProviderSubscriptionModel.active:
        return DsTone.success;
      case ProviderSubscriptionModel.cancelled:
        return DsTone.danger;
      default:
        return DsTone.neutral;
    }
  }

  /// How a payment method of APP-SPEC-114 §3.3 is shown: the wallet, else the
  /// gateway's brand (MyCoolPay, MyPVIT, Sebpay, PI-SPI).
  static String paymentMethodLabel(String method) {
    final String key = method.trim();
    if (key.isEmpty) return '-';
    if (key.toLowerCase() == 'wallet') return 'Wallet'.tr;
    final HostedGateway? gateway = HostedGateways.all.where((g) => g.financeKey == key.toLowerCase() || g.method == key).firstOrNull;
    return gateway?.label ?? PaymentMethodLabel.of(key);
  }
}
