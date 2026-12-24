import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'dart:math' show Random;

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:dropdown_search/dropdown_search.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/models/region_model.dart';
import 'package:vendor/models/section_model.dart';
import 'package:vendor/models/tax_model.dart';
import 'package:vendor/models/user_model.dart';
import 'package:vendor/models/vendor_category_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/models/zone_model.dart';
import 'package:vendor/utils/store_author.dart';
import 'package:vendor/utils/address_format.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/notification_service.dart';
import 'package:vendor/utils/region_service.dart';

class AddRestaurantController extends GetxController {
  RxBool isLoading = true.obs;
  RxBool isAddressEnable = false.obs;
  RxBool isEnableDeliverySettings = true.obs;
  final myKey1 = GlobalKey<DropdownSearchState<VendorCategoryModel>>();

  Rx<TextEditingController> restaurantNameController = TextEditingController().obs;
  Rx<TextEditingController> restaurantDescriptionController = TextEditingController().obs;
  Rx<TextEditingController> mobileNumberController = TextEditingController().obs;
  Rx<TextEditingController> countryCodeEditingController = TextEditingController().obs;
  Rx<TextEditingController> countryISOCodeEditingController = TextEditingController().obs;
  Rx<TextEditingController> addressController = TextEditingController().obs;

  Rx<TextEditingController> chargePerKmController = TextEditingController().obs;
  Rx<TextEditingController> minDeliveryChargesController = TextEditingController().obs;
  Rx<TextEditingController> minDeliveryChargesWithinKMController = TextEditingController().obs;

  Rx<TextEditingController> packagingChargeAmountController = TextEditingController().obs;

  /// Where the store sits, as picked on the map. Observable so the form can
  /// show the chosen point the moment it is picked (report #2).
  final Rxn<LatLng> selectedLocation = Rxn<LatLng>();

  RxList images = <dynamic>[].obs;

  /// The store's company logo as the form holds it (client point 46): the
  /// address of the saved one, a picture just chosen ([XFile]) that is
  /// uploaded with the next save, or null for none.
  final Rxn<Object> logo = Rxn<Object>();

  RxList<VendorCategoryModel> vendorCategoryList = <VendorCategoryModel>[].obs;
  RxList<ZoneModel> zoneList = <ZoneModel>[].obs;
  Rx<ZoneModel> selectedZone = ZoneModel().obs;

  /// Every published zone; [zoneList] is the subset shown for [selectedRegion].
  RxList<ZoneModel> allZoneList = <ZoneModel>[].obs;
  RxList<RegionModel> regionList = <RegionModel>[].obs;
  Rx<RegionModel> selectedRegion = RegionModel().obs;

  // Rx<VendorCategoryModel> selectedCategory = VendorCategoryModel().obs;
  RxList selectedService = [].obs;

  RxList<VendorCategoryModel> selectedCategories = <VendorCategoryModel>[].obs;

  /// The plan allows QR codes (`features.qrCodeGenerate`; the loaded profile
  /// holds the selected store's plan, FireStoreUtils.getUserProfile). Read
  /// from the profile as it arrives, so the button follows it: it was checked
  /// once, 3 s after the page opened, and a slower profile load hid it.
  bool get canShowQRCodeButton => userModel.value.subscriptionPlan?.features?.qrCodeGenerate == true;

  /// Opened from My Stores to add another store to this account: the form
  /// starts empty and saving creates a new store instead of editing the
  /// current one.
  ///
  /// With no store yet, "Add Store" is simply the first store: it is created
  /// and selected exactly as through Store Information's.
  final bool isNewStore =
      Get.arguments is Map && (Get.arguments as Map)['newStore'] == true && (Constant.userModel?.vendorID ?? '').isNotEmpty;

  @override
  void onInit() {
    // TODO: implement onInit
    getRestaurant();
    super.onInit();
  }

