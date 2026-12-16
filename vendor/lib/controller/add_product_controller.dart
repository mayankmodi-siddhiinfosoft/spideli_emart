import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:dropdown_search/dropdown_search.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:vendor/constant/constant.dart';
import 'package:vendor/constant/show_toast_dialog.dart';
import 'package:vendor/models/attributes_model.dart';
import 'package:vendor/models/ai_title_description_model.dart';
import 'package:vendor/models/ai_variant_data_model.dart';
import 'package:vendor/models/brands_model.dart';
import 'package:vendor/models/product_model.dart';
import 'package:vendor/models/tax_model.dart';
import 'package:vendor/models/vendor_category_model.dart';
import 'package:vendor/models/vendor_model.dart';
import 'package:vendor/service/api.dart';
import 'package:http/http.dart' as http;
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/product_delivery_charges.dart';

class AddProductController extends GetxController {
  RxBool isLoading = true.obs;
  Rx<TextEditingController> attributesValueController = TextEditingController().obs;

  Rx<TextEditingController> productTitleController = TextEditingController().obs;
  Rx<TextEditingController> productDescriptionController = TextEditingController().obs;
  Rx<TextEditingController> regularPriceController = TextEditingController().obs;
  Rx<TextEditingController> discountedPriceController = TextEditingController().obs;
  Rx<TextEditingController> productQuantityController = TextEditingController().obs;
  Rx<TextEditingController> caloriesController = TextEditingController().obs;
  Rx<TextEditingController> gramsController = TextEditingController().obs;
  Rx<TextEditingController> proteinController = TextEditingController().obs;
  Rx<TextEditingController> fatsController = TextEditingController().obs;

  // Wholesale pricing: several tiers (min quantity -> unit price).
  RxBool wholesaleEnabled = false.obs;
  RxList<WholesaleTierInput> wholesaleTierInputs = <WholesaleTierInput>[].obs;

  /// Bumped on every tier text change so the live preview rebuilds.
  RxInt wholesaleTierRevision = 0.obs;

  /// "retail" | "wholesale" | "both" (see [ProductModel.saleType]).
  RxString saleType = ProductModel.saleTypeRetail.obs;
  RxBool wholesaleBusinessOnly = false.obs;

  // Fulfilment modes offered for this product (at least one).
  RxBool fulfilDelivery = true.obs;
  // What the form opened with, so an untouched older product isn't saved as
  // explicitly restricted.
  List<String>? _loadedFulfilment;
  bool _loadedFulfilmentExplicit = false;
  // New products are available for both, which is what takeawayOption: false
  // (the old default) meant.
  RxBool fulfilTakeaway = true.obs;

  // Product custom delivery charges (bug point 60). Shown, required and
  // written only while the store's section has
  // is_delivery_charge_customization == true, read fresh in getArgument().
  // One charge per product, so there is always exactly one input row.
  RxBool deliveryChargesEnabled = false.obs;
  RxList<DeliveryChargeTierInput> deliveryChargeInputs = <DeliveryChargeTierInput>[].obs;

  /// The section flag as read: null when the section could not be read, in
  /// which case the stored `delivery_charges` is left untouched.
  bool? _deliveryChargeFlag;

  Rx<ItemAttribute?> itemAttributes = ItemAttribute(attributes: [], variants: []).obs;

  RxList<VendorCategoryModel> vendorCategoryList = <VendorCategoryModel>[].obs;
  Rx<VendorCategoryModel> selectedProductCategory = VendorCategoryModel().obs;

  RxList<BrandsModel> brandsList = <BrandsModel>[].obs;
  Rx<BrandsModel> selectedBrands = BrandsModel().obs;

  RxList<String> digitalProduct = ["Yes", "No"].obs;
  RxString selectedDigital = "No".obs;
  RxString digitalProductFileName = "".obs;

  final myKey1 = GlobalKey<DropdownSearchState<AttributesModel>>();

  Rx<ProductModel> productModel = ProductModel().obs;
  Rx<VendorModel> vendorModel = VendorModel().obs;
  RxList images = <dynamic>[].obs;

  RxList<AttributesModel> attributesList = <AttributesModel>[].obs;
  RxList<AttributesModel> selectedAttributesList = <AttributesModel>[].obs;

  RxList<ProductSpecificationModel> specificationList = <ProductSpecificationModel>[].obs;
  RxList<ProductSpecificationModel> addonsList = <ProductSpecificationModel>[].obs;

  RxString title = "".obs;

  RxBool isPublish = true.obs;
  RxBool isPureVeg = true.obs;
  RxBool isNonVeg = false.obs;

  RxBool takeAway = false.obs;
  RxBool isDiscountedPriceOk = false.obs;

  RxBool isTitleGenerated = false.obs;
  RxBool generateVariationDataGenerated = false.obs;
  RxBool generateIngredientsGenerated = false.obs;
  RxBool generateSpecificationGenerated = false.obs;
  RxBool generateAddOnsGenerated = false.obs;

  RxString aiPhotoFile = "".obs;
  RxList<TaxModel> taxList = <TaxModel>[].obs;

  @override
  void onInit() {
    // TODO: implement onInit
    getArgument();
    priceAndDiscountPriceListen();
    super.onInit();
  }

