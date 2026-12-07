import 'dart:async';

import 'package:get/get.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/utils/account_removal.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/panel_login.dart';
import 'package:vendor/utils/store_author.dart';

class EmployeeListController extends GetxController {
  @override
  void onInit() {
    getAllEmployeeList();
    _checkOwner();
    super.onInit();
  }

  RxBool isLoading = true.obs;
  RxList<UserModel> employeeUserList = <UserModel>[].obs;

  /// Only the store's owner deletes an employee.
  RxBool canDelete = false.obs;

  Future<void> _checkOwner() async {
    final VendorModel? store = await FireStoreUtils.getVendorById(Constant.userModel?.vendorID ?? '');
    canDelete.value = StoreAuthor.owns(storeAuthor: store?.author, signedIn: Constant.userModel);
  }

  /// Deletes the account of [employee] (its document id, see
  /// [FireStoreUtils.getAllEmployee]; the website does), then their login
  /// to the store panel.
  Future<void> deleteEmployee(UserModel employee) async {
    final String uuid = (employee.id ?? '').trim();
    if (uuid.isEmpty || !canDelete.value) return;
    await AccountRemovalFlow.staff(
      uuid: uuid,
      title: 'Delete',
      question: "Delete the account of @name? This cannot be undone. The history is kept.".trParams({'name': employee.fullName().trim()}),
      done: () async {
        unawaited(PanelLogin.remove(uuid));
        await getAllEmployeeList();
      },
    );
  }

  Future<void> getAllEmployeeList() async {
    await FireStoreUtils.getAllEmployee().then(
      (value) {
        // Not read: the list stays. Read and empty: the last one is gone.
        if (value != null) {
          employeeUserList.value = value;
        }
      },
    );
    isLoading.value = false;
  }

  Future<void> updateEmployee(UserModel user) async {
    await FireStoreUtils.setUserActive(user.id, user.active ?? false);
  }
}
