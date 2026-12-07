import 'dart:async';

import 'package:driver/models/cab_order_model.dart';
import 'package:driver/models/parcel_order_model.dart';
import 'package:driver/models/rental_order_model.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/services/driver_document_status_service.dart';
import 'package:driver/utils/account_removal.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/parcel_amounts.dart';
import 'package:get/get.dart';

import '../constant/constant.dart';
import '../constant/show_toast_dialog.dart';
import '../models/tax_model.dart';

class OwnerHomeController extends GetxController {
  RxBool isLoading = true.obs;
  RxList<UserModel> driverList = <UserModel>[].obs;

  RxMap<String, int> driverRideCounts = <String, int>{}.obs;

  RxMap<String, double> driverEarnings = <String, double>{}.obs;

  @override
  void onInit() {
    super.onInit();
    getDriverList();
  }

  Future<void> getDriverList() async {
    isLoading.value = true;
    driverList.value = await FireStoreUtils.getOwnerDriver();
    isLoading.value = false;
    // The driver cards show the status computed from each driver's
    // documents (not the flag alone).
    unawaited(DriverDocumentStatusService.refreshAll(driverList.toList()).then((_) => driverList.refresh()));

    for (var driver in driverList) {
      if (driver.id != null && driver.id!.isNotEmpty) {
        _listenDriverOrders(driver.id!);
      }
    }
  }

  void _listenDriverOrders(String driverId) {
    FireStoreUtils.getCabDriverOrders(driverId).listen((orders) {
      _processCabOrders(driverId, orders);
    });

    FireStoreUtils.listenParcelOrders(driverId).listen((orders) {
      _processParcelOrders(driverId, orders);
    });

    FireStoreUtils.getRentalOrders(driverId).listen((orders) {
      _processRentalOrders(driverId, orders);
    });
  }

  void _processCabOrders(String driverId, List<CabOrderModel> orders) {
    final completedOrders = orders.where((o) => o.status == Constant.orderCompleted).toList();

    driverRideCounts["cab_$driverId"] = completedOrders.length;
    _updateDriverTotalRides(driverId);

    double earnings = 0;
    for (var order in completedOrders) {
      double subTotal = double.tryParse(order.subTotal ?? "0") ?? 0;
      double discount = double.tryParse(order.discount ?? "0") ?? 0;
      double tip = double.tryParse(order.tipAmount ?? "0") ?? 0;

      double taxTotal = _calculateTax(order.taxSetting, subTotal, discount);
      double driverEarned = (subTotal - discount + tip + taxTotal).clamp(0, double.infinity);

      earnings += driverEarned;
    }

    driverEarnings["cab_$driverId"] = earnings;
    _updateDriverTotalEarnings(driverId);
  }

  void _processParcelOrders(String driverId, List<ParcelOrderModel> orders) {
    final completedOrders = orders.where((o) => o.status == Constant.orderCompleted).toList();

    driverRideCounts["parcel_$driverId"] = completedOrders.length;
    _updateDriverTotalRides(driverId);

    double earnings = 0;
    for (var order in completedOrders) {
      double subTotal = double.tryParse(order.subTotal?.toString() ?? "0") ?? 0;
      double discount = double.tryParse(order.discount?.toString() ?? "0") ?? 0;

      // The order taxes, not on the commission added as an extra.
      double taxTotal = _calculateTax(order.taxSetting, ParcelAmounts.taxableAmount(subTotal: subTotal, discount: discount, commission: order.extraCommission), 0);
      double driverEarned = (subTotal - discount + taxTotal).clamp(0, double.infinity);

      earnings += driverEarned;
    }

    driverEarnings["parcel_$driverId"] = earnings;
    _updateDriverTotalEarnings(driverId);
  }