  void addAttribute(String id) {
    ItemAttribute? itemAttribute = itemAttributes.value;
    List<Attributes>? attributesList = itemAttribute!.attributes;
    attributesList!.add(Attributes(attributeId: id, attributeOptions: []));
    itemAttributes.value = itemAttribute;
    update();
  }

  RxDouble regularPrice = 0.0.obs;
  RxDouble discountPrice = 0.0.obs;

  /// The price the form's preview shows as the customer's: the reduced price
  /// when one is set, else the normal price (a reduced price of 0 is none).
  double get previewPrice => discountPrice.value > 0 ? discountPrice.value : regularPrice.value;

  /// Whether the preview strikes the normal price through: only beside a
  /// reduced price.
  bool get previewStrikesRegular => discountPrice.value > 0;

  void priceAndDiscountPriceListen() {
    regularPriceController.value.addListener(() {
      regularPrice.value = double.parse(regularPriceController.value.text.trim().isEmpty ? '0.0' : regularPriceController.value.text.trim());
      if (discountPrice.value != 0.0 && regularPrice.value < discountPrice.value) {
        ShowToastDialog.showToast("Enter a regular price greater than the discount price.".tr);
      }
    });
    discountedPriceController.value.addListener(() {
      discountPrice.value = double.parse(discountedPriceController.value.text.trim().isEmpty ? '0.0' : discountedPriceController.value.text.trim());

      if (regularPrice.value != 0.0 && discountPrice.value > regularPrice.value) {
        isDiscountedPriceOk.value = true;
        ShowToastDialog.showToast("Enter a discount price less than the regular price.".tr);
      } else {
        isDiscountedPriceOk.value = false;
      }
      update();
    });
  }

  @override
  void dispose() {
    regularPriceController.value.dispose();
    discountedPriceController.value.dispose();
    for (final tier in wholesaleTierInputs) {
      tier.dispose();
    }
    for (final row in deliveryChargeInputs) {
      row.dispose();
    }
    super.dispose();
  }

