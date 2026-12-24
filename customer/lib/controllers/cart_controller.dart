import 'dart:async';
import 'package:customer/utils/maintenance_mode.dart';
import 'package:customer/payment/create_razor_pay_order_model.dart';
import 'package:customer/payment/rozorpay_conroller.dart';
import 'package:customer/models/payment_model/hosted_gateway_settings.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateway_checkout.dart';
import 'package:customer/payment/hosted_gateway/hosted_gateways.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:customer/utils/product_service_commission.dart';
import 'package:customer/service/order_attachment_upload.dart';
import 'package:customer/utils/order_attachment.dart';
import 'package:customer/utils/saved_payment_methods.dart';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:math' as maths;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:customer/constant/constant.dart';
import 'package:customer/models/cart_product_model.dart';
import 'package:customer/models/coupon_model.dart';
import 'package:customer/models/order_model.dart';
import 'package:customer/models/product_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:customer/utils/preferences.dart';
import 'package:customer/utils/distance_fare.dart';
import 'package:flutter/material.dart';
import 'package:flutter_paypal/flutter_paypal.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/cashback_model.dart';
import '../models/cashback_redeem_model.dart';
import '../models/payment_model/cod_setting_model.dart';
import '../models/payment_model/flutter_wave_model.dart';
import '../models/payment_model/mercado_pago_model.dart';
import '../models/payment_model/mid_trans.dart';
import '../models/payment_model/orange_money.dart';
import '../models/payment_model/pay_fast_model.dart';
import '../models/payment_model/pay_stack_model.dart';
import '../models/payment_model/paypal_model.dart';
import '../models/payment_model/paytm_model.dart';
import '../models/payment_model/razorpay_model.dart';
import '../models/payment_model/stripe_model.dart';
import '../models/payment_model/wallet_setting_model.dart';
import '../models/payment_model/xendit.dart';
import '../models/wallet_transaction_model.dart';
import '../payment/mercado_pago_screen.dart';
import '../payment/pay_fast_screen.dart';
import '../payment/get_paytm_txt_token.dart';
import '../payment/midtrans_screen.dart';
import '../payment/orange_pay_screen.dart';
import '../payment/paystack/pay_stack_screen.dart';
import '../payment/paystack/pay_stack_url_model.dart';
import '../payment/paystack/paystack_url_genrater.dart';
import '../payment/stripe_failed_model.dart';
import '../payment/xendit_model.dart';
import '../payment/xendit_screen.dart';
import '../screen_ui/multi_vendor_service/cart_screen/oder_placing_screens.dart';
import '../screen_ui/multi_vendor_service/wallet_screen/wallet_screen.dart';
import '../service/cart_provider.dart';
import '../service/database_helper.dart';
import '../utils/product_delivery_charge.dart';
import '../utils/region_service.dart';
import '../utils/wholesale_pricing.dart';
import 'food_home_controller.dart';
import 'home_e_commerce_controller.dart';
import 'package:customer/models/currency_model.dart';
import '../service/fire_store_utils.dart';
import '../service/push_message.dart';
import '../service/send_notification.dart';
import '../themes/show_toast_dialog.dart';
import '../utils/platform_fee_charge.dart';
import '../utils/cart_attempt.dart';
import '../utils/gateway_request.dart';
import '../utils/transaction_guard.dart';
import '../utils/wallet_checkout.dart';
import '../utils/external_wallet.dart';
import '../utils/multi_store_cart.dart';

/// One store's order of what was paid for.
class _StoreOrder {
  const _StoreOrder({required this.order, required this.write, required this.lines});

  final OrderModel order;
  final WalletOrderWrite write;
  final List<CartProductModel> lines;
}

/// An order as it was when Pay was tapped: what a gateway was paid for is what
/// is saved, whatever the connection does meanwhile. A multi-store cart
/// (client point 115) has one part per store, saved together; the first is
/// the purchase's lead order.
class _CartOrder {
  const _CartOrder({required this.parts, required this.scheduledForLater, required this.total});

  final List<_StoreOrder> parts;
  final bool scheduledForLater;
  final double total;

  OrderModel get order => parts.first.order;
  WalletOrderWrite get write => parts.first.write;
  List<CartProductModel> get lines => parts.first.lines;
}

/// Client point 115: one store's part of a multi-store cart's bill. Its
/// order holds only these products and the store's share of delivery,
/// discount and tip; the platform fee is on the first store's order only.
class StoreBill {
  StoreBill(this.store, this.lines);

  final VendorModel store;
  final List<CartProductModel> lines;

  double distance = 0;
  double subTotal = 0;
  double deliveryCharge = 0;
  double couponAmount = 0;
  double specialDiscountAmount = 0;
  double specialDiscount = 0;
  String specialType = '';
  double packagingCharge = 0;
  double productTax = 0;
  double orderTax = 0;
  double deliveryTax = 0;
  double packagingTax = 0;
  double tip = 0;
  double platformFee = 0;
  double platformTax = 0;
  List<({CartProductModel item, ProductDeliveryLine charge})> deliveryBreakdown = const [];

  double get discount => couponAmount + specialDiscountAmount;
  double get taxTotal => productTax + orderTax + deliveryTax + packagingTax + platformTax;
  double get total => (subTotal - discount) + taxTotal + deliveryCharge + tip + packagingCharge + platformFee;
}

/// Client point 115's messages (translation keys).
abstract final class MultiStoreTexts {
  static const String noPosition = '"@store" has not set its location yet, so it cannot deliver. Please choose TakeAway.';
  static const String unavailable = '"@store" is no longer available.';
  static const String closed = '"@store" is closed now. Every store in your cart must be open to place the order.';
  static const String overLimit = 'Your cart has products from @count stores, but one order can have up to @max. Please remove one store\'s products.';
  static const String currencies = 'The stores in your cart charge in different currencies. Please order from each store separately.';
  static const String capacity = '"@store" has reached its maximum order capacity. Please remove its products or try again later.';
  static const String note = 'Your cart has products from @count stores. Each store gets its own order and delivery; you pay once.';
  static const String scheduleClosed = 'A store in your cart will be closed at the selected scheduled time. Please choose a different date and time.';
}

class CartController extends GetxController {
  RxBool isCashbackApply = false.obs;
  Rx<CashbackModel> bestCashback = CashbackModel().obs;

  late final CartProvider cartProvider = CartProvider();

  /// Client point 115: the cart's stores, in the order their first product
  /// was added; [vendorModel] is the first (the payment methods, currency and
  /// "Add more" follow it).
  final RxList<VendorModel> cartStores = <VendorModel>[].obs;

  /// Each store's part of the bill, for a cart with several stores.
  final RxList<StoreBill> storeBills = <StoreBill>[].obs;

  /// The cart holds products from more than one store.
  bool get isMultiStore => MultiStoreCart.storeIds(cartItem, (CartProductModel l) => l.vendorID).length > 1;

  /// settings/DeliveryCharge of the other stores' regions ("" = global).
  final Map<String, DeliveryCharge> _deliveryChargeOfRegion = {};
  Rx<TextEditingController> reMarkController = TextEditingController().obs;
  Rx<TextEditingController> couponCodeController = TextEditingController().obs;
  Rx<TextEditingController> tipsController = TextEditingController().obs;

  Rx<ShippingAddress> selectedAddress = ShippingAddress().obs;
  Rx<VendorModel> vendorModel = VendorModel().obs;
  Rx<DeliveryCharge> deliveryChargeModel = DeliveryCharge().obs;
  Rx<UserModel> userModel = UserModel().obs;
  RxList<CouponModel> couponList = <CouponModel>[].obs;
  RxList<CouponModel> allCouponList = <CouponModel>[].obs;
  RxString selectedFoodType = "Delivery".obs;

  RxString selectedPaymentMethod = ''.obs;
  RxBool isOrderPlaced = false.obs;

  RxString deliveryType = "instant".obs;
  Rx<DateTime> scheduleDateTime = DateTime.now().obs;
  RxDouble totalDistance = 0.0.obs;
  RxDouble deliveryCharges = 0.0.obs;
  RxDouble subTotal = 0.0.obs;
  RxDouble couponAmount = 0.0.obs;

  RxDouble specialDiscountAmount = 0.0.obs;
  RxDouble specialDiscount = 0.0.obs;
  RxString specialType = "".obs;

  RxDouble deliveryTips = 0.0.obs;
  RxDouble taxAmount = 0.0.obs;
  RxDouble totalAmount = 0.0.obs;
  Rx<CouponModel> selectedCouponModel = CouponModel().obs;

  RxDouble packagingCharge = 0.0.obs;
  RxDouble platformFee = 0.0.obs;
  RxDouble productTaxAmount = 0.0.obs;
  RxDouble orderTaxAmount = 0.0.obs;
  RxDouble driverDeliveryTaxAmount = 0.0.obs;
  RxDouble packagingTaxAmount = 0.0.obs;
  RxDouble platformTaxAmount = 0.0.obs;
  RxDouble totalTaxAmount = 0.0.obs;

  // ---------- Spec F52: the Attached Document ----------

  /// Whether the cart's section asks for one (the admin's setting).
  final Rx<AttachmentMode> attachmentMode = AttachmentMode.off.obs;

  /// The document sent with the order, once uploaded.
  final Rxn<OrderAttachment> attachment = Rxn<OrderAttachment>();

  /// The picked photo on this phone, for its small preview.
  final RxnString attachmentPreview = RxnString();

  final RxBool attachmentUploading = false.obs;

  /// Replaced in tests.
  @visibleForTesting
  static Future<PickedDocument?> Function(AttachmentSource source) pickDocument = OrderAttachmentUpload.pick;
  @visibleForTesting
  static Future<OrderAttachment> Function(PickedDocument file) uploadAttachment = OrderAttachmentUpload.send;

  /// Why the order cannot be placed yet because of the document (a text
  /// key): still uploading, or required and missing.
  String? get attachmentProblem => OrderAttachmentRules.placeOrderProblem(mode: attachmentMode.value, uploading: attachmentUploading.value, attached: attachment.value != null);

  /// The customer picks the document: it is checked, then sent at once.
  Future<void> pickAttachment(AttachmentSource source) async {
    if (attachmentUploading.value || isOrderPlaced.value) return;
    final PickedDocument? file;
    try {
      file = await pickDocument(source);
    } catch (e) {
      // No access to the camera or the files, or no picker available.
      log("CartController.pickAttachment: $e");
      ShowToastDialog.showToast("Could not open your files. Check that the app may access them, then try again.".tr);
      return;
    }
    if (file != null) await attachFile(file);
  }

  /// Checks [file] (a photo or a PDF of 5 MB at most) and uploads it. A new
  /// document replaces the one attached only once it is sent.
  @visibleForTesting
  Future<void> attachFile(PickedDocument file) async {
    final String? problem = OrderAttachmentRules.fileProblem(contentType: file.contentType, size: file.size);
    if (problem != null) {
      ShowToastDialog.showToast(problem.tr);
      return;
    }
    attachmentUploading.value = true;
    try {
      final OrderAttachment sent = await uploadAttachment(file);
      attachment.value = sent;
      attachmentPreview.value = sent.isImage ? file.path : null;
    } catch (e) {
      log("CartController.attachFile: $e");
      ShowToastDialog.showToast(OrderAttachmentRules.failedMessage.tr);
    } finally {
      attachmentUploading.value = false;
    }
  }

  void removeAttachment() {
    if (attachmentUploading.value || isOrderPlaced.value) return;
    attachment.value = null;
    attachmentPreview.value = null;
  }

  /// What the order keeps of its document: nothing when there is none or the
  /// section no longer asks for one.
  @visibleForTesting
  Map<String, dynamic> get attachmentFields {
    final OrderAttachment? document = attachment.value;
    if (document == null || attachmentMode.value == AttachmentMode.off) return const {};
    return {OrderAttachmentRules.orderField: document.toJson()};
  }

  /// The section's mode, read once its store is known; the section as last
  /// loaded when it cannot be read.
  @visibleForTesting
  Future<void> loadAttachmentMode() async {
    final String? sectionId = _cartSectionId;
    final AttachmentMode? mode = await FireStoreUtils.getSectionAttachmentMode(sectionId);
    final known = Constant.sectionConstantModel;
    if (mode != null) {
      attachmentMode.value = mode;
    } else if (known != null && (sectionId == null || known.id == sectionId)) {
      attachmentMode.value = OrderAttachmentRules.modeOf(known.toJson());
    }
  }

  @override
  void onInit() {
    // TODO: implement onInit
    selectedAddress.value = Constant.selectedLocation;
    getCartData();
    getPaymentSettings();
    super.onInit();
  }

  /// False until the bill has been worked out once with everything it needs
  /// (store, product delivery charges, delivery setting). The cart shows
  /// shimmer instead of amounts until then, so the customer never sees the
  /// zeros and part-loaded figures that used to change three times.
  RxBool isBillReady = false.obs;

  /// Store the coupons were loaded for.
  String? _couponsVendorId;

