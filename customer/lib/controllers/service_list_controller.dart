import 'dart:async';
import 'dart:developer';

import 'package:customer/models/provider_serivce_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/screen_ui/finance/finance_security.dart';
import 'package:customer/screen_ui/multi_vendor_service/restaurant_details_screen/restaurant_details_screen.dart';
import 'package:customer/screen_ui/on_demand_service/on_demand_details_screen.dart';
import 'package:customer/screen_ui/events/event_details_screen.dart';
import 'package:customer/screen_ui/events/events_home_screen.dart';
import 'package:customer/models/real_estate_model.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/screen_ui/carpool/carpool_home_screen.dart';
import 'package:customer/models/commodities_model.dart';
import 'package:customer/screen_ui/commodities/commodities_home_screen.dart';
import 'package:customer/models/travel_model.dart';
import 'package:customer/screen_ui/travel/travel_home_screen.dart';
import 'package:customer/screen_ui/real_estate/property_details_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_home_screen.dart';
import 'package:customer/utils/event_rules.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:customer/models/service_group_model.dart';
import 'package:customer/models/tax_model.dart';
import 'package:customer/screen_ui/cab_service_screens/cab_dashboard_screen.dart';
import 'package:customer/screen_ui/ecommarce/dash_board_e_commerce_screen.dart';
import 'package:customer/screen_ui/parcel_service/parcel_dashboard_screen.dart';
import 'package:customer/screen_ui/rental_service/rental_dashboard_screen.dart';
import 'package:customer/service/cart_provider.dart';
import 'package:customer/service/database_helper.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/home_services.dart';
import 'package:customer/utils/finance_section.dart';
import 'package:customer/screen_ui/finance/finance_dashboard_screen.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/user_model.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/themes/app_them_data.dart';
import 'package:customer/themes/round_button_fill.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/delivery_code_push.dart';
import 'package:customer/utils/notification_service.dart';
import 'package:customer/utils/push_token_sync.dart';
import 'package:customer/utils/preferences.dart';
import 'package:firebase_auth/firebase_auth.dart' as auth;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../screen_ui/auth_screens/login_screen.dart';
import '../screen_ui/multi_vendor_service/dash_board_screens/dash_board_screen.dart';
import '../screen_ui/on_demand_service/on_demand_dashboard_screen.dart';
import 'package:customer/utils/background_delivery.dart';

class ServiceListController extends GetxController {
  var isLoading = false.obs;
  var sectionList = <SectionModel>[].obs;

  // Circular home (spec 7.1) and "More" panel (spec 7.2 / 18.11).
  final RxList<HomeBanner> topBanners = <HomeBanner>[].obs;
  final RxList<HomeBanner> lowerBanners = <HomeBanner>[].obs;
  final RxList<HomeBanner> bottomBanners = <HomeBanner>[].obs;
  final RxList<SectionModel> favouriteList = <SectionModel>[].obs;
  final RxList<ServiceGroupView> groupList = <ServiceGroupView>[].obs;
  var currencyData = CurrencyModel().obs;

  @override
  void onInit() {
    super.onInit();
    loadData();
  }

  @override
  void onReady() {
    super.onReady();
    // Xiaomi & co.: explain Autostart once, or a closed app gets no push.
    BackgroundDelivery.maybePrompt();
    // A delivery-code push that launched the app opens its order now that the
    // customer is home — also when the splash first sent them to set an
    // address or to sign in.
    DeliveryCodePush.markAppReady();
    // Same for a chat / support push that launched the app.
    NotificationService.markAppReady();
  }

