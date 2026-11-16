import 'dart:developer';

import 'package:driver/models/user_model.dart';
import 'package:driver/utils/driver_bonus.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:get/get.dart';

/// The Bonuses screen (client point 104): what the admin panel's job wrote for
/// this driver. The job refreshes it twice a day, so one read is enough; pull
/// down reads it again.
class DriverBonusController extends GetxController {
  final RxBool isLoading = true.obs;
  final RxBool loadFailed = false.obs;

  final Rx<DriverLevel> level = DriverLevel.bronze.obs;
  final Rx<DriverBonusProgress> progress = DriverBonusProgress.empty.obs;
  final RxList<DriverBonusResult> results = <DriverBonusResult>[].obs;

  /// A company's driver: the bonus reaches the company owner's wallet.
  final RxBool paidToCompany = false.obs;
  String? regionId;

  @override
  void onInit() {
    load();
    super.onInit();
  }

  Future<void> load() async {
    final String uid = FireStoreUtils.getCurrentUid();
    loadFailed.value = false;
    try {
      final (DriverBonusProgress current, List<DriverBonusResult> past, UserModel? me) = await (
        FireStoreUtils.getDriverBonusProgress(uid),
        FireStoreUtils.getDriverBonusResults(uid),
        FireStoreUtils.getUserProfile(uid),
      ).wait;
      progress.value = current;
      results.assignAll(past);
      level.value = DriverLevel.of(me?.driverLevel);
      paidToCompany.value = (me?.ownerId ?? '').isNotEmpty;
      regionId = current.regionId ?? me?.regionId;
    } catch (e) {
      log("Driver bonuses could not be read: $e");
      loadFailed.value = true;
    }
    isLoading.value = false;
  }
}
