import 'dart:developer';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/models/advertisement_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/service/advert_service.dart';
import 'package:vendor/utils/region_service.dart';

class AddAdvertisementController extends GetxController {
  RxBool isLoading = false.obs;
  Rx<TextEditingController> advertisementTitleController = TextEditingController().obs;
  Rx<TextEditingController> descriptionController = TextEditingController().obs;
  Rx<TextEditingController> validityController = TextEditingController().obs;
  RxBool isReviewSelected = true.obs;
  RxBool isRatingsSelected = false.obs;
  RxString selectedAdvertisementType = ''.obs;
  RxList<String> advertisementType = ['Store Promotion', 'Video Promotion'].obs;

  @override
  void onInit() {
    getArgument();
    loadStores();
    super.onInit();
  }

  // Client point #113, spec 4 item 0: the Store list. An owner's stores in
  // every region, "Store name · Region", searchable; nothing chosen in
  // advance on Create (also with one store, also for a copied advert); an
  // employee only their store, fixed; Edit keeps the advert's store, and a
  // paid advert cannot change it.
  RxList<VendorModel> stores = <VendorModel>[].obs;
  RxString selectedStoreId = ''.obs;

  /// The store cannot be changed: an employee's, or a paid advert's.
  RxBool storeLocked = false.obs;

  bool get isEmployee => AdvertService.isEmployee(Constant.userModel);

  bool get isEdit => advertisementModel.value.id != null && isCopy.value == false;

  Future<void> loadStores() async {
    isLoading.value = true;
    try {
      await RegionService.ensureLoaded();
      stores.value = await AdvertService.stores(Constant.userModel);
    } catch (e) {
      log('advert stores not read: $e');
    }
    selectedStoreId.value = initialStoreId(
      employee: isEmployee,
      ownStoreId: Constant.userModel?.vendorID,
      edit: isEdit,
      advertStoreId: advertisementModel.value.vendorId,
    );
    storeLocked.value = isEmployee || (isEdit && advertisementModel.value.paymentStatus == true);
    isLoading.value = false;
  }

  /// The store chosen when the form opens (spec 4 item 0).
  static String initialStoreId({required bool employee, String? ownStoreId, required bool edit, String? advertStoreId}) {
    if (employee) return (ownStoreId ?? '').trim();
    if (edit) return (advertStoreId ?? '').trim();
    return '';
  }

  /// The chosen store, as the list names it.
  String get selectedStoreLabel {
    final VendorModel? s = stores.firstWhereOrNull((e) => e.id == selectedStoreId.value);
    return s == null ? '' : AdvertService.storeLabel(s);
  }

  void chooseStore(String storeId) {
    if (storeLocked.value) return;
    selectedStoreId.value = storeId;
  }

  Rx<AdvertisementModel> advertisementModel = AdvertisementModel().obs;
  RxBool isCopy = false.obs;

  void getArgument() {
    dynamic argumentData = Get.arguments;
    if (argumentData != null) {
      advertisementModel.value = argumentData['advsModel'];
      isCopy.value = argumentData['isCopy'] ?? false;
      if (advertisementModel.value.id != null) {
        advertisementTitleController.value.text = advertisementModel.value.title ?? '';
        descriptionController.value.text = advertisementModel.value.description ?? '';
        validityController.value.text =
            '${DateFormat('MMM d, yyyy').format(advertisementModel.value.startDate!.toDate())} - ${DateFormat('MMM d, yyyy').format(advertisementModel.value.endDate!.toDate())}';
        isReviewSelected.value = advertisementModel.value.showReview ?? false;
        isRatingsSelected.value = advertisementModel.value.showRating ?? false;
        selectedAdvertisementType.value = advertisementModel.value.type == 'restaurant_promotion' ? 'Store Promotion' : 'Video Promotion';
        profileImageString.value = advertisementModel.value.profileImage ?? '';
        coverImageString.value = advertisementModel.value.coverImage ?? '';
        thumbnailFileString.value = advertisementModel.value.video ?? '';
        startValidityDate.value = advertisementModel.value.startDate!.toDate();
        endValidityDate.value = advertisementModel.value.endDate!.toDate();
      }
    }
  }