  Future<void> getArgument() async {
    if (Constant.userModel!.vendorID != null && Constant.userModel!.vendorID!.isNotEmpty) {
      await FireStoreUtils.getVendorById(Constant.userModel!.vendorID.toString()).then((value) {
        if (value != null) {
          vendorModel.value = value;
        }
      });
      taxList.value = Constant.taxProductList ?? [];
      if (taxList.isNotEmpty) {
        for (var tax in taxList) {
          tax.isSelected = false;
        }
      }
    }

    _deliveryChargeFlag = await FireStoreUtils.getSectionDeliveryChargeCustomization(storeSectionId);
    deliveryChargesEnabled.value = _deliveryChargeFlag == true;
    // The single row, empty for a new product (filled below when editing).
    deliveryChargeInputs.assignAll([DeliveryChargeTierInput()]);

    print("======>");
    print(Constant.userModel!.sectionId);
    print(vendorModel.value.categoryID);
    await FireStoreUtils.getVendorCategoryById(Constant.userModel!.sectionId.toString()).then((value) {
      if (vendorModel.value.categoryID!.isNotEmpty) {
        vendorCategoryList.value = value.where((category) => vendorModel.value.categoryID!.contains(category.id)).toList();
      }
    });

    await FireStoreUtils.getAttributes().then((value) {
      if (value != null) {
        attributesList.value = value;
      }
    });

    // Client point 43: only the brands of the store's own section.
    final List<BrandsModel> sectionBrands = await FireStoreUtils.getBrands(storeSectionId);
    brandsList.value = BrandsModel.ofSection(sectionBrands, storeSectionId);

    dynamic argumentData = Get.arguments;
    if (argumentData != null) {
      productModel.value = argumentData['productModel'];

      for (var element in productModel.value.photos!) {
        images.add(element);
      }

      isPublish.value = productModel.value.publish ?? false;
      productTitleController.value.text = productModel.value.name.toString();
      productDescriptionController.value.text = productModel.value.description.toString();
      regularPriceController.value.text = productModel.value.price.toString();
      discountedPriceController.value.text = productModel.value.disPrice.toString();
      productQuantityController.value.text = productModel.value.quantity.toString();

      caloriesController.value.text = productModel.value.calories.toString();
      gramsController.value.text = productModel.value.grams.toString();
      fatsController.value.text = productModel.value.fats.toString();
      proteinController.value.text = productModel.value.proteins.toString();
      isPureVeg.value = productModel.value.veg ?? true;
      isNonVeg.value = productModel.value.nonveg ?? false;
      takeAway.value = productModel.value.takeawayOption ?? false;
      wholesaleEnabled.value = productModel.value.wholesaleEnabled == true;
      wholesaleTierInputs.clear();
      if (wholesaleEnabled.value) {
        for (final tier in productModel.value.sortedWholesaleTiers.take(ProductModel.maxWholesaleTiers)) {
          wholesaleTierInputs.add(_newTierInput(minQty: tier.minQty, price: tier.price));
        }
        if (wholesaleTierInputs.isEmpty) wholesaleTierInputs.add(_newTierInput());
      }
      // A product saved with several tiers before the one-charge rule shows
      // (and on save keeps) its first one.
      final List<DeliveryChargeTier> storedCharges = DeliveryChargeTier.single(productModel.value.deliveryCharges ?? const <DeliveryChargeTier>[]);
      if (storedCharges.isNotEmpty) deliveryChargeInputs.first.fill(storedCharges.first);
      saleType.value = productModel.value.effectiveSaleType;
      wholesaleBusinessOnly.value = productModel.value.wholesaleBusinessOnly == true;
      final fulfilment = productModel.value.effectiveFulfilment;
      fulfilDelivery.value = fulfilment.contains(ProductModel.fulfilmentDelivery);
      fulfilTakeaway.value = fulfilment.contains(ProductModel.fulfilmentTakeaway);
      _loadedFulfilment = [...fulfilment];
      _loadedFulfilmentExplicit = productModel.value.hasExplicitFulfilment;
      if (productModel.value.productSpecification != null) {
        productModel.value.productSpecification!.forEach((key, value) {
          specificationList.add(ProductSpecificationModel(lable: key, value: value));
        });
      }

      itemAttributes.value = productModel.value.itemAttribute ?? ItemAttribute();
      if (productModel.value.isDigitalProduct == true) {
        digitalProductFileName.value = Constant.getFileName(productModel.value.digitalProduct.toString());
        selectedDigital.value = productModel.value.isDigitalProduct == true ? "Yes" : "No";
      }
      if (productModel.value.itemAttribute != null) {
        for (var element in productModel.value.itemAttribute!.attributes!) {
          if (element.attributeId != null && element.attributeId != '') {
            AttributesModel attributesModel = attributesList.firstWhere((product) {
              log("attributesModel :: ${product.id} :: ${element.attributeId}");
              return product.id == element.attributeId;
            });
            selectedAttributesList.add(attributesModel);
          }
        }
      }

      // Each add-on's price is the one at its own position: by title
      // (indexOf), a second add-on with the same title got the first one's
      // price, and it was saved back so. A position without a price (a
      // shorter price list) is still found by title, as before.
      final List<dynamic> addOnsTitle = productModel.value.addOnsTitle!;
      for (int i = 0; i < addOnsTitle.length; i++) {
        final List<dynamic> prices = productModel.value.addOnsPrice!;
        addonsList.add(ProductSpecificationModel(lable: addOnsTitle[i], value: prices[i < prices.length ? i : addOnsTitle.indexOf(addOnsTitle[i])]));
      }

      if (Constant.selectedSection != null && Constant.selectedSection?.serviceTypeFlag == "ecommerce-service") {
        final String brandId = productModel.value.brandId ?? '';
        if (brandId.isNotEmpty) {
          // A brand the product was given before brands followed the section
          // stays on it, and in the list, until the store chooses another.
          // One that no longer exists leaves the product without a brand
          // instead of failing to open it.
          final BrandsModel? kept = sectionBrands.any((b) => b.id == brandId) ? null : await FireStoreUtils.getBrandById(brandId);
          brandsList.value = BrandsModel.ofSection([...sectionBrands, ?kept], storeSectionId, keep: brandId);
          final BrandsModel? current = brandsList.where((b) => b.id == brandId).firstOrNull;
          if (current != null) selectedBrands.value = current;
        }
      }

      for (var element in vendorCategoryList) {
        if (element.id == productModel.value.categoryID) {
          selectedProductCategory.value = element;
        }
      }
    }

    if (productModel.value.taxSetting?.isNotEmpty == true) {
      final selectedTaxIds = productModel.value.taxSetting!.map((e) => e.id).toSet();
      for (var tax in taxList) {
        tax.isSelected = selectedTaxIds.contains(tax.id);
      }
    }

    isLoading.value = false;
  }

  Map<String, dynamic> specification = {};
  File? digitalFile;