  Future<void> loadData() async {
    isLoading.value = true;

    // fetch currency
    CurrencyModel? currency = await FireStoreUtils.getCurrency();

    currencyData.value = currency ?? CurrencyModel(id: "", code: "USD", decimal: 2, isactive: true, name: "US Dollar", symbol: "\$", symbolatright: false);

    // Load sections
    List<SectionModel> sections = await FireStoreUtils.getSections();

    // F85 (24 Dec 2026): a section limited to other regions (`regionIds`,
    // "Available in Regions") is hidden again, as the client asked; the
    // 3 Oct 2026 choice to list every section everywhere is reversed.
    // Spideli Finance is one of the services (FinanceSection).
    await RegionService.ensureLoaded();
    final List<String> customerRegions = RegionService.customerRegionIds;
    sections = HomeServices.availableSections(sections, customerRegions);
    sectionList.assignAll(sections);

    final (List<ServiceGroupModel> groups, Map<String, dynamic>? favouritesConfig, banners, List<HomeBanner> bottom) = await (HomeServices.loadGroups(), HomeServices.loadFavouritesConfig(), HomeServices.loadBanners(), HomeServices.loadBottomBanners()).wait;
    final List<SectionModel> favourites = HomeServices.favourites(sections, customerRegions: customerRegions, config: favouritesConfig);
    favouriteList.assignAll(sections.any(FinanceSection.isFinance) ? FinanceSection.onCircle(favourites, sections) : favourites);
    groupList.assignAll(HomeServices.group(sections, groups));
    topBanners.assignAll(banners.top.where((b) => RegionService.isBannerShown(b.regionIds, customerRegions)));
    lowerBanners.assignAll(banners.lower.where((b) => RegionService.isBannerShown(b.regionIds, customerRegions)));
    bottomBanners.assignAll(HomeServices.bottomBannersFor(bottom, sections: sections, customerRegions: customerRegions));

    await getZone();
    isLoading.value = false;
  }

  Future<void> getZone() async {
    await FireStoreUtils.getZone().then((value) {
      if (value != null) {
        Constant.zoneList = value;
      }
    });
  }

  /// A banner opens its section (when available here) and, on top of it, the
  /// store, product or service it points at. An outside link opens by itself.
  Future<void> onBannerTap(BuildContext context, HomeBanner banner) async {
    final SectionModel? section = sectionList.firstWhereOrNull((s) => s.id == banner.sectionId);
    if (banner.targetIn(section?.serviceTypeFlag) == BannerTarget.link) {
      final Uri? uri = Uri.tryParse(banner.redirectId!.trim());
      if (uri != null && await canLaunchUrl(uri)) {
        await launchUrl(uri);
      } else {
        ShowToastDialog.showToast("Could not launch".tr);
      }
      return;
    }
    if (section != null) await onServiceTap(context, section, opened: () => _openBannerTarget(banner, section));
  }

  Future<void> _openBannerTarget(HomeBanner banner, SectionModel section) async {
    final BannerTarget target = banner.targetIn(section.serviceTypeFlag);
    if (target == BannerTarget.none) return;
    final String id = banner.redirectId!.trim();
    if (target == BannerTarget.event) {
      // Spideli F5: the event's page reads the event itself.
      Get.to(() => EventDetailsScreen(eventId: id));
      return;
    }
    if (target == BannerTarget.property) {
      // Spideli Real Estate: the property's page reads the property itself.
      Get.to(() => PropertyDetailsScreen(propertyId: id));
      return;
    }
    ShowToastDialog.showLoader("Please wait...".tr);
    try {
      if (target == BannerTarget.service) {
        final ProviderServiceModel? provider = await FireStoreUtils.getProviderServiceById(id);
        ShowToastDialog.closeLoader();
        if (provider == null) {
          ShowToastDialog.showToast("This service is not available right now.".tr);
        } else {
          Get.to(() => OnDemandDetailsScreen(), arguments: {'providerModel': provider});
        }
        return;
      }
      final String? vendorId = target == BannerTarget.product ? (await FireStoreUtils.getProductById(id))?.vendorID : id;
      final VendorModel? vendor = vendorId == null ? null : await FireStoreUtils.getVendorById(vendorId);
      ShowToastDialog.closeLoader();
      final location = Constant.selectedLocation.location;
      if (vendor == null || !HomeServices.zoneCovers(vendor.zoneId, Constant.zoneList, location?.latitude, location?.longitude)) {
        ShowToastDialog.showToast("The store is not available in your area. Change other location first.".tr);
        return;
      }
      Get.to(const RestaurantDetailsScreen(), arguments: {"vendorModel": vendor});
    } catch (e) {
      log("Banner target could not be opened: $e");
      ShowToastDialog.closeLoader();
    }
  }

