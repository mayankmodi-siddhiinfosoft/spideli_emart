import 'dart:developer';

import 'package:customer/models/referral_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/utils/finance_section.dart';
import 'package:customer/utils/referral_rules.dart';
import 'package:customer/utils/region_service.dart';
import '../service/fire_store_utils.dart';
import 'package:get/get.dart';

class ReferFriendController extends GetxController {
  ReferFriendController({this.section});

  /// The service the page was opened from; null from Spideli Finance and from
  /// the home menu bar's Profile before a service is opened (client point 72).
  final SectionModel? section;

  Rx<ReferralModel> referralModel = ReferralModel().obs;

  /// The reward shown: [section]'s, else the rewards of every service.
  final Rx<ReferralReward> reward = ReferralReward.none.obs;

  RxBool isLoading = true.obs;

  /// The customer's code; '' when it could not be read or made.
  String get code => (referralModel.value.referralCode ?? '').trim();

  @override
  void onInit() {
    super.onInit();
    getData();
  }

  Future<void> getData() async {
    try {
      final (ReferralModel? own, ReferralReward shown) = await (FireStoreUtils.ensureOwnReferral(), _reward()).wait;
      if (own != null) referralModel.value = own;
      reward.value = shown;
    } catch (e, s) {
      log('ReferFriendController.getData $e $s');
    } finally {
      isLoading.value = false;
    }
  }

  Future<ReferralReward> _reward() async {
    final SectionModel? open = section;
    if (open != null && !FinanceSection.isFinance(open)) return ReferralReward.of(section: open);
    try {
      return ReferralReward.of(sections: await FireStoreUtils.getSections(), customerRegions: RegionService.customerRegionIds);
    } catch (e) {
      log('ReferFriendController: the services could not be read: $e');
      return ReferralReward.none;
    }
  }
}
