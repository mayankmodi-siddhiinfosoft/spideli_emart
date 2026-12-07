import 'dart:developer';
import 'dart:io';

import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/region_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/provider_region.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class ProfileController extends GetxController {
  Rx<User> user = User().obs;

  Rx<GlobalKey<FormState>> key = GlobalKey<FormState>().obs;
  AutovalidateMode validate = AutovalidateMode.disabled;
  Rx<TextEditingController> firstName = TextEditingController().obs;
  Rx<TextEditingController> lastName = TextEditingController().obs;
  Rx<TextEditingController> email = TextEditingController().obs;
  Rx<TextEditingController> mobile = TextEditingController().obs;
  File? image;

  /// The management zone chosen on this form (APP-SPEC-114 §8): '' until one
  /// is, and while the saved one is not a published zone (the provider is
  /// asked to choose one).
  RxString selectedRegionId = ''.obs;

  /// `users.regionId` as last read or saved.
  RxString savedRegionId = ''.obs;

  RxBool isLoading = true.obs;
  @override
  void onInit() {
    // TODO: implement onInit
    getData();
    super.onInit();
  }

  getData() async {
    await RegionService.ensureLoaded();
    await FireStoreUtils.getCurrentUser(MyAppState.currentUser!.id).then((value) {
      // Deleted meanwhile (spec F30).
      if (value == null) return;
      user.value = value;
      MyAppState.currentUser = value;
      firstName.value.text = MyAppState.currentUser!.firstName.toString();
      lastName.value.text = MyAppState.currentUser!.lastName.toString();
      email.value.text = MyAppState.currentUser!.email.toString();
      mobile.value.text = MyAppState.currentUser!.phoneNumber.toString();
      savedRegionId.value = value.regionId ?? '';
      selectedRegionId.value = RegionService.isPublished(savedRegionId.value) ? savedRegionId.value : '';
      update();
      isLoading.value = false;
    });
  }

  /// The zones offered (published, sorted by name).
  List<RegionModel> get regions => RegionService.regions;

  /// The saved zone is no longer offered (missing from `regions`, or
  /// unpublished): the form asks for another one.
  bool get regionNoLongerOffered => regions.isNotEmpty && savedRegionId.value.isNotEmpty && !RegionService.isPublished(savedRegionId.value);

  /// Saves a changed zone on the provider, their services and their workers
  /// ([ProviderRegion.change]), then points the live currency at it. True
  /// when it was saved, or there was nothing to save.
  Future<bool> saveRegion() async {
    final String regionId = selectedRegionId.value;
    if (regionId.isEmpty || regionId == savedRegionId.value) return true;
    final String uid = user.value.id.isNotEmpty ? user.value.id : (MyAppState.currentUser?.id ?? '');
    try {
      await ProviderRegion.change(uid, regionId);
      savedRegionId.value = regionId;
      user.value.regionId = regionId;
      if (MyAppState.currentUser?.id == uid) {
        MyAppState.currentUser!.regionId = regionId;
        await RegionService.apply(MyAppState.currentUser);
      }
      return true;
    } catch (e) {
      log('Management zone not saved: $e');
      return false;
    }
  }
}
