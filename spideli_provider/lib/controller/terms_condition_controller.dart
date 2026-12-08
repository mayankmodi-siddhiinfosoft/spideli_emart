import 'package:flutter/foundation.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/utils/legal_text.dart';
import 'package:get/get.dart';

/// The Terms and the Privacy Policy of the Provider app: the providers' own
/// texts, else the Customers texts (spec F51).
class TermsConditionController extends GetxController {
  RxString termsAndCondition = ''.obs;
  RxString privacyPolicy = ''.obs;

  /// Whether each text was read (or could not be): a page with nothing to
  /// show then says so instead of loading for ever.
  RxBool termsLoaded = false.obs;
  RxBool privacyLoaded = false.obs;

  @override
  void onInit() {
    super.onInit();
    _load(privacy: false);
    _load(privacy: true);
  }

  Future<void> _load({required bool privacy}) async {
    String text = '';
    try {
      final doc = await FireStoreUtils.firestore.collection(Setting).doc(privacy ? LegalText.privacyDoc : LegalText.termsDoc).get();
      text = LegalText.pick(doc.data(), LegalText.providers, privacy: privacy);
    } catch (e) {
      debugPrint('Legal text not read: $e');
    }
    (privacy ? privacyPolicy : termsAndCondition).value = text;
    (privacy ? privacyLoaded : termsLoaded).value = true;
  }
}