  Rx<UserModel> userModel = UserModel().obs;
  Rx<VendorModel> vendorModel = VendorModel().obs;
  Rx<DeliveryCharge> deliveryChargeModel = DeliveryCharge().obs;
  RxBool isSelfDelivery = false.obs;
  RxList<SectionModel> sectionsList = <SectionModel>[].obs;
  Rx<SectionModel> selectedSectionModel = SectionModel().obs;

  Future<void> getRestaurant() async {
    try {
      await FireStoreUtils.getUserProfile(FireStoreUtils.getCurrentUid()).then((model) {
        if (model != null) {
          userModel.value = model;
        }
      });
      await RegionService.ensureLoaded();
      regionList.value = RegionService.regions;

      await FireStoreUtils.getSection().then((value) async {
        sectionsList.value = value.where((element) => element.serviceTypeFlag == "ecommerce-service" || element.serviceTypeFlag == "delivery-service").toList();
      });

      // `firstWhere` with no `orElse` threw for an account whose section is not
      // in this list (a section the admin removed, or one of another service
      // type). The throw landed in the catch below, so the whole form - photos,
      // zone, categories, region, delivery charges - silently stayed empty.
      final SectionModel? ownSection = sectionsList.where((element) => element.id == userModel.value.sectionId).firstOrNull;
      if (ownSection != null) {
        selectedSectionModel.value = ownSection;
        vendorCategoryList.value = await FireStoreUtils.getVendorCategoryById(selectedSectionModel.value.id.toString());
        if (vendorCategoryList.isEmpty) {
          ShowToastDialog.showToast("No category for this section".tr);
        }

        await FireStoreUtils.getZone(userModel.value.sectionId.toString()).then((value) {
          if (value != null) {
            allZoneList.value = value;
            zoneList.value = value;
          }
        });
      } else {
        ShowToastDialog.showToast("Your section could not be loaded, so categories and zones are unavailable. Please contact the administrator.".tr);
      }

      if (!isNewStore && Constant.userModel?.vendorID != null && Constant.userModel?.vendorID?.isNotEmpty == true) {
        await FireStoreUtils.getVendorById(Constant.userModel!.vendorID.toString()).then((value) {
          if (value != null) {
            vendorModel.value = value;

            restaurantNameController.value.text = vendorModel.value.title.toString();
            restaurantDescriptionController.value.text = vendorModel.value.description.toString();
            mobileNumberController.value.text = vendorModel.value.phonenumber.toString();
            // Through the formatter: `.toString()` on a null location wrote
            // the literal text "null" into the address field (report #17).
            addressController.value.text = formatAddress([vendorModel.value.location]);
            isSelfDelivery.value = vendorModel.value.isSelfDelivery ?? false;

            packagingChargeAmountController.value.text = vendorModel.value.packagingCharge != null ? vendorModel.value.packagingCharge.toString() : '0';

            if (addressController.value.text.isNotEmpty) {
              isAddressEnable.value = true;
            }
            // A store saved without coordinates (panel-created, or saved before
            // the map picker existed) used to throw here on `latitude!`. The
            // throw was swallowed by the catch below, so the rest of the form -
            // photos, zone, categories, region, delivery charges - never loaded
            // and the screen looked half-broken for no visible reason. The
            // location is simply "not picked yet" instead, which the location
            // card already explains and `saveDetails` already guards.
            final double? latitude = vendorModel.value.latitude;
            final double? longitude = vendorModel.value.longitude;
            if (latitude != null && longitude != null) {
              selectedLocation.value = LatLng(latitude, longitude);
            }
            for (var element in vendorModel.value.photos ?? []) {
              images.add(element);
            }
            loadLogo(vendorModel.value);

            for (var element in zoneList) {
              if (element.id == vendorModel.value.zoneId) {
                selectedZone.value = element;
              }
            }

            if (vendorModel.value.categoryID!.isNotEmpty) {
              selectedCategories.value = vendorCategoryList.where((category) => vendorModel.value.categoryID!.contains(category.id)).toList();
            }

            // `filters` is absent on a store the panel created, and `filters!`
            // threw into the catch below - taking the rest of the form load
            // with it.
            vendorModel.value.filters?.toJson().forEach((key, value) {
              if (value.contains("Yes")) {
                selectedService.add(key);
              }
            });
          }
        });
      }

      await _initRegion();

      // settings/DeliveryCharge: the store region's figures when the admin set
      // them (`regions[regionId]`), else the global ones.
      await RegionService.getDeliveryCharge(selectedRegion.value.id).then((value) {
        if (value != null) {
          _applyDeliveryCharge(value);
        }
      });
    } catch (e, s) {
      // Was a bare `print`: the form came up partly filled with nothing to say
      // why. Whatever failed, the vendor is told rather than left guessing.
      log("AddRestaurantController.getRestaurant failed: $e", stackTrace: s);
      ShowToastDialog.showToast("Could not load all of your store details. Please check your connection and reopen this screen.".tr);
    }

    isLoading.value = false;
  }