  Future<void> saveDetails() async {
    if (selectedProductCategory.value.id == null) {
      ShowToastDialog.showToast("Please Select category".tr);
    } else if (productTitleController.value.text.isEmpty) {
      ShowToastDialog.showToast("Please enter title".tr);
    } else if (productDescriptionController.value.text.isEmpty) {
      ShowToastDialog.showToast("Please enter description".tr);
    } else if (regularPriceController.value.text.isEmpty) {
      ShowToastDialog.showToast("Please enter valid regular price".tr);
    } else if (isDiscountedPriceOk.value == true) {
      ShowToastDialog.showToast("Please enter valid discount price".tr);
    } else if (productQuantityController.value.text.isEmpty) {
      ShowToastDialog.showToast("Please enter product quantity");
    } else if (double.parse(regularPriceController.value.text.toString()) <= 0) {
      ShowToastDialog.showToast("Please enter valid regular price".tr);
    } else if (Constant.selectedSection!.serviceTypeFlag == "ecommerce-service" && selectedDigital.value == "Yes" && digitalFile == null && digitalProductFileName.isEmpty) {
      ShowToastDialog.showToast("Please upload digital product".tr);
    } else if (validateWholesale() case final String wholesaleError) {
      ShowToastDialog.showToast(wholesaleError);
    } else if (validateDeliveryCharges() case final String deliveryChargeError) {
      ShowToastDialog.showToast(deliveryChargeError.tr);
    } else if (!fulfilDelivery.value && !fulfilTakeaway.value) {
      ShowToastDialog.showToast("Select at least one of Delivery or Takeaway".tr);
    } else {
      specification.clear();
      for (var element in specificationList) {
        if (element.value!.isNotEmpty && element.lable!.isNotEmpty) {
          specification.addEntries([MapEntry(element.lable.toString(), element.value)]);
        }
      }

      if (selectedDigital.value == "Yes" && digitalFile != null) {
        String fileName = digitalFile!.path.split('/').last;
        Reference upload = FirebaseStorage.instance.ref().child('/digitalProducts/$fileName');
        UploadTask uploadTask = upload.putFile(digitalFile!);
        uploadTask.whenComplete(() {}).catchError((onError) {
          print((onError as PlatformException).message);
          throw onError;
        });
        var storageRef = (await uploadTask.whenComplete(() {})).ref;
        String downloadUrl = await storageRef.getDownloadURL();
        productModel.value.digitalProduct = downloadUrl;
      }

      ShowToastDialog.showLoader("Please wait...".tr);
      for (int i = 0; i < images.length; i++) {
        if (images[i].runtimeType == XFile) {
          String url = await Constant.uploadUserImageToFireStorage(File(images[i].path), "profileImage/${FireStoreUtils.getCurrentUid()}", File(images[i].path).path.split('/').last);
          images.removeAt(i);
          images.insert(i, url);
        }
      }

      List listAddTitle = [];
      List listAddPrice = [];
      for (var element in addonsList) {
        if (element.value!.isNotEmpty && element.lable!.isNotEmpty) {
          listAddTitle.add(element.lable.toString());
          listAddPrice.add(element.value.toString());
        }
      }

      if (productModel.value.id == null) {
        productModel.value.createdAt = Timestamp.now();
        productModel.value.id = Constant.getUuid();
      } else {
        productModel.value.createdAt = productModel.value.createdAt;
        productModel.value.id = productModel.value.id;
      }
      productModel.value.photo = images.isNotEmpty ? images.first : "";
      productModel.value.photos = images;
      productModel.value.price = regularPriceController.value.text.toString();
      productModel.value.disPrice = discountedPriceController.value.text.toString().isEmpty ? "0" : discountedPriceController.value.text.toString();
      productModel.value.quantity = int.parse(productQuantityController.value.text);
      productModel.value.description = productDescriptionController.value.text;
      productModel.value.calories = int.parse(caloriesController.value.text.isEmpty ? "0" : caloriesController.value.text);
      productModel.value.grams = int.parse(gramsController.value.text.isEmpty ? "0" : gramsController.value.text);
      productModel.value.proteins = int.parse(proteinController.value.text.isEmpty ? "0" : proteinController.value.text);
      productModel.value.fats = int.parse(fatsController.value.text.isEmpty ? "0" : fatsController.value.text);
      productModel.value.name = productTitleController.value.text;
      productModel.value.veg = isPureVeg.value;
      productModel.value.nonveg = isNonVeg.value;
      productModel.value.publish = isPublish.value;
      productModel.value.vendorID = Constant.userModel!.vendorID;
      productModel.value.sectionId = vendorModel.value.sectionId;
      productModel.value.categoryID = selectedProductCategory.value.id.toString();
      productModel.value.itemAttribute =
          ((itemAttributes.value!.attributes == null || itemAttributes.value!.attributes!.isEmpty) && (itemAttributes.value!.variants == null || itemAttributes.value!.variants!.isEmpty))
          ? null
          : itemAttributes.value;
      productModel.value.addOnsTitle = listAddTitle;
      productModel.value.addOnsPrice = listAddPrice;
      // One control. takeawayOption keeps its legacy meaning for customer apps
      // that don't read `fulfilment` yet: true = TakeAway ONLY (hidden in
      // Delivery mode). So it is on exactly when Delivery is not allowed.
      productModel.value.takeawayOption = fulfilTakeaway.value && !fulfilDelivery.value;
      productModel.value.productSpecification = specification;
      productModel.value.brandId = selectedBrands.value.id;
      productModel.value.taxSetting = List.from(selectedTaxes);
      applyWholesaleToProduct();
      applyDeliveryChargesToProduct();

      await FireStoreUtils.updateProduct(productModel.value);
      // One-shot: later saves of this same instance (e.g. the publish switch
      // in the list) must not re-write delivery_charges.
      productModel.value.writeDeliveryCharges = false;
      ShowToastDialog.closeLoader();
      Get.back(result: true);
    }
  }

  /// The store's section: the vendor document's `section_id`, else the
  /// signed-in user's `sectionId`, else the section chosen at login.
  String? get storeSectionId {
    for (final String? id in [vendorModel.value.sectionId, Constant.userModel?.sectionId, Constant.selectedSection?.id]) {
      if (id != null && id.trim().isNotEmpty) return id.trim();
    }
    return null;
  }

  /// The untranslated error key, or null when valid (always valid while the
  /// section flag is off, as the charge is not asked for then).
  String? validateDeliveryCharges() {
    if (!deliveryChargesEnabled.value) return null;
    return ProductDeliveryCharges.validate(deliveryChargeInputs.map((e) => e.values).toList()).error;
  }