  final ImagePicker _imageProfilePicker = ImagePicker();
  Rx<XFile> profileImage = XFile('').obs;
  Rx<String> profileImageString = ''.obs;

  Future profilePickFile({required ImageSource source}) async {
    try {
      XFile? image = await _imageProfilePicker.pickImage(source: source);
      if (image == null) return;
      profileImage.value = image;
      Get.back();
    } on PlatformException catch (e) {
      ShowToastDialog.showToast("${"Failed to Pick :".tr} \n $e");
    }
  }

  final ImagePicker _imageCoverPicker = ImagePicker();
  Rx<XFile> coverImage = XFile('').obs;
  Rx<String> coverImageString = ''.obs;

  Future coverPickFile({required ImageSource source}) async {
    try {
      XFile? image = await _imageCoverPicker.pickImage(source: source);
      if (image == null) return;
      coverImage.value = image;
      Get.back();
    } on PlatformException catch (e) {
      ShowToastDialog.showToast("${"Failed to Pick :".tr} \n $e");
    }
  }

  Rx<DateTime> startValidityDate = DateTime.now().obs;
  Rx<DateTime> endValidityDate = DateTime.now().obs;

  void selectValidityDate() {
    validityController.value.text = '${DateFormat('MMM d, yyyy').format(startValidityDate.value)} - ${DateFormat('MMM d, yyyy').format(endValidityDate.value)}';
    update(); // Notify GetX listeners
  }

  Rx<XFile> thumbnailFile = XFile('').obs;
  Rx<String> thumbnailFileString = ''.obs;

  /// The first thing missing from the form (a translation key), or null.
  /// The store comes first (spec 4 item 0: "Please select the store.").
  String? formProblem() {
    if (selectedStoreId.value.trim().isEmpty) return "Please select the store.";
    if (advertisementTitleController.value.text.isEmpty) return "Please enter advertisement title";
    if (descriptionController.value.text.isEmpty) return "Please enter description";
    if (selectedAdvertisementType.value.isEmpty) return "Please select advertisement type";
    if (validityController.value.text.isEmpty) return "Please select the validity durations";
    final bool store = selectedAdvertisementType.value == 'Store Promotion';
    if (store && profileImage.value.path.isEmpty && profileImageString.value.isEmpty) return "Please select the profile image";
    if (store && coverImage.value.path.isEmpty && coverImageString.value.isEmpty) return "Please select the advertisement cover image";
    if (!store && thumbnailFile.value.path.isEmpty && thumbnailFileString.value.isEmpty) return "Please select the advertisement video";
    return null;
  }