  /// The selected section has `is_delivery_charge_customization`: products
  /// carry their own delivery charge, so the store's Delivery Charge card is
  /// hidden and its three charges are saved as 0.
  bool get productDeliveryCharges => selectedSectionModel.value.isDeliveryChargeCustomization;

  void _applyDeliveryCharge(DeliveryCharge value) {
    deliveryChargeModel.value = value;
    isEnableDeliverySettings.value = deliveryChargeModel.value.vendorCanModify ?? false;
    if (value.vendorCanModify == true) {
      if (vendorModel.value.deliveryCharge != null) {
        chargePerKmController.value.text = vendorModel.value.deliveryCharge!.deliveryChargesPerKm.toString();
        minDeliveryChargesController.value.text = vendorModel.value.deliveryCharge!.minimumDeliveryCharges.toString();
        minDeliveryChargesWithinKMController.value.text = vendorModel.value.deliveryCharge!.minimumDeliveryChargesWithinKm.toString();
      } else {
        // A store with no charges of its own yet (e.g. one being added) starts
        // from the region's / platform's figures.
        chargePerKmController.value.text = (value.deliveryChargesPerKm ?? 0).toString();
        minDeliveryChargesController.value.text = (value.minimumDeliveryCharges ?? 0).toString();
        minDeliveryChargesWithinKMController.value.text = (value.minimumDeliveryChargesWithinKm ?? 0).toString();
      }
    } else {
      chargePerKmController.value.text = deliveryChargeModel.value.deliveryChargesPerKm.toString();
      minDeliveryChargesController.value.text = deliveryChargeModel.value.minimumDeliveryCharges.toString();
      minDeliveryChargesWithinKMController.value.text = deliveryChargeModel.value.minimumDeliveryChargesWithinKm.toString();
    }
  }

  /// Preselects the store's region: `vendors.regionId`, else its zone's
  /// `regionId` (existing stores saved before regions existed).
  Future<void> _initRegion() async {
    String? regionId = vendorModel.value.regionId;
    final String? zoneId = vendorModel.value.zoneId;
    if ((regionId == null || regionId.isEmpty) && zoneId != null && zoneId.isNotEmpty) {
      regionId = allZoneList.where((zone) => zone.id == zoneId).firstOrNull?.regionId ?? await RegionService.regionIdForZone(zoneId);
    }
    selectedRegion.value = regionList.where((region) => region.id == regionId).firstOrNull ?? RegionModel();
    _filterZones();
  }

  /// True while the form must have a region before a zone can be offered:
  /// regions exist and none is chosen yet. Drives the zone field's hint.
  bool get isZoneBlockedByRegion => regionList.isNotEmpty && selectedRegion.value.id == null;

  /// Zones that serve the selected region (report #16).
  ///
  /// With no regions configured at all, every zone is offered as before. With
  /// regions configured but none chosen, the zone list is empty rather than
  /// "every zone": offering all of them let a zone from another region be
  /// picked before the region was, on create, on edit and on "add another
  /// store" alike.
  void _filterZones() {
    final String? regionId = selectedRegion.value.id;
    if (regionId == null) {
      zoneList.value = regionList.isEmpty ? allZoneList.toList() : <ZoneModel>[];
    } else {
      // A zone may serve several regions (`regionIds`); zones with no region
      // data serve all of them.
      zoneList.value = allZoneList.where((zone) => zone.belongsToRegion(regionId)).toList();
    }
    // Drop a zone selection that doesn't belong to the region.
    if (selectedZone.value.id != null && !zoneList.any((zone) => zone.id == selectedZone.value.id)) {
      selectedZone.value = ZoneModel();
    }
  }