  /// Copies the validated charge onto [productModel]. With the section flag
  /// off `delivery_charges` is saved as null; when the flag could not be read
  /// it is left as stored.
  void applyDeliveryChargesToProduct() {
    if (_deliveryChargeFlag == null) {
      productModel.value.writeDeliveryCharges = false;
      return;
    }
    if (_deliveryChargeFlag == false) {
      productModel.value.deliveryCharges = null;
      productModel.value.writeDeliveryCharges = true;
      return;
    }
    final result = ProductDeliveryCharges.validate(deliveryChargeInputs.map((e) => e.values).toList());
    if (result.tiers == null) return;
    productModel.value.deliveryCharges = result.tiers;
    productModel.value.writeDeliveryCharges = true;
  }

  WholesaleTierInput _newTierInput({String minQty = '', String price = ''}) {
    final input = WholesaleTierInput(minQty: minQty, price: price);
    input.minQtyController.addListener(_onTierChanged);
    input.priceController.addListener(_onTierChanged);
    return input;
  }

  void _onTierChanged() => wholesaleTierRevision.value++;

  void addWholesaleTier() {
    if (wholesaleTierInputs.length >= ProductModel.maxWholesaleTiers) {
      ShowToastDialog.showToast("You can add up to 5 wholesale tiers".tr);
      return;
    }
    wholesaleTierInputs.add(_newTierInput());
    _onTierChanged();
  }

  /// Tier 1 is the entry-level offer the legacy wholesalePrice /
  /// wholesaleMinQty pair is written from (STORE spec 3), so it is created the
  /// moment wholesale pricing is switched on and cannot be removed while it
  /// stays on - the switch (or "Retail") is what turns wholesale off.
  bool canRemoveWholesaleTier(int index) => index > 0 || !wholesaleEnabled.value;

  void removeWholesaleTier(int index) {
    if (index < 0 || index >= wholesaleTierInputs.length) return;
    if (!canRemoveWholesaleTier(index)) {
      ShowToastDialog.showToast("The first tier stays while wholesale pricing is on. Turn wholesale pricing off to remove it.".tr);
      return;
    }
    final removed = wholesaleTierInputs.removeAt(index);
    // Dispose after the frame so the removed TextFields are unmounted first.
    WidgetsBinding.instance.addPostFrameCallback((_) => removed.dispose());
    if (wholesaleTierInputs.isEmpty) {
      // No tier left: the product goes back to retail only.
      setSaleType(ProductModel.saleTypeRetail);
    }
    _onTierChanged();
  }

  /// Wholesale switch: on = "both" (or keeps "wholesale"), off = "retail".
  void setWholesaleEnabled(bool value) {
    if (!value) {
      setSaleType(ProductModel.saleTypeRetail);
    } else {
      setSaleType(saleType.value == ProductModel.saleTypeWholesale ? ProductModel.saleTypeWholesale : ProductModel.saleTypeBoth);
    }
  }

  /// Retail turns wholesale off; Wholesale/Both turn it on (tiers required).
  ///
  /// "Business customers only" applies only while there IS a wholesale price to
  /// withhold, so going back to Retail CLEARS it rather than just hiding it
  /// (STORE spec 3) - a `true` must never be stranded on a retail product.
  void setSaleType(String type) {
    saleType.value = type;
    wholesaleEnabled.value = type != ProductModel.saleTypeRetail;
    if (!wholesaleEnabled.value) wholesaleBusinessOnly.value = false;
    if (wholesaleEnabled.value && wholesaleTierInputs.isEmpty) {
      wholesaleTierInputs.add(_newTierInput());
    }
  }

  /// Toggles a fulfilment mode; the last remaining mode can't be switched off.
  void toggleFulfilment(String mode, bool value) {
    final bool isDelivery = mode == ProductModel.fulfilmentDelivery;
    final bool other = isDelivery ? fulfilTakeaway.value : fulfilDelivery.value;
    if (!value && !other) {
      ShowToastDialog.showToast("Select at least one of Delivery or Takeaway".tr);
      return;
    }
    if (isDelivery) {
      fulfilDelivery.value = value;
    } else {
      fulfilTakeaway.value = value;
    }
  }

  /// Non-blank tier rows, sorted by minimum quantity (unparseable rows last).
  List<WholesaleTier> get enteredWholesaleTiers {
    const int unparsed = 0x7fffffff;
    final tiers = wholesaleTierInputs
        .map((e) => WholesaleTier(minQty: e.minQtyController.text.trim(), price: e.priceController.text.trim()))
        .where((t) => t.minQty.isNotEmpty || t.price.isNotEmpty)
        .toList();
    tiers.sort((a, b) => (int.tryParse(a.minQty) ?? unparsed).compareTo(int.tryParse(b.minQty) ?? unparsed));
    return tiers;
  }

  /// Live preview, e.g. "1+ : 1,000 · 10+ : 700 · 50+ : 650". Only complete
  /// rows are shown; the retail step is left out for wholesale-only products.
  String get wholesalePreview {
    final List<String> parts = [];
    if (saleType.value != ProductModel.saleTypeWholesale) {
      final double retail = discountPrice.value > 0 ? discountPrice.value : regularPrice.value;
      if (retail > 0) parts.add("1+ : ${Constant.amountShow(amount: retail.toString())}");
    }
    for (final tier in enteredWholesaleTiers) {
      final int? qty = int.tryParse(tier.minQty);
      final double? price = double.tryParse(tier.price);
      if (qty == null || price == null || price <= 0) continue;
      parts.add("$qty+ : ${Constant.amountShow(amount: tier.price)}");
    }
    return parts.join(' · ');
  }

