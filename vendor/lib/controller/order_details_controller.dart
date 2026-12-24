import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:esc_pos_utils/esc_pos_utils.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:share_plus/share_plus.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/models/cart_product_model.dart';
import 'package:vendor/models/currency_model.dart';
import 'package:vendor/models/order_model.dart';
import 'package:vendor/models/tax_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/themes/app_them_data.dart';
import 'package:vendor/utils/address_format.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/order_receipt_pdf.dart';
import 'package:vendor/utils/print_language.dart';
import 'package:vendor/utils/receipt_signature.dart';
import 'package:vendor/utils/printable_generator.dart';
import 'package:vendor/utils/receipt_signature_print.dart';
import 'package:vendor/utils/region_service.dart';

class OrderDetailsController extends GetxController {
  RxBool isLoading = true.obs;
  Rx<OrderModel> orderModel = OrderModel().obs;

  /// Currency this order was charged in (its own region), not the store's
  /// current one. Used for every amount on the details screen and receipt.
  CurrencyModel? get orderCurrency => RegionService.currencyForOrder(orderModel.value.regionId);

  @override
  void onInit() {
    // TODO: implement onInit
    getArgument();
    super.onInit();
  }

  Future<void> getArgument() async {
    dynamic argumentData = Get.arguments;
    if (argumentData != null) {
      orderModel.value = argumentData['orderModel'];
      await calculatePrice();
    }

    isLoading.value = false;
    await loadDeliveryMan();
  }

  /// The delivery man shown in "Delivery Man Information": the order's own
  /// snapshot (`driver`), else - an order a platform driver took through the
  /// dispatch carries only `driverID` - his user record.
  Rxn<UserModel> deliveryMan = Rxn<UserModel>();

  Future<void> loadDeliveryMan() async {
    final OrderModel order = orderModel.value;
    final UserModel? snapshot = order.driver;
    final String driverId = (order.driverID ?? '').trim();
    final bool noDriverId = driverId.isEmpty || driverId.toLowerCase() == 'null';
    // The snapshot is used when it is of the delivery man the order names
    // (one left from an earlier delivery man is not).
    final String snapshotId = (snapshot?.id ?? '').trim();
    final bool snapshotFits = snapshot != null && snapshot.fullName().trim().isNotEmpty && (noDriverId || snapshotId.isEmpty || snapshotId == driverId);
    deliveryMan.value = snapshotFits ? snapshot : null;
    if (snapshotFits || noDriverId) return;
    try {
      final UserModel? user = await FireStoreUtils.getUserById(driverId);
      if (user != null && orderModel.value.id == order.id) deliveryMan.value = user;
    } catch (e) {
      log("Loading the delivery man $driverId of order ${order.id} failed: $e");
    }
  }

  RxDouble packagingCharge = 0.0.obs;
  RxDouble couponAmount = 0.0.obs;
  RxDouble specialDiscountAmount = 0.0.obs;

  RxDouble productTaxAmount = 0.0.obs;
  RxDouble orderTaxAmount = 0.0.obs;
  RxDouble packagingTaxAmount = 0.0.obs;
  RxDouble totalTaxAmount = 0.0.obs;

  RxDouble adminComm = 0.0.obs;
  RxDouble totalAmount = 0.0.obs;
  RxDouble subTotal = 0.0.obs;
  RxDouble totalRejectAmount = 0.0.obs;

  RxDouble driverDeliveryTaxAmount = 0.0.obs;
  RxDouble platformTaxAmount = 0.0.obs;
  RxDouble deliveryCharges = 0.0.obs;
  RxDouble deliveryTips = 0.0.obs;
  RxDouble platformFee = 0.0.obs;
  RxDouble basePrice = 0.0.obs;