  /// Records a point picked on the map and writes its address into the form.
  ///
  /// Report #2: both pickers used to assign `result.formattedAddress.toString()`
  /// straight into the field, which wrote the text "null" when the picker had
  /// no address for the point (and left the field looking empty / wrong). The
  /// address now goes through the shared formatter, and a point with no address
  /// at all falls back to its coordinates so the field is never blank after a
  /// pick.
  void setPickedLocation(LatLng latLng, {String? address}) {
    selectedLocation.value = latLng;
    final String formatted = formatAddress([address]);
    addressController.value.text = formatted.isNotEmpty ? formatted : formatLatLng(latLng.latitude, latLng.longitude);
    isAddressEnable.value = true;
    update();
  }

  void onRegionChanged(RegionModel region) {
    selectedRegion.value = region;
    _filterZones();
    final DeliveryCharge? charge = RegionService.deliveryChargeForRegion(region.id);
    if (charge != null) {
      _applyDeliveryCharge(charge);
    }
    update();
  }

  Future<void> saveDetails() async {
    if (restaurantNameController.value.text.isEmpty) {
      ShowToastDialog.showToast("Please enter store name".tr);
    } else if (restaurantDescriptionController.value.text.isEmpty) {
      ShowToastDialog.showToast("Please enter Description".tr);
    } else if (mobileNumberController.value.text.isEmpty) {
      ShowToastDialog.showToast("Please enter phone number".tr);
    } else if (addressController.value.text.isEmpty) {
      ShowToastDialog.showToast("Please enter address".tr);
    } else if (selectedLocation.value == null) {
      // Used to throw on `selectedLocation!` a few lines below, which looked
      // like the Save button doing nothing.
      ShowToastDialog.showToast("Please pick the store location on the map".tr);
    } else if (regionList.isNotEmpty && selectedRegion.value.id == null) {
      ShowToastDialog.showToast("Please select region".tr);
    } else if (selectedZone.value.id == null) {
      ShowToastDialog.showToast("Please select zone".tr);
    } else if (selectedRegion.value.id != null && !selectedZone.value.belongsToRegion(selectedRegion.value.id!)) {
      // Last line of defence for report #16: whatever the dropdowns did, a
      // store is never saved into a zone that does not serve its region.
      ShowToastDialog.showToast("The selected zone does not belong to the selected region.".tr);
    } else if (selectedCategories.isEmpty) {
      ShowToastDialog.showToast("Please select category".tr);
    } else {
      if (Constant.isPointInPolygon(selectedLocation.value!, selectedZone.value.area!)) {
        ShowToastDialog.showLoader("Please wait...".tr);
        filter();
        // Bug point 60: in a section whose products carry their own delivery
        // charge the store's card is hidden and its three charges are 0.
        final bool productCharges = productDeliveryCharges;
        DeliveryCharge deliveryChargeModel = DeliveryCharge(
          vendorCanModify: true,
          deliveryChargesPerKm: productCharges ? 0 : num.tryParse(chargePerKmController.value.text) ?? 0,
          minimumDeliveryCharges: productCharges ? 0 : num.tryParse(minDeliveryChargesController.value.text) ?? 0,
          minimumDeliveryChargesWithinKm: productCharges ? 0 : num.tryParse(minDeliveryChargesWithinKMController.value.text) ?? 0,
        );

        if (vendorModel.value.id == null) {
          vendorModel.value = VendorModel();
          vendorModel.value.createdAt = Timestamp.now();
        }
        // A photo that cannot be uploaded stops the save with a message: the
        // loader used to stay up for good. Those already uploaded keep their
        // address, so trying again does not upload them twice.
        try {
          for (int i = 0; i < images.length; i++) {
            if (images[i] is XFile) {
              final String url = await uploadPhoto(images[i] as XFile);
              images.removeAt(i);
              images.insert(i, url);
            }
          }
        } catch (e) {
          log('AddRestaurantController.saveDetails photo upload: $e');
          ShowToastDialog.closeLoader();
          ShowToastDialog.showToast("The photos could not be uploaded. Check your connection and try again.".tr);
          return;
        }
        // Client point 46: a logo just chosen is uploaded beside the photos.
        // If it cannot be, nothing is saved, so the store is never left
        // saying it has a logo that is not there.
        final Object? chosenLogo = logo.value;
        if (chosenLogo is XFile) {
          try {
            logo.value = await uploadLogo(chosenLogo);
          } catch (e) {
            log('AddRestaurantController.saveDetails logo upload: $e');
            ShowToastDialog.closeLoader();
            ShowToastDialog.showToast(StoreLogo.uploadFailed.tr);
            return;
          }
        }

        // The owner stays the owner: an employee saving the store's details
        // never becomes its author (StoreAuthor).
        final bool creatingStore = isNewStore || (Constant.userModel?.vendorID ?? '').isEmpty;
        final String? storeAuthor = vendorModel.value.author;
        vendorModel.value.id = isNewStore ? null : Constant.userModel?.vendorID;
        if (StoreAuthor.writesAuthor(creating: creatingStore, currentAuthor: storeAuthor, signedIn: Constant.userModel)) {
          vendorModel.value.author = Constant.userModel!.id;
          vendorModel.value.authorName = Constant.userModel!.firstName;
          vendorModel.value.authorProfilePic = Constant.userModel!.profilePictureURL;
        }

        vendorModel.value.categoryID = selectedCategories.map((e) => e.id ?? '').toList();
        vendorModel.value.categoryTitle = selectedCategories.map((e) => e.title ?? '').toList();
        vendorModel.value.description = restaurantDescriptionController.value.text;
        vendorModel.value.phonenumber = mobileNumberController.value.text;
        vendorModel.value.filters = Filters.fromJson(filters);
        // Address, latitude/longitude, `coordinates` and `g` all come from the
        // one place pick (report 02#2), so they can never disagree. The
        // `coordinates` GeoPoint used to be written back as loaded, keeping a
        // moved store's old position there.
        vendorModel.value.setPosition(address: addressController.value.text, latitude: selectedLocation.value!.latitude, longitude: selectedLocation.value!.longitude);
        vendorModel.value.photos = images;
        vendorModel.value.logo = StoreLogo.address(logo.value);
        vendorModel.value.sectionId = selectedSectionModel.value.id;
        if (images.isNotEmpty) {
          vendorModel.value.photo = images.first;
        } else {
          vendorModel.value.photo = null;
        }

        vendorModel.value.deliveryCharge = deliveryChargeModel;
        vendorModel.value.title = restaurantNameController.value.text;
        vendorModel.value.zoneId = selectedZone.value.id;
        if (selectedRegion.value.id != null) {
          vendorModel.value.regionId = selectedRegion.value.id;
        }
        vendorModel.value.isSelfDelivery = isSelfDelivery.value;
        vendorModel.value.packagingCharge = packagingChargeAmountController.value.text.isNotEmpty ? packagingChargeAmountController.value.text : '0';

        // The platform plan is per store. The first store takes the plan the
        // account bought before it existed; an additional store starts with no
        // plan and needs its own (the switch to it leads to the plan screen).
        // Editing an existing store keeps its own plan untouched.
        if (!isNewStore &&
            (Constant.userModel?.vendorID ?? '').isEmpty &&
            (selectedSectionModel.value.adminCommision!.isEnabled == true || Constant.isSubscriptionModelApplied == true)) {
          vendorModel.value.subscriptionPlanId = userModel.value.subscriptionPlanId;
          vendorModel.value.subscriptionPlan = userModel.value.subscriptionPlan;
          vendorModel.value.subscriptionExpiryDate = userModel.value.subscriptionExpiryDate;
          vendorModel.value.subscriptionTotalOrders = userModel.value.subscriptionPlan?.orderLimit;
        }

        if (!isNewStore && Constant.userModel!.vendorID!.isNotEmpty) {
          // withLogo: this is the screen where the logo is chosen.
          await FireStoreUtils.updateVendor(vendorModel.value, withLogo: true).then((value) {
            ShowToastDialog.closeLoader();
            ShowToastDialog.showToast("Store details save successfully".tr);
          });
          // Spec F46: the file of a logo replaced or removed goes once the
          // store no longer points at it.
          final String? previous = _savedLogo;
          _savedLogo = vendorModel.value.hasLogo ? vendorModel.value.logo : null;
          if (previous != null && previous != _savedLogo) unawaited(deleteLogo(previous));
        } else {
          vendorModel.value.adminCommission = selectedSectionModel.value.adminCommision!;
          vendorModel.value.workingHours = [
            WorkingHours(
              day: 'Monday',
              timeslot: [Timeslot(from: '00:00', to: '23:59')],
            ),
            WorkingHours(
              day: 'Tuesday',
              timeslot: [Timeslot(from: '00:00', to: '23:59')],
            ),
            WorkingHours(
              day: 'Wednesday',
              timeslot: [Timeslot(from: '00:00', to: '23:59')],
            ),
            WorkingHours(
              day: 'Thursday',
              timeslot: [Timeslot(from: '00:00', to: '23:59')],
            ),
            WorkingHours(
              day: 'Friday',
              timeslot: [Timeslot(from: '00:00', to: '23:59')],
            ),
            WorkingHours(
              day: 'Saturday',
              timeslot: [Timeslot(from: '00:00', to: '23:59')],
            ),
            WorkingHours(
              day: 'Sunday',
              timeslot: [Timeslot(from: '00:00', to: '23:59')],
            ),
          ];
          // The session's product taxes belong to the store being worked on; an
          // additional store must not replace them.
          if (!isNewStore && vendorModel.value.latitude != null && vendorModel.value.longitude != null) {
            await FireStoreUtils.getTaxList(double.parse("${vendorModel.value.latitude}"), double.parse("${vendorModel.value.longitude}"), vendorModel.value.sectionId.toString()).then((value) {
              Constant.taxProductList = value!.where((TaxModel taxModel) => taxModel.scope == "product").toList();
            });
          }
          await FireStoreUtils.firebaseCreateNewVendor(vendorModel.value, selectAsCurrent: !isNewStore).then((value) {
            // The new store gets this phone's current token (customers send
            // dine-in bookings and chat to the store's token).
            unawaited(NotificationService.syncToken());
            ShowToastDialog.closeLoader();
            ShowToastDialog.showToast("Store details save successfully".tr);
            if (isNewStore) {
              Get.back(result: true);
            }
          });
        }
        // The store's region may have changed: refresh the live currency - but
        // only for the store being worked on, not a newly added one.
        if (!isNewStore) {
          await RegionService.applyStore(vendorModel.value);
        }
      } else {
        ShowToastDialog.showToast("The chosen area is outside the selected zone.".tr);
      }
    }
  }

