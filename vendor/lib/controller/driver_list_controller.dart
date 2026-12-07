import 'package:get/get.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/utils/account_removal.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/store_author.dart';

class DriverListController extends GetxController {
  @override
  void onInit() {
    // TODO: implement onInit
    getAllDriverList();
    _checkOwner();
    super.onInit();
  }

  RxBool isLoading = true.obs;
  RxList<UserModel> driverUserList = <UserModel>[].obs;

  /// Only the store's owner deletes a delivery man.
  RxBool canDelete = false.obs;

  Future<void> _checkOwner() async {
    final VendorModel? store = await FireStoreUtils.getVendorById(Constant.userModel?.vendorID ?? '');
    canDelete.value = StoreAuthor.owns(storeAuthor: store?.author, signedIn: Constant.userModel);
  }

  /// Deletes the account of [driver] (its document id, see
  /// [FireStoreUtils.getAllDrivers]; the website does).
  Future<void> deleteDriver(UserModel driver) async {
    final String uuid = (driver.id ?? '').trim();
    if (uuid.isEmpty || !canDelete.value) return;
    await AccountRemovalFlow.staff(
      uuid: uuid,
      title: 'Delete',
      question: "Delete the account of @name? This cannot be undone. The history is kept.".trParams({'name': driver.fullName().trim()}),
      done: getAllDriverList,
    );
  }

  Future<void> getAllDriverList() async {
    await FireStoreUtils.getAllDrivers().then((value) {
      // Not read: the list stays. Read and empty: the last one is gone.
      if (value != null) {
        driverUserList.value = value;
      }
    });
    isLoading.value = false;
  }

  Future<void> updateDriver(UserModel user) async {
    await FireStoreUtils.setUserActive(user.id, user.active ?? false);
  }
}