  Future<void> getCartData() async {
    cartProvider.cartStream.listen((event) async {
      cartItem.clear();
      cartItem.addAll(event);
      try {
        if (cartItem.isNotEmpty) {
          await FireStoreUtils.getVendorById(cartItem.first.vendorID.toString()).then((value) {
            if (value != null) {
              vendorModel.value = value;
            }
          });
          await _loadCartStores();
          // Doc 60 first: a section charging per product never needs
          // settings/DeliveryCharge.
          await _loadProductDeliveryCharges();
          await _loadDeliveryCharge();
          await _loadOtherStoresDeliveryCharge();
          await loadAttachmentMode();
        } else {
          cartStores.clear();
        }
      } catch (e, s) {
        log("CartController.getCartData: $e", stackTrace: s);
      }
      // The only calculation of a cart change: everything it reads is loaded.
      calculatePrice();
      isBillReady.value = true;
      // Coupons do not change the bill: loaded after it is shown.
      if (cartItem.isNotEmpty) _loadCoupons().catchError((Object e) => log("CartController._loadCoupons: $e"));
    });
    selectedFoodType.value = OrderTypeMode.current;

    await FireStoreUtils.getUserProfile(FireStoreUtils.getCurrentUid()).then((value) {
      if (value != null) {
        userModel.value = value;
      }
    });
  }

  /// Client point 115: every store of the cart, [vendorModel] first.
  Future<void> _loadCartStores() async {
    final List<String> ids = MultiStoreCart.storeIds(cartItem, (CartProductModel l) => l.vendorID);
    final List<VendorModel> stores = [];
    for (final String id in ids) {
      final VendorModel? known = id == vendorModel.value.id ? vendorModel.value : cartStores.firstWhereOrNull((s) => s.id == id);
      final VendorModel? store = known ?? await FireStoreUtils.getVendorById(id);
      if (store != null) stores.add(store);
    }
    cartStores.assignAll(stores);
  }

  /// The delivery setting of each other store's region (the first store's is
  /// [deliveryChargeModel]).
  Future<void> _loadOtherStoresDeliveryCharge() async {
    if (cartStores.length < 2 || productDeliveryChargeMode.value) return;
    await RegionService.ensureLoaded();
    for (final VendorModel store in cartStores.skip(1)) {
      final String region = RegionService.regionOfVendor(store) ?? '';
      if (region == (_deliveryChargeRegion ?? '') || _deliveryChargeOfRegion.containsKey(region)) continue;
      final DeliveryCharge? value = await FireStoreUtils.getDeliveryCharge(regionId: region.isEmpty ? null : region);
      if (value != null) _deliveryChargeOfRegion[region] = value;
    }
  }

  DeliveryCharge _deliverySettingOf(VendorModel store) {
    final String region = RegionService.regionOfVendor(store) ?? '';
    if (region == (_deliveryChargeRegion ?? '')) return deliveryChargeModel.value;
    return _deliveryChargeOfRegion[region] ?? deliveryChargeModel.value;
  }

  /// The cart store's coupons, once per store. Loaded after the store itself:
  /// they used to be read in parallel, often before the store was known.
  /// A multi-store cart (client point 115) offers each store's coupons, each
  /// for its own store's products.
  Future<void> _loadCoupons() async {
    if (cartStores.length > 1) return _loadStoresCoupons();
    final String? vendorId = vendorModel.value.id;
    if (vendorId == null || vendorId == _couponsVendorId) return;
    _couponsVendorId = vendorId;
    await FireStoreUtils.getAllVendorPublicCoupons(vendorId).then((value) {
      couponList.value = value;
    });
    await FireStoreUtils.getAllVendorCoupons(vendorId).then((value) {
      allCouponList.value = value;
    });
  }

  Future<void> _loadStoresCoupons() async {
    final String key = cartStores.map((s) => s.id).join(',');
    if (key == _couponsVendorId) return;
    _couponsVendorId = key;
    final List<CouponModel> public = [];
    final List<CouponModel> all = [];
    for (final VendorModel store in cartStores) {
      if (store.id == null) continue;
      public.addAll(await FireStoreUtils.getAllVendorPublicCoupons(store.id!));
      all.addAll(await FireStoreUtils.getAllVendorCoupons(store.id!));
    }
    couponList.value = public;
    allCouponList.value = all;
  }

  /// The item total [coupon] is worked out on: its own store's products in a
  /// multi-store cart, unless it is for every store (client point 115).
  double couponBaseFor(CouponModel coupon) {
    if (storeBills.length < 2 || MultiStoreCart.isForAllStores(coupon.vendorID)) return subTotal.value;
    return storeBills.firstWhereOrNull((b) => b.store.id == coupon.vendorID)?.subTotal ?? 0.0;
  }

  // Traffic pricing (client point 103) is for rides only: a store order's
  // delivery charge is the distance charge, with no time part and no busy
  // multiplier, and the order records no `trafficPricing`.

  /// The customer chose another delivery address.
  Future<void> deliveryAddressChanged(ShippingAddress address) async {
    selectedAddress.value = address;
    calculatePrice();
  }

  /// Store region the delivery charge was last loaded for ("" = global).
  String? _deliveryChargeRegion;

  /// settings/DeliveryCharge for the store's region (spec 18.6): reloaded only
  /// when the cart's store region changes.
  Future<void> _loadDeliveryCharge() async {
    // Doc 60: also loaded in product mode - a product without its own tiers
    // costs the store's delivery charge, which may come from this setting.
    await RegionService.ensureLoaded();
    final String region = RegionService.regionOfVendor(vendorModel.value.id == null ? null : vendorModel.value) ?? '';
    if (_deliveryChargeRegion == region) return;
    _deliveryChargeRegion = region;
    await FireStoreUtils.getDeliveryCharge(regionId: region.isEmpty ? null : region).then((value) {
      // No calculatePrice() here: every caller calculates once afterwards.
      if (value != null) deliveryChargeModel.value = value;
    });
  }

  /// Doc 60: the cart's section has `is_delivery_charge_customization`, so a
  /// Delivery order is charged from the products' own `delivery_charges`
  /// tiers ONLY (see [ProductDeliveryCharge]).
  RxBool productDeliveryChargeMode = false.obs;

  /// `delivery_charges` tiers per product id (no `~variant`), read from
  /// `vendor_products` - never from the locally cached cart line.
  final Map<String, List<ProductDeliveryTier>> _productDeliveryTiers = {};

  /// Section the flag above was read for.
  String? _productDeliverySectionId;

  /// The section of the cart's store; the open service when the store does
  /// not say.
  String? get _cartSectionId {
    final String? id = vendorModel.value.sectionId;
    return (id != null && id.isNotEmpty) ? id : Constant.sectionConstantModel?.id;
  }

  static String _productIdOf(CartProductModel line) => (line.id ?? '').split('~').first;

  /// Reads the section flag (once per section) and, when it is on, the tiers
  /// of every cart product not read yet. [validateCartBeforePayment] reads
  /// both again before any payment.
  Future<void> _loadProductDeliveryCharges() async {
    final String? sectionId = _cartSectionId;
    if (_productDeliverySectionId != sectionId) {
      _productDeliverySectionId = sectionId;
      _productDeliveryTiers.clear();
      final bool? fresh = await FireStoreUtils.getSectionDeliveryChargeCustomization(sectionId);
      productDeliveryChargeMode.value =
          fresh ?? (Constant.sectionConstantModel?.id == sectionId && Constant.sectionConstantModel?.isDeliveryChargeCustomization == true);
    }
    if (!productDeliveryChargeMode.value) return;
    final Set<String> missing = cartItem.map(_productIdOf).where((id) => id.isNotEmpty && !_productDeliveryTiers.containsKey(id)).toSet();
    for (final String id in missing) {
      final ProductModel? product = await FireStoreUtils.getProductById(id);
      if (product != null) _productDeliveryTiers[id] = product.deliveryChargeTiers;
    }
  }

  /// Haversine km from the delivery address to the store; 0 when either has
  /// no position (a store without one cannot take Delivery at all - see
  /// [validateCartBeforePayment]).
  double get _deliveryDistanceKm =>
      ProductDeliveryCharge.haversineKm(selectedAddress.value.location?.latitude, selectedAddress.value.location?.longitude, vendorModel.value.latitude, vendorModel.value.longitude) ?? 0.0;

  /// Doc 60: each cart line's delivery charge, shown when the customer taps
  /// the Delivery Fee row. Empty unless [deliveryCharges] came from the
  /// product tiers.
  final RxList<({CartProductModel item, ProductDeliveryLine charge})> productDeliveryBreakdown = <({CartProductModel item, ProductDeliveryLine charge})>[].obs;

  /// Doc 60 order delivery charge: every line's per-piece charge times its
  /// quantity, summed (client rule 9 Oct 2026). A product with no tiers of its
  /// own costs the store's delivery charge ([_storeDeliveryCharge]).
  double _productDeliveryCharge() {
    final breakdown = _productDeliveryLines(cartItem.toList(), _deliveryDistanceKm, _storeDeliveryCharge);
    productDeliveryBreakdown.assignAll(breakdown);
    return ProductDeliveryCharge.orderCharge(breakdown.map((e) => e.charge));
  }

  List<({CartProductModel item, ProductDeliveryLine charge})> _productDeliveryLines(List<CartProductModel> lines, double distanceKm, double Function() storeDeliveryCharge) {
    final List<List<ProductDeliveryTier>> tiers = lines.map((line) => _productDeliveryTiers[_productIdOf(line)] ?? const <ProductDeliveryTier>[]).toList();
    final double? storeCharge = tiers.any((t) => t.isEmpty) ? storeDeliveryCharge() : null;
    return [
      for (int i = 0; i < lines.length; i++)
        (item: lines[i], charge: ProductDeliveryCharge.line(distanceKm, tiers[i], quantity: lines[i].quantity ?? 1, storeCharge: storeCharge)),
    ];
  }

  /// The store's delivery charge as charged when a section does not price per
  /// product: the flat e-commerce section charge, the platform charge when
  /// stores may not set their own, else the store's own (or the platform's).
  double _storeDeliveryCharge() => _storeDeliveryChargeFor(vendorModel.value, totalDistance.value, deliveryChargeModel.value);

  double _storeDeliveryChargeFor(VendorModel store, double distance, DeliveryCharge setting) {
    if (Constant.sectionConstantModel?.isEcommerce == true) {
      return double.tryParse(Constant.sectionConstantModel?.deliveryCharge ?? '0.0') ?? 0.0;
    }
    // Never less than the minimum delivery charge ([DistanceFare]).
    if (setting.vendorCanModify == false) {
      return DistanceFare.ofDelivery(setting, distance);
    }
    return DistanceFare.ofDelivery(store.deliveryCharge ?? setting, distance);
  }

  /// Live prices in the cart / checkout: the store's region currency.
  CurrencyModel? get storeCurrency => RegionService.currencyForVendor(vendorModel.value.id == null ? null : vendorModel.value);

  /// True only once the bill below was worked out to its end. It starts by
  /// setting the total to 0, and a wallet order at 0 takes no money, so nothing
  /// may be paid after a failure: a store with no delivery setup got its orders
  /// for free.
  bool billWorkedOut = false;

  Future<void> calculatePrice() async {
    billWorkedOut = false;
    try {
      _workOutBill();
    } catch (e, s) {
      log("CartController.calculatePrice: $e", stackTrace: s);
      return;
    }
    billWorkedOut = true;
    getCashback();
  }