  Future<void> calculatePrice() async {
    isLoading.value = true;

    // Reset
    subTotal.value = 0.0;
    specialDiscountAmount.value = 0.0;
    couponAmount.value = 0.0;

    productTaxAmount.value = 0.0;
    orderTaxAmount.value = 0.0;
    driverDeliveryTaxAmount.value = 0.0;
    packagingTaxAmount.value = 0.0;
    platformTaxAmount.value = 0.0;
    totalTaxAmount.value = 0.0;

    /// ---------------- SUBTOTAL ----------------
    for (var element in orderModel.value.products!) {
      final double price = element.unitPrice;

      final double qty = double.parse(element.quantity.toString());

      subTotal.value += (price * qty) + element.addonsTotal;
    }

    /// ---------------- DISCOUNTS ----------------
    couponAmount.value = double.parse(orderModel.value.discount.toString());

    if (orderModel.value.specialDiscount != null && orderModel.value.specialDiscount!['special_discount'] != null) {
      specialDiscountAmount.value = double.parse(orderModel.value.specialDiscount!['special_discount'].toString());
    }

    final double totalDiscount = couponAmount.value + specialDiscountAmount.value;

    /// ---------------- DISCOUNT RATIO ----------------
    double discountRatio = 0.0;
    if (subTotal.value > 0 && totalDiscount > 0) {
      discountRatio = totalDiscount / subTotal.value;
    }

    /// ---------------- PRODUCT TAX (AFTER DISCOUNT) ----------------
    if (orderModel.value.taxScope == "product") {
      for (var element in orderModel.value.products!) {
        final double price = element.unitPrice;

        final double qty = double.parse(element.quantity.toString());

        final double itemAmount = (price * qty) + element.addonsTotal;

        final double discountedItemAmount = itemAmount - (itemAmount * discountRatio);

        for (var taxElement in element.taxSetting!) {
          if (taxElement.type == "fix") {
            productTaxAmount.value += Constant.calculateTax(amount: discountedItemAmount.toString(), taxModel: taxElement) * qty;
          } else {
            productTaxAmount.value += Constant.calculateTax(amount: discountedItemAmount.toString(), taxModel: taxElement);
          }
        }
      }
    }

    /// ---------------- ORDER LEVEL TAX ----------------
    if (orderModel.value.taxScope == "order") {
      for (var taxElement in orderModel.value.taxSetting ?? []) {
        orderTaxAmount.value += Constant.calculateTax(amount: (subTotal.value - totalDiscount).toString(), taxModel: taxElement);
      }
    }

    /// ---------------- OTHER CHARGES ----------------
    deliveryCharges.value = double.parse(orderModel.value.deliveryCharge.toString());

    deliveryTips.value = double.parse(orderModel.value.tipAmount.toString());

    packagingCharge.value = orderModel.value.packagingChargeEnable == true ? double.parse(orderModel.value.vendor!.packagingCharge.toString()) : 0.0;

    platformFee.value = double.parse(orderModel.value.platformFee ?? '0.0');

    /// ---------------- DELIVERY TAX ----------------
    if (orderModel.value.takeAway != true && orderModel.value.vendor?.isSelfDelivery != true) {
      for (var taxElement in orderModel.value.driverDeliveryTax ?? []) {
        driverDeliveryTaxAmount.value += Constant.calculateTax(amount: deliveryCharges.value.toString(), taxModel: taxElement);
      }
    }

    /// ---------------- PACKAGING TAX ----------------
    if (packagingCharge.value > 0) {
      for (var taxElement in orderModel.value.packagingTax ?? []) {
        packagingTaxAmount.value += Constant.calculateTax(amount: packagingCharge.value.toString(), taxModel: taxElement);
      }
    }

    /// ---------------- PLATFORM TAX ----------------
    if (platformFee.value > 0) {
      for (var taxElement in orderModel.value.platformTax ?? []) {
        platformTaxAmount.value += Constant.calculateTax(amount: platformFee.value.toString(), taxModel: taxElement);
      }
    }

    /// ---------------- TOTAL TAX ----------------
    totalTaxAmount.value = productTaxAmount.value + orderTaxAmount.value + packagingTaxAmount.value;

    final adminCommission = double.tryParse(orderModel.value.adminCommission ?? '0') ?? 0.0;

    if (Constant.selectedSection?.adminCommision?.isEnabled == true) {
      basePrice.value = (subTotal.value / (1 + (adminCommission / 100))) - couponAmount.value - specialDiscountAmount.value + double.parse(orderModel.value.vendor?.packagingCharge ?? '0.0');
    } else {
      basePrice.value = subTotal.value - couponAmount.value - specialDiscountAmount.value + double.parse(orderModel.value.vendor?.packagingCharge ?? '0.0');
    }

    /// ---------------- FINAL TOTAL ----------------
    totalAmount.value = (subTotal.value - totalDiscount) + totalTaxAmount.value + packagingCharge.value;
    totalRejectAmount.value =
        totalAmount.value + platformFee.value + platformTaxAmount.value + driverDeliveryTaxAmount.value + (orderModel.value.isFreeDelivery == false ? deliveryCharges.value + deliveryTips.value : 0);
    isLoading.value = false;
  }