  /// Returns the first error, or null when valid (always valid when wholesale
  /// pricing is off). Tiers are sorted by min quantity before checking:
  /// price > 0 and below the regular price, minQty an integer >= 2, minQty
  /// strictly increasing and price strictly decreasing as quantity rises.
  ///
  /// A variant's wholesale price is OPTIONAL (STORE spec 3, "A variant shifts
  /// the ladder, it does not replace it"): blank means the product's tiers apply
  /// to that variant unchanged, and a figure is that variant's TIER-ONE price -
  /// the rest of the ladder follows it by the same differences. So the only
  /// rule on a figure that IS given is that it stays below that variant's own
  /// price; it may be any distance from the product's own tier one.
  String? validateWholesale() {
    if (!wholesaleEnabled.value) return null;
    final double retail = double.tryParse(regularPriceController.value.text.trim()) ?? 0;
    final tiers = enteredWholesaleTiers;
    if (tiers.isEmpty) {
      return "Add at least one wholesale price tier".tr;
    }
    if (tiers.length > ProductModel.maxWholesaleTiers) {
      return "You can add up to 5 wholesale tiers".tr;
    }
    for (int i = 0; i < tiers.length; i++) {
      final tier = tiers[i];
      final int? minQty = int.tryParse(tier.minQty);
      if (minQty == null || minQty < 2) {
        return "Wholesale minimum quantity must be a whole number of at least 2".tr;
      }
      final double? wholesale = double.tryParse(tier.price);
      if (wholesale == null || wholesale <= 0) {
        return "${"Please enter a valid wholesale price".tr} (${"from".tr} $minQty)";
      }
      if (wholesale >= retail) {
        return "${"Wholesale price must be lower than the regular price".tr} (${"from".tr} $minQty)";
      }
      if (i > 0) {
        final previous = tiers[i - 1];
        if (minQty <= int.parse(previous.minQty)) {
          return "${"Two wholesale tiers have the same minimum quantity".tr} ($minQty)";
        }
        if (wholesale >= double.parse(previous.price)) {
          return "${"A bigger wholesale tier must have a lower price".tr} (${"from".tr} $minQty)";
        }
      }
    }
    for (final variant in itemAttributes.value?.variants ?? <Variants>[]) {
      final String raw = (variant.variantWholesalePrice ?? '').trim();
      final double variantRetail = double.tryParse((variant.variantPrice ?? '').trim()) ?? 0;
      if (raw.isEmpty) {
        // No figure: the product's own ladder is what this variant is charged,
        // so every tier of it has to be below the variant's price.
        if (variantRetail <= 0) continue;
        for (final tier in tiers) {
          if ((double.tryParse(tier.price) ?? 0) >= variantRetail) {
            return "${"Wholesale tier price must be lower than every variant price".tr} (${variant.variantSku ?? ''}, ${"from".tr} ${tier.minQty})";
          }
        }
        continue;
      }
      final double? variantWholesale = double.tryParse(raw);
      if (variantWholesale == null || variantWholesale <= 0) {
        return "${"Please enter a valid wholesale price for variant".tr} ${variant.variantSku ?? ''}";
      }
      // The one rule on a figure that is given. The deeper tiers shift with it,
      // so they are below it by construction and need no check of their own.
      if (variantWholesale >= variantRetail) {
        return "${"Variant wholesale price must be lower than the variant price".tr} (${variant.variantSku ?? ''})";
      }
    }
    return null;
  }

  /// Copies the wholesale, sale type and fulfilment inputs onto [productModel].
  /// When wholesale is off, tiers become [], the legacy fields "", the
  /// business-only flag false and every variant wholesale price is cleared. The
  /// legacy wholesalePrice / wholesaleMinQty always mirror the first
  /// (lowest-quantity) tier.
  ///
  /// A variant's wholesale price is written back EXACTLY as the store left it -
  /// blank stays blank (never 0, never the product's own price), because blank
  /// means "this variant follows the product's tiers" (STORE spec 3).
  void applyWholesaleToProduct() {
    final bool enabled = wholesaleEnabled.value;
    final List<WholesaleTier> tiers = enabled
        ? enteredWholesaleTiers.map((t) => WholesaleTier(minQty: int.parse(t.minQty).toString(), price: t.price)).toList()
        : <WholesaleTier>[];
    productModel.value.wholesaleEnabled = enabled;
    productModel.value.wholesaleTiers = tiers;
    productModel.value.wholesalePrice = tiers.isNotEmpty ? tiers.first.price : '';
    productModel.value.wholesaleMinQty = tiers.isNotEmpty ? tiers.first.minQty : '';
    productModel.value.saleType = enabled ? saleType.value : ProductModel.saleTypeRetail;
    // Cleared, not just hidden: false is written whenever there is no wholesale
    // price to withhold, so a `true` cannot be stranded on the product.
    productModel.value.wholesaleBusinessOnly = enabled && saleType.value != ProductModel.saleTypeRetail && wholesaleBusinessOnly.value;
    final List<String> chosen = [if (fulfilDelivery.value) ProductModel.fulfilmentDelivery, if (fulfilTakeaway.value) ProductModel.fulfilmentTakeaway];
    final bool unchanged = _loadedFulfilment != null && _loadedFulfilment!.length == chosen.length && _loadedFulfilment!.every(chosen.contains);
    productModel.value.fulfilment = (!_loadedFulfilmentExplicit && unchanged) ? null : chosen;
    for (final variant in productModel.value.itemAttribute?.variants ?? <Variants>[]) {
      variant.variantWholesalePrice = enabled ? (variant.variantWholesalePrice ?? '').trim() : '';
    }
  }