  void _workOutBill() {
    if (isMultiStore) {
      _workOutMultiStoreBill();
      return;
    }
    storeBills.clear();
    // Reset values
    deliveryCharges.value = 0.0;
    productDeliveryBreakdown.clear();
    subTotal.value = 0.0;
    couponAmount.value = 0.0;
    specialDiscountAmount.value = 0.0;

    productTaxAmount.value = 0.0;
    orderTaxAmount.value = 0.0;
    driverDeliveryTaxAmount.value = 0.0;
    packagingTaxAmount.value = 0.0;
    platformTaxAmount.value = 0.0;
    totalTaxAmount.value = 0.0;

    totalAmount.value = 0.0;
    packagingCharge.value = 0.0;
    platformFee.value = 0.0;

    /// ---------------- DELIVERY CHARGES ----------------
    if (cartItem.isNotEmpty) {
      if (selectedFoodType.value == "Delivery") {
        // A store saved without a position (report 02#2) has no distance:
        // charge the minimum instead of failing the whole cart calculation.
        totalDistance.value =
            double.tryParse(
              Constant.getDistance(
                lat1: selectedAddress.value.location!.latitude.toString(),
                lng1: selectedAddress.value.location!.longitude.toString(),
                lat2: vendorModel.value.latitude.toString(),
                lng2: vendorModel.value.longitude.toString(),
              ),
            ) ??
            0.0;
        if (productDeliveryChargeMode.value && vendorModel.value.isSelfDelivery == true && Constant.isSelfDeliveryFeature == true) {
          // Doc 60, client decision 9 Oct: a store that delivers its orders
          // itself stays free delivery, product tiers or not.
          deliveryCharges.value = 0.0;
        } else if (productDeliveryChargeMode.value) {
          // Doc 60: each product's own tiers (a product without tiers costs
          // the store's delivery charge) times its quantity, summed.
          deliveryCharges.value = _productDeliveryCharge();
        } else if (Constant.sectionConstantModel?.isEcommerce == true) {
          // The section's flat charge; none set in the admin reads as '' and
          // costs nothing (a strict parse failed the whole bill: every total
          // showed 0 and the order could not be paid).
          deliveryCharges.value = double.tryParse(Constant.sectionConstantModel?.deliveryCharge?.trim() ?? '') ?? 0.0;
        } else if (vendorModel.value.isSelfDelivery == true && Constant.isSelfDeliveryFeature == true) {
          deliveryCharges.value = 0.0;
        } else if (deliveryChargeModel.value.vendorCanModify == false) {
          // Never less than the minimum delivery charge ([DistanceFare]).
          deliveryCharges.value = DistanceFare.ofDelivery(deliveryChargeModel.value, totalDistance.value);
        } else {
          deliveryCharges.value = DistanceFare.ofDelivery(vendorModel.value.deliveryCharge ?? deliveryChargeModel.value, totalDistance.value);
        }
      }
    }

    /// ---------------- PACKAGING & PLATFORM ----------------
    if (Constant.sectionConstantModel?.packagingChargeEnable == true) {
      packagingCharge.value = vendorModel.value.packagingCharge != null ? double.parse(vendorModel.value.packagingCharge.toString()) : 0.0;
    }
    // Charged only while the admin has it enabled (PlatformFeeCharge).
    final PlatformFeeCharge platformCharge = PlatformFeeCharge.current();
    platformFee.value = platformCharge.fee;

    log("TaxScope :: ${Constant.taxScope}");

    /// ---------------- SUBTOTAL ----------------
    for (var element in cartItem) {
      final price = element.chargedUnitPrice; // wholesale tier for the line quantity when cheaper (spec 8.2)

      final qty = double.parse(element.quantity.toString());

      // Add-ons at their own quantities, not multiplied by the line's.
      subTotal.value += (price * qty) + element.addonsTotal;
    }

    /// ---------------- COUPON ----------------
    if (selectedCouponModel.value.id != null) {
      couponAmount.value = Constant.calculateDiscount(amount: subTotal.value.toString(), offerModel: selectedCouponModel.value);
    }

    /// ---------------- SPECIAL DISCOUNT ----------------
    if (vendorModel.value.specialDiscountEnable == true && Constant.specialDiscountOffer == true) {
      final now = DateTime.now();
      final day = DateFormat('EEEE', 'en_US').format(now);
      final date = DateFormat('dd-MM-yyyy', 'en_US').format(now);

      for (var element in vendorModel.value.specialDiscount!) {
        if (day == element.day.toString()) {
          for (var slot in element.timeslot ?? []) {
            if (slot.discountType == "delivery") {
              final start = DateFormat("dd-MM-yyyy HH:mm", 'en_US').parse("$date ${slot.from}");
              final end = DateFormat("dd-MM-yyyy HH:mm", 'en_US').parse("$date ${slot.to}");

              if (isCurrentDateInRange(start, end)) {
                specialDiscount.value = double.parse(slot.discount.toString());
                specialType.value = slot.type.toString();

                specialDiscountAmount.value = slot.type == "percentage" ? (subTotal.value * specialDiscount.value / 100) : specialDiscount.value;
              }
            }
          }
        }
      }
    }

    /// ---------------- DISCOUNT RATIO ----------------
    final totalDiscount = couponAmount.value + specialDiscountAmount.value;
    double discountRatio = 0.0;

    if (subTotal.value > 0 && totalDiscount > 0) {
      discountRatio = totalDiscount / subTotal.value;
    }

    /// ---------------- PRODUCT TAX (AFTER DISCOUNT) ----------------
    if (Constant.taxScope == "product") {
      for (var element in cartItem) {
        final price = element.chargedUnitPrice; // wholesale tier for the line quantity when cheaper (spec 8.2)

        final qty = double.parse(element.quantity.toString());

        final itemAmount = (price * qty) + element.addonsTotal;
        final discountedItemAmount = itemAmount - (itemAmount * discountRatio);

        for (var taxElement in element.taxSetting!) {
          if (taxElement.type == "fix") {
            productTaxAmount.value += Constant.calculateTax(amount: discountedItemAmount.toString(), taxModel: taxElement) * qty;
          } else {
            productTaxAmount.value += Constant.calculateTax(amount: discountedItemAmount.toString(), taxModel: taxElement);
          }
        }
      }
    }

    /// ---------------- ORDER TAX ----------------
    if (Constant.taxScope == "order") {
      for (var taxElement in Constant.orderProductTaxList ?? []) {
        orderTaxAmount.value += Constant.calculateTax(amount: (subTotal.value - totalDiscount).toString(), taxModel: taxElement);
      }
    }

    /// ---------------- DELIVERY TAX ----------------
    if (selectedFoodType.value != 'TakeAway' && vendorModel.value.isSelfDelivery != true) {
      for (var taxElement in Constant.driverDeliveryTaxList ?? []) {
        driverDeliveryTaxAmount.value += Constant.calculateTax(amount: deliveryCharges.value.toString(), taxModel: taxElement);
      }
    }

    /// ---------------- PACKAGING TAX ----------------
    if (Constant.sectionConstantModel!.packagingChargeEnable == true && packagingCharge.value > 0) {
      for (var taxElement in Constant.packagingTaxList ?? []) {
        packagingTaxAmount.value += Constant.calculateTax(amount: packagingCharge.value.toString(), taxModel: taxElement);
      }
    }

    /// ---------------- PLATFORM TAX ----------------
    platformTaxAmount.value = platformCharge.taxAmount();

    /// ---------------- TOTAL ----------------
    totalTaxAmount.value = productTaxAmount.value + orderTaxAmount.value + driverDeliveryTaxAmount.value + packagingTaxAmount.value + platformTaxAmount.value;
    log("totalTaxAmount.value :: ${productTaxAmount.value} + ${orderTaxAmount.value} + ${driverDeliveryTaxAmount.value} + ${packagingTaxAmount.value} + ${platformTaxAmount.value}");
    log("totalAmount.value :: ${(subTotal.value - totalDiscount)} + ${totalTaxAmount.value} + ${deliveryCharges.value} + ${deliveryTips.value} + ${packagingCharge.value} + ${platformFee.value}");
    totalAmount.value = (subTotal.value - totalDiscount) + totalTaxAmount.value + deliveryCharges.value + deliveryTips.value + packagingCharge.value + platformFee.value;
  }

  /// Client point 115: each store's bill, worked out as a one-store cart's
  /// is, then added up. A store's coupon applies to its own products only; a
  /// coupon for every store is shared by item total; the tip is shared
  /// equally; the platform fee (and its tax) is on the first store's order.
  void _workOutMultiStoreBill() {
    final Map<String, List<CartProductModel>> groups = MultiStoreCart.byStore(cartItem, (CartProductModel l) => l.vendorID);
    final List<StoreBill> bills = [];
    for (final MapEntry<String, List<CartProductModel>> group in groups.entries) {
      final VendorModel? store = cartStores.firstWhereOrNull((s) => s.id == group.key);
      // A store not loaded yet: no total, so nothing can be paid.
      if (store == null) throw StateError('store ${group.key} not loaded');
      bills.add(StoreBill(store, group.value));
    }
    final bool delivery = selectedFoodType.value == "Delivery";
    for (final StoreBill bill in bills) {
      final VendorModel store = bill.store;
      for (final CartProductModel line in bill.lines) {
        bill.subTotal += (line.chargedUnitPrice * double.parse(line.quantity.toString())) + line.addonsTotal;
      }
      if (delivery) {
        bill.distance = double.tryParse(
              Constant.getDistance(
                lat1: selectedAddress.value.location!.latitude.toString(),
                lng1: selectedAddress.value.location!.longitude.toString(),
                lat2: store.latitude.toString(),
                lng2: store.longitude.toString(),
              ),
            ) ??
            0.0;
        final DeliveryCharge setting = _deliverySettingOf(store);
        final bool selfDelivers = store.isSelfDelivery == true && Constant.isSelfDeliveryFeature == true;
        if (productDeliveryChargeMode.value && selfDelivers) {
          bill.deliveryCharge = 0.0;
        } else if (productDeliveryChargeMode.value) {
          final double km = ProductDeliveryCharge.haversineKm(selectedAddress.value.location?.latitude, selectedAddress.value.location?.longitude, store.latitude, store.longitude) ?? 0.0;
          bill.deliveryBreakdown = _productDeliveryLines(bill.lines, km, () => _storeDeliveryChargeFor(store, bill.distance, setting));
          bill.deliveryCharge = ProductDeliveryCharge.orderCharge(bill.deliveryBreakdown.map((e) => e.charge));
        } else if (Constant.sectionConstantModel?.isEcommerce == true) {
          bill.deliveryCharge = double.tryParse(Constant.sectionConstantModel?.deliveryCharge?.trim() ?? '') ?? 0.0;
        } else if (selfDelivers) {
          bill.deliveryCharge = 0.0;
        } else {
          bill.deliveryCharge = _storeDeliveryChargeFor(store, bill.distance, setting);
        }
      }
      if (Constant.sectionConstantModel?.packagingChargeEnable == true) {
        bill.packagingCharge = store.packagingCharge != null ? double.parse(store.packagingCharge.toString()) : 0.0;
      }
      _specialDiscountOf(bill);
    }

    // Coupon: the store's own, or shared by every store's item total.
    final CouponModel coupon = selectedCouponModel.value;
    if (coupon.id != null) {
      if (MultiStoreCart.isForAllStores(coupon.vendorID)) {
        final double all = bills.fold(0.0, (sum, b) => sum + b.subTotal);
        final double amount = Constant.calculateDiscount(amount: all.toString(), offerModel: coupon);
        final List<double> shares = MultiStoreCart.splitByWeight(amount, bills.map((b) => b.subTotal).toList());
        for (int i = 0; i < bills.length; i++) {
          bills[i].couponAmount = shares[i];
        }
      } else {
        for (final StoreBill bill in bills) {
          if (bill.store.id == coupon.vendorID) bill.couponAmount = Constant.calculateDiscount(amount: bill.subTotal.toString(), offerModel: coupon);
        }
      }
    }

    final List<double> tips = MultiStoreCart.splitEvenly(delivery ? deliveryTips.value : 0.0, bills.length);
    final PlatformFeeCharge platformCharge = PlatformFeeCharge.current();
    for (int i = 0; i < bills.length; i++) {
      final StoreBill bill = bills[i];
      bill.tip = tips[i];
      if (i == 0) {
        bill.platformFee = platformCharge.fee;
        bill.platformTax = platformCharge.taxAmount();
      }
      final double discount = bill.discount;
      final double ratio = bill.subTotal > 0 && discount > 0 ? discount / bill.subTotal : 0.0;
      if (Constant.taxScope == "product") {
        for (final CartProductModel line in bill.lines) {
          final double qty = double.parse(line.quantity.toString());
          final double itemAmount = (line.chargedUnitPrice * qty) + line.addonsTotal;
          final double discounted = itemAmount - (itemAmount * ratio);
          for (final taxElement in line.taxSetting!) {
            final double tax = Constant.calculateTax(amount: discounted.toString(), taxModel: taxElement);
            bill.productTax += taxElement.type == "fix" ? tax * qty : tax;
          }
        }
      }
      if (Constant.taxScope == "order") {
        for (final taxElement in Constant.orderProductTaxList ?? []) {
          bill.orderTax += Constant.calculateTax(amount: (bill.subTotal - discount).toString(), taxModel: taxElement);
        }
      }
      if (selectedFoodType.value != 'TakeAway' && bill.store.isSelfDelivery != true) {
        for (final taxElement in Constant.driverDeliveryTaxList ?? []) {
          bill.deliveryTax += Constant.calculateTax(amount: bill.deliveryCharge.toString(), taxModel: taxElement);
        }
      }
      if (Constant.sectionConstantModel!.packagingChargeEnable == true && bill.packagingCharge > 0) {
        for (final taxElement in Constant.packagingTaxList ?? []) {
          bill.packagingTax += Constant.calculateTax(amount: bill.packagingCharge.toString(), taxModel: taxElement);
        }
      }
    }

    double sum(double Function(StoreBill b) of) => bills.fold(0.0, (total, b) => total + of(b));
    totalDistance.value = bills.first.distance;
    productDeliveryBreakdown.assignAll(bills.expand((b) => b.deliveryBreakdown));
    deliveryCharges.value = sum((b) => b.deliveryCharge);
    subTotal.value = sum((b) => b.subTotal);
    couponAmount.value = sum((b) => b.couponAmount);
    specialDiscountAmount.value = sum((b) => b.specialDiscountAmount);
    packagingCharge.value = sum((b) => b.packagingCharge);
    platformFee.value = sum((b) => b.platformFee);
    productTaxAmount.value = sum((b) => b.productTax);
    orderTaxAmount.value = sum((b) => b.orderTax);
    driverDeliveryTaxAmount.value = sum((b) => b.deliveryTax);
    packagingTaxAmount.value = sum((b) => b.packagingTax);
    platformTaxAmount.value = sum((b) => b.platformTax);
    totalTaxAmount.value = sum((b) => b.taxTotal);
    totalAmount.value = sum((b) => b.total);
    storeBills.assignAll(bills);
  }