  Map<String, dynamic> filters = {};

  void filter() {
    if (selectedService.contains('Good for Breakfast')) {
      filters['Good for Breakfast'] = 'Yes';
    } else {
      filters['Good for Breakfast'] = 'No';
    }
    if (selectedService.contains('Good for Lunch')) {
      filters['Good for Lunch'] = 'Yes';
    } else {
      filters['Good for Lunch'] = 'No';
    }

    if (selectedService.contains('Good for Dinner')) {
      filters['Good for Dinner'] = 'Yes';
    } else {
      filters['Good for Dinner'] = 'No';
    }

    if (selectedService.contains('Takes Reservations')) {
      filters['Takes Reservations'] = 'Yes';
    } else {
      filters['Takes Reservations'] = 'No';
    }

    if (selectedService.contains('Vegetarian Friendly')) {
      filters['Vegetarian Friendly'] = 'Yes';
    } else {
      filters['Vegetarian Friendly'] = 'No';
    }

    if (selectedService.contains('Live Music')) {
      filters['Live Music'] = 'Yes';
    } else {
      filters['Live Music'] = 'No';
    }

    if (selectedService.contains('Outdoor Seating')) {
      filters['Outdoor Seating'] = 'Yes';
    } else {
      filters['Outdoor Seating'] = 'No';
    }

    if (selectedService.contains('Free Wi-Fi')) {
      filters['Free Wi-Fi'] = 'Yes';
    } else {
      filters['Free Wi-Fi'] = 'No';
    }
  }

