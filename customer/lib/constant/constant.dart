import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/order_model.dart';
import 'package:customer/models/platform_fee_model.dart';
import 'package:customer/models/tax_model.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/models/zone_model.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:customer/themes/ds/components/ds_feedback.dart';
import 'package:customer/themes/ds/tokens/ds_colors.dart';
import 'package:customer/themes/ds/loading/ds_loaders.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart' as geolocator;
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:intl/intl.dart';
import 'package:mailer/mailer.dart';
import 'package:mailer/smtp_server.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import '../models/cart_product_model.dart';
import '../models/coupon_model.dart';
import '../models/email_template_model.dart';
import '../models/mail_setting.dart';
import '../models/section_model.dart';
import '../service/fire_store_utils.dart';
import '../utils/region_service.dart';
import '../themes/show_toast_dialog.dart';
import '../widget/permission_dialog.dart';
import 'package:http/http.dart' as http;
import 'package:customer/utils/receipt_signature.dart';
import 'package:customer/utils/receipt_signature_mail.dart';

RxList<CartProductModel> cartItem = <CartProductModel>[].obs;

class Constant {
  static const userPlaceHolder = "assets/images/user_placeholder.png";

  static String senderId = '';
  static String jsonNotificationFileURL = '';

  /// `settings/notification_setting.serverPushUrl`. An https URL sends every
  /// push through the server function (SERVER-PUSH-CONTRACT); '' keeps the
  /// legacy path. Always assigned, so clearing the field switches back.
  static String serverPushUrl = '';
  static String appVersion = '';
  static String? country = "";
  static String? selectedMapType = "";
  static String? websiteUrl = '';
  static MailSettings? mailSettings;
  static bool isSubscriptionModelApplied = false;
  static CurrencyModel? currencyData;
  static SectionModel? sectionConstantModel;
  static geolocator.Position? currentLocation;

  static String cabServiceType = "cab-service";
  static String parcelServiceType = "parcel-service";

  static bool isZoneAvailable = false;
  static ZoneModel? selectedZone;
  static List<ZoneModel> zoneList = [];

  static PlatformFeeModel? platformFeeModel;

  static String? taxScope = '';
  static List<TaxModel>? taxProductList = []; //multivendor , e-commarce, ondemand
  static List<TaxModel>? orderProductTaxList = []; //multivendor , e-commarce, ondemand || parcel , rental , cabservice
  static List<TaxModel>? driverDeliveryTaxList = []; //multivendor , e-commarce, ondemand
  static List<TaxModel>? packagingTaxList = []; //multivendor , e-commarce, ondemand
  static List<TaxModel>? platformTaxList = []; //multivendor , e-commarce, ondemand  || parcel , rental , cabservice

  static List sectionColor = [
    [Color(0xFFFEF8E7), Color(0xFFF7CD59)],
    [Color(0xFFEEEBF9), Color(0xFF8F7CD8)],
    [Color(0xFFFFF8E5), Color(0xFFF7CD59)],
    [Color(0xFFF5E5FF), Color(0xFFCC80FF)],
    [Color(0xFFFAEBEB), Color(0xFFDB7474)],
    [Color(0xFFE5F9FF), Color(0xFF72DEFF)],
    [Color(0xFFEFF5F1), Color(0xFFADCEB7)],
    [Color(0xFFEAFBF1), Color(0xFF85E5AE)],
    [Color(0xFFE7F8FE), Color(0xFF529DB6)],
    [Color(0xFFEEEBF9), Color(0xFF8F7CD8)],
  ];

  static List colorList = [
    Color(0xFFFFBC99),
    const Color(0xFFCABDFF),
    const Color(0xFFB1E5FC),
    const Color(0xFFB5EBCD),
    const Color(0xFFFFD88D),
    const Color(0xFFCBEBA4),
    const Color(0xFFFB9B9B),
    const Color(0xFFF8B0ED),
    const Color(0xFFAFC6FF),
  ];

  static String userRoleDriver = 'driver';
  static String userRoleCustomer = 'customer';
  static String userRoleVendor = 'vendor';
  static String userRoleProvider = 'provider';
  static String userRoleWorker = 'worker';

  static ShippingAddress selectedLocation = ShippingAddress();
  static UserModel? userModel;
  static const globalUrl = "https://spideli.com/admin/";

  static String mapAPIKey = "AIzaSyBhZufLHi10nF6KpZtqXlmJ84QMStjBmRo";
  static String placeHolderImage = "";
  static String defaultCountryCode = "";

  /// `settings/globalSettings.order_ringtone_url`: the admin's order sound.
  /// A new order / booking push to a store names the store's ringtone
  /// channel and iOS sound for it (`PushChannels.forRecipient`,
  /// .claude/PUSH-CHANNELS.md "Order ringtone"). Empty: today's channel.
  static String orderRingtoneUrl = "";

  static bool isCashbackActive = false;
  static bool isEnableOTPTripStart = false;
  static bool isEnableOTPTripStartForRental = false;

  static String distanceType = "km";

  static String termsAndConditions = "";
  static String privacyPolicy = "";
  static String supportURL = "";
  static String minimumAmountToDeposit = "0.0";
  static String minimumAmountToWithdrawal = "0.0";
  static bool? walletSetting = true;
  static bool? storyEnable = true;
  static bool? specialDiscountOffer = true;

  static const String orderPlaced = "Order Placed";
  static const String orderAccepted = "Order Accepted";
  static const String orderRejected = "Order Rejected";
  static const String orderCancelled = "Order Cancelled";
  static const String driverPending = "Driver Pending";
  static const String driverRejected = "Driver Rejected";
  static const String driverAccepted = 'Driver Accepted';
  static const String orderShipped = "Order Shipped";
  static const String orderInTransit = "In Transit";
  static const String orderCompleted = "Order Completed";

