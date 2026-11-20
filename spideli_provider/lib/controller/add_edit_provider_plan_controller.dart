import 'dart:developer';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:spideliprovider/constant/show_toast_dialog.dart';
import 'package:spideliprovider/controller/provider_subscriptions_controller.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/provider_subscription_plan_model.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/provider_subscription_service.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/utils/args.dart';

/// Creates or edits a plan the provider sells to their own clients (client
/// point 114, APP-SPEC-114 §3.1). The zone and section of the plan are the
/// provider's, read when it is saved; the form never asks for them.
class AddEditProviderPlanController extends GetxController {
  final TextEditingController titleController = TextEditingController();
  final TextEditingController descriptionController = TextEditingController();
  final TextEditingController priceController = TextEditingController();

  /// One field per line the client sees (`plan_points`); blank ones are dropped.
  RxList<TextEditingController> pointControllers = <TextEditingController>[].obs;
  RxBool annual = false.obs;
  RxBool isEnable = true.obs;

  /// The plan's saved photo, and one picked here (uploaded on save).
  RxString photoUrl = ''.obs;
  Rx<File?> pickedPhoto = Rx<File?>(null);

  /// The provider's `users.regionId` when the form opened: its currency is
  /// the price's.
  RxString regionId = ''.obs;
  RxBool zoneLoaded = false.obs;
  RxBool isSaving = false.obs;

  /// The plan being edited; null for a new one.
  ProviderSubscriptionPlanModel? plan;

  bool get isEdit => plan != null;

  bool get hasZone => RegionService.isPublished(regionId.value);

  String get providerId => MyAppState.currentUser?.id ?? '';

  /// Digits after the point in the currency of the plan's zone (0 for XAF,
  /// XOF and GNF): the price may have no more.
  int get priceDecimals => ProviderSubscriptionsController.currencyOf(regionId.value)?.decimal ?? 2;

  final ImagePicker _imagePicker = ImagePicker();

  @override
  void onInit() {
    super.onInit();
    final ProviderSubscriptionPlanModel? edited = argOf<ProviderSubscriptionPlanModel>(Get.arguments, 'plan');
    if (edited != null) {
      plan = edited;
      titleController.text = edited.title;
      descriptionController.text = edited.description;
      priceController.text = edited.price;
      annual.value = edited.isAnnual;
      isEnable.value = edited.isEnable;
      photoUrl.value = edited.photo;
      pointControllers.addAll(edited.planPoints.map((point) => TextEditingController(text: point)));
    }
    if (pointControllers.isEmpty) pointControllers.add(TextEditingController());
    loadZone();
  }

  Future<void> loadZone() async {
    try {
      await RegionService.ensureLoaded();
      regionId.value = (await ProviderSubscriptionService.providerZone(providerId)).regionId;
    } catch (e) {
      log('Plan form: zone not read: $e');
      regionId.value = MyAppState.currentUser?.regionId ?? '';
    }
    zoneLoaded.value = true;
  }

  void addPoint() => pointControllers.add(TextEditingController());

  void removePoint(TextEditingController point) {
    pointControllers.remove(point);
    // Disposed once its field has left the tree.
    WidgetsBinding.instance.addPostFrameCallback((_) => point.dispose());
    if (pointControllers.isEmpty) pointControllers.add(TextEditingController());
  }

  Future<void> pickPhoto(ImageSource source) async {
    try {
      final XFile? image = await _imagePicker.pickImage(source: source, imageQuality: 80);
      if (image != null) pickedPhoto.value = File(image.path);
    } catch (e) {
      log('Plan form: photo not picked: $e');
      ShowToastDialog.showToast('Could not open the camera or gallery. Please check the permission.'.tr);
    }
  }

  void removePhoto() {
    pickedPhoto.value = null;
    photoUrl.value = '';
  }

  /// Checks the form, then saves the plan ([ProviderSubscriptionService.savePlan])
  /// and goes back with `true`. A provider whose zone is not a published one
  /// is asked to choose it on the profile first, and nothing is saved.
  Future<void> save() async {
    // The price is read in the currency of the zone: the zone first.
    if (!zoneLoaded.value) await loadZone();
    final int decimals = priceDecimals;
    final String? problem = ProviderSubscriptionPlanModel.validate(title: titleController.text, price: priceController.text, decimals: decimals);
    if (problem != null) {
      ShowToastDialog.showToast(problem.trParams({'count': '$decimals'}));
      return;
    }
    if (isSaving.value) return;
    if (!hasZone) {
      if (await ProviderSubscriptionsController.askForZone()) await loadZone();
      return;
    }
    isSaving.value = true;
    ShowToastDialog.showLoader('Please wait'.tr);
    try {
      String photo = photoUrl.value;
      if (pickedPhoto.value != null) photo = await FireStoreUtils.uploadServiceImage(pickedPhoto.value!, '');
      // A copy: the list keeps showing the saved plan until this one is saved.
      final ProviderSubscriptionPlanModel draft = plan == null ? ProviderSubscriptionPlanModel() : ProviderSubscriptionPlanModel.fromJson(plan!.toJson());
      draft.title = titleController.text.trim();
      draft.description = descriptionController.text.trim();
      draft.photo = photo;
      draft.price = ProviderSubscriptionPlanModel.normalizePrice(priceController.text, decimals: decimals)!;
      draft.expiryDay = annual.value ? ProviderSubscriptionPlanModel.annual : ProviderSubscriptionPlanModel.monthly;
      draft.planPoints = ProviderSubscriptionPlanModel.cleanPoints(pointControllers.map((point) => point.text));
      draft.isEnable = isEnable.value;
      await ProviderSubscriptionService.savePlan(draft, providerId: providerId);
      ShowToastDialog.closeLoader();
      Get.back(result: true);
    } on ProviderZoneMissing {
      ShowToastDialog.closeLoader();
      if (await ProviderSubscriptionsController.askForZone()) await loadZone();
    } catch (e) {
      log('Plan form: plan not saved: $e');
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast('Could not save the plan. Please try again.'.tr);
    } finally {
      isSaving.value = false;
    }
  }

  @override
  void onClose() {
    titleController.dispose();
    descriptionController.dispose();
    priceController.dispose();
    for (final TextEditingController point in pointControllers) {
      point.dispose();
    }
    super.onClose();
  }
}