  final ImagePicker _imagePicker = ImagePicker();

  Future pickFile({required ImageSource source}) async {
    try {
      XFile? image = await _imagePicker.pickImage(source: source);
      if (image == null) return;
      images.clear();
      images.add(image);
      Get.back();
    } on PlatformException catch (e) {
      ShowToastDialog.showToast("${"Failed to Pick :".tr} \n $e");
    }
  }

  List<dynamic> getCombination(List<List<dynamic>> listArray) {
    if (listArray.length == 1) {
      return listArray[0];
    } else {
      List<dynamic> result = [];
      var allCasesOfRest = getCombination(listArray.sublist(1));
      for (var i = 0; i < allCasesOfRest.length; i++) {
        for (var j = 0; j < listArray[0].length; j++) {
          result.add(listArray[0][j] + "-" + allCasesOfRest[i]);
        }
      }
      return result;
    }
  }

  Future<void> generateTitleAndDescription() async {
    isTitleGenerated.value = true;
    Map<String, dynamic> bodyParams = {'name': productTitleController.value.text};
    log("✅ API :: HEADER :: ${jsonEncode(API.headers)}");
    log("✅ API :: BODY :: ${jsonEncode(bodyParams)}");
    await API
        .handleApiRequest(
          request: () => http.post(Uri.parse(API.generateTitleAndDescription), headers: API.headers, body: jsonEncode(bodyParams)),
          showLoader: false,
        )
        .then((value) {
          isTitleGenerated.value = false;

          if (value != null) {
            if (value['success'] == "Failed") {
              ShowToastDialog.showToast(value['error']);
            } else {
              AITitleDescriptionModel aiTitleDescriptionModel = AITitleDescriptionModel.fromJson(value);
              productTitleController.value.text = aiTitleDescriptionModel.data!.title ?? "";
              productDescriptionController.value.text = aiTitleDescriptionModel.data!.description ?? "";
            }
          }
        });
  }

  Future<void> generateVariationData() async {
    generateVariationDataGenerated.value = true;

    Map<String, dynamic> bodyParams = {
      'name': productTitleController.value.text,
      'description': productDescriptionController.value.text,
      'categories': vendorCategoryList.map((e) => e.toJson()).toList(),
      'item_attribute': attributesList.map((e) => e.toJson()).toList(),
    };
    log("Body Params :: $bodyParams");
    await API
        .handleApiRequest(
          request: () => http.post(Uri.parse(API.generateVariationData), headers: API.headers, body: jsonEncode(bodyParams)),
          showLoader: false,
        )
        .then((value) {
          generateVariationDataGenerated.value = false;

          if (value != null) {
            if (value['status'] == "failed") {
              ShowToastDialog.showToast(value['message']);
            } else {
              selectedAttributesList.clear();
              AIVariationDataModel aiVariationDataModel = AIVariationDataModel.fromJson(value);
              itemAttributes.value = aiVariationDataModel.data!.itemAttribute ?? ItemAttribute();

              if (aiVariationDataModel.data!.itemAttribute != null) {
                for (var element in aiVariationDataModel.data!.itemAttribute!.attributes!) {
                  AttributesModel attributesModel = attributesList.firstWhere((product) => product.id == element.attributeId);
                  selectedAttributesList.add(attributesModel);

                  update();
                }
              }

              for (var element in vendorCategoryList) {
                if (element.id == aiVariationDataModel.data!.categoryId) {
                  selectedProductCategory.value = element;
                }
              }
              update();
            }
          }
        });
  }

  Future<void> generateIngredients() async {
    generateIngredientsGenerated.value = true;

    Map<String, dynamic> bodyParams = {'name': productTitleController.value.text, 'description': productDescriptionController.value.text};
    log("Body Params :: $bodyParams");
    await API
        .handleApiRequest(
          request: () => http.post(Uri.parse(API.generateIngredients), headers: API.headers, body: jsonEncode(bodyParams)),
          showLoader: false,
        )
        .then((value) {
          generateIngredientsGenerated.value = false;

          if (value != null) {
            if (value['status'] == "failed") {
              ShowToastDialog.showToast(value['message']);
            } else {
              caloriesController.value.text = value['data']['calories'].toString();
              gramsController.value.text = value['data']['grams'].toString();
              proteinController.value.text = value['data']['proteins'].toString();
              fatsController.value.text = value['data']['fats'].toString();
            }
          }
        });
  }

