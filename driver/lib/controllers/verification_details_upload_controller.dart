import 'dart:developer';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:driver/constant/constant.dart';
import 'package:driver/constant/send_notification.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/document_model.dart';
import 'package:driver/models/driver_document_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/services/owner_verification_rules.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';

class DetailsUploadController extends GetxController {
  Rx<DocumentModel> documentModel = DocumentModel().obs;

  Rx<DateTime?> selectedDate = DateTime.now().obs;

  /// Expiry date of the document (document types with `expireAt: true`).
  Rx<DateTime?> expiryDate = Rx<DateTime?>(null);

  bool get needsExpiryDate => documentModel.value.expireAt == true;

  /// Rejected or expired documents can be uploaded again (spec 3.6).
  bool get canUpload {
    final status = documents.value.verificationStatus;
    return status == 'not_submitted' || status == 'rejected' || status == 'expired';
  }

  RxString frontImage = "".obs;
  RxString backImage = "".obs;

  RxBool isLoading = true.obs;

  @override
  void onInit() {
    // TODO: implement onInit
    getArgument();
    super.onInit();
  }

  Future<void> getArgument() async {
    dynamic argumentData = Get.arguments;
    if (argumentData != null) {
      documentModel.value = argumentData['documentModel'];
    }
    getDocument();
    update();
  }

  Rx<Documents> documents = Documents().obs;

  Future<void> getDocument() async {
    await FireStoreUtils.getDocumentOfDriver().then((value) {
      isLoading.value = false;
      if (value != null) {
        var contain = value.documents!.where((element) => element.documentId == documentModel.value.id);
        if (contain.isNotEmpty) {
          documents.value = value.documents!.firstWhere((itemToCheck) => itemToCheck.documentId == documentModel.value.id);
          frontImage.value = documents.value.frontImage ?? '';
          backImage.value = documents.value.backImage ?? '';
          expiryDate.value = documents.value.expiryDate?.toDate();
        }
      }
    });
  }

  final ImagePicker _imagePicker = ImagePicker();

  Future pickFile({required ImageSource source, required String type}) async {
    try {
      XFile? image = await _imagePicker.pickImage(source: source);
      if (image == null) return;
      Get.back();

      if (type == "front") {
        frontImage.value = image.path;
      } else {
        backImage.value = image.path;
      }
    } on PlatformException {
      ShowToastDialog.showToast(
          source == ImageSource.camera ? "Camera permission denied. Please allow access to take a photo.".tr : "Gallery permission denied. Please allow access to select an image.".tr);
    } catch (e) {
      ShowToastDialog.showToast("Something went wrong. Please try again.".tr);
      print("Pick file error: $e");
    }
  }

  /// Uploads the images and saves the record. The caller has opened the
  /// loader: every way out of here closes it - a failed image upload or a
  /// failed `documents_verify` read throws, and the spinner used to stay.
  Future<void> uploadDocument() async {
    bool saved = false;
    try {
      String frontImageFileName = File(frontImage.value).path.split('/').last;
      String backImageFileName = File(backImage.value).path.split('/').last;

      if (frontImage.value.isNotEmpty && Constant().hasValidUrl(frontImage.value) == false) {
        frontImage.value = await Constant.uploadUserImageToFireStorage(File(frontImage.value), "driverDocument/${FireStoreUtils.getCurrentUid()}", frontImageFileName);
      }

      if (backImage.value.isNotEmpty && Constant().hasValidUrl(backImage.value) == false) {
        backImage.value = await Constant.uploadUserImageToFireStorage(File(backImage.value), "driverDocument/${FireStoreUtils.getCurrentUid()}", backImageFileName);
      }
      documents.value.frontImage = frontImage.value;
      documents.value.backImage = backImage.value;
      documents.value.documentId = documentModel.value.id;
      // A (re-)upload starts a new review: status `uploaded`, never an
      // approval; the previous rejection reason and reviewer go. The save
      // (one transaction) also lowers a company driver's isDocumentVerify
      // when the overall status is no longer verified.
      documents.value.resetForNewReview();
      if (expiryDate.value != null) documents.value.expiryDate = Timestamp.fromDate(expiryDate.value!);

      saved = await FireStoreUtils.uploadDriverDocument(documents.value);

      // A company driver's upload goes to its company owner for review:
      // template `driver_document_submitted`; a tap opens the owner's review
      // of THIS driver (data `driverId`). No template: no push (logged).
      if (saved && (Constant.userModel?.ownerId ?? '').isNotEmpty) {
        try {
          final String ownerId = Constant.userModel!.ownerId!;
          final UserModel? owner = await FireStoreUtils.getUserProfile(ownerId);
          await SendNotification.sendFcmMessage(
            OwnerVerificationPush.documentSubmitted,
            (owner?.fcmToken ?? '').trim(),
            {
              'type': OwnerVerificationPush.ownerDataType,
              'driverId': FireStoreUtils.getCurrentUid(),
              'documentId': documentModel.value.id ?? '',
            },
            recipient: PushRecipient.driver,
            placeholders: OwnerVerificationPush.values(driverName: Constant.userModel?.fullName(), documentTitle: documentModel.value.title),
          );
        } catch (e) {
          log("Notify owner on document upload failed: $e");
        }
      }
    } catch (e) {
      log("uploadDocument failed: $e");
      saved = false;
    }
    ShowToastDialog.closeLoader();
    if (saved) {
      ShowToastDialog.showToast("Document upload successfully".tr);
      Get.back(result: true);
    } else {
      ShowToastDialog.showToast("The document could not be uploaded. Please try again.".tr);
    }
  }
}