  /// A store's special discount for now, as the one-store bill works it out.
  void _specialDiscountOf(StoreBill bill) {
    final VendorModel store = bill.store;
    if (store.specialDiscountEnable != true || Constant.specialDiscountOffer != true) return;
    final now = DateTime.now();
    final day = DateFormat('EEEE', 'en_US').format(now);
    final date = DateFormat('dd-MM-yyyy', 'en_US').format(now);
    for (var element in store.specialDiscount ?? []) {
      if (day != element.day.toString()) continue;
      for (var slot in element.timeslot ?? []) {
        if (slot.discountType != "delivery") continue;
        final start = DateFormat("dd-MM-yyyy HH:mm", 'en_US').parse("$date ${slot.from}");
        final end = DateFormat("dd-MM-yyyy HH:mm", 'en_US').parse("$date ${slot.to}");
        if (isCurrentDateInRange(start, end)) {
          bill.specialDiscount = double.parse(slot.discount.toString());
          bill.specialType = slot.type.toString();
          bill.specialDiscountAmount = slot.type == "percentage" ? (bill.subTotal * bill.specialDiscount / 100) : bill.specialDiscount;
        }
      }
    }
  }

  Future<void> getCashback() async {
    if (Constant.isCashbackActive == true) {
      final paymentMethod = selectedPaymentMethod.value;
      final orderTotal = subTotal.value;
      final now = DateTime.now();

      List<CashbackModel> eligibleCashbacks = [];
      double maxCashbackValue = 0.0;

      final cashbackModelList = await FireStoreUtils.getAllCashbak();

      for (final cashback in cashbackModelList) {
        final startDate = cashback.startDate;
        final endDate = cashback.endDate;

        if (startDate == null || endDate == null) continue;

        final withinDateRange = startDate.toDate().isBefore(now) && endDate.toDate().isAfter(now);
        final meetsMinAmount = orderTotal >= (cashback.minimumPurchaseAmount ?? 0);
        final allPayment = cashback.allPayment ?? false;
        final paymentMatch = allPayment || (cashback.paymentMethods ?? []).contains(paymentMethod);
        final allCustomer = cashback.allCustomer ?? false;
        final customerMatch = allCustomer || (cashback.customerIds ?? []).contains(FireStoreUtils.getCurrentUid());

        final redeemData = await FireStoreUtils.getRedeemedCashbacks(cashback.id ?? '');
        final underLimit = redeemData.length < (cashback.redeemLimit ?? 0);

        if (withinDateRange && meetsMinAmount && paymentMatch && customerMatch && underLimit) {
          eligibleCashbacks.add(cashback);
        }
      }
      bestCashback.value = CashbackModel();
      for (final cashback in eligibleCashbacks) {
        double cashbackValue = 0.0;

        if (cashback.cashbackType == 'Percent') {
          final percentage = cashback.cashbackAmount ?? 0.0;
          cashbackValue = (percentage / 100.0) * orderTotal;
        } else if (cashback.cashbackType == 'Fixed') {
          cashbackValue = cashback.cashbackAmount ?? 0.0;
        }

        final maxDiscount = cashback.maximumDiscount ?? cashbackValue;
        if (cashbackValue > maxDiscount) cashbackValue = maxDiscount;

        if (cashbackValue > maxCashbackValue) {
          maxCashbackValue = cashbackValue;
          bestCashback.value = cashback;
        }
      }

      if (bestCashback.value.id != null) {
        final cashbackValue = maxCashbackValue;
        isCashbackApply.value = true;
        bestCashback.value.cashbackValue = cashbackValue;
      } else {
        bestCashback.value = CashbackModel();
        isCashbackApply.value = false;
      }
    } else {
      bestCashback.value = CashbackModel();
      isCashbackApply.value = false;
    }
  }

  /// Changes a cart line's quantity. A `saleType: wholesale` line is not sold
  /// singly, so a quantity below its floor (the ENTRY tier) is raised rather
  /// than trusted - but **zero still removes the line**: a customer who may
  /// not buy five of something sold in tens is the store's decision, one who
  /// cannot get it out of their cart is a fault.
  Future<void> addToCart({required CartProductModel cartProductModel, required bool isIncrement, required int quantity}) async {
    if (quantity > 0 && quantity < cartProductModel.minOrderQuantity) quantity = cartProductModel.minOrderQuantity;
    if (isIncrement) {
      cartProvider.addToCart(Get.context!, cartProductModel, quantity);
    } else {
      cartProvider.removeFromCart(cartProductModel, quantity);
    }
    update();
  }

  /// Changes one add-on's quantity on a cart line (0 removes it). The
  /// product's own quantity - and so its price - is left exactly as it is.
  Future<void> setAddonQuantity({required CartProductModel cartProductModel, required CartAddon addon, required int quantity}) async {
    if (cartProductModel.addons == null) return;
    final List<CartAddon> addons = cartProductModel.addons!.map((e) => e.copy()).toList();
    final int index = addons.indexWhere((e) => e.name == addon.name);
    if (index < 0) return;
    if (quantity <= 0) {
      addons.removeAt(index);
    } else {
      addons[index].quantity = quantity;
    }
    final CartProductModel line = CartProductModel.fromJson(cartProductModel.toDbJson())
      ..addons = addons
      ..extras = addons.map((e) => e.name).toList()
      ..extrasPrice = "0";
    await cartProvider.addToCart(Get.context!, line, line.quantity ?? 0);
    update();
  }

  /// The store this cart is from: the one the bill loaded, or fetched when the
  /// bill has not loaded it yet. Null for an empty cart.
  Future<VendorModel?> cartStore() async {
    if (cartItem.isEmpty) return null;
    final String vendorId = cartItem.first.vendorID.toString();
    if (vendorModel.value.id == vendorId) return vendorModel.value;
    return FireStoreUtils.getVendorById(vendorId);
  }

  /// Re-reads the cart after it was changed on another screen (checkout's
  /// "Add more"), and works the bill out again through the cart listener.
  Future<void> reloadCart() => cartProvider.reload();

  /// Switches Delivery / TakeAway at checkout (the app-wide order type).
  Future<void> setFoodType(String value) async {
    final String type = OrderTypeMode.normalise(value);
    selectedFoodType.value = type;
    // No delivery tip on a takeaway order: the tip row is hidden in TakeAway,
    // so a tip chosen earlier must not stay in the total.
    if (type != OrderTypeMode.delivery) deliveryTips.value = 0;
    await OrderTypeMode.set(type);
    if (Get.isRegistered<FoodHomeController>()) Get.find<FoodHomeController>().selectedOrderTypeValue.value = type;
    if (Get.isRegistered<HomeECommerceController>()) Get.find<HomeECommerceController>().selectedOrderTypeValue.value = type;
    calculatePrice();
  }

  /// Checks run before any payment starts (spec 7.3 / 8.2), against the
  /// products as they are now: the chosen Delivery / TakeAway mode must be
  /// allowed by every product (effective `fulfilment`), business-only
  /// wholesale products can't be sold here, and wholesale-only lines must
  /// reach their minimum quantity. Also refreshes each line's wholesale tiers.
  Future<bool> validateCartBeforePayment() async {
    final List<String> problems = [];
    // Report 02#2: a store saved without a position is listed (last, no
    // distance) but cannot be routed to - no driver can collect from it and
    // tracking has no pickup point. It takes TakeAway orders only.
    if (selectedFoodType.value == OrderTypeMode.delivery && vendorModel.value.id != null && !vendorModel.value.hasPosition) {
      problems.add("This store has not set its location yet, so it cannot deliver. Please choose TakeAway.".tr);
    }
    // Client point 115: the other stores of a multi-store cart.
    final bool multiStore = isMultiStore;
    final List<VendorModel> otherStores = multiStore ? cartStores.skip(1).toList() : const [];
    if (selectedFoodType.value == OrderTypeMode.delivery) {
      for (final VendorModel other in otherStores) {
        if (!other.hasPosition) problems.add(MultiStoreTexts.noPosition.trParams({'store': other.title ?? ''}));
      }
    }
    // Doc 60: the delivery charge the customer is looking at; re-worked below
    // from the section flag and product tiers as they are now.
    final double shownDeliveryCharge = deliveryCharges.value;
    ShowToastDialog.showLoader("Please wait...".tr);
    try {
      // Its owner deleted their account since (spec F30): a cart filled
      // earlier, or from a past order, cannot be ordered.
      final VendorModel? store = await FireStoreUtils.getVendorById(vendorModel.value.id ?? '').timeout(_readLimit);
      if (store?.ownerDeleted ?? vendorModel.value.ownerDeleted) problems.add("This store is no longer available.".tr);
      // Each line's own store (client point 115), as it is now.
      final Map<String, VendorModel> storeOf = {if (vendorModel.value.id != null) vendorModel.value.id!: store ?? vendorModel.value};
      if (multiStore) {
        // Every store loaded, or no order: a store's bill would be missing.
        if (cartStores.length != MultiStoreCart.storeIds(cartItem, (CartProductModel l) => l.vendorID).length) throw StateError('cart stores not loaded');
        final int limit = (await MultiStoreCartSettings.current(fresh: true).timeout(_readLimit)).storeLimit;
        if (cartStores.length > limit) {
          problems.add(MultiStoreTexts.overLimit.trParams({'count': '${cartStores.length}', 'max': '$limit'}));
        }
        for (final VendorModel other in otherStores) {
          final VendorModel now = await FireStoreUtils.getVendorById(other.id ?? '').timeout(_readLimit) ?? other;
          if (now.ownerDeleted) problems.add(MultiStoreTexts.unavailable.trParams({'store': other.title ?? ''}));
          if (other.id != null) storeOf[other.id!] = now;
        }
        // Every store must be open to place the order; a scheduled order is
        // checked for its time when Pay is tapped.
        if (deliveryType.value != 'schedule') {
          for (final VendorModel s in storeOf.values) {
            if (!s.ownerDeleted && !Constant.statusCheckOpenORClose(vendorModel: s)) problems.add(MultiStoreTexts.closed.trParams({'store': s.title ?? ''}));
          }
        }
        final Set<String?> currencies = storeOf.values.map((s) => RegionService.currencyForVendor(s)?.code).toSet();
        if (currencies.length > 1) problems.add(MultiStoreTexts.currencies.tr);
      }
      final String? sectionId = _cartSectionId;
      final bool? customDelivery = await FireStoreUtils.getSectionDeliveryChargeCustomization(sectionId).timeout(_readLimit);
      if (customDelivery != null) productDeliveryChargeMode.value = customDelivery;
      // Spec F52: the Attached Document as the admin sets it now.
      final AttachmentMode? attachmentNow = await FireStoreUtils.getSectionAttachmentMode(sectionId).timeout(_readLimit);
      if (attachmentNow != null) attachmentMode.value = attachmentNow;
      // Turned off since the cart opened: today's charge needs its setting.
      if (!productDeliveryChargeMode.value) await _loadDeliveryCharge().timeout(_readLimit);
      if (multiStore) await _loadOtherStoresDeliveryCharge().timeout(_readLimit);
      if (_productDeliverySectionId != sectionId) _productDeliveryTiers.clear();
      _productDeliverySectionId = sectionId;
      for (final CartProductModel line in cartItem.toList()) {
        final String productId = (line.id ?? '').split('~').first;
        final String? variantId = (line.id ?? '').contains('~') ? line.id!.split('~').last : null;
        final ProductModel? product = await FireStoreUtils.getProductById(productId).timeout(_readLimit);
        if (product == null) {
          problems.add("${'"'}${line.name ?? ''}${'"'} ${'is no longer available'.tr}");
          continue;
        }
        _productDeliveryTiers[productId] = product.deliveryChargeTiers;
        final String name = line.name ?? product.name ?? '';
        if (!product.allowsFoodType(selectedFoodType.value)) {
          final String allowed = product.effectiveFulfilment.map(OrderTypeMode.labelOf).join(' / ');
          problems.add("${'"'}$name${'"'} ${'is not available for'.tr} ${selectedFoodType.value.tr} (${'only'.tr}: $allowed)");
        }
        if (product.isBusinessOnlyProduct) {
          problems.add("${'"'}$name${'"'}: ${'Business customers only'.tr}");
        }
        // Minimum per LINE, not per product: a variant may carry its own
        // `wholesaleMinQty` (STORE spec §3), which the refreshed line meta
        // already holds. Without one this is the product's figure, exactly as
        // before - as it also is when the store could not be read.
        int minQty = product.minOrderQuantity;
        if (vendorModel.value.id != null) {
          final CartLineMeta meta = WholesalePricing.metaFor(product, storeOf[line.vendorID] ?? vendorModel.value, variantId: variantId);
          final String before = jsonEncode(line.lineMeta?.toJson());
          line.lineMeta = meta;
          if (before != jsonEncode(meta.toJson())) await DatabaseHelper.instance.updateCartProduct(line);
          minQty = meta.minOrderQty;
        }
        if ((line.quantity ?? 0) < minQty) {
          problems.add("${'"'}$name${'"'}: ${'Minimum order'.tr} $minQty ${'pcs'.tr}");
        }
      }
    } catch (e) {
      // Fail closed: an unchecked cart must not reach payment.
      log("validateCartBeforePayment: $e");
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast(cartNotCheckedMessage.tr);
      return false;
    }
    ShowToastDialog.closeLoader();
    calculatePrice();
    if (!billWorkedOut) {
      ShowToastDialog.showToast(billFailedMessage.tr);
      return false;
    }
    // The amount charged must be the amount shown: when the fresh tiers /
    // section flag change the delivery charge, show the new total first.
    if (selectedFoodType.value == OrderTypeMode.delivery && (deliveryCharges.value - shownDeliveryCharge).abs() > 0.004) {
      problems.add("The delivery charge has been updated. Please check the new total before paying.".tr);
    }
    final String? documentProblem = attachmentProblem;
    if (documentProblem != null) problems.add(documentProblem.tr);
    if (problems.isEmpty) return true;
    Get.dialog(
      AlertDialog(
        title: Text("Please review your cart".tr),
        content: SingleChildScrollView(child: Text(problems.map((e) => "• $e").join("\n\n"))),
        actions: [TextButton(onPressed: () => Get.back(), child: Text("OK".tr))],
      ),
    );
    return false;
  }