  final ImagePicker _imagePicker = ImagePicker();

  Future pickFile({required ImageSource source}) async {
    try {
      XFile? image = await _imagePicker.pickImage(source: source);
      if (image == null) return;
      images.add(image);
      Get.back();
    } on PlatformException catch (e) {
      ShowToastDialog.showToast("${"Failed to Pick :".tr} \n $e");
    }
  }

  /// Chooses the store's logo from the camera or the gallery (client point
  /// 46). Like a photo it is only shown until the form is saved, which
  /// uploads it.
  Future<void> pickLogo({required ImageSource source}) async {
    try {
      // A logo is shown small: this is plenty, and it loads fast in a list.
      final XFile? image = await _imagePicker.pickImage(source: source, maxWidth: StoreLogo.maxSide, maxHeight: StoreLogo.maxSide);
      if (image == null) return;
      Get.back();
      // Spec F46: a JPG, PNG or WEBP of at most 2 MB, else nothing changes.
      final String? refused = StoreLogo.refusal(image.path, await image.length(), mimeType: image.mimeType);
      if (refused != null) {
        ShowToastDialog.showToast(refused.tr);
        return;
      }
      logo.value = image;
    } on PlatformException catch (e) {
      ShowToastDialog.showToast("${"Failed to Pick :".tr} \n $e");
    }
  }