  Future<void> generateSpecification() async {
    generateSpecificationGenerated.value = true;

    Map<String, dynamic> bodyParams = {'name': productTitleController.value.text, 'description': productDescriptionController.value.text};
    log("Body Params :: $bodyParams");
    await API
        .handleApiRequest(
          request: () => http.post(Uri.parse(API.generateSpecification), headers: API.headers, body: jsonEncode(bodyParams)),
          showLoader: false,
        )
        .then((value) {
          generateSpecificationGenerated.value = false;

          if (value != null) {
            if (value['status'] == "failed") {
              ShowToastDialog.showToast(value['message']);
            } else {
              value['data']['product_specification'].forEach((key, value) {
                specificationList.add(ProductSpecificationModel(lable: key, value: value));
              });
            }
          }
        });
  }

  Future<void> generateAddOns() async {
    generateAddOnsGenerated.value = true;

    Map<String, dynamic> bodyParams = {'name': productTitleController.value.text, 'description': productDescriptionController.value.text};
    log("Body Params :: $bodyParams");
    await API
        .handleApiRequest(
          request: () => http.post(Uri.parse(API.generateAddons), headers: API.headers, body: jsonEncode(bodyParams)),
          showLoader: false,
        )
        .then((value) {
          generateAddOnsGenerated.value = false;

          if (value != null) {
            if (value['status'] == "failed") {
              ShowToastDialog.showToast(value['message']);
            } else {
              final List<dynamic>? titles = value['data']['addOnsTitle'];
              final List<dynamic>? prices = value['data']['addOnsPrice'];

              if (titles != null && prices != null) {
                for (int i = 0; i < titles.length; i++) {
                  final title = titles[i].toString();
                  final price = i < prices.length ? prices[i].toString() : '0';
                  addonsList.add(ProductSpecificationModel(lable: title, value: price));
                }
              }
            }
          }
        });
  }

  Future<void> generateAllRecordByImage() async {
    isTitleGenerated.value = true;
    generateVariationDataGenerated.value = true;
    generateIngredientsGenerated.value = true;
    generateSpecificationGenerated.value = true;
    generateAddOnsGenerated.value = true;

    List<http.MultipartFile> files = [];

    final imageFile = http.MultipartFile.fromBytes('image', File(aiPhotoFile.value).readAsBytesSync(), filename: File(aiPhotoFile.value).path.split('/').last);
    files.add(imageFile);

    Map<String, String> fields = {'categories': jsonEncode(vendorCategoryList.map((e) => e.toJson()).toList()), 'item_attribute': jsonEncode(attributesList.map((e) => e.toJson()).toList())};
    final response = await API.handleMultipartRequest(url: API.generateImageData, headers: API.headers, fields: fields, files: files, showLoader: false);

    isTitleGenerated.value = false;
    generateVariationDataGenerated.value = false;
    generateIngredientsGenerated.value = false;
    generateSpecificationGenerated.value = false;
    generateAddOnsGenerated.value = false;

    if (response != null && response['status'] == 'success') {
      productTitleController.value.text = response['data']['title'] ?? "";
      productDescriptionController.value.text = response['data']['description'] ?? "";
      caloriesController.value.text = response['data']['ingredients']['calories'].toString();
      gramsController.value.text = response['data']['ingredients']['grams'].toString();
      proteinController.value.text = response['data']['ingredients']['proteins'].toString();
      fatsController.value.text = response['data']['ingredients']['fats'].toString();

      selectedAttributesList.clear();
      AIVariationData aiVariationDataModel = AIVariationData.fromJson(response['data']['variation']);
      itemAttributes.value = aiVariationDataModel.itemAttribute ?? ItemAttribute();

      if (aiVariationDataModel.itemAttribute != null) {
        for (var element in aiVariationDataModel.itemAttribute!.attributes!) {
          AttributesModel attributesModel = attributesList.firstWhere((product) => product.id == element.attributeId);
          selectedAttributesList.add(attributesModel);

          update();
        }
      }

      for (var element in vendorCategoryList) {
        if (element.id == aiVariationDataModel.categoryId) {
          selectedProductCategory.value = element;
        }
      }
      update();

      final List<dynamic>? titles = response['data']['addons']['addOnsTitle'];
      final List<dynamic>? prices = response['data']['addons']['addOnsPrice'];

      if (titles != null && prices != null) {
        for (int i = 0; i < titles.length; i++) {
          final title = titles[i].toString();
          final price = i < prices.length ? prices[i].toString() : '0';
          addonsList.add(ProductSpecificationModel(lable: title, value: price));
        }
      }

      response['data']['specification']['product_specification'].forEach((key, value) {
        specificationList.add(ProductSpecificationModel(lable: key, value: value));
      });
    } else {
      ShowToastDialog.showToast(response['message'] ?? "Something went wrong, please try again.");
      log("Book Parcel Error: ${response.toString()}");
    }
  }

  void toggleSelection(int index, bool value) {
    taxList[index].isSelected = value;
    taxList.refresh();
  }

  List<TaxModel> get selectedTaxes => taxList.where((e) => e.isSelected).toList();
}

/// Editable row of the wholesale tiers list.
class WholesaleTierInput {
  final TextEditingController minQtyController;
  final TextEditingController priceController;

  WholesaleTierInput({String minQty = '', String price = ''})
      : minQtyController = TextEditingController(text: minQty),
        priceController = TextEditingController(text: price);

  void dispose() {
    minQtyController.dispose();
    priceController.dispose();
  }
}