  static const String billFailedMessage = "We could not work out your total. Please try again.";
  static const String cartNotCheckedMessage = "Could not check your cart. Please try again.";

  /// A read before the payment, on a connection that answers nothing.
  static const Duration _readLimit = Duration(seconds: 15);

  /// One tap on Pay Now: another one does nothing until [pay], and the order
  /// it places, are finished.
  Future<void> oneTap(Future<void> Function() pay) async {
    if (isOrderPlaced.value) return;
    isOrderPlaced.value = true;
    _prepared = null;
    try {
      await pay();
      await _placing;
    } finally {
      isOrderPlaced.value = false;
    }
  }

  Future<void>? _placing;
  _CartOrder? _prepared;

  /// Before a gateway is opened: online, no order of this cart still to be
  /// confirmed, and the order itself, with its id. False when the customer was
  /// told why not.
  Future<bool> prepareOrder() async {
    if (!await GatewayRequest.ready(CartAttempt.scope)) return false;
    _prepared = await _prepare();
    ShowToastDialog.closeLoader();
    return _prepared != null;
  }

  /// Places the order: the one a gateway was paid for ([prepareOrder]), else
  /// the cart as it is.
  Future<void> placeOrder() {
    isOrderPlaced.value = true;
    return _placing ??= _placeOrder().whenComplete(() {
      _placing = null;
      isOrderPlaced.value = false;
    });
  }

  Future<void> _placeOrder() async {
    final _CartOrder? prepared = _prepared;
    _prepared = null;
    if (prepared == null && !billWorkedOut) {
      ShowToastDialog.showToast(billFailedMessage.tr);
      return;
    }
    if (prepared == null && selectedPaymentMethod.value == PaymentGateway.wallet.name) {
      if (double.parse(userModel.value.walletAmount.toString()) < totalAmount.value) {
        ShowToastDialog.showToast("You don't have sufficient wallet balance to place order".tr);
        return;
      }
    }
    if (prepared == null && !await GatewayRequest.ready(CartAttempt.scope, paidOnly: true)) return;
    // An earlier order, of another cart, has no answer yet: its result first,
    // or this cart would be taken for that order. (The same one sent again is
    // recognised by its ids.)
    final String? earlier = AttemptIds.open(CartAttempt.scope);
    if (prepared == null && TransactionGuard.pendingOf(CartAttempt.scope) != null && (earlier == null || !await CartAttempt.isFor(earlier, how: how))) {
      if (!await GatewayRequest.ready(CartAttempt.scope)) return;
    }
    final _CartOrder? cartOrder = prepared ?? await _prepare();
    if (cartOrder != null) await setOrder(cartOrder);
  }

  Future<_CartOrder?> _prepare() async {
    if (!billWorkedOut) {
      ShowToastDialog.showToast(billFailedMessage.tr);
      return null;
    }
    // Spec F52: never an order without its document still uploading, or
    // without the one the section requires.
    final String? documentProblem = attachmentProblem;
    if (documentProblem != null) {
      ShowToastDialog.showToast(documentProblem.tr);
      return null;
    }
    ShowToastDialog.showLoader("Please wait...".tr);
    try {
      return await _buildOrder();
    } catch (e, s) {
      log("CartController._prepare: $e", stackTrace: s);
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast(cartNotCheckedMessage.tr);
      return null;
    }
  }

  /// What an order of the same cart may still differ by.
  @visibleForTesting
  String get how {
    final ShippingAddress to = selectedAddress.value;
    return jsonEncode([
      selectedPaymentMethod.value,
      selectedFoodType.value,
      totalAmount.value,
      to.id, to.address, to.locality, to.landmark, to.location?.latitude, to.location?.longitude,
      deliveryType.value,
      if (deliveryType.value == 'schedule') scheduleDateTime.value.millisecondsSinceEpoch,
      reMarkController.value.text,
      selectedCouponModel.value.id,
      deliveryTips.value,
      if (attachment.value != null) attachment.value!.url,
    ]);
  }

  Future<_CartOrder?> _buildOrder() async {
    if (isMultiStore) return _buildMultiStoreOrder();
    if ((Constant.isSubscriptionModelApplied == true || Constant.sectionConstantModel?.adminCommision?.isEnabled == true) && vendorModel.value.subscriptionPlan != null) {
      final VendorModel? vendor = await FireStoreUtils.getVendorById(vendorModel.value.id!).timeout(_readLimit);
      if (vendor?.subscriptionTotalOrders == '0') {
        ShowToastDialog.closeLoader();
        ShowToastDialog.showToast("This vendor has reached their maximum order capacity. Please select a different vendor or try again later.".tr);
        return null;
      }
    }

    final List<CartProductModel> lines = [];
    for (CartProductModel cartProduct in cartItem) {
      CartProductModel tempCart = cartProduct;
      // A legacy line's names without a price were never charged; a line with
      // per-add-on quantities keeps its free add-ons (the store still packs them).
      if (cartProduct.addons == null && cartProduct.extrasPrice == '0') {
        tempCart.extras = [];
      }
      lines.add(tempCart);
    }

    Map<String, dynamic> specialDiscountMap = {'special_discount': specialDiscountAmount.value, 'special_discount_label': specialDiscount.value, 'specialType': specialType.value};

    OrderModel orderModel = OrderModel();
    // One id per order, whatever the number of attempts (spec F27).
    orderModel.id = AttemptIds.of(CartAttempt.scope, Constant.getUuid);
    orderModel.address = selectedAddress.value;
    orderModel.authorID = FireStoreUtils.getCurrentUid();
    orderModel.author = userModel.value;
    orderModel.vendorID = vendorModel.value.id;
    orderModel.vendor = vendorModel.value;
    // vendor_orders.regionId = the store's region (spec 18.12).
    orderModel.regionId = RegionService.regionOfVendor(vendorModel.value);
    orderModel.adminCommission =
        Constant.sectionConstantModel?.adminCommision?.isEnabled == false
            ? '0'
            : vendorModel.value.adminCommission != null
            ? vendorModel.value.adminCommission!.amount.toString()
            : Constant.sectionConstantModel?.adminCommision?.amount.toString();
    orderModel.adminCommissionType =
        Constant.sectionConstantModel?.adminCommision?.isEnabled == false
            ? 'fixed'
            : vendorModel.value.adminCommission != null
            ? vendorModel.value.adminCommission!.commissionType
            : Constant.sectionConstantModel?.adminCommision?.commissionType;
    orderModel.status = Constant.orderPlaced;
    orderModel.discount = couponAmount.value;
    orderModel.couponId = selectedCouponModel.value.id;
    orderModel.paymentMethod = selectedPaymentMethod.value;
    // The charged unit price is written on each line (isWholesale /
    // wholesaleMinQty for wholesale lines) and never re-derived later.
    orderModel.products = cartItem.map((e) => e.toOrderLine()).toList();
    orderModel.sectionId = Constant.sectionConstantModel?.id;
    orderModel.specialDiscount = specialDiscountMap;
    orderModel.couponCode = selectedCouponModel.value.code;
    orderModel.deliveryCharge = deliveryCharges.value.toString();
    orderModel.tipAmount = deliveryTips.value.toString();
    orderModel.notes = reMarkController.value.text;
    orderModel.takeAway = selectedFoodType.value == "Delivery" ? false : true;
    orderModel.createdAt = Timestamp.now();
    orderModel.scheduleTime = deliveryType.value == "schedule" ? Timestamp.fromDate(scheduleDateTime.value) : null;
    orderModel.cashback = bestCashback.value.id == null ? null : bestCashback.value;

    orderModel.taxSetting = Constant.taxScope == "order" ? Constant.orderProductTaxList : [];
    orderModel.driverDeliveryTax = Constant.driverDeliveryTaxList;
    orderModel.packagingTax = Constant.packagingTaxList;
    // The platform fee's taxes only with a charged fee (calculatePrice).
    orderModel.platformTax = platformFee.value > 0 ? PlatformFeeCharge.current().taxes : [];
    orderModel.taxScope = Constant.taxScope;
    orderModel.platformFee = platformFee.value.toString();
    orderModel.packagingChargeEnable = Constant.sectionConstantModel?.packagingChargeEnable == true;

    // An order for a later time is written with `scheduledNotificationSent:
    // false` and sends the store NOTHING now: the `scheduledOrderNotifier`
    // Cloud Function pushes the store owner when it becomes due. Anything
    // else - including a scheduled time that has already passed - is today's
    // loud new-order push, whose data carries `type` (the template type) and
    // the order id.
    final Map<String, dynamic> scheduledFields = ScheduledOrderNotice.orderFields(scheduleTime: orderModel.scheduleTime?.toDate(), now: DateTime.now());
    final bool scheduledForLater = scheduledFields.isNotEmpty;

    // The rule of the Admin Product & Service Commission: paid by the store out
    // of its earnings, so nothing here changes what the customer pays or sees.
    final Map<String, dynamic> orderFields = {
      ...scheduledFields,
      // Spec F52: the same for every payment; a gateway's order keeps it from
      // here until it is written after the payment.
      ...attachmentFields,
      ...ProductServiceCommission.orderFields(
        ProductServiceCommission.resolve(
          master: await FireStoreUtils.productServiceCommissionSwitch(),
          own: vendorModel.value.productServiceCommission,
          section: Constant.sectionConstantModel?.productServiceCommission,
        ),
      ),
    };

    final WalletOrderWrite write = await FireStoreUtils.vendorOrderWrite(orderModel, extraFields: orderFields).timeout(_readLimit);
    await CartAttempt.remember([orderModel.id!, _walletRowId], how: how);
    return _CartOrder(parts: [_StoreOrder(order: orderModel, write: write, lines: lines)], scheduledForLater: scheduledForLater, total: totalAmount.value);
  }

  /// Client point 115: one order per store, linked as one purchase
  /// ([MultiStoreFields]), each with only its store's products and its share
  /// of delivery, discount and tip; the first also has the platform fee and
  /// the cashback. Paid once, for [totalAmount], and saved together.
  Future<_CartOrder?> _buildMultiStoreOrder() async {
    final List<StoreBill> bills = storeBills.toList();
    if (bills.length < 2) throw StateError('multi-store bill not worked out');
    for (final StoreBill bill in bills) {
      if ((Constant.isSubscriptionModelApplied == true || Constant.sectionConstantModel?.adminCommision?.isEnabled == true) && bill.store.subscriptionPlan != null) {
        final VendorModel? vendor = await FireStoreUtils.getVendorById(bill.store.id!).timeout(_readLimit);
        if (vendor?.subscriptionTotalOrders == '0') {
          ShowToastDialog.closeLoader();
          ShowToastDialog.showToast(MultiStoreTexts.capacity.trParams({'store': bill.store.title ?? ''}));
          return null;
        }
      }
    }
    // One id per order, whatever the number of attempts (spec F27); the
    // others close with the first (AttemptIds.done).
    final List<String> ids = [
      for (int i = 0; i < bills.length; i++) i == 0 ? AttemptIds.of(CartAttempt.scope, Constant.getUuid) : AttemptIds.of('${CartAttempt.scope}#store${i + 1}', Constant.getUuid),
    ];
    final Map<String, dynamic> link = MultiStoreFields.of(orderIds: ids, storeNames: bills.map((b) => b.store.title ?? '').toList());
    final Timestamp createdAt = Timestamp.now();
    final Timestamp? scheduleTime = deliveryType.value == "schedule" ? Timestamp.fromDate(scheduleDateTime.value) : null;
    final Map<String, dynamic> scheduledFields = ScheduledOrderNotice.orderFields(scheduleTime: scheduleTime?.toDate(), now: DateTime.now());
    final bool scheduledForLater = scheduledFields.isNotEmpty;
    final Object? commissionSwitch = await FireStoreUtils.productServiceCommissionSwitch();
    final bool commissionOff = Constant.sectionConstantModel?.adminCommision?.isEnabled == false;
    final List<_StoreOrder> parts = [];
    for (int i = 0; i < bills.length; i++) {
      final StoreBill bill = bills[i];
      final VendorModel store = bill.store;
      final List<CartProductModel> lines = [
        for (final CartProductModel line in bill.lines)
          // A legacy line's names without a price were never charged.
          if (line.addons == null && line.extrasPrice == '0') (line..extras = []) else line,
      ];
      final OrderModel order = OrderModel()
        ..id = ids[i]
        ..address = selectedAddress.value
        ..authorID = FireStoreUtils.getCurrentUid()
        ..author = userModel.value
        ..vendorID = store.id
        ..vendor = store
        ..regionId = RegionService.regionOfVendor(store)
        ..adminCommission = commissionOff ? '0' : store.adminCommission != null ? store.adminCommission!.amount.toString() : Constant.sectionConstantModel?.adminCommision?.amount.toString()
        ..adminCommissionType = commissionOff ? 'fixed' : store.adminCommission != null ? store.adminCommission!.commissionType : Constant.sectionConstantModel?.adminCommision?.commissionType
        ..status = Constant.orderPlaced
        ..discount = bill.couponAmount
        ..couponId = bill.couponAmount > 0 ? selectedCouponModel.value.id : null
        ..couponCode = bill.couponAmount > 0 ? selectedCouponModel.value.code : null
        ..paymentMethod = selectedPaymentMethod.value
        ..products = bill.lines.map((e) => e.toOrderLine()).toList()
        ..sectionId = Constant.sectionConstantModel?.id
        ..specialDiscount = {'special_discount': bill.specialDiscountAmount, 'special_discount_label': bill.specialDiscount, 'specialType': bill.specialType}
        ..deliveryCharge = bill.deliveryCharge.toString()
        ..tipAmount = bill.tip.toString()
        ..notes = reMarkController.value.text
        ..takeAway = selectedFoodType.value == "Delivery" ? false : true
        ..createdAt = createdAt
        ..scheduleTime = scheduleTime
        ..cashback = i == 0 && bestCashback.value.id != null ? bestCashback.value : null
        ..taxSetting = Constant.taxScope == "order" ? Constant.orderProductTaxList : []
        ..driverDeliveryTax = Constant.driverDeliveryTaxList
        ..packagingTax = Constant.packagingTaxList
        ..platformTax = bill.platformFee > 0 ? PlatformFeeCharge.current().taxes : []
        ..taxScope = Constant.taxScope
        ..platformFee = bill.platformFee.toString()
        ..packagingChargeEnable = Constant.sectionConstantModel?.packagingChargeEnable == true;
      final Map<String, dynamic> fields = {
        ...scheduledFields,
        ...attachmentFields,
        ...ProductServiceCommission.orderFields(
          ProductServiceCommission.resolve(master: commissionSwitch, own: store.productServiceCommission, section: Constant.sectionConstantModel?.productServiceCommission),
        ),
        ...link,
      };
      final WalletOrderWrite write = await FireStoreUtils.vendorOrderWrite(order, extraFields: fields).timeout(_readLimit);
      parts.add(_StoreOrder(order: order, write: write, lines: lines));
    }
    await CartAttempt.remember([...ids, _walletRowId], how: how);
    return _CartOrder(parts: parts, scheduledForLater: scheduledForLater, total: totalAmount.value);
  }