  Future<void> onServiceTap(BuildContext context, SectionModel sectionModel, {VoidCallback? opened}) async {
    // Spideli Finance opens its own dashboard; it is not a store-type
    // section, so the selected section and its taxes stay as they are.
    if (FinanceSection.isFinance(sectionModel)) {
      if (auth.FirebaseAuth.instance.currentUser == null) {
        Get.offAll(() => const LoginScreen());
        return;
      }
      // Spec F50: after 12 hours the customer confirms it is them first;
      // cancelled, they stay here.
      if (!await FinanceEntrance.check()) return;
      await Get.to(() => const FinanceDashboardScreen());
      return;
    }
    try {
      ShowToastDialog.showLoader("Please wait...".tr);
      Constant.sectionConstantModel = sectionModel;
      AppThemeData.primary300 = Color(int.tryParse(sectionModel.color?.replaceFirst("#", "0xff") ?? '') ?? 0xff2196F3);
      if (auth.FirebaseAuth.instance.currentUser != null) {
        String uid = auth.FirebaseAuth.instance.currentUser!.uid;
        UserModel? user = await FireStoreUtils.getUserProfile(uid);
        if (user != null && user.role == Constant.userRoleCustomer) {
          await FireStoreUtils.updateUser(user);
          // This device's token, field-level (never '' over a good one).
          unawaited(PushTokenSync.syncForCurrentUser());
          ShowToastDialog.closeLoader();
          if (sectionModel.isEcommerce) {
            await Preferences.setString(Preferences.foodDeliveryType, 'Delivery');
          }
          await _navigate(sectionModel, opened: opened);
        } else {
          ShowToastDialog.closeLoader();
          Get.offAll(() => const LoginScreen());
        }
      } else {
        ShowToastDialog.closeLoader();
        await _navigate(sectionModel, opened: opened);
      }
    } catch (e) {
      print("Error during service tap: $e");
      ShowToastDialog.closeLoader();
    }
  }

  /// Opens the section's dashboard, then [opened] (what a banner points at, on
  /// top of it, so Back lands in the section).
  Future<void> _navigate(SectionModel sectionModel, {VoidCallback? opened}) async {
    // The platform fee of THIS section (disabled or missing = none): the
    // previous section's enabled fee and its taxes must not carry over.
    Constant.platformFeeModel = sectionModel.platformFee;
    Constant.platformTaxList = [];
    await FireStoreUtils.getTaxList(Constant.sectionConstantModel!.id).then((value) {
      if (value != null) {
        Constant.taxProductList = value.where((TaxModel taxModel) => taxModel.scope == "product").toList();
        Constant.orderProductTaxList = value.where((TaxModel taxModel) => taxModel.scope == "order").toList();
        Constant.driverDeliveryTaxList = value.where((TaxModel taxModel) => taxModel.scope == "delivery").toList();

        if (sectionModel.packagingChargeEnable == true) {
          Constant.packagingTaxList = value.where((TaxModel taxModel) => taxModel.scope == "packaging").toList();
        }
        if (sectionModel.platformFee?.enable == true) {
          Constant.platformFeeModel = sectionModel.platformFee;
          Constant.platformTaxList = value.where((TaxModel taxModel) => taxModel.scope == "platform").toList();
        }
      }
    });

    if (await cartHoldsOtherService(sectionModel)) {
      showAlertDialog(Get.context!, UserModel(), sectionModel, opened: opened);
      return;
    }
    if (sectionModel.serviceTypeFlag == "ecommerce-service") {
      Get.to(DashBoardEcommerceScreen());
    } else if (sectionModel.serviceTypeFlag == "cab-service") {
      Get.to(CabDashboardScreen());
    } else if (sectionModel.serviceTypeFlag == "rental-service") {
      Get.to(RentalDashboardScreen());
    } else if (sectionModel.serviceTypeFlag == "parcel_delivery") {
      Get.to(ParcelDashboardScreen());
    } else if (sectionModel.serviceTypeFlag == "ondemand-service") {
      Get.to(OnDemandDashboardScreen());
    } else if (EventSection.isEvent(sectionModel)) {
      // Spideli F5 (APP-SPEC-F5-EVENT-TICKETS 2.1): the Events home.
      Get.to(() => EventsHomeScreen(section: sectionModel));
    } else if (isRealEstateFlag(sectionModel.serviceTypeFlag)) {
      // Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE 2.1, 4.1).
      Get.to(() => RealEstateHomeScreen(section: sectionModel));
    } else if (isCarpoolFlag(sectionModel.serviceTypeFlag)) {
      // Spideli Carpool for people (OF3 a, APP-SPEC-CARPOOL-PEOPLE-2).
      Get.to(() => CarpoolHomeScreen(section: sectionModel));
    } else if (isCommoditiesFlag(sectionModel.serviceTypeFlag)) {
      // Spideli Commodities (APP-SPEC-CO-COMMODITIES 3.1; design D13).
      Get.to(() => CommoditiesHomeScreen(section: sectionModel));
    } else if (isTravelFlag(sectionModel.serviceTypeFlag)) {
      // Spideli Travel (APP-SPEC-TR-TRAVEL 3.1; design T-D12).
      Get.to(() => TravelHomeScreen(section: sectionModel));
    } else {
      Get.to(() => DashBoardScreen());
    }
    opened?.call();
  }