  /// Puts [store]'s saved logo on the form, as it opens.
  void loadLogo(VendorModel store) => logo.value = _savedLogo = store.hasLogo ? store.logo : null;

  /// The logo the store had when the form opened, or after its last save.
  String? _savedLogo;

  /// Takes the logo off the form; the store loses it with the next save.
  void removeLogo() => logo.value = null;

  /// Uploads a chosen logo and answers its address. Replaceable in tests.
  Future<String> Function(XFile picked) uploadLogo = StoreLogo.upload;

  /// Deletes a logo's file the store no longer uses. Replaceable in tests.
  Future<void> Function(String url) deleteLogo = StoreLogo.deleteFile;

  /// Uploads a chosen photo and answers its address. Replaceable in tests.
  Future<String> Function(XFile picked) uploadPhoto = StoreLogo.uploadPhoto;
}

/// The store's company logo (client point 46): the small rules of the form.
class StoreLogo {
  StoreLogo._();

  /// The longest side a chosen logo is uploaded with, in pixels.
  static const double maxSide = 1024;

  /// Spec F46: a JPG, PNG or WEBP image of at most 2 MB.
  static const int maxBytes = 2 * 1024 * 1024;

  // Texts, as the web panels (spec F46 §3.3).
  static const String title = 'Company logo';
  static const String help = "JPG, PNG or WEBP, at most 2 MB. Shown square on the store's profile.";
  static const String none = 'No logo yet';
  static const String remove = 'Remove the logo';
  static const String wrongType = 'The logo must be a JPG, PNG or WEBP image.';
  static const String tooBig = 'The logo must be 2 MB or less.';
  static const String uploadFailed = 'The logo could not be uploaded. Please try again.';

  /// The kind of picture [path] is ('jpg', 'png' or 'webp'), from its name,
  /// else its [mimeType]; null for any other kind.
  static String? kindOf(String path, {String? mimeType}) {
    final String name = path.split('/').last.toLowerCase();
    final int dot = name.lastIndexOf('.');
    final String ext = dot < 0 ? '' : name.substring(dot + 1);
    if (ext.isNotEmpty) return const {'jpg': 'jpg', 'jpeg': 'jpg', 'png': 'png', 'webp': 'webp'}[ext];
    return const {'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp'}[(mimeType ?? '').toLowerCase()];
  }