  static const String orderAssigned = "Order Assigned";
  static const String orderOngoing = "Order Ongoing";
  static const String bookingPlaced = "booking_placed";

  static CurrencyModel? currencyModel;
  static List<VendorModel>? restaurantList = [];

  static String walletTopup = "wallet_topup";
  static String newVendorSignup = "new_vendor_signup";
  static String payoutRequestStatus = "payout_request_status";
  static String payoutRequest = "payout_request";

  static String scheduleOrder = "schedule_order";
  static String dineInPlaced = "dinein_placed";
  static String dineInCanceled = "dinein_canceled";
  static String dineinAccepted = "dinein_accepted";
  static String restaurantRejected = "restaurant_rejected";
  static String driverCompleted = "driver_completed";
  static String restaurantAccepted = "restaurant_accepted";
  static String takeawayCompleted = "takeaway_completed";
  static String newParcelBook = "new_parcel_book";
  static String newOnDemandBook = "new_ondemand_book";
  static String newOrderPlaced = "new_order_placed";
  static String orderPlacedNotification = "order_placed";
  static String newCabRideBook = "new_ride_book";
  static String newCarRideBook = "new_car_book";

  static String? mapType = "google";

  static String? we = "google";

  static String? adminType = "admin";

  static bool isEnableAdsFeature = true;
  static bool isSelfDeliveryFeature = false;

  static double getDoubleVal(dynamic input) {
    if (input == null) return 0.1;
    if (input is int) return input.toDouble();
    if (input is double) return input;
    return 0.1;
  }

  static bool checkZoneCheck(double latitude, double longLatitude) {
    bool isZoneAvailable = false;
    for (var element in Constant.zoneList) {
      if (Constant.isPointInPolygon(LatLng(latitude, longLatitude), element.area!)) {
        isZoneAvailable = true;
        break;
      } else {
        isZoneAvailable = false;
      }
    }
    return isZoneAvailable;
  }

  static String? getZoneId(double latitude, double longLatitude) {
    String? zoneId;
    for (var element in Constant.zoneList) {
      if (Constant.isPointInPolygon(LatLng(latitude, longLatitude), element.area!)) {
        zoneId = element.id;
        break;
      }
    }
    return zoneId;
  }

  static String getReferralCode() {
    var rng = Random();
    return (rng.nextInt(900000) + 100000).toString(); // 6 digit
  }