  final CartProvider cartProvider = CartProvider();

  /// Whether opening [section] empties the cart: a cart service while the cart
  /// holds another service's products (or products of a store that cannot be
  /// read). The cart's own service opens with the cart as it is (24 Dec 2026:
  /// with several stores per cart, client point 115, the customer goes back
  /// to the home and into the same service for another store's products).
  Future<bool> cartHoldsOtherService(SectionModel section) async {
    final bool usesCart = section.serviceTypeFlag == "ecommerce-service" || section.serviceTypeFlag == "delivery-service";
    if (!usesCart || cartItem.isEmpty) return false;
    final String vendorId = cartItem.first.vendorID ?? '';
    final String? cartSection = vendorId.isEmpty ? null : await cartOfSection(vendorId);
    return cartSection == null || cartSection != section.id;
  }

  /// The service of the cart's store [vendorId]; replaced by tests.
  static Future<String?> Function(String vendorId) cartOfSection = CartProvider.sectionOfStore;

  /// The cart alert as a question (the services sheet of client point 110,
  /// asked before leaving the service shown): true when the customer accepts
  /// that the cart is emptied.
  Future<bool> askToEmptyCart() async {
    final bool? ok = await Get.defaultDialog<bool>(
      title: "Alert!".tr,
      content: _cartAlertBody(onCancel: () => Get.back(result: false), onOk: () => Get.back(result: true)),
      actions: [],
    );
    return ok == true;
  }

  Future<void> emptyCart() async {
    await DatabaseHelper.instance.deleteAllCartProducts();
    await cartProvider.clearDatabase();
  }

  void showAlertDialog(BuildContext context, UserModel user, SectionModel sectionModel, {VoidCallback? opened}) {
    Get.defaultDialog(
      title: "Alert!".tr,
      content: _cartAlertBody(
        onCancel: () => Get.back(),
        onOk: () async {
          DatabaseHelper.instance.deleteAllCartProducts();
          cartProvider.clearDatabase();
          Get.back();
          if (sectionModel.serviceTypeFlag == "ecommerce-service") {
            Get.off(() => DashBoardEcommerceScreen());
          } else {
            Get.to(() => DashBoardScreen());
          }
          opened?.call();
        },
      ),
      actions: [], // 👈 keep this empty since we put buttons in content
    );
  }

  Widget _cartAlertBody({required VoidCallback onCancel, required VoidCallback onOk}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text("If you select this Section/Service, your previously added items will be removed from the cart.".tr, textAlign: TextAlign.center),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: RoundedButtonFill(
                height: 5.5,
                title: "Cancel".tr,
                onPress: onCancel,
                color: AppThemeData.grey900,
                textColor: AppThemeData.surface,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: RoundedButtonFill(
                title: "OK".tr,
                height: 5.5,
                onPress: onOk,
                color: AppThemeData.primary300,
                textColor: AppThemeData.surface,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