  Future<AdvertisementModel?> saveAdvDetails() async {
    final String? problem = formProblem();
    if (problem != null) {
      ShowToastDialog.showToast(problem.tr);
    } else {
      ShowToastDialog.showLoader("Please wait...".tr);
      if (thumbnailFile.value.path.isNotEmpty && selectedAdvertisementType.value == 'Video Promotion') {
        bool iswide = await Constant().isVideoLandscape(videoPath: thumbnailFile.value.path);
        if (iswide == false) {
          ShowToastDialog.closeLoader();
          ShowToastDialog.showToast("Please choose a 2:1 ratio for the cover video.".tr);
          return null;
        }
      }

      var uuId = advertisementModel.value.id != null && isCopy.value == false ? advertisementModel.value.id : Constant.getUuid();
      String urlProfile = '';
      if (selectedAdvertisementType.value == 'Store Promotion') {
        if (profileImage.value.runtimeType == XFile && profileImage.value.path.isNotEmpty) {
          urlProfile = await Constant.uploadUserImageToFireStorage(File(profileImage.value.path), "advProfileImage/$uuId", File(profileImage.value.path).path.split('/').last);
        } else {
          urlProfile = advertisementModel.value.profileImage ?? '';
        }
      }

      String urlCover = '';
      if (selectedAdvertisementType.value == 'Store Promotion') {
        if (coverImage.value.runtimeType == XFile && coverImage.value.path.isNotEmpty) {
          log("Advertisement :: profileImage.value.path :: ${coverImage.value.path}");
          urlCover = await Constant.uploadUserImageToFireStorage(File(coverImage.value.path), "advCoverImage/$uuId", File(coverImage.value.path).path.split('/').last);
        } else {
          urlCover = advertisementModel.value.coverImage ?? '';
        }
      }

      String urlVideo = '';
      if (selectedAdvertisementType.value == 'Video Promotion') {
        if (thumbnailFile.value.runtimeType == XFile && thumbnailFile.value.path.isNotEmpty) {
          urlVideo = await Constant.uploadUserImageToFireStorage(File(thumbnailFile.value.path), "advVideo/$uuId", File(thumbnailFile.value.path).path.split('/').last);
        } else {
          urlVideo = advertisementModel.value.video ?? '';
        }
      }
      final Map<String, dynamic> fields = {
        'title': advertisementTitleController.value.text.trim(),
        'description': descriptionController.value.text.trim(),
        'startDate': Timestamp.fromDate(DateTime(startValidityDate.value.year, startValidityDate.value.month, startValidityDate.value.day, 0, 0, 0)),
        'endDate': Timestamp.fromDate(DateTime(endValidityDate.value.year, endValidityDate.value.month, endValidityDate.value.day, 23, 59, 59)),
        'showRating': isRatingsSelected.value,
        'showReview': isReviewSelected.value,
        'type': selectedAdvertisementType.value == 'Video Promotion' ? 'video_promotion' : 'restaurant_promotion',
        'profileImage': selectedAdvertisementType.value == 'Video Promotion' ? null : urlProfile,
        'coverImage': selectedAdvertisementType.value == 'Video Promotion' ? null : urlCover,
        'video': selectedAdvertisementType.value == 'Video Promotion' ? urlVideo : null,
      };

      // Client point #113 (spec 3.5): a new advert is `pending` with
      // priority N/A for the chosen store; an edit writes only the store's
      // own fields, never `paymentStatus`, `payment` or `priority`.
      AdvertisementModel? modeldata;
      try {
        if (isEdit) {
          final Map<String, dynamic> edited = AdvertService.editedAdvert(advertisementModel.value, selectedStoreId.value, fields);
          await AdvertService.edit(uuId!, edited);
          modeldata = AdvertisementModel.fromJson({...advertisementModel.value.toJson(), 'payment': advertisementModel.value.payment, ...edited, 'id': uuId});
        } else {
          final Map<String, dynamic> created = AdvertService.newAdvert(uuId!, selectedStoreId.value, fields);
          await AdvertService.create(created);
          modeldata = AdvertisementModel.fromJson(created);
        }
      } catch (e) {
        log('advert not saved: $e');
        modeldata = null;
      }
      if (modeldata?.id != null) {
        profileImage.value = XFile('');
        coverImage.value = XFile('');
        thumbnailFile.value = XFile('');
        ShowToastDialog.closeLoader();
        ShowToastDialog.showToast("Advertisement details saved successfully.".tr);
        return modeldata;
      } else {
        ShowToastDialog.closeLoader();
        ShowToastDialog.showToast("Something went wrong. Please try again.".tr);
        return null;
      }
    }
    return null;
  }

  void reset() {
    advertisementTitleController.value = TextEditingController();
    descriptionController.value = TextEditingController();
    validityController.value = TextEditingController();
    isReviewSelected.value = true;
    isRatingsSelected.value = false;
    selectedAdvertisementType.value = '';
    profileImage.value = XFile('');
    profileImageString.value = '';
    coverImage.value = XFile('');
    coverImageString.value = '';
    thumbnailFile.value = XFile('');
    thumbnailFileString.value = '';
    startValidityDate.value = DateTime.now();
    endValidityDate.value = DateTime.now();
    // Spec 4 item 0: nothing chosen in advance (an employee keeps theirs).
    if (!storeLocked.value) selectedStoreId.value = '';
  }
}