  static Future<void> checkPermission({required BuildContext context, required Function() onTap}) async {
    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied) {
      ShowToastDialog.showToast("You have to allow location permission to use your location");
    } else if (permission == LocationPermission.deniedForever) {
      showDialog(
        context: context,
        builder: (BuildContext context) {
          return const PermissionDialog();
        },
      );
    } else {
      onTap();
    }
  }

  static bool get isRtl {
    final locale = Get.locale ?? Get.deviceLocale ?? const Locale('en');
    return Bidi.isRtlLanguage(locale.languageCode);
  }

  static bool isExpire(VendorModel venderModel) {
    bool isPlanExpire = false;
    if (venderModel.subscriptionPlan?.id != null) {
      if (venderModel.subscriptionExpiryDate == null) {
        if (venderModel.subscriptionPlan?.expiryDay == '-1') {
          isPlanExpire = false;
        } else {
          isPlanExpire = true;
        }
      } else {
        DateTime expiryDate = venderModel.subscriptionExpiryDate!.toDate();
        isPlanExpire = expiryDate.isBefore(DateTime.now());
      }
    } else {
      isPlanExpire = true;
    }
    return isPlanExpire;
  }

  static bool isExpireDate({required bool expiryDay, Timestamp? subscriptionExpiryDate}) {
    bool isPlanExpire = false;
    if (expiryDay == true) {
      isPlanExpire = false;
    } else {
      if (subscriptionExpiryDate != null) {
        DateTime expiryDate = subscriptionExpiryDate.toDate();
        isPlanExpire = expiryDate.isBefore(DateTime.now());
      } else {
        isPlanExpire = true;
      }
    }

    return isPlanExpire;
  }

  static Future<void> showProgress(String message, bool isDismissible) async {
    ShowToastDialog.showLoader("$message ");
  }

  static void hideProgress() {
    ShowToastDialog.closeLoader();
  }

  /// Formats [amount] with [currency]. Omit [currency] for the globally
  /// active one (today's behaviour). Pass the store's region currency for live
  /// prices and the record's own region currency for history - see
  /// `RegionService.currencyForVendor` / `RegionService.currencyForRecord`.
  static String amountShow({required String? amount, CurrencyModel? currency}) {
    final CurrencyModel c = currency ?? currencyModel!;
    final String value = (amount == null || amount.isEmpty) ? "0.0" : amount;
    if (c.symbolatright == true) {
      return "${double.parse(value).toStringAsFixed(c.decimal)} ${c.symbol.toString()}";
    } else {
      return "${c.symbol.toString()} ${double.parse(value).toStringAsFixed(c.decimal)}";
    }
  }

  static Color statusColor({required String? status}) {
    if (status == orderPlaced) {
      return AppThemeData.ecommerce300;
    } else if (status == orderAccepted || status == orderCompleted) {
      return AppThemeData.success400;
    } else if (status == orderRejected) {
      return AppThemeData.danger300;
    } else {
      return AppThemeData.warning300;
    }
  }

  static Color statusText({required String? status}) {
    if (status == orderPlaced) {
      return AppThemeData.grey50;
    } else if (status == orderAccepted || status == orderCompleted) {
      return AppThemeData.grey50;
    } else if (status == orderRejected) {
      return AppThemeData.grey50;
    } else {
      return AppThemeData.grey900;
    }
  }

  static String productCommissionPrice(VendorModel vendorModel, String price) {
    String commission = "0";
    if (sectionConstantModel!.adminCommision!.isEnabled == true) {
      if (vendorModel.adminCommission == null) {
        if (sectionConstantModel!.adminCommision!.commissionType!.toLowerCase() == "Percent".toLowerCase() ||
            sectionConstantModel!.adminCommision!.commissionType?.toLowerCase() == "Percentage".toLowerCase()) {
          commission = (double.parse(price) + (double.parse(price) * double.parse(sectionConstantModel!.adminCommision!.amount.toString()) / 100)).toString();
        } else {
          commission = (double.parse(price) + double.parse(sectionConstantModel!.adminCommision!.amount.toString())).toString();
        }
      } else {
        if (vendorModel.adminCommission!.commissionType!.toLowerCase() == "Percent".toLowerCase() || vendorModel.adminCommission!.commissionType?.toLowerCase() == "Percentage".toLowerCase()) {
          commission = (double.parse(price) + (double.parse(price) * double.parse(vendorModel.adminCommission!.amount.toString()) / 100)).toString();
        } else {
          commission = (double.parse(price) + double.parse(vendorModel.adminCommission!.amount.toString())).toString();
        }
      }
    } else {
      commission = price;
    }

    return commission;
  }

  /// Unit price of a product add-on for [vendorModel]: a free add-on stays
  /// free (no fixed commission on it), any other carries the commission like
  /// the product's own price.
  static String addOnCommissionPrice(VendorModel vendorModel, String price) {
    if ((double.tryParse(price) ?? 0) <= 0) return "0";
    return productCommissionPrice(vendorModel, price);
  }

  static double calculateTax({String? amount, TaxModel? taxModel}) {
    double taxAmount = 0.0;
    if (taxModel != null && taxModel.enable == true) {
      if (taxModel.type == "fix") {
        taxAmount = double.parse(taxModel.tax.toString());
      } else {
        taxAmount = (double.parse(amount.toString()) * double.parse(taxModel.tax!.toString())) / 100;
      }
    }
    return taxAmount;
  }

  static double calculateDiscount({String? amount, CouponModel? offerModel}) {
    double taxAmount = 0.0;
    if (offerModel != null) {
      if (offerModel.discountType == "Percentage" || offerModel.discountType == "percentage") {
        taxAmount = (double.parse(amount.toString()) * double.parse(offerModel.discount.toString())) / 100;
      } else {
        taxAmount = double.parse(offerModel.discount.toString());
      }
    }
    return taxAmount;
  }

  static bool statusCheckOpenORClose({required VendorModel vendorModel}) {
    if (vendorModel.ownerDeleted) return false;
    final now = DateTime.now();
    var day = DateFormat('EEEE', 'en_US').format(now);
    var date = DateFormat('dd-MM-yyyy', 'en_US').format(now);
    for (var element in vendorModel.workingHours ?? []) {
      if (day == element.day.toString()) {
        if (element.timeslot!.isNotEmpty) {
          for (var element in element.timeslot!) {
            var start = DateFormat("dd-MM-yyyy HH:mm", 'en_US').parse("$date ${element.from}");
            var end = DateFormat("dd-MM-yyyy HH:mm", 'en_US').parse("$date ${element.to}");
            if (isCurrentDateInRange(start, end)) {
              return true;
            }
          }
        }
      }
    }
    return false;
  }

  static bool isCurrentDateInRange(DateTime startDate, DateTime endDate) {
    final currentDate = DateTime.now();
    return currentDate.isAfter(startDate) && currentDate.isBefore(endDate);
  }

  static String calculateReview({required String? reviewCount, required String? reviewSum}) {
    if (0 == double.parse(reviewSum.toString()) && 0 == double.parse(reviewSum.toString())) {
      return "0";
    }
    return (double.parse(reviewSum.toString()) / double.parse(reviewCount.toString())).toStringAsFixed(1);
  }

  static String getUuid() {
    return const Uuid().v4();
  }

  /// App-wide loading indicator (design-system brand loader; it follows the
  /// active service section color).
  static Widget loader() {
    return const Center(child: DsBrandLoader());
  }

  /// App-wide empty placeholder (design-system empty state, light / dark).
  static Widget showEmptyView({required String message}) {
    return DsEmptyState(icon: Icons.inbox_outlined, title: message, compact: true);
  }

  static String maskingString(String documentId, int maskingDigit) {
    String maskedDigits = documentId;
    for (int i = 0; i < documentId.length - maskingDigit; i++) {
      maskedDigits = maskedDigits.replaceFirst(documentId[i], "*");
    }
    return maskedDigits;
  }

  String? validateRequired(String? value, String type) {
    if (value!.isEmpty) {
      return '$type required';
    }
    return null;
  }

  String? validateEmail(String? value) {
    String pattern = r'^(([^<>()[\]\\.,;:\s@\"]+(\.[^<>()[\]\\.,;:\s@\"]+)*)|(\".+\"))@((\[[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\])|(([a-zA-Z\-0-9]+\.)+[a-zA-Z]{2,}))$';
    RegExp regExp = RegExp(pattern);
    if (value == null || value.isEmpty) {
      return "Email is Required";
    } else if (!regExp.hasMatch(value)) {
      return "Invalid Email";
    } else {
      return null;
    }
  }

  /// Distance in [distanceType] units with two decimals, or '' when either
  /// point is missing or unparseable ("null", "" — a store saved without a
  /// position, report 02#2). Never throws.
  static String getDistance({required String lat1, required String lng1, required String lat2, required String lng2}) {
    final double? distance = distanceOrNull(lat1: lat1, lng1: lng1, lat2: lat2, lng2: lng2);
    return distance == null ? '' : distance.toStringAsFixed(2);
  }

  /// [getDistance] as a number, or null when it cannot be worked out.
  static double? distanceOrNull({required Object? lat1, required Object? lng1, required Object? lat2, required Object? lng2}) {
    double? parse(Object? v) {
      if (v == null) return null;
      final double? d = v is num ? v.toDouble() : double.tryParse(v.toString().trim());
      return d != null && d.isFinite ? d : null;
    }

    final double? a1 = parse(lat1), b1 = parse(lng1), a2 = parse(lat2), b2 = parse(lng2);
    if (a1 == null || b1 == null || a2 == null || b2 == null) return null;
    final double distanceInMeters = Geolocator.distanceBetween(a1, b1, a2, b2);
    return distanceType == "miles" ? distanceInMeters / 1609 : distanceInMeters / 1000;
  }

  /// "1.25 km" from the customer's chosen location to [vendor], or null when
  /// the store has no position (or no location is chosen) — callers hide the
  /// distance then rather than showing " km" or crashing.
  static String? vendorDistanceLabel(VendorModel vendor) {
    if (!vendor.hasPosition) return null;
    final String distance = getDistance(
      lat1: vendor.latitude.toString(),
      lng1: vendor.longitude.toString(),
      lat2: selectedLocation.location?.latitude.toString() ?? '',
      lng2: selectedLocation.location?.longitude.toString() ?? '',
    );
    return distance.isEmpty ? null : "$distance $distanceType";
  }

  bool hasValidUrl(String? value) {
    String pattern = r'(http|https)://[\w-]+(\.[\w-]+)+([\w.,@?^=%&amp;:/~+#-]*[\w@?^=%&amp;/~+#-])?';
    RegExp regExp = RegExp(pattern);
    if (value == null || value.isEmpty) {
      return false;
    } else if (!regExp.hasMatch(value)) {
      return false;
    }
    return true;
  }

  static Future<String> uploadUserImageToFireStorage(File image, String filePath, String fileName) async {
    Reference upload = FirebaseStorage.instance.ref().child('$filePath/$fileName');
    UploadTask uploadTask = upload.putFile(image);
    var downloadUrl = await (await uploadTask.whenComplete(() {})).ref.getDownloadURL();
    return downloadUrl.toString();
  }

  static Future<void> makePhoneCall(String phoneNumber) async {
    final Uri launchUri = Uri(scheme: 'tel', path: phoneNumber);
    await launchUrl(launchUri);
  }

  Future<void> launchURL(Uri url) async {
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
      throw Exception('Could not launch $url');
    }
  }

  Future<Uint8List> getBytesFromAsset(String path, int width) async {
    ByteData data = await rootBundle.load(path);
    ui.Codec codec = await ui.instantiateImageCodec(data.buffer.asUint8List(), targetWidth: width);
    ui.FrameInfo fi = await codec.getNextFrame();
    return (await fi.image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  }

  static Future<TimeOfDay?> selectTime(context) async {
    FocusScope.of(context).requestFocus(FocusNode()); //remove focus
    TimeOfDay? newTime = await showTimePicker(context: context, initialTime: TimeOfDay.now());
    if (newTime != null) {
      return newTime;
    }
    return null;
  }

  static Future<DateTime?> selectDate(context) async {
    DateTime? pickedDate = await showDatePicker(
      context: context,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.light(
              primary: AppThemeData.primary300, // header background color
              // Header text: readable ink on the brand (white on the logo's
              // black, dark on a light section colour).
              onPrimary: DsColors.onColor(AppThemeData.primary300),
              onSurface: AppThemeData.grey900, // body text color
            ),
            textButtonTheme: TextButtonThemeData(
              style: TextButton.styleFrom(
                foregroundColor: AppThemeData.grey900, // button text color
              ),
            ),
          ),
          child: child!,
        );
      },
      initialDate: DateTime.now(),
      //get today's date
      firstDate: DateTime(2000),
      //DateTime.now() - not to allow to choose before today.
      lastDate: DateTime(2101),
    );
    return pickedDate;
  }

  static int calculateDifference(DateTime date) {
    DateTime now = DateTime.now();
    return DateTime(date.year, date.month, date.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  }

  static String timestampToDate(Timestamp timestamp) {
    DateTime dateTime = timestamp.toDate();
    return DateFormat('MMM dd, yyyy').format(dateTime);
  }

  static String timestampToDateTime(Timestamp timestamp) {
    DateTime dateTime = timestamp.toDate();
    return DateFormat('MMM dd, yyyy hh:mm a').format(dateTime);
  }

  static String timestampToDateTime2(Timestamp timestamp) {
    DateTime dateTime = timestamp.toDate();
    return DateFormat('EEE MMM d yyyy').format(dateTime);
  }

  static String timestampToTime(Timestamp timestamp) {
    DateTime dateTime = timestamp.toDate();
    return DateFormat('hh:mm aa').format(dateTime);
  }

  static String timestampToDateChat(Timestamp timestamp) {
    DateTime dateTime = timestamp.toDate();
    return DateFormat('dd/MM/yyyy').format(dateTime);
  }

  /// A store's dine-in time as a time of day (date part 1970-01-01).
  ///
  /// Accepts both "11:00 AM" (older records) and "19:36" (what the panel saves
  /// now). Only the 12-hour form used to parse: a 24-hour value threw while
  /// the Dine-In screen was opening and the customer saw a blank grey screen.
  /// Returns null when the value is empty or unreadable.
  static DateTime? tryStringToDate(String? value) {
    final String text = (value ?? '').trim();
    if (text.isEmpty || text.toLowerCase() == 'null') return null;
    for (final String pattern in const ['hh:mm a', 'h:mm a', 'HH:mm', 'H:mm']) {
      try {
        final DateTime parsed = DateFormat(pattern, 'en_US').parseStrict(pattern.contains('a') ? text.toUpperCase() : text);
        return DateTime(1970, 1, 1, parsed.hour, parsed.minute);
      } catch (_) {}
    }
    return null;
  }

  /// [tryStringToDate], falling back to [fallback] ("10:00 AM" / "10:00 PM"
  /// defaults are what the screens show for a store without dine-in times).
  static DateTime stringToDate(String openDineTime, {String fallback = '10:00 AM'}) {
    return tryStringToDate(openDineTime) ?? tryStringToDate(fallback)!;
  }

  static String orderId({String orderId = ''}) {
    return "#$orderId";
    //return "#${(orderId).substring(orderId.length - 10)}";
  }

  static bool isPointInPolygon(LatLng point, List<GeoPoint> polygon) {
    int crossings = 0;
    for (int i = 0; i < polygon.length; i++) {
      int next = (i + 1) % polygon.length;
      if (polygon[i].latitude <= point.latitude && polygon[next].latitude > point.latitude || polygon[i].latitude > point.latitude && polygon[next].latitude <= point.latitude) {
        double edgeLong = polygon[next].longitude - polygon[i].longitude;
        double edgeLat = polygon[next].latitude - polygon[i].latitude;
        double interpol = (point.latitude - polygon[i].latitude) / edgeLat;
        if (point.longitude < polygon[i].longitude + interpol * edgeLong) {
          crossings++;
        }
      }
    }
    return (crossings % 2 != 0);
  }

  static SmtpServer get smtpServer => SmtpServer(
    mailSettings!.host.toString(),
    username: mailSettings!.userName.toString(),
    password: mailSettings!.password.toString(),
    port: 465,
    ignoreBadCertificate: false,
    ssl: true,
    allowInsecure: true,
  );

  /// [attachments]: inline pictures the body shows by `cid:` (the receipt
  /// signature, F65).
  static Future<void> sendMail({String? subject, String? body, bool? isAdmin = false, List<dynamic>? recipients, List<Attachment> attachments = const []}) async {
    if (mailSettings == null) return;
    if (isAdmin == true) {
      recipients!.add(mailSettings!.userName.toString());
    }
    final message =
        Message()
          ..from = Address(mailSettings!.userName.toString(), mailSettings!.fromName.toString())
          ..recipients = recipients!
          ..subject = subject
          ..text = body
          ..html = body
          ..attachments = [...attachments];

    try {
      final sendReport = await send(message, smtpServer);
      print('Message sent: $sendReport');
    } on MailerException catch (e) {
      print('Mail error: $e');
      for (var p in e.problems) {
        print('Problem: ${p.code}: ${p.msg}');
      }
    } catch (e) {
      // Catches SocketException (DNS failure, no network) and any other errors
      print('sendMail failed: $e');
    }

    // var connection = PersistentConnection(smtpServer);
    //
    // // Send the first message
    // await connection.send(message);
  }

  static Uri createCoordinatesUrl(double latitude, double longitude, [String? label]) {
    Uri uri;
    if (kIsWeb) {
      uri = Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': '$latitude,$longitude'});
    } else if (Platform.isAndroid) {
      var query = '$latitude,$longitude';
      if (label != null) query += '($label)';
      uri = Uri(scheme: 'geo', host: '0,0', queryParameters: {'q': query});
    } else if (Platform.isIOS) {
      var params = {'ll': '$latitude,$longitude'};
      if (label != null) params['q'] = label;
      uri = Uri.https('maps.apple.com', '/', params);
    } else {
      uri = Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': '$latitude,$longitude'});
    }

    return uri;
  }

  /// Opens the store in the maps app: at its coordinates, else a search for
  /// its address text, else a message — never directions to 0,0 for a store
  /// saved without a position (report 02#2).
  static Future<void> openVendorInMaps(VendorModel vendor) async {
    final Uri uri;
    if (vendor.hasPosition) {
      uri = createCoordinatesUrl(vendor.latitude!, vendor.longitude!, vendor.title);
    } else if (vendor.locationText.isNotEmpty) {
      uri = Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': vendor.locationText});
    } else {
      ShowToastDialog.showToast("This store has not set its location yet".tr);
      return;
    }
    await launchUrl(uri);
  }

  static Future<void> sendOrderEmail({required OrderModel orderModel}) async {
    // Receipt = history: amounts in the order's own region currency.
    final CurrencyModel? orderCurrency = RegionService.currencyForRecord(orderModel.regionId);
    double deliveryCharges = 0.0;
    double deliveryTips = 0.0;
    double subTotal = 0.0;
    double packagingCharge = 0.0;
    double platformFee = 0.0;
    double couponAmount = 0.0;
    double specialDiscountAmount = 0.0;
    double productTaxAmount = 0.0;
    double orderTaxAmount = 0.0;
    double driverDeliveryTaxAmount = 0.0;
    double packagingTaxAmount = 0.0;
    double platformTaxAmount = 0.0;
    double totalTaxAmount = 0.0;
    double totalAmountData = 0.0;

    for (var element in orderModel.products!) {
      final double price = (double.parse(element.discountPrice.toString()) > 0) ? double.parse(element.discountPrice.toString()) : double.parse(element.price.toString());

      final double qty = double.parse(element.quantity.toString());

      subTotal += (price * qty) + element.addonsTotal;
    }

    /// ---------------- DISCOUNTS ----------------
    couponAmount = double.parse(orderModel.discount.toString());

    if (orderModel.specialDiscount != null && orderModel.specialDiscount!['special_discount'] != null) {
      specialDiscountAmount = double.parse(orderModel.specialDiscount!['special_discount'].toString());
    }

    final double totalDiscount = couponAmount + specialDiscountAmount;

    /// ---------------- DISCOUNT RATIO ----------------
    double discountRatio = 0.0;
    if (subTotal > 0 && totalDiscount > 0) {
      discountRatio = totalDiscount / subTotal;
    }

    /// ---------------- PRODUCT TAX (AFTER DISCOUNT) ----------------
    if (orderModel.taxScope == "product") {
      for (var element in orderModel.products!) {
        final double price = (double.parse(element.discountPrice.toString()) > 0) ? double.parse(element.discountPrice.toString()) : double.parse(element.price.toString());

        final double qty = double.parse(element.quantity.toString());

        final double itemAmount = (price * qty) + element.addonsTotal;

        final double discountedItemAmount = itemAmount - (itemAmount * discountRatio);

        for (var taxElement in element.taxSetting!) {
          if (taxElement.type == "fix") {
            productTaxAmount += Constant.calculateTax(amount: discountedItemAmount.toString(), taxModel: taxElement) * qty;
          } else {
            productTaxAmount += Constant.calculateTax(amount: discountedItemAmount.toString(), taxModel: taxElement);
          }
        }
      }
    }

    /// ---------------- ORDER LEVEL TAX ----------------
    if (orderModel.taxScope == "order") {
      for (var taxElement in orderModel.taxSetting ?? []) {
        orderTaxAmount += Constant.calculateTax(amount: (subTotal - totalDiscount).toString(), taxModel: taxElement);
      }
    }

    /// ---------------- OTHER CHARGES ----------------
    deliveryCharges = double.parse(orderModel.deliveryCharge.toString());

    deliveryTips = double.parse(orderModel.tipAmount.toString());

    packagingCharge = double.parse(orderModel.vendor!.packagingCharge.toString());

    platformFee = double.parse(orderModel.platformFee ?? '0.0');

    /// ---------------- DELIVERY TAX ----------------
    if (orderModel.takeAway != true && orderModel.vendor?.isSelfDelivery != true) {
      for (var taxElement in orderModel.driverDeliveryTax ?? []) {
        driverDeliveryTaxAmount += Constant.calculateTax(amount: deliveryCharges.toString(), taxModel: taxElement);
      }
    }

    /// ---------------- PACKAGING TAX ----------------
    if (packagingCharge > 0) {
      for (var taxElement in orderModel.packagingTax ?? []) {
        packagingTaxAmount += Constant.calculateTax(amount: packagingCharge.toString(), taxModel: taxElement);
      }
    }

    /// ---------------- PLATFORM TAX ----------------
    if (platformFee > 0) {
      for (var taxElement in orderModel.platformTax ?? []) {
        platformTaxAmount += Constant.calculateTax(amount: platformFee.toString(), taxModel: taxElement);
      }
    }

    /// ---------------- TOTAL TAX ----------------
    totalTaxAmount = productTaxAmount + orderTaxAmount + driverDeliveryTaxAmount + packagingTaxAmount + platformTaxAmount;

    double driverAmount = orderModel.isFreeDelivery == true ? 0.0 : (deliveryCharges + deliveryTips);

    /// ---------------- FINAL TOTAL ----------------
    totalAmountData = (subTotal - totalDiscount) + totalTaxAmount + driverAmount + packagingCharge + platformFee;

    EmailTemplateModel? emailTemplateModel = await FireStoreUtils.getEmailTemplates(newOrderPlaced);

    if (emailTemplateModel != null) {
      String firstHTML = """
       <table style="width: 100%; border-collapse: collapse; border: 1px solid rgb(0, 0, 0);">
    <thead>
        <tr>
            <th style="text-align: left; border: 1px solid rgb(0, 0, 0);">Product Name<br></th>
            <th style="text-align: left; border: 1px solid rgb(0, 0, 0);">Quantity<br></th>
            <th style="text-align: left; border: 1px solid rgb(0, 0, 0);">Price<br></th>
            <th style="text-align: left; border: 1px solid rgb(0, 0, 0);">Extra Item Price<br></th>
            <th style="text-align: left; border: 1px solid rgb(0, 0, 0);">Total<br></th>
        </tr>
    </thead>
    <tbody>
    """;

      String newString = emailTemplateModel.message.toString();
      newString = newString.replaceAll("{username}", "${Constant.userModel!.firstName} ${Constant.userModel!.lastName}");
      newString = newString.replaceAll("{orderid}", orderModel.id.toString());
      newString = newString.replaceAll("{date}", DateFormat('yyyy-MM-dd', 'en_US').format(orderModel.createdAt!.toDate()));
      newString = newString.replaceAll("{address}", orderModel.address?.getFullAddress() ?? '');
      newString = newString.replaceAll("{paymentmethod}", orderModel.paymentMethod.toString());

      double total = 0.0;
      double specialDiscount = 0.0;
      double discount = 0.0;

      String specialLabel = '(${orderModel.specialDiscount!['special_discount_label']}${orderModel.specialDiscount!['specialType'] == "amount" ? orderCurrency?.symbol : "%"})';
      List<String> htmlList = [];

      for (var element in orderModel.products!) {
        // Add-ons at their own quantities (a legacy line: once per product unit).
        total += element.addonsTotal;
        total += double.parse(element.quantity.toString()) * double.parse(element.price.toString());

        String extrasDisVal = element.addonLines.map((e) => '${e.name} x ${e.quantity}').join(', ');
        String product = """
        <tr>
            <td style="width: 20%; border-top: 1px solid rgb(0, 0, 0);">${element.name}</td>
            <td style="width: 20%; border: 1px solid rgb(0, 0, 0);" rowspan="2">${element.quantity}</td>
            <td style="width: 20%; border: 1px solid rgb(0, 0, 0);" rowspan="2">${amountShow(amount: (double.parse(element.discountPrice.toString()) > 0.0 ? element.discountPrice : element.price.toString()), currency: orderCurrency)}</td>
            <td style="width: 20%; border: 1px solid rgb(0, 0, 0);" rowspan="2">${amountShow(amount: element.addonsTotal.toString(), currency: orderCurrency)}</td>
            <td style="width: 20%; border: 1px solid rgb(0, 0, 0);" rowspan="2">${amountShow(amount: (element.addonsTotal + (double.parse(element.quantity.toString()) * (double.parse((double.parse(element.discountPrice.toString()) > 0.0 ? element.discountPrice! : element.price!))))).toString(), currency: orderCurrency)}</td>
        </tr>
        <tr>
            <td style="width: 20%;">${extrasDisVal.isEmpty ? "" : "Extra Item : $extrasDisVal"}</td>
        </tr>
    """;
        htmlList.add(product);
      }

      if (orderModel.specialDiscount!.isNotEmpty) {
        specialDiscount = double.parse(orderModel.specialDiscount!['special_discount'].toString());
      }

      if (orderModel.couponId != null && orderModel.couponId!.isNotEmpty) {
        discount = double.parse(orderModel.discount.toString());
      }

      List<String> taxHtmlList = [];
      if (orderModel.taxScope == 'product') {
        for (var element in orderModel.taxSetting ?? []) {
          if (element.scope == 'product') {
            String taxHtml =
                """<span style="font-size: 1rem;">${element.title} ${'Tax on item total'}: ${amountShow(amount: calculateTax(amount: (total - discount - specialDiscount).toString(), taxModel: element).toString(), currency: orderCurrency)}</span>""";
            taxHtmlList.add(taxHtml);
          }
        }
      }
      if (orderModel.taxScope == "product") {
        String taxHtml = """<br><span style="font-size: 1rem;">${'Tax on item total'}: ${amountShow(amount: productTaxAmount.toString(), currency: orderCurrency)}</span>""";
        taxHtmlList.add(taxHtml);
      }

      if (orderModel.taxScope == "order") {
        String taxHtml = """<br><span style="font-size: 1rem;">${'Tax on Order Total'}: ${amountShow(amount: orderTaxAmount.toString(), currency: orderCurrency)}</span>""";
        taxHtmlList.add(taxHtml);
      }

      if (deliveryCharges > 0.0) {
        for (var element in orderModel.driverDeliveryTax ?? []) {
          if (element.scope == 'delivery') {
            String taxHtml =
                """<br><span style="font-size: 1rem;">${element.title} ${'Tax on Delivery Fee'}: ${amountShow(amount: calculateTax(amount: (orderModel.deliveryCharge).toString(), taxModel: element).toString(), currency: orderCurrency)}</span>""";
            taxHtmlList.add(taxHtml);
          }
        }
      }

      if (packagingCharge > 0.0) {
        for (var element in orderModel.packagingTax ?? []) {
          if (element.scope == 'packaging') {
            String taxHtml =
                """<br><span style="font-size: 1rem;">${element.title} ${'Tax on Packaging Fee'}: ${amountShow(amount: calculateTax(amount: (packagingCharge).toString(), taxModel: element).toString(), currency: orderCurrency)}</span>""";
            taxHtmlList.add(taxHtml);
          }
        }
      }
      if (platformFee > 0.0) {
        for (var element in orderModel.platformTax ?? []) {
          if (element.scope == 'platform') {
            String taxHtml =
                """<br><span style="font-size: 1rem;">${element.title} ${'Tax on Platform Fee'}: ${amountShow(amount: calculateTax(amount: (platformFee).toString(), taxModel: element).toString(), currency: orderCurrency)}</span>""";
            taxHtmlList.add(taxHtml);
          }
        }
      }
      taxHtmlList.add("""<br><span style="font-size: 1rem;"> Total Tax: ${amountShow(amount: totalTaxAmount.toString(), currency: orderCurrency)}</span>""");

      newString = newString.replaceAll("{subtotal}", amountShow(amount: subTotal.toString(), currency: orderCurrency));
      newString = newString.replaceAll("{coupon}", orderModel.couponId ?? '');
      newString = newString.replaceAll("{discountamount}", amountShow(amount: orderModel.discount.toString(), currency: orderCurrency));
      newString = newString.replaceAll("{specialcoupon}", specialLabel);
      newString = newString.replaceAll("{specialdiscountamount}", amountShow(amount: specialDiscount.toString(), currency: orderCurrency));
      newString = newString.replaceAll("{shippingcharge}", amountShow(amount: deliveryCharges.toString(), currency: orderCurrency));
      newString = newString.replaceAll("{packagingcharge}", amountShow(amount: packagingCharge.toString(), currency: orderCurrency));
      newString = newString.replaceAll("{platformcharge}", amountShow(amount: platformFee.toString(), currency: orderCurrency));
      newString = newString.replaceAll("{tipamount}", amountShow(amount: deliveryTips.toString(), currency: orderCurrency));
      newString = newString.replaceAll("{totalAmount}", amountShow(amount: totalAmountData.toString(), currency: orderCurrency));

      String tableHTML = htmlList.join();
      String lastHTML = "</tbody></table>";
      newString = newString.replaceAll("{productdetails}", firstHTML + tableHTML + lastHTML);
      newString = newString.replaceAll("{taxdetails}", taxHtmlList.join());
      newString = newString.replaceAll("{newwalletbalance}.", amountShow(amount: Constant.userModel!.walletAmount.toString(), currency: RegionService.customerCurrency));

      String subjectNewString = emailTemplateModel.subject.toString();
      subjectNewString = subjectNewString.replaceAll("{orderid}", orderModel.id.toString());

      // The admin's signature closes the e-mailed receipt (F65).
      final ReceiptSignatureMail signed = ReceiptSignatureMail.sign(newString, await ReceiptSignature.fetch());
      await sendMail(subject: subjectNewString, isAdmin: emailTemplateModel.isSendToAdmin, body: signed.html, attachments: signed.attachments, recipients: [Constant.userModel!.email]);
    }
  }

  double calculateDistance(double lat1, double lon1, double lat2, double lon2) {
    const R = 6371; // Earth's radius in km
    final dLat = _degToRad(lat2 - lat1);
    final dLon = _degToRad(lon2 - lon1);
    final a = sin(dLat / 2) * sin(dLat / 2) + cos(_degToRad(lat1)) * cos(_degToRad(lat2)) * sin(dLon / 2) * sin(dLon / 2);
    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return R * c;
  }

  double _degToRad(double deg) => deg * (pi / 180);

  String getTimeInTheMinutes({required double distance}) {
    double averageSpeed = 40.0;
    double estimatedTime = (distance / averageSpeed) * 60;
    return "${estimatedTime.toStringAsFixed(2)} minutes";
  }

  static String formatTimestamp(Timestamp timestamp) {
    DateTime dateTime = timestamp.toDate();

    return DateFormat("d-MM-yyyy h:mm a").format(dateTime);
  }

  /// Calculate tax amount for a single tax model
  static double getTaxValue({required String amount, required TaxModel taxModel}) {
    double taxVal = 0.0;
    if (taxModel.enable == true) {
      if (taxModel.type == "fix") {
        taxVal = double.tryParse(taxModel.tax.toString()) ?? 0.0;
      } else {
        taxVal = (double.tryParse(amount) ?? 0.0) * (double.tryParse(taxModel.tax.toString()) ?? 0.0) / 100;
      }
    }
    return taxVal;
  }

  Future<Uint8List> getBytesFromUrl(String url, {int width = 100}) async {
    try {
      final http.Response response = await http.get(Uri.parse(url));
      if (response.statusCode != 200) throw Exception("Failed to load image");

      final Uint8List bytes = response.bodyBytes;
      final ui.Codec codec = await ui.instantiateImageCodec(bytes, targetWidth: width);
      final ui.FrameInfo frameInfo = await codec.getNextFrame();

      final ByteData? byteData = await frameInfo.image.toByteData(format: ui.ImageByteFormat.png);
      return byteData!.buffer.asUint8List();
    } catch (e) {
      print("⚠️ getBytesFromUrl error: $e — using default cab icon");
      final ByteData data = await rootBundle.load('assets/images/ic_cab.png');
      return data.buffer.asUint8List();
    }
  }

  static double calculatePlatFormMeModel({PlatformFeeModel? platFromFeeModel}) {
    double taxAmount = 0.0;
    if (platFromFeeModel != null && platFromFeeModel.enable == true) {
      taxAmount = double.parse(platFromFeeModel.fee.toString());
    }
    return taxAmount;
  }

  static String dateAndTimeFormatTimestamp(Timestamp? timestamp) {
    var format = DateFormat('dd MMM yyyy hh:mm aa'); // <- use skeleton here
    return format.format(timestamp!.toDate());
  }

  static String getTaxDisplayText(List<TaxModel>? taxes, {CurrencyModel? currency}) {
    if (taxes == null || taxes.isEmpty) return '';

    return taxes
        .map((tax) {
          if (tax.type == "fix") {
            return "${tax.title} (${Constant.amountShow(amount: tax.tax, currency: currency)})";
          } else {
            return "${tax.title} (${tax.tax}%)";
          }
        })
        .join(', ');
  }

  // Future<Uint8List> getBytesFromUrl(String url, {int width = 100}) async {
  //   final http.Response response = await http.get(Uri.parse(url));
  //   if (response.statusCode != 200) {
  //     throw Exception("Failed to load image from $url");
  //   }
  //
  //   final Uint8List bytes = response.bodyBytes;
  //
  //   // Decode & resize
  //   final ui.Codec codec = await ui.instantiateImageCodec(bytes, targetWidth: width);
  //   final ui.FrameInfo frameInfo = await codec.getNextFrame();
  //
  //   final ByteData? byteData = await frameInfo.image.toByteData(format: ui.ImageByteFormat.png);
  //   return byteData!.buffer.asUint8List();
  // }
}

extension StringExtension on String {
  String capitalizeString() {
    return "${this[0].toUpperCase()}${substring(1).toLowerCase()}";
  }
}
