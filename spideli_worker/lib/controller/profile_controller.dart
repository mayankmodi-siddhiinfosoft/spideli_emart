import 'dart:io';

import 'package:spideliworker/main.dart';
import 'package:spideliworker/model/user.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/utils/account_marks.dart';
import 'package:spideliworker/utils/account_status.dart';
import 'package:get/get.dart';

class ProfileController extends GetxController {
  Rx<User> provider = User().obs;

  /// F33: the badge after the provider's name ("My Provider"): green or grey
  /// from its record, black when its account was deleted; none until known.
  Rx<AccountMark> providerMark = AccountMark.none.obs;
  RxBool online = true.obs;

  RxString firstName = ''.obs;
  RxString lastName = ''.obs;
  RxString email = ''.obs;
  File? image;

  @override
  void onInit() {
    super.onInit();
    getData();
  }

  void getData() async {
    await FireStoreUtils.getWorkerCurrentUser(MyAppState.currentUser!.id.toString()).then((value) {
      // None: deleted by the provider ([VerificationController] signs out).
      if (value != null) MyAppState.currentUser = value;
      firstName.value = MyAppState.currentUser?.firstName ?? '';
      lastName.value = MyAppState.currentUser?.lastName ?? '';
      email.value = MyAppState.currentUser?.email ?? '';
      online.value = MyAppState.currentUser?.online ?? false;
    });

    final String providerId = MyAppState.currentUser?.providerId ?? '';
    final User? owner = providerId.isEmpty ? null : await FireStoreUtils.getProviderUser(providerId);
    // None: the provider's account was deleted.
    provider.value = owner ?? User(firstName: 'Deleted account'.tr);
    providerMark.value = owner != null ? AccountMarks.provider(owner) : AccountMark.none;
    update();
    if (owner == null && providerId.isNotEmpty) {
      // Black only when the server says so (never offline).
      providerMark.value = await AccountMarks.documents(providerId) == AccountMark.deleted ? AccountMark.deleted : AccountMark.none;
    }
  }
}