  String get _walletRowId => AttemptIds.of('${CartAttempt.scope}#wallet', Constant.getUuid);

  /// Saves the order, and by wallet takes its money in the same transaction.
  /// Paid through a gateway, the order is kept on the device until saved.
  Future<void> setOrder(_CartOrder cartOrder) async {
    final OrderModel orderModel = cartOrder.order;
    final String orderId = orderModel.id!;
    final List<WalletOrderWrite> writes = [for (final _StoreOrder part in cartOrder.parts) part.write];
    Future<void> afterSaved() async {
      final Set<String?> regions = {};
      for (final _StoreOrder part in cartOrder.parts) {
        if (regions.add(part.order.regionId)) await FireStoreUtils.addCustomerRegion(part.order.regionId);
        await _afterOrderSaved(part.order, lines: part.lines, scheduledForLater: cartOrder.scheduledForLater);
      }
    }

    ShowToastDialog.showLoader("Please wait...".tr);
    final int mark = TransactionGuard.mark();
    try {
      if (orderModel.paymentMethod == PaymentGateway.wallet.name) {
        // Wallet: the debit, its wallet row and the order in ONE transaction
        // (WalletCheckout): the money is never taken without the saved order.
        // Stock, cashback, the store's push and the email only after it.
        WalletTransactionModel transactionModel = WalletTransactionModel(
          id: _walletRowId,
          amount: double.parse(cartOrder.total.toString()),
          date: Timestamp.now(),
          paymentMethod: PaymentGateway.wallet.name,
          transactionUser: "customer",
          userId: FireStoreUtils.getCurrentUid(),
          isTopup: false,
          orderId: orderId,
          note: "Order Amount debited".tr,
          paymentStatus: "success",
          regionId: orderModel.regionId,
        );
        final WalletPayOutcome outcome = await WalletCheckout.pay(
          commit: () => FireStoreUtils.payFromWallet(
            amount: cartOrder.total,
            userId: FireStoreUtils.getCurrentUid(),
            walletTransaction: transactionModel,
            orderWrites: writes,
            scope: CartAttempt.scope,
            label: 'Order',
            onLate: afterSaved,
          ),
          afterPaid: afterSaved,
        );
        if (outcome != WalletPayOutcome.paid) {
          ShowToastDialog.closeLoader();
          WalletCheckout.showFailure(outcome);
          return;
        }
      } else if (orderModel.paymentMethod == PaymentGateway.cod.name) {
        await FireStoreUtils.saveOnline(writes, scope: CartAttempt.scope, id: orderId, label: 'Order', onLate: afterSaved);
        await TransactionGuard.after(afterSaved, limit: WalletCheckout.afterLimit);
      } else {
        CartAttempt.late[orderId] = afterSaved;
        await TransactionGuard.record(
          scope: CartAttempt.scope,
          id: orderId,
          label: 'Order',
          guard: cartOrder.write.ref.path,
          writes: [for (final WalletOrderWrite w in writes) GuardWrite.set(w.ref.path, {...w.data, 'createdAt': Timestamp.now()})],
        );
        CartAttempt.late.remove(orderId);
        await TransactionGuard.after(afterSaved, limit: WalletCheckout.afterLimit);
      }
    } catch (e) {
      log("CartController.setOrder: $e");
      ShowToastDialog.closeLoader();
      if (orderModel.paymentMethod == PaymentGateway.cod.name) {
        TransactionGuard.show(e);
      } else if (TransactionGuard.failureOf(e) != TransactionFailure.busy) {
        // Paid, and kept on the device until it is saved: the cart it was for
        // must not be paid again.
        AttemptIds.done(CartAttempt.scope);
        await CartAttempt.empty();
        TransactionGuard.show(const UnconfirmedException(paid: true));
      }
      return;
    }
    ShowToastDialog.closeLoader();
    if (TransactionGuard.leftSince(mark)) {
      await CartAttempt.emptyFor(orderId);
      ShowToastDialog.showToast("Order Placed".tr);
      return;
    }
    Get.off(const OrderPlacingScreen(), arguments: {"orderModel": orderModel, "orderModels": [for (final _StoreOrder part in cartOrder.parts) part.order]});
  }

  /// After the order is saved (and, by wallet, paid): the stock of each line,
  /// the cashback redemption, the store owner's new-order push (not for an
  /// order scheduled for later) and the order email.
  Future<void> _afterOrderSaved(OrderModel orderModel, {required List<CartProductModel> lines, required bool scheduledForLater}) async {
    for (int i = 0; i < lines.length; i++) {
      await FireStoreUtils.getProductById(lines[i].id!.split('~').first).then((value) async {
        ProductModel? productModel = value;
        if (lines[i].variantInfo != null) {
          if (productModel!.itemAttribute != null) {
            for (int j = 0; j < productModel.itemAttribute!.variants!.length; j++) {
              if (productModel.itemAttribute!.variants![j].variantId == lines[i].id!.split('~').last) {
                if (productModel.itemAttribute!.variants![j].variantQuantity != "-1") {
                  productModel.itemAttribute!.variants![j].variantQuantity = (int.parse(productModel.itemAttribute!.variants![j].variantQuantity.toString()) - lines[i].quantity!).toString();
                }
              }
            }
          } else {
            if (productModel.quantity != -1) {
              productModel.quantity = (productModel.quantity! - lines[i].quantity!);
            }
          }
        } else {
          if (productModel!.quantity != -1) {
            productModel.quantity = (productModel.quantity! - lines[i].quantity!);
          }
        }

        await FireStoreUtils.setProduct(productModel);
      });
    }
    if (Constant.isCashbackActive == true && orderModel.cashback?.id != null) {
      CashbackRedeemModel cashbackRedeemModel = CashbackRedeemModel(
        id: Constant.getUuid(),
        cashbackId: orderModel.cashback!.id,
        userId: FireStoreUtils.getCurrentUid(),
        orderId: orderModel.id,
        createdAt: Timestamp.now(),
      );
      await FireStoreUtils.setCashbackRedeemModel(cashbackRedeemModel);
    }
    if (!scheduledForLater) {
      await FireStoreUtils.getUserProfile(orderModel.vendor!.author.toString()).then((value) async {
        if (value != null) {
          // To the store owner, on the store's loud new-order channel.
          await SendNotification.sendFcmMessage(Constant.orderPlacedNotification, value.fcmToken ?? '', {'orderId': orderModel.id}, recipient: PushRecipient.store);
        }
      });
    }
    await Constant.sendOrderEmail(orderModel: orderModel);
  }

  Rx<WalletSettingModel> walletSettingModel = WalletSettingModel().obs;
  Rx<CodSettingModel> cashOnDeliverySettingModel = CodSettingModel().obs;
  Rx<PayFastModel> payFastModel = PayFastModel().obs;
  Rx<MercadoPagoModel> mercadoPagoModel = MercadoPagoModel().obs;
  Rx<PayPalModel> payPalModel = PayPalModel().obs;
  Rx<StripeModel> stripeModel = StripeModel().obs;
  Rx<FlutterWaveModel> flutterWaveModel = FlutterWaveModel().obs;
  Rx<PayStackModel> payStackModel = PayStackModel().obs;
  Rx<PaytmModel> paytmModel = PaytmModel().obs;
  Rx<RazorPayModel> razorPayModel = RazorPayModel().obs;

  Rx<MidTrans> midTransModel = MidTrans().obs;
  Rx<OrangeMoney> orangeMoneyModel = OrangeMoney().obs;
  Rx<Xendit> xenditModel = Xendit().obs;

  /// The hosted gateways' public settings (HostedGateways), by method name.
  final RxMap<String, HostedGatewaySettings> hostedSettings = <String, HostedGatewaySettings>{}.obs;
  RxBool isLoading = true.obs;