  void _processRentalOrders(String driverId, List<RentalOrderModel> orders) {
    final completedOrders = orders.where((o) => o.status == Constant.orderCompleted).toList();

    driverRideCounts["rental_$driverId"] = completedOrders.length;
    _updateDriverTotalRides(driverId);

    double earnings = 0;
    for (var order in completedOrders) {
      double subTotal = double.tryParse(order.subTotal ?? "0") ?? 0;
      double discount = double.tryParse(order.discount ?? "0") ?? 0;
      double tip = double.tryParse(order.tipAmount ?? "0") ?? 0;

      double taxTotal = _calculateTax(order.taxSetting, subTotal, discount);
      double driverEarned = (subTotal - discount + tip + taxTotal).clamp(0, double.infinity);

      earnings += driverEarned;
    }

    driverEarnings["rental_$driverId"] = earnings;
    _updateDriverTotalEarnings(driverId);
  }

  double _calculateTax(List<TaxModel>? taxList, double subTotal, double discount) {
    if (taxList == null) return 0.0;
    double totalTax = 0.0;

    for (var tax in taxList) {
      if (tax.enable != true) continue;

      double taxVal = double.tryParse(tax.tax ?? '0') ?? 0.0;
      String type = (tax.type ?? 'fix').toLowerCase();

      if (type == "percentage") {
        totalTax += (subTotal - discount) * taxVal / 100;
      } else {
        totalTax += taxVal;
      }
    }

    return totalTax;
  }

  void _updateDriverTotalRides(String driverId) {
    final cab = driverRideCounts["cab_$driverId"] ?? 0;
    final parcel = driverRideCounts["parcel_$driverId"] ?? 0;
    final rental = driverRideCounts["rental_$driverId"] ?? 0;
    driverRideCounts[driverId] = cab + parcel + rental;
  }

  void _updateDriverTotalEarnings(String driverId) {
    final cab = driverEarnings["cab_$driverId"] ?? 0;
    final parcel = driverEarnings["parcel_$driverId"] ?? 0;
    final rental = driverEarnings["rental_$driverId"] ?? 0;
    driverEarnings[driverId] = cab + parcel + rental;
  }

  /// Totals by type across all drivers
  int get totalCabRides => driverRideCounts.entries.where((e) => e.key.startsWith("cab_")).fold(0, (sum, e) => sum + e.value);

  int get totalParcelRides => driverRideCounts.entries.where((e) => e.key.startsWith("parcel_")).fold(0, (sum, e) => sum + e.value);

  int get totalRentalRides => driverRideCounts.entries.where((e) => e.key.startsWith("rental_")).fold(0, (sum, e) => sum + e.value);

  double get totalCabEarnings => driverEarnings.entries.where((e) => e.key.startsWith("cab_")).fold(0.0, (sum, e) => sum + e.value);

  double get totalParcelEarnings => driverEarnings.entries.where((e) => e.key.startsWith("parcel_")).fold(0.0, (sum, e) => sum + e.value);

  double get totalRentalEarnings => driverEarnings.entries.where((e) => e.key.startsWith("rental_")).fold(0.0, (sum, e) => sum + e.value);

  /// Grand totals across all drivers
  int get totalRidesAllDrivers => driverList.fold(0, (total, driver) => total + (driverRideCounts[driver.id] ?? 0));

  double get totalEarningsAllDrivers => driverList.fold(0.0, (total, driver) => total + (driverEarnings[driver.id] ?? 0));

  /// Deletes one of the company's drivers (spec F30): the website checks what
  /// is unfinished and deletes the account. The app deletes nothing itself.
  Future<void> deleteDriver(UserModel driver) async {
    final String uuid = (driver.id ?? '').trim();
    // Without an account named, the website would take the company's own.
    if (uuid.isEmpty || uuid == Constant.userModel?.id) {
      ShowToastDialog.showToast(AccountRemovalFlow.tryAgainText.tr);
      return;
    }
    await AccountRemovalFlow.staff(
      uuid: uuid,
      title: 'Delete Driver',
      question: "Delete the driver account of @name? This cannot be undone. The history of their orders and payments is kept.".trParams({'name': driver.fullName().trim()}),
      done: getDriverList,
    );
  }
}