  // ---------------- PDF receipt (spec 7.6 / 8.4) ----------------

  /// Builds the PDF receipt from the figures above and saves it in the app
  /// documents directory. Null (after a toast) when it could not be made.
  Future<File?> _saveReceipt() async {
    ShowToastDialog.showLoader("Please wait".tr);
    try {
      final File file = await OrderReceiptPdf.save(this);
      ShowToastDialog.closeLoader();
      return file;
    } catch (e, s) {
      log("Receipt PDF failed: $e", stackTrace: s);
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast("Could not create the receipt. Please try again.".tr);
      return null;
    }
  }

  Future<void> downloadReceipt() async {
    final File? file = await _saveReceipt();
    if (file == null) return;
    // The documents directory is private to the app; on Android also drop a
    // copy in the public Download folder, as the wallet statement does.
    if (Platform.isAndroid) {
      try {
        final Directory downloads = Directory('/storage/emulated/0/Download');
        if (await downloads.exists()) {
          await file.copy('${downloads.path}/${file.uri.pathSegments.last}');
          ShowToastDialog.showToast("Receipt downloaded in download folder".tr);
          return;
        }
      } catch (e) {
        log("Receipt copy to Download failed: $e");
      }
    }
    ShowToastDialog.showToast("Receipt saved".tr);
  }

  Future<void> shareReceipt() async {
    final File? file = await _saveReceipt();
    if (file == null) return;
    await _share(file);
  }