  Future<void> getPaymentSettings() async {
    isLoading.value = true;
    // Payment methods follow the store's region (spec 18.7, contract Q4).
    String? vendorId = cartItem.isNotEmpty ? cartItem.first.vendorID : vendorModel.value.id;
    if (vendorId == null || vendorId.isEmpty) {
      final saved = await DatabaseHelper.instance.fetchCartProducts();
      if (saved.isNotEmpty) vendorId = saved.first.vendorID;
    }
    final String? storeRegionId = await RegionService.resolveVendorRegion(vendorId);
    await FireStoreUtils.getPaymentSettingsData().then((value) {
      stripeModel.value = StripeModel.fromJson(RegionService.gatewaySettings(Preferences.stripeSettings, storeRegionId));
      payPalModel.value = PayPalModel.fromJson(RegionService.gatewaySettings(Preferences.paypalSettings, storeRegionId));
      payStackModel.value = PayStackModel.fromJson(RegionService.gatewaySettings(Preferences.payStack, storeRegionId));
      mercadoPagoModel.value = MercadoPagoModel.fromJson(RegionService.gatewaySettings(Preferences.mercadoPago, storeRegionId));
      flutterWaveModel.value = FlutterWaveModel.fromJson(RegionService.gatewaySettings(Preferences.flutterWave, storeRegionId));
      paytmModel.value = PaytmModel.fromJson(RegionService.gatewaySettings(Preferences.paytmSettings, storeRegionId));
      payFastModel.value = PayFastModel.fromJson(RegionService.gatewaySettings(Preferences.payFastSettings, storeRegionId));
      razorPayModel.value = RazorPayModel.fromJson(RegionService.gatewaySettings(Preferences.razorpaySettings, storeRegionId));
      midTransModel.value = MidTrans.fromJson(RegionService.gatewaySettings(Preferences.midTransSettings, storeRegionId));
      orangeMoneyModel.value = OrangeMoney.fromJson(RegionService.gatewaySettings(Preferences.orangeMoneySettings, storeRegionId));
      xenditModel.value = Xendit.fromJson(RegionService.gatewaySettings(Preferences.xenditSettings, storeRegionId));
      walletSettingModel.value = WalletSettingModel.fromJson(RegionService.gatewaySettings(Preferences.walletSettings, storeRegionId));
      cashOnDeliverySettingModel.value = CodSettingModel.fromJson(RegionService.gatewaySettings(Preferences.codSettings, storeRegionId));
      // MyCoolPay, MyPVIT, Sebpay: offered only in their own country (RegionService.gatewaySettings).
      hostedSettings.assignAll({for (final g in HostedGateways.all) g.method: HostedGatewaySettings.fromJson(RegionService.gatewaySettings(g.prefsKey, storeRegionId))});

      if (walletSettingModel.value.isEnabled == true) {
        selectedPaymentMethod.value = PaymentGateway.wallet.name;
      } else if (cashOnDeliverySettingModel.value.isEnabled == true) {
        selectedPaymentMethod.value = PaymentGateway.cod.name;
      } else if (stripeModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.stripe.name, storeRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.stripe.name;
      } else if (payPalModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.paypal.name, storeRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.paypal.name;
      } else if (payStackModel.value.isEnable == true && GatewayCharge.canChargeIn(PaymentGateway.payStack.name, storeRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.payStack.name;
      } else if (mercadoPagoModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.mercadoPago.name, storeRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.mercadoPago.name;
      } else if (flutterWaveModel.value.isEnable == true && GatewayCharge.canChargeIn(PaymentGateway.flutterWave.name, storeRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.flutterWave.name;
      } else if (payFastModel.value.isEnable == true && GatewayCharge.canChargeIn(PaymentGateway.payFast.name, storeRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.payFast.name;
      } else if (razorPayModel.value.isEnabled == true && GatewayCharge.canChargeIn(PaymentGateway.razorpay.name, storeRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.razorpay.name;
      } else if (midTransModel.value.enable == true && GatewayCharge.canChargeIn(PaymentGateway.midTrans.name, storeRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.midTrans.name;
      } else if (orangeMoneyModel.value.enable == true && GatewayCharge.canChargeIn(PaymentGateway.orangeMoney.name, storeRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.orangeMoney.name;
      } else if (xenditModel.value.enable == true && GatewayCharge.canChargeIn(PaymentGateway.xendit.name, storeRegionId)) {
        selectedPaymentMethod.value = PaymentGateway.xendit.name;
      } else {
        final HostedGateway? hosted = HostedGateways.all.firstWhereOrNull((g) => hostedSettings[g.method]?.enable == true && GatewayCharge.canChargeIn(g.method, storeRegionId));
        if (hosted != null) selectedPaymentMethod.value = hosted.method;
      }
      Stripe.publishableKey = stripeModel.value.clientpublishableKey.toString();
      Stripe.merchantIdentifier = 'Foodie Customer';
      // An invalid publishable key in the admin settings must not throw an
      // unhandled error when the checkout opens: Stripe stays unusable, the
      // other payment methods work.
      Stripe.instance.applySettings().catchError((Object e) => log('Stripe settings not applied: $e'));
      setRef();

      razorPay.on(Razorpay.EVENT_PAYMENT_SUCCESS, handlePaymentSuccess);
      razorPay.on(Razorpay.EVENT_EXTERNAL_WALLET, handleExternalWaller);
      razorPay.on(Razorpay.EVENT_PAYMENT_ERROR, handlePaymentError);
    });
    isLoading.value = false;
  }

  /// The currency this checkout charges: the one its amounts are shown in,
  /// the store's (GatewayCharge).
  String? get chargeCurrency => storeCurrency?.code;

  /// What [method] charges for [amount] here, or null after telling the
  /// customer why it cannot (the gateway is then not opened).
  GatewayCharge? gatewayCharge(String method, Object? amount) => GatewayCharge.start(method, amount, chargeCurrency);

  /// Razorpay: its order, in the charge's currency and smallest unit, then
  /// its checkout.
  Future<void> razorpayMakePayment({required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.razorpay.name, amount);
    if (charge == null) return;
    final CreateRazorPayOrderModel? order = await GatewayRequest.send(
      () => RazorPayController().createOrderRazorPay(amount: charge.amountNum.toDouble(), razorpayModel: razorPayModel.value, currency: charge.currency),
    );
    if (order == null) return;
    openCheckout(amount: amount, orderId: order.id);
  }

  // Strip
  Future<void> stripeMakePayment({required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.stripe.name, amount);
    if (charge == null) return;
    try {
      final Map<String, dynamic>? paymentIntentData = await GatewayRequest.send(() => createStripeIntent(charge: charge));
      if (paymentIntentData == null) return;
      if (paymentIntentData.containsKey("error")) {
        Get.back();
        ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      } else {
        await Stripe.instance.initPaymentSheet(
          paymentSheetParameters: SetupPaymentSheetParameters(
            paymentIntentClientSecret: paymentIntentData['client_secret'],
            allowsDelayedPaymentMethods: false,
            googlePay: PaymentSheetGooglePay(merchantCountryCode: 'US', testEnv: true, currencyCode: charge.currency),
            // Not custom flow: presentPaymentSheet() itself confirms (charges).
            customFlow: false,
            style: ThemeMode.system,
            appearance: PaymentSheetAppearance(colors: PaymentSheetAppearanceColors(primary: AppThemeData.primary300)),
            merchantDisplayName: 'GoRide',
          ),
        );
        await displayStripePaymentSheet(amount: amount);
      }
    } catch (e, s) {
      log("$e \n$s");
      // Never the raw exception and stack trace (17 Dec 2026).
      TransactionGuard.show(e);
    }
  }

  Future<void> displayStripePaymentSheet({required String amount}) async {
    try {
      MaintenanceMode.holdBriefly();
      await Stripe.instance.presentPaymentSheet();
      ShowToastDialog.showToast("Payment successfully".tr);
      await placeOrder();
    } on StripeException catch (e) {
      var lo1 = jsonEncode(e);
      var lo2 = jsonDecode(lo1);
      StripePayFailedModel lom = StripePayFailedModel.fromJson(lo2);
      ShowToastDialog.showToast(lom.error.message);
    } catch (e) {
      log("stripe sheet: $e");
      TransactionGuard.show(e);
    }
  }

  Future<Map<String, dynamic>?> createStripeIntent({required GatewayCharge charge}) async {
    Map<String, dynamic> body = {
      'amount': charge.units.toString(),
      'currency': charge.currency,
      'payment_method_types[]': 'card',
      "description": "Strip Payment",
      "shipping[name]": userModel.value.fullName(),
      "shipping[address][line1]": "510 Townsend St",
      "shipping[address][postal_code]": "98140",
      "shipping[address][city]": "San Francisco",
      "shipping[address][state]": "CA",
      "shipping[address][country]": "US",
    };
    var stripeSecret = stripeModel.value.stripeSecret;
    var response = await http.post(
      Uri.parse('https://api.stripe.com/v1/payment_intents'),
      body: body,
      headers: {'Authorization': 'Bearer $stripeSecret', 'Content-Type': 'application/x-www-form-urlencoded'},
    );

    return jsonDecode(response.body);
  }

  //mercadoo
  Future<Null> mercadoPagoMakePayment({required BuildContext context, required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.mercadoPago.name, amount);
    if (charge == null) return null;
    ShowToastDialog.showLoader("Please wait".tr);
    final headers = {'Authorization': 'Bearer ${mercadoPagoModel.value.accessToken}', 'Content-Type': 'application/json'};

    final body = jsonEncode({
      "items": [
        {
          "title": "Test",
          "description": "Test Payment",
          "quantity": 1,
          "currency_id": charge.currency,
          "unit_price": charge.amountNum,
        },
      ],
      "payer": {"email": userModel.value.email},
      "back_urls": {"failure": "${Constant.globalUrl}payment/failure", "pending": "${Constant.globalUrl}payment/pending", "success": "${Constant.globalUrl}payment/success"},
      "auto_return": "approved",
      // Automatically return after payment is approved
    });

    final response = await GatewayRequest.send(() => http.post(Uri.parse("https://api.mercadopago.com/checkout/preferences"), headers: headers, body: body));
    if (response == null) return null;
    final data = jsonDecode(response.body);

    if (response.statusCode == 200 || response.statusCode == 201) {
      print("MercadoPago Preference Created: $data");
      ShowToastDialog.closeLoader();
      final value = await Get.to(MercadoPagoScreen(initialURl: data['init_point']));
      if (GatewayRequest.paid(value)) await placeOrder();
    } else {
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast("${data['message']}".tr);
      print('Error creating preference: ${response.body}');
      return null;
    }
  }

  //Paypal
  Future<void> paypalPaymentSheet(String amount, context) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.paypal.name, amount);
    if (charge == null) return;
    MaintenanceMode.holdBriefly();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder:
            (BuildContext context) => UsePaypal(
              sandboxMode: payPalModel.value.isLive == true ? false : true,
              clientId: payPalModel.value.paypalClient ?? '',
              secretKey: payPalModel.value.paypalSecret ?? '',
              returnURL: "com.parkme://paypalpay",
              cancelURL: "com.parkme://paypalpay",
              transactions: [
                {
                  "amount": {
                    "total": charge.amount,
                    "currency": charge.currency,
                    "details": {"subtotal": charge.amount},
                  },
                },
              ],
              note: "Contact us for any questions on your order.",
              onSuccess: (Map params) async {
                unawaited(GatewayRequest.afterPage(placeOrder));
                ShowToastDialog.showToast("Payment Successful!!".tr);
              },
              onError: (error) {
                if (GatewayRequest.payPalUnanswered(error)) return;
                Get.back();
                ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
              },
              onCancel: (params) {
                Get.back();
                ShowToastDialog.showToast("Payment UnSuccessful!!".tr);
              },
            ),
      ),
    );
  }

  ///PayStack Payment Method
  Future<void> payStackPayment(String totalAmount) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.payStack.name, totalAmount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    final PayStackUrlModel? payStackModel0 = await GatewayRequest.send(
      () async => await PayStackURLGen.payStackURLGen(
        amount: charge.units.toString(),
        currency: charge.currency,
        secretKey: payStackModel.value.secretKey.toString(),
        userModel: userModel.value,
      ),
    );
    if (payStackModel0 == null) return;
    ShowToastDialog.closeLoader();
    final value = await Get.to(
      PayStackScreen(
        secretKey: payStackModel.value.secretKey.toString(),
        callBackUrl: payStackModel.value.callbackURL.toString(),
        initialURl: payStackModel0.data.authorizationUrl,
        amount: totalAmount,
        reference: payStackModel0.data.reference,
      ),
    );
    if (GatewayRequest.paid(value)) await placeOrder();
  }

  //flutter wave Payment Method
  Future<Null> flutterWaveInitiatePayment({required BuildContext context, required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.flutterWave.name, amount);
    if (charge == null) return null;
    ShowToastDialog.showLoader("Please wait".tr);
    final url = Uri.parse('https://api.flutterwave.com/v3/payments');
    final headers = {'Authorization': 'Bearer ${flutterWaveModel.value.secretKey}', 'Content-Type': 'application/json'};

    final body = jsonEncode({
      "tx_ref": _ref,
      "amount": charge.amount,
      "currency": charge.currency,
      "redirect_url": "${Constant.globalUrl}payment/success",
      "payment_options": "ussd, card, barter, payattitude",
      "customer": {
        "email": userModel.value.email.toString(),
        "phonenumber": SavedPaymentMethods.checkoutPhone(regionId: RegionService.regionOfVendor(vendorModel.value), fallback: userModel.value.phoneNumber), // default saved Mobile Money number (spec 7.8)
        "name": userModel.value.fullName(), // Add a real customer name
      },
      "customizations": {"title": "Payment for Services", "description": "Payment for XYZ services"},
    });

    final response = await GatewayRequest.send(() => http.post(url, headers: headers, body: body));
    if (response == null) return null;

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      ShowToastDialog.closeLoader();
      final value = await Get.to(MercadoPagoScreen(initialURl: data['data']['link']));
      if (GatewayRequest.paid(value)) await placeOrder();
    } else {
      ShowToastDialog.closeLoader();
      print('Payment initialization failed: ${response.body}');
      return null;
    }
  }

  String? _ref;

  void setRef() {
    maths.Random numRef = maths.Random();
    int year = DateTime.now().year;
    int refNumber = numRef.nextInt(20000);
    if (Platform.isAndroid) {
      _ref = "AndroidRef$year$refNumber";
    } else if (Platform.isIOS) {
      _ref = "IOSRef$year$refNumber";
    }
  }

  // payFast
  Future<void> payFastPayment({required BuildContext context, required String amount}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.payFast.name, amount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    final String? html = await GatewayRequest.send(() => PayStackURLGen.getPayHTML(payFastSettingData: payFastModel.value, amount: charge.amount, userModel: userModel.value));
    if (html == null) return;
    ShowToastDialog.closeLoader();
    final isDone = await Get.to(PayFastScreen(htmlData: html, payFastSettingData: payFastModel.value));
    if (GatewayRequest.paid(isDone, paid: "Payment successfully", notPaid: "Payment Failed")) await placeOrder();
  }

  ///Paytm payment function
  Future<void> getPaytmCheckSum(context, {required double amount}) async {
    final String orderId = DateTime.now().millisecondsSinceEpoch.toString();
    String getChecksum = "${Constant.globalUrl}payments/getpaytmchecksum";

    final response = await http.post(
      Uri.parse(getChecksum),
      headers: {},
      body: {"mid": paytmModel.value.paytmMID.toString(), "order_id": orderId, "key_secret": paytmModel.value.pAYTMMERCHANTKEY.toString()},
    );

    final data = jsonDecode(response.body);
    await verifyCheckSum(checkSum: data["code"], amount: amount, orderId: orderId).then((value) {
      initiatePayment(amount: amount, orderId: orderId).then((value) {
        String callback = "";
        if (paytmModel.value.isSandboxEnabled == true) {
          callback = "${callback}https://securegw-stage.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
        } else {
          callback = "${callback}https://securegw.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
        }

        GetPaymentTxtTokenModel result = value;
        startTransaction(context, txnTokenBy: result.body.txnToken ?? '', orderId: orderId, amount: amount, callBackURL: callback, isStaging: paytmModel.value.isSandboxEnabled);
      });
    });
  }