  /// Why a picked file cannot be the logo (a translation key), or null.
  static String? refusal(String path, int bytes, {String? mimeType}) {
    if (kindOf(path, mimeType: mimeType) == null) return wrongType;
    if (bytes > maxBytes) return tooBig;
    return null;
  }

  static const Map<String, String> _contentTypes = {'jpg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp'};

  /// The saved address the form holds, or null when it holds none (or a
  /// picture that is not uploaded yet).
  static String? address(Object? held) {
    if (held is! String) return null;
    final String url = held.trim();
    return url.isEmpty ? null : url;
  }

  /// How long an upload may take before the form says it failed. Left to
  /// itself, Firebase keeps trying for ten minutes with no connection.
  static const Duration uploadLimit = Duration(minutes: 2);

  /// The name a chosen logo is stored under, as the web panels name it (spec
  /// F46): `store_logo_{ms}_{rand}.{jpg|png|webp}`. The moment ([at]) and a
  /// random part keep two logos from ever sharing one file, and the prefix
  /// keeps a logo from ever replacing a store photo.
  static String fileName(String path, {DateTime? at, String? mimeType, Random? random}) {
    final int ms = (at ?? DateTime.now()).millisecondsSinceEpoch;
    final String rand = (random ?? Random.secure()).nextInt(1 << 32).toRadixString(36).padLeft(7, '0');
    return 'store_logo_${ms}_$rand.${kindOf(path, mimeType: mimeType) ?? 'jpg'}';
  }

  /// The name a chosen store photo is stored under: its own file name, after
  /// the moment it is uploaded ([at]), for the same reason as [fileName].
  static String photoName(String path, {DateTime? at}) {
    final String name = path.split('/').last.trim();
    return '${(at ?? DateTime.now()).microsecondsSinceEpoch}_${name.isEmpty ? 'image' : name}';
  }

  /// Uploads [picked], a logo, beside the owner's store photos and answers
  /// its address. After [uploadLimit] it fails (a `TimeoutException`) and the
  /// upload is stopped, so nothing goes on behind the form's message.
  static Future<String> upload(XFile picked) {
    final String name = fileName(picked.path, mimeType: picked.mimeType);
    final String kind = name.substring(name.lastIndexOf('.') + 1);
    // Spec F46: `images/store_logo_{ms}_{rand}.{ext}`, as the web panels.
    return _upload(picked, name, folder: 'images', contentType: _contentTypes[kind]);
  }

  /// Deletes the file of a logo this app or the web panels uploaded; any
  /// other address is left alone, and a failure only logs.
  static Future<void> deleteFile(String url) async {
    try {
      final Reference place = FirebaseStorage.instance.refFromURL(url);
      if (!isLogoFile(place.name)) return;
      await place.delete();
    } catch (e) {
      log('StoreLogo.deleteFile: $e');
    }
  }

  /// A stored file name that is a store logo's (never a store photo's).
  static bool isLogoFile(String name) => name.startsWith('store_logo_') || name.startsWith('logo_');

  /// Uploads [picked], a store photo, as [upload] does a logo.
  static Future<String> uploadPhoto(XFile picked) => _upload(picked, photoName(picked.path));

  static Future<String> _upload(XFile picked, String name, {String? folder, String? contentType}) async {
    final Reference place = FirebaseStorage.instance.ref().child('${folder ?? 'profileImage/${FireStoreUtils.getCurrentUid()}'}/$name');
    final UploadTask task = place.putFile(File(picked.path), contentType == null ? null : SettableMetadata(contentType: contentType));
    try {
      await task.timeout(uploadLimit);
    } on TimeoutException {
      unawaited(task.cancel().then<void>((_) {}, onError: (Object _) {}));
      rethrow;
    }
    return place.getDownloadURL();
  }
}