  Future<void> _share(File file) async {
    final String orderNo = Constant.orderId(orderId: orderModel.value.id.toString());
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/pdf')],
          subject: "${"Receipt".tr} ${"Order".tr} $orderNo",
          text: "${orderModel.value.vendor?.title ?? ''} - ${"Receipt".tr} ${"Order".tr} $orderNo".trim(),
        ),
      );
    } catch (e) {
      log("Receipt share failed: $e");
      ShowToastDialog.showToast("Could not share the receipt.".tr);
    }
  }

  Future<void> printTicket(BuildContext context) async {
    bool? isConnected = await PrintBluetoothThermal.connectionStatus;

    if (isConnected == true) {
      List<int> bytes = await getTicket();
      String base64Image = base64Encode(bytes);

      log(base64Image.toString());

      final result = await PrintBluetoothThermal.writeBytes(bytes);
      if (result == true) {
        showDialog(
          context: context,
          builder: (_) {
            final isDarkMode = Theme.of(context).brightness == Brightness.dark;
            final backgroundColor = isDarkMode ? AppThemeData.grey900 : AppThemeData.grey50;
            final textColor = isDarkMode ? AppThemeData.surface : AppThemeData.surfaceDark;

            return AlertDialog(
              backgroundColor: backgroundColor,
              title: Text("Success".tr, style: TextStyle(color: textColor)),
              content: Text("Invoice printed successfully.".tr, style: TextStyle(color: textColor)),
              actions: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () {
                        Navigator.pop(context); // Close dialog
                      },
                      child: Text('Close'.tr),
                    ),
                  ],
                ),
              ],
            );
          },
        );
      }
    } else {
      getBluetooth();
    }
  }

  RxList availableBluetoothDevices = [].obs;

  Future<void> getBluetooth() async {
    final List bluetooths = await PrintBluetoothThermal.pairedBluetooths;
    availableBluetoothDevices.value = bluetooths;
    showLoadingAlert();
  }

  Future<dynamic> showLoadingAlert() {
    return showDialog(
      context: Get.context!,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          title: Text('Connect Bluetooth device'.tr),
          content: SizedBox(
            width: double.maxFinite,
            child: availableBluetoothDevices.isEmpty
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Center(child: Text("Please connect device from your bluetooth setting.".tr)),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () {
                            Navigator.pop(context); // Close dialog
                          },
                          child: Text('Close'.tr),
                        ),
                      ),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ListView.builder(
                        itemCount: availableBluetoothDevices.length,
                        shrinkWrap: true,
                        itemBuilder: (context, index) {
                          BluetoothInfo device = availableBluetoothDevices[index];
                          log(device.name.toString());
                          return ListTile(
                            onTap: () {
                              setConnect(device.macAdress, context);
                              Navigator.pop(context);
                            },
                            title: Text(device.name),
                            subtitle: Text("Click to connect".tr),
                          );
                        },
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () {
                            Navigator.pop(context); // Close dialog
                          },
                          child: Text('Close'.tr),
                        ),
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }

  Future<void> setConnect(String mac, BuildContext context) async {
    final bool result = await PrintBluetoothThermal.connect(macPrinterAddress: mac);
    if (result == true) {
      printTicket(context);
    }
  }

  Future<List<int>> getTicket() async {
    CapabilityProfile profile = await CapabilityProfile.load();
    // The admin's signature (F65), read before the ticket is written.
    final ReceiptSignature signature = await ReceiptSignature.fetch();
    return ticket(PrintableGenerator(PaperSize.mm80, profile), signature);
  }

  /// The ticket's bytes, [signature] at its end. The ticket is written in the
  /// printer's Windows-1252 table, whose letters are Latin-1's, like the PDF
  /// fonts': it is made in a language they can print ([PrintLanguage]),
  /// English while the app is in Arabic. A character it cannot write prints
  /// as "?" ([PrintableGenerator]), and a price shows the currency's code
  /// instead of a symbol it cannot write ([_ticketMoney]).
  List<int> ticket(PrintableGenerator generator, ReceiptSignature signature) => PrintLanguage.run(() => _ticket(generator, signature));

  /// An amount on the ticket: [OrderReceiptPdf.money], the currency's code
  /// instead of a symbol outside Latin-1 (₹, €...), as on the PDF receipt.
  String _ticketMoney(Object amount) => OrderReceiptPdf.money(double.tryParse(amount.toString()) ?? 0, orderCurrency);

  /// Every text the generator makes goes into [_ticket]'s bytes: the
  /// generator keeps the style it last sent (centred, bold...), so a text
  /// whose bytes were dropped made it think the printer was back at the
  /// left and plain. It was not: the separator, the order id and the date
  /// after the centred header printed centred, the separator after the
  /// order id bold (21 Dec 2026).
  List<int> _ticket(PrintableGenerator generator, ReceiptSignature signature) {
    List<int> bytes = [];

    /// A line of the ticket: [label] on the left, [value] on the right (in
    /// the "Price" column). A text longer than its column goes on below.
    List<int> line(String label, String value, {bool boldLabel = false, bool boldValue = false}) => generator.row([
          PosColumn(text: label, width: 6, styles: PosStyles(bold: boldLabel)),
          PosColumn(text: value, width: 5, styles: PosStyles(align: PosAlign.right, bold: boldValue)),
          PosColumn(text: '', width: 1),
        ]);

    /// A text across the ticket, on as many lines as it takes.
    List<int> wide(String text, {bool bold = false}) => generator.row([PosColumn(text: text, width: 12, styles: PosStyles(bold: bold))]);

    // The printer's Windows-1252 table (ESC t 16), whose letters are
    // Latin-1's: the printer starts with its own table (PC437), where the
    // byte of "é" is a "Θ".
    bytes += generator.setGlobalCodeTable('CP1252');
    bytes += generator.text(
      orderModel.value.vendor!.title.toString(),
      styles: const PosStyles(align: PosAlign.center, height: PosTextSize.size2, width: PosTextSize.size2, bold: true),
      linesAfter: 1,
    );
    // Formatter: a store with no stored location printed "null" on the bill.
    bytes += generator.text(formatAddress([orderModel.value.vendor!.location]), styles: const PosStyles(align: PosAlign.center));
    bytes += generator.text('Phone: ${orderModel.value.vendor!.phonenumber}', styles: const PosStyles(align: PosAlign.center));
    bytes += generator.text('TIN/VAT No.: xxxxxxxxxxxxx', styles: const PosStyles(align: PosAlign.center));
    bytes += generator.hr(ch: '-', len: 32);
    bytes += generator.text(
      orderModel.value.id.toString(),
      styles: const PosStyles(align: PosAlign.left, bold: true, width: PosTextSize.size1, height: PosTextSize.size2),
    );

    // The order's date and time (it printed the store's creation date before).
    final placedAt = orderModel.value.createdAt;
    if (placedAt != null) {
      bytes += generator.text(
        'Date: ${DateFormat('MMM d yyyy, h:mm:ss a').format(placedAt.toDate())} ',
        styles: const PosStyles(align: PosAlign.left),
      );
    }
    bytes += line('Type'.tr, orderModel.value.takeAway == false ? 'Deliver to door'.tr : 'Takeaway'.tr, boldLabel: true, boldValue: true);
    bytes += generator.hr(ch: '-', len: 32);
    bytes += line('Item'.tr, 'Price'.tr, boldLabel: true, boldValue: true);
    bytes += generator.hr(ch: '-', len: 32);

    for (final CartProductModel product in orderModel.value.products ?? <CartProductModel>[]) {
      // The unit price charged (the discounted or the wholesale price), as
      // the order's subtotal counts it: the ticket printed the list price.
      final double qty = double.parse(product.quantity.toString());
      bytes += line(product.name ?? '', '${_ticketMoney(product.unitPrice)} x ${product.quantity}');
      bytes += line('', _ticketMoney(product.unitPrice * qty), boldValue: true);

      if (product.isWholesale == true) {
        // ASCII only: thermal printers may not render "·".
        final String minQty = (product.wholesaleMinQty ?? '').trim();
        bytes += generator.text(
          minQty.isEmpty ? 'Wholesale'.tr : '${'Wholesale'.tr} - ${'from'.tr} $minQty ${'units'.tr}',
          styles: const PosStyles(align: PosAlign.left, height: PosTextSize.size1, width: PosTextSize.size1),
        );
      }

      final Map<String, dynamic> options = product.variantInfo?.variantOptions ?? const {};
      for (final String option in options.keys) {
        bytes += line('${options[option]}', '');
      }

      bytes += generator.hr(ch: '-', len: 32);

      // One row per add-on at its own quantity. A legacy line charged every
      // add-on once per product unit, so its rows carry that quantity and the
      // group is priced on one row after them.
      final List<CartAddon> addons = product.addonLines;
      for (final CartAddon addon in addons) {
        bytes += line(addon.name, product.hasAddonQuantities ? _ticketMoney(addon.subtotal) : '');
        bytes += line(product.hasAddonQuantities ? '${_ticketMoney(addon.unitPrice)} x ${addon.quantity}' : 'x ${addon.quantity}', '');

        bytes += generator.hr(ch: '-', len: 32);
      }
      if (!product.hasAddonQuantities && addons.isNotEmpty) {
        bytes += line('Addons'.tr, _ticketMoney(product.addonsTotal));
      }
    }

    // The totals: the figures of the order screen and the PDF receipt
    // (calculatePrice). Grand Total = items - discounts + packaging + taxes;
    // what the customer paid adds the delivery, the tip and the platform's
    // fee. The ticket summed the list prices, left out the special discount
    // and the packaging, and counted its own tax.
    bytes += generator.hr(ch: '-', len: 32);
    bytes += line('Subtotal -> Items:'.tr, _ticketMoney(subTotal.value), boldValue: true);
    final double discount = couponAmount.value + specialDiscountAmount.value;
    bytes += line('Discount:'.tr, discount > 0 ? '- ${_ticketMoney(discount)}' : _ticketMoney(0), boldValue: true);
    if (packagingCharge.value > 0) bytes += line('Packaging charge'.tr, _ticketMoney(packagingCharge.value));
    bytes += generator.hr(ch: '-', len: 32);

    // The order's own taxes: counted for an order taxed as a whole only.
    if (orderModel.value.taxScope == "order") {
      for (final TaxModel taxModel in orderModel.value.taxSetting ?? <TaxModel>[]) {
        bytes += line(taxModel.title.toString(), _ticketMoney(Constant.calculateTax(amount: (subTotal.value - discount).toString(), taxModel: taxModel)));
      }
    }
    bytes += generator.hr(ch: '-', len: 32);
    bytes += line('Subtotal-> Tax:'.tr, _ticketMoney(totalTaxAmount.value), boldValue: true);

    bytes += generator.hr(ch: '-', len: 32);
    bytes += line('Grand Total:'.tr, _ticketMoney(totalAmount.value), boldLabel: true, boldValue: true);
    bytes += line('Total due:'.tr, _ticketMoney(totalAmount.value), boldValue: true);
    bytes += line('Total payment:'.tr, _ticketMoney(totalAmount.value), boldValue: true);
    bytes += line('Change due:'.tr, '0', boldValue: true);

    bytes += generator.hr(ch: '-', len: 32);
    bytes += line('Service Charge:'.tr, '0.00');
    // Free delivery: what the customer paid counts neither the delivery nor
    // a tip (calculatePrice), and the PDF receipt shows no tip. Free unless
    // it is false, as calculatePrice and the PDF receipt count it.
    final bool freeDelivery = orderModel.value.isFreeDelivery != false;
    bytes += line('Delivery Charge:'.tr, freeDelivery ? 'Free'.tr : _ticketMoney(deliveryCharges.value));
    if (!freeDelivery) bytes += line('Delivery Man Tip:'.tr, _ticketMoney(deliveryTips.value));
    if (platformFee.value > 0) bytes += line('Platform fee'.tr, _ticketMoney(platformFee.value));
    if (platformTaxAmount.value > 0) bytes += line('Platform fee tax'.tr, _ticketMoney(platformTaxAmount.value));
    if (driverDeliveryTaxAmount.value > 0) bytes += line('Delivery tax'.tr, _ticketMoney(driverDeliveryTaxAmount.value));

    bytes += generator.hr(ch: '-', len: 32);
    // The PDF receipt's two totals.
    bytes += line('Store total'.tr, _ticketMoney(totalAmount.value), boldValue: true);
    bytes += line('Total paid by customer'.tr, _ticketMoney(totalRejectAmount.value), boldLabel: true, boldValue: true);

    bytes += generator.hr(ch: '-', len: 32);
    bytes += wide('Billing to : Walkin'.tr);
    // The ShippingAddress object was interpolated straight into the line,
    // which printed "Instance of 'ShippingAddress'"; the formatter also keeps
    // "null" parts off the printed bill, and an order with no usable address
    // (takeaway, POS) prints no address row at all (report 02#18).
    final String billAddress = orderModel.value.address?.getFullAddress() ?? '';
    if (billAddress.isNotEmpty) bytes += wide('${'Bill Address:'.tr} $billAddress');
    bytes += wide('${'Bill By:'.tr} ${orderModel.value.vendor!.authorName}');
    bytes += wide('Table: none'.tr);
    bytes += wide('${'Order ID:'.tr} ${orderModel.value.id.toString()}', bold: true);
    bytes += generator.hr(ch: '-', len: 32);
    bytes += generator.text('Thank you very much'.tr, styles: const PosStyles(align: PosAlign.center, bold: true));
    bytes += generator.text('Please do come again!!'.tr, styles: const PosStyles(align: PosAlign.center, bold: true));
    bytes += generator.hr(ch: '-', len: 32);
    // The admin's signature (F65), at the end of the ticket.
    bytes += receiptSignatureTicket(generator, signature);
    bytes += generator.cut();
    return bytes;
  }
}