  Future<void> startTransaction(context, {required String txnTokenBy, required orderId, required double amount, required callBackURL, required isStaging}) async {
    // try {
    //   var response = AllInOneSdk.startTransaction(
    //     paytmModel.value.paytmMID.toString(),
    //     orderId,
    //     amount.toString(),
    //     txnTokenBy,
    //     callBackURL,
    //     isStaging,
    //     true,
    //     true,
    //   );
    //
    //   response.then((value) {
    //     if (value!["RESPMSG"] == "Txn Success") {
    //       print("txt done!!");
    //       ShowToastDialog.showToast("Payment Successful!!");
    //       placeOrder();
    //     }
    //   }).catchError((onError) {
    //     if (onError is PlatformException) {
    //       Get.back();
    //
    //       ShowToastDialog.showToast(onError.message.toString());
    //     } else {
    //       log("======>>2");
    //       Get.back();
    //       ShowToastDialog.showToast(onError.message.toString());
    //     }
    //   });
    // } catch (err) {
    //   Get.back();
    //   ShowToastDialog.showToast(err.toString());
    // }
  }

  Future verifyCheckSum({required String checkSum, required double amount, required orderId}) async {
    String getChecksum = "${Constant.globalUrl}payments/validatechecksum";
    final response = await http.post(
      Uri.parse(getChecksum),
      headers: {},
      body: {"mid": paytmModel.value.paytmMID.toString(), "order_id": orderId, "key_secret": paytmModel.value.pAYTMMERCHANTKEY.toString(), "checksum_value": checkSum},
    );
    final data = jsonDecode(response.body);
    return data['status'];
  }

  Future<GetPaymentTxtTokenModel> initiatePayment({required double amount, required orderId}) async {
    String initiateURL = "${Constant.globalUrl}payments/initiatepaytmpayment";
    String callback = "";
    if (paytmModel.value.isSandboxEnabled == true) {
      callback = "${callback}https://securegw-stage.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
    } else {
      callback = "${callback}https://securegw.paytm.in/theia/paytmCallback?ORDER_ID=$orderId";
    }
    final response = await http.post(
      Uri.parse(initiateURL),
      headers: {},
      body: {
        "mid": paytmModel.value.paytmMID,
        "order_id": orderId,
        "key_secret": paytmModel.value.pAYTMMERCHANTKEY,
        "amount": amount.toString(),
        "currency": "INR",
        "callback_url": callback,
        "custId": FireStoreUtils.getCurrentUid(),
        "issandbox": paytmModel.value.isSandboxEnabled == true ? "1" : "2",
      },
    );
    final data = jsonDecode(response.body);
    if (data["body"]["txnToken"] == null || data["body"]["txnToken"].toString().isEmpty) {
      Get.back();
      ShowToastDialog.showToast("something went wrong, please contact admin.".tr);
    }
    return GetPaymentTxtTokenModel.fromJson(data);
  }

  ///RazorPay payment function
  final Razorpay razorPay = Razorpay();

  void openCheckout({required amount, required orderId}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.razorpay.name, amount);
    if (charge == null) return;
    var options = {
      'key': razorPayModel.value.razorpayKey,
      'amount': charge.units,
      'name': 'spideli',
      'order_id': orderId,
      "currency": charge.currency,
      'description': 'wallet Topup',
      'retry': {'enabled': true, 'max_count': 1},
      'send_sms_hash': true,
      'prefill': {'contact': SavedPaymentMethods.checkoutPhone(regionId: RegionService.regionOfVendor(vendorModel.value), fallback: userModel.value.phoneNumber), 'email': userModel.value.email},
      'external': {
        'wallets': ['paytm'],
      },
    };

    try {
      MaintenanceMode.holdBriefly();
      razorPay.open(options);
    } catch (e) {
      debugPrint('Error: $e');
    }
  }

  void handlePaymentSuccess(PaymentSuccessResponse response) {
    ShowToastDialog.showToast("Payment Successful!!".tr);
    placeOrder();
  }

  void handleExternalWaller(ExternalWalletResponse response) {
    ShowToastDialog.showToast(ExternalWallet.processingMessage(response.walletName));
  }

  void handlePaymentError(PaymentFailureResponse response) {
    ShowToastDialog.showToast("Payment Failed!!".tr);
  }

  bool isCurrentDateInRange(DateTime startDate, DateTime endDate) {
    final currentDate = DateTime.now();
    return currentDate.isAfter(startDate) && currentDate.isBefore(endDate);
  }

  //Midtrans payment
  Future<void> midtransMakePayment({required String amount, required BuildContext context}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.midTrans.name, amount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    final String? url = await GatewayRequest.send(() => createPaymentLink(amount: charge.units));
    if (url == null) return;
    ShowToastDialog.closeLoader();
    if (url != '') {
      final value = await Get.to(() => MidtransScreen(initialURl: url));
      if (GatewayRequest.paid(value, notPaid: "Payment Unsuccessful!!")) await placeOrder();
    }
  }

  Future<String> createPaymentLink({required dynamic amount}) async {
    var ordersId = const Uuid().v1();
    final url = Uri.parse(midTransModel.value.isSandbox! ? 'https://api.sandbox.midtrans.com/v1/payment-links' : 'https://api.midtrans.com/v1/payment-links');

    final response = await http.post(
      url,
      headers: {'Accept': 'application/json', 'Content-Type': 'application/json', 'Authorization': generateBasicAuthHeader(midTransModel.value.serverKey!)},
      body: jsonEncode({
        'transaction_details': {'order_id': ordersId, 'gross_amount': double.parse(amount.toString()).toInt()},
        'usage_limit': 2,
        "callbacks": {"finish": "https://www.google.com?merchant_order_id=$ordersId"},
      }),
    );

    if (response.statusCode == 200 || response.statusCode == 201) {
      final responseData = jsonDecode(response.body);
      return responseData['payment_url'];
    } else {
      ShowToastDialog.showToast("something went wrong, please contact admin.".tr);
      return '';
    }
  }

  String generateBasicAuthHeader(String apiKey) {
    String credentials = '$apiKey:';
    String base64Encoded = base64Encode(utf8.encode(credentials));
    return 'Basic $base64Encoded';
  }

  //Orangepay payment
  static String accessToken = '';
  static String payToken = '';
  static String orderId = '';
  static String amount = '';

  Future<void> orangeMakePayment({required String amount, required BuildContext context}) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.orangeMoney.name, amount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    reset();
    var id = const Uuid().v4();
    final Object? paymentURL = await GatewayRequest.send<Object>(() async => await fetchToken(context: context, orderId: id, amount: charge.amount, currency: charge.currency));
    if (paymentURL == null) return;
    ShowToastDialog.closeLoader();
    if (paymentURL.toString() != '') {
      final value = await Get.to(
        () => OrangeMoneyScreen(initialURl: paymentURL.toString(), accessToken: accessToken, amount: charge.amount, orangePay: orangeMoneyModel.value, orderId: orderId, payToken: payToken),
      );
      if (GatewayRequest.paid(value, notPaid: null)) await placeOrder();
    } else {
      ShowToastDialog.showToast("Payment Unsuccessful!!".tr);
    }
  }

  Future fetchToken({required String orderId, required String currency, required BuildContext context, required String amount}) async {
    String apiUrl = 'https://api.orange.com/oauth/v3/token';
    Map<String, String> requestBody = {'grant_type': 'client_credentials'};

    var response = await http.post(
      Uri.parse(apiUrl),
      headers: <String, String>{'Authorization': "Basic ${orangeMoneyModel.value.auth!}", 'Content-Type': 'application/x-www-form-urlencoded', 'Accept': 'application/json'},
      body: requestBody,
    );

    // Handle the response

    if (response.statusCode == 200) {
      Map<String, dynamic> responseData = jsonDecode(response.body);

      accessToken = responseData['access_token'];
      // ignore: use_build_context_synchronously
      return await webpayment(context: context, amountData: amount, currency: currency, orderIdData: orderId);
    } else {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return '';
    }
  }

  Future webpayment({required String orderIdData, required BuildContext context, required String currency, required String amountData}) async {
    orderId = orderIdData;
    amount = amountData;
    String apiUrl = orangeMoneyModel.value.isSandbox! == true ? 'https://api.orange.com/orange-money-webpay/dev/v1/webpayment' : 'https://api.orange.com/orange-money-webpay/cm/v1/webpayment';
    Map<String, String> requestBody = {
      "merchant_key": orangeMoneyModel.value.merchantKey ?? '',
      "currency": orangeMoneyModel.value.isSandbox == true ? "OUV" : currency,
      "order_id": orderId,
      "amount": amount,
      "reference": 'Y-Note Test',
      "lang": "en",
      "return_url": orangeMoneyModel.value.returnUrl!.toString(),
      "cancel_url": orangeMoneyModel.value.cancelUrl!.toString(),
      "notif_url": orangeMoneyModel.value.notifUrl!.toString(),
    };

    var response = await http.post(
      Uri.parse(apiUrl),
      headers: <String, String>{'Authorization': 'Bearer $accessToken', 'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: json.encode(requestBody),
    );

    // Handle the response
    if (response.statusCode == 201) {
      Map<String, dynamic> responseData = jsonDecode(response.body);
      if (responseData['message'] == 'OK') {
        payToken = responseData['pay_token'];
        return responseData['payment_url'];
      } else {
        return '';
      }
    } else {
      ShowToastDialog.showToast("Something went wrong, please contact admin.".tr);
      return '';
    }
  }

  static void reset() {
    accessToken = '';
    payToken = '';
    orderId = '';
    amount = '';
  }

  //XenditPayment
  Future<void> xenditPayment(context, amount) async {
    final GatewayCharge? charge = gatewayCharge(PaymentGateway.xendit.name, amount);
    if (charge == null) return;
    ShowToastDialog.showLoader("Please wait".tr);
    final XenditModel? model = await GatewayRequest.send(() => createXenditInvoice(amount: charge.amountNum, currency: charge.currency));
    if (model == null) return;
    ShowToastDialog.closeLoader();
    if (model.id != null) {
      final value = await Get.to(() => XenditScreen(initialURl: model.invoiceUrl ?? '', transId: model.id ?? '', apiKey: xenditModel.value.apiKey!.toString()));
      if (GatewayRequest.paid(value, notPaid: "Payment Unsuccessful!!")) await placeOrder();
    }
  }

  Future<XenditModel> createXenditInvoice({required dynamic amount, required String currency}) async {
    const url = 'https://api.xendit.co/v2/invoices';
    var headers = {
      'Content-Type': 'application/json',
      'Authorization': generateBasicAuthHeader(xenditModel.value.apiKey!.toString()),
      // 'Cookie': '__cf_bm=yERkrx3xDITyFGiou0bbKY1bi7xEwovHNwxV1vCNbVc-1724155511-1.0.1.1-jekyYQmPCwY6vIJ524K0V6_CEw6O.dAwOmQnHtwmaXO_MfTrdnmZMka0KZvjukQgXu5B.K_6FJm47SGOPeWviQ',
    };

    final body = jsonEncode({
      'external_id': const Uuid().v1(),
      'amount': amount,
      'payer_email': 'customer@domain.com',
      'description': 'Test - VA Successful invoice payment',
      'currency': currency,
    });

    final response = await http.post(Uri.parse(url), headers: headers, body: body);

    if (response.statusCode == 200 || response.statusCode == 201) {
      XenditModel model = XenditModel.fromJson(jsonDecode(response.body));
      return model;
    } else {
      return XenditModel();
    }
  }

  /// MyCoolPay, MyPVIT, Sebpay: the server opens the payment and confirms it
  /// (HostedGatewayCheckout, which also tells the customer when it is not
  /// paid); the order is placed only once it is paid.
  Future<void> hostedGatewayPayment({required String amount}) async {
    final String method = selectedPaymentMethod.value;
    final GatewayCharge? charge = gatewayCharge(method, amount);
    if (charge == null) return;
    final String? regionId = RegionService.regionOfVendor(vendorModel.value);
    final HostedCheckoutOutcome outcome = await HostedGatewayCheckout.pay(
      method: method,
      charge: charge,
      regionId: regionId,
      purpose: 'order',
      name: userModel.value.fullName(),
      phone: SavedPaymentMethods.checkoutPhone(regionId: regionId, fallback: userModel.value.phoneNumber),
      email: userModel.value.email,
    );
    if (outcome.paid) await placeOrder();
  }

  /// Every store of the cart, for a multi-store cart (client point 115).
  bool isSelectedDateRestaurantOpen({required DateTime selectedDateTime}) {
    if (isMultiStore && cartStores.length > 1) return cartStores.every((store) => _openAt(store, selectedDateTime));
    return _openAt(vendorModel.value, selectedDateTime);
  }

  bool _openAt(VendorModel store, DateTime selectedDateTime) {
    bool isOpen = false;
    if (store.ownerDeleted) return false;
    final now = selectedDateTime;
    var day = DateFormat('EEEE', 'en_US').format(now);
    var date = DateFormat('dd-MM-yyyy', 'en_US').format(now);
    for (var element in store.workingHours ?? []) {
      if (day == element.day.toString()) {
        if (element.timeslot!.isNotEmpty) {
          for (var element in element.timeslot!) {
            var start = DateFormat("dd-MM-yyyy HH:mm", 'en_US').parse("$date ${element.from}");
            var end = DateFormat("dd-MM-yyyy HH:mm", 'en_US').parse("$date ${element.to}");
            if (isCurrentDateInRange(start, end)) {
              isOpen = true;
            }
          }
        }
      }
    }
    return isOpen;
  }
}
