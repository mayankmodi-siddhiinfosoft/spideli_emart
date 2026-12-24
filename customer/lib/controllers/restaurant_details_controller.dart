import 'dart:async';
import 'dart:developer';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/cart_product_model.dart';
import 'package:customer/models/coupon_model.dart';
import 'package:customer/models/favourite_item_model.dart';
import 'package:customer/models/favourite_model.dart';
import 'package:customer/models/product_model.dart';
import 'package:customer/models/vendor_category_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/utils/search_text.dart';
import '../models/attributes_model.dart';
import '../utils/product_paging.dart';
import '../utils/wholesale_pricing.dart';
import 'food_home_controller.dart';
import 'home_e_commerce_controller.dart';
import '../service/account_marks.dart';
import '../service/cart_provider.dart';
import '../utils/account_status.dart';
import '../service/fire_store_utils.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

class RestaurantDetailsController extends GetxController {
  Rx<TextEditingController> searchEditingController = TextEditingController().obs;

  RxBool isLoading = true.obs;
  Rx<PageController> pageController = PageController().obs;
  RxInt currentPage = 0.obs;

  RxBool isVag = false.obs;
  RxBool isNonVag = false.obs;
  RxBool isMenuOpen = false.obs;

  RxList<FavouriteModel> favouriteList = <FavouriteModel>[].obs;
  RxList<FavouriteItemModel> favouriteItemList = <FavouriteItemModel>[].obs;
  RxList<ProductModel> allProductList = <ProductModel>[].obs;
  RxList<ProductModel> productList = <ProductModel>[].obs;
  RxList<VendorCategoryModel> vendorCategoryList = <VendorCategoryModel>[].obs;

  RxList<CouponModel> couponList = <CouponModel>[].obs;

  @override
  void onInit() {
    // TODO: implement onInit
    getArgument();

    super.onInit();
  }

  void animateSlider() {
    if (vendorModel.value.photos != null && vendorModel.value.photos!.isNotEmpty) {
      Timer.periodic(const Duration(seconds: 2), (Timer timer) {
        if (currentPage < vendorModel.value.photos!.length - 1) {
          currentPage++;
        } else {
          currentPage.value = 0;
        }

        if (pageController.value.hasClients) {
          pageController.value.animateToPage(currentPage.value, duration: const Duration(milliseconds: 300), curve: Curves.easeIn);
        }
      });
    }
  }

  Rx<VendorModel> vendorModel = VendorModel().obs;

  final CartProvider cartProvider = CartProvider();

  Future<void> getArgument() async {
    cartProvider.cartStream.listen((event) async {
      cartItem.clear();
      cartItem.addAll(event);
    });
    dynamic argumentData = Get.arguments;
    if (argumentData != null) {
      vendorModel.value = argumentData['vendorModel'];
    }
    final String? productId = argumentData is Map ? argumentData['productId']?.toString() : null;
    // The shop is priced from its own `vendors` document (commission, plan,
    // currency), not from the copy the listing that opened it handed over.
    final String storeId = vendorModel.value.id ?? '';
    if (storeId.isNotEmpty) {
      final VendorModel? store = await FireStoreUtils.getVendorById(storeId);
      if (store != null) vendorModel.value = store;
      storeFound.value = store != null;
    }
    if (productId != null && productId.isNotEmpty) {
      await _openProduct(productId);
    } else {
      animateSlider();
    }
    statusCheck();
    unawaited(_readStoreMark());

    // One product opened from search (spec F48): its store's list is not read.
    if (productId == null || productId.isEmpty) await getProduct();

    isLoading.value = false;
    await getFavouriteList();

    update();
  }

  /// False when the store's `vendors` document is gone.
  final RxBool storeFound = true.obs;

  /// The product opened from search (spec F48, [SearchProductScreen]): read
  /// again from `vendor_products/{id}`, null when it is gone or unpublished.
  final Rx<ProductModel?> openedProduct = Rx<ProductModel?>(null);

  Future<void> _openProduct(String productId) async {
    final ProductModel? product = await FireStoreUtils.getProductById(productId);
    if (product == null || product.publish == false || product.vendorID != vendorModel.value.id) return;
    openedProduct.value = product;
    // Its details open at once, as after "Info" on the store's card.
    expandedProductId.value = productId;
    unawaited(loadBrand(product.brandId));
  }

  /// Brand titles by id, read one at a time when a product's info panel is
  /// first opened - not the whole brand list up front.
  final RxMap<String, String> brandTitles = <String, String>{}.obs;
  final Set<String> _brandsRequested = <String>{};

  Future<void> loadBrand(String? brandId) async {
    if (brandId == null || brandId.isEmpty || !_brandsRequested.add(brandId)) return;
    brandTitles[brandId] = await FireStoreUtils.getBrandTitle(brandId);
  }

  // ---------------- Product paging ----------------

  /// The store's products, paged in ([getProduct] starts it over).
  StoreProductPager? _pager;

  /// False once the store's last product (or its plan's limit) is loaded.
  RxBool hasMoreProducts = true.obs;

  RxBool isLoadingMore = false.obs;

  /// Categories already read, so each is read once, not once per product.
  final Set<String> _categoryIds = <String>{};

  /// Starts the store's product list over, from its first page.
  Future<void> getProduct() async {
    orderType.value = OrderTypeMode.current;
    final String storeId = vendorModel.value.id.toString();
    _pager = StoreProductPager(read: (after) => FireStoreUtils.getProductPageByVendorId(storeId, after: after), limit: storeItemLimit(vendorModel.value));
    storeProducts = <ProductModel>[];
    hasMoreProducts.value = true;
    _categoryIds.clear();
    vendorCategoryList.clear();
    await loadMoreProducts();
  }

  /// The next page of the store's products ([ProductPage.size] documents),
  /// when the customer scrolls near the end. Pages keep coming while the
  /// filters leave too few to scroll, and to the end while a search is typed:
  /// a search must cover products not paged in yet.
  Future<void> loadMoreProducts() async {
    final StoreProductPager? pager = _pager;
    if (pager == null || isLoadingMore.value || !pager.hasMore) return;
    isLoadingMore.value = true;
    try {
      int shownBefore;
      do {
        shownBefore = productList.length;
        final List<ProductModel> added = await pager.next();
        storeProducts = pager.loaded;
        hasMoreProducts.value = pager.hasMore;
        await _loadCategoriesFor(added);
        applyOrderTypeFilter();
      } while (StoreProductPager.keepLoading(
        hasMore: pager.hasMore,
        searching: searchEditingController.value.text.trim().isNotEmpty,
        shown: productList.length,
        shownBefore: shownBefore,
      ));
    } finally {
      isLoadingMore.value = false;
    }
  }

  /// The categories of [products] not read yet, read together.
  Future<void> _loadCategoriesFor(List<ProductModel> products) async {
    final List<String> ids = products.map((p) => p.categoryID ?? '').where((id) => id.isNotEmpty && _categoryIds.add(id)).toList();
    if (ids.isEmpty) return;
    final List<VendorCategoryModel?> categories = await Future.wait(ids.map(FireStoreUtils.getVendorCategoryById));
    vendorCategoryList.addAll(categories.whereType<VendorCategoryModel>());
  }

  /// Categories collapsed on the menu (all open at first).
  final RxSet<String> collapsedCategoryIds = <String>{}.obs;

  void toggleCategory(String? id) {
    if (id == null) return;
    if (!collapsedCategoryIds.remove(id)) collapsedCategoryIds.add(id);
  }

  void searchProduct(String name) {
    if (name.isEmpty) {
      productList.clear();
      productList.addAll(allProductList);
    } else {
      isVag.value = false;
      isNonVag.value = false;
      // F87: case and accents ignored.
      productList.value = allProductList.where((p0) => SearchText.contains(p0.name, name)).toList();
      // The rest of the catalogue, so the search reaches products not paged in yet.
      if (hasMoreProducts.value) loadMoreProducts();
    }
    update();
  }

  void filterRecord() {
    if (isVag.value == true && isNonVag.value == true) {
      productList.value = allProductList.where((p0) => p0.nonveg == true || p0.nonveg == false).toList();
    } else if (isVag.value == true && isNonVag.value == false) {
      productList.value = allProductList.where((p0) => p0.nonveg == false).toList();
    } else if (isVag.value == false && isNonVag.value == true) {
      productList.value = allProductList.where((p0) => p0.nonveg == true).toList();
    } else if (isVag.value == false && isNonVag.value == false) {
      productList.value = allProductList.where((p0) => p0.nonveg == true || p0.nonveg == false).toList();
    }
  }

  Future<List<ProductModel>> getProductByCategory(VendorCategoryModel vendorCategoryModel) async {
    return productList.where((p0) => p0.categoryID == vendorCategoryModel.id).toList();
  }

  Future<void> getFavouriteList() async {
    if (Constant.userModel != null) {
      await FireStoreUtils.getFavouriteRestaurant().then((value) {
        favouriteList.value = value;
      });

      await FireStoreUtils.getFavouriteItem().then((value) {
        favouriteItemList.value = value;
      });

      await FireStoreUtils.getOfferByVendorId(vendorModel.value.id.toString()).then((value) {
        couponList.value = value;
      });
    }
    await getAttributeData();
    update();
  }

  RxBool isOpen = false.obs;

  /// The store's badge (F33): black when its owner deleted the account,
  /// which also keeps it closed and hides its favourite button.
  final Rx<AccountMark> storeMark = AccountMark.none.obs;

  Future<void> _readStoreMark() async {
    final AccountMark mark = await AccountMarks.store(vendorModel.value);
    if (isClosed) return;
    storeMark.value = mark;
    if (mark.isDeleted) isOpen.value = false;
  }

  void statusCheck() {
    // Its owner deleted their account (spec F30, F33): it takes no order any more.
    if (vendorModel.value.ownerDeleted || storeMark.value.isDeleted) return;
    final now = DateTime.now();
    var day = DateFormat('EEEE', 'en_US').format(now);
    var date = DateFormat('dd-MM-yyyy', 'en_US').format(now);
    for (var element in vendorModel.value.workingHours ?? []) {
      if (day == element.day.toString()) {
        if (element.timeslot!.isNotEmpty) {
          for (var element in element.timeslot!) {
            var start = DateFormat("dd-MM-yyyy HH:mm", 'en_US').parse("$date ${element.from}");
            var end = DateFormat("dd-MM-yyyy HH:mm", 'en_US').parse("$date ${element.to}");
            if (isCurrentDateInRange(start, end)) {
              isOpen.value = true;
            }
          }
        }
      }
    }
  }

  String getBrandName(String brandId) => brandTitles[brandId] ?? '';

  bool isCurrentDateInRange(DateTime startDate, DateTime endDate) {
    print(startDate);
    print(endDate);
    final currentDate = DateTime.now();
    print(currentDate);
    return currentDate.isAfter(startDate) && currentDate.isBefore(endDate);
  }

  RxList<AttributesModel> attributesList = <AttributesModel>[].obs;
  RxList selectedVariants = [].obs;
  RxList selectedIndexVariants = [].obs;
  RxList selectedIndexArray = [].obs;

  /// Quantity of each add-on chosen in the product sheet, by title. Each one
  /// is ordered at its OWN quantity, independent of [quantity]; absent = not
  /// chosen.
  RxMap<String, int> addOnQuantities = <String, int>{}.obs;

  RxInt quantity = 1.obs;

  int addOnQuantity(String title) => addOnQuantities[title] ?? 0;

  void setAddOnQuantity(String title, int value) {
    if (value <= 0) {
      addOnQuantities.remove(title);
    } else {
      addOnQuantities[title] = value;
    }
    update();
  }

  /// Opens the sheet on the add-ons of the cart line being edited. A legacy
  /// line (no per-add-on quantities) charged every add-on once per product
  /// unit, so that is the quantity it starts from.
  void prefillAddOns(CartProductModel line) {
    addOnQuantities.clear();
    if (line.addons != null) {
      for (final CartAddon addon in line.addons!) {
        addOnQuantities[addon.name] = addon.quantity;
      }
    } else {
      final int legacyQty = (line.quantity ?? 0) < 1 ? 1 : line.quantity!;
      for (final extra in line.extras ?? const []) {
        addOnQuantities[extra.toString()] = legacyQty;
      }
    }
  }

  /// Unit price of the product's add-on at [index] for this store.
  String addOnUnitPrice(ProductModel productModel, int index) {
    final List<dynamic> prices = productModel.addOnsPrice ?? const [];
    return Constant.addOnCommissionPrice(vendorModel.value, index < prices.length ? prices[index].toString() : '0');
  }

  /// The add-ons chosen in the sheet, each with its own quantity and unit
  /// price, in the product's order.
  List<CartAddon> selectedAddonLines(ProductModel productModel) {
    final List<CartAddon> lines = <CartAddon>[];
    final List<dynamic> titles = productModel.addOnsTitle ?? const [];
    for (int i = 0; i < titles.length; i++) {
      final String title = titles[i].toString();
      final int qty = addOnQuantity(title);
      if (qty > 0) lines.add(CartAddon(name: title, price: addOnUnitPrice(productModel, i), quantity: qty));
    }
    return lines;
  }

  String calculatePrice(ProductModel productModel) {
    String mainPrice = "0";
    String variantPrice = "0";
    String adOnsPrice = "0";

    if (productModel.itemAttribute != null) {
      if (productModel.itemAttribute!.variants!.where((element) => element.variantSku == selectedVariants.join('-')).isNotEmpty) {
        variantPrice = Constant.productCommissionPrice(
          vendorModel.value,
          productModel.itemAttribute!.variants!.where((element) => element.variantSku == selectedVariants.join('-')).first.variantPrice ?? '0',
        );
      }
    } else {
      String price = Constant.productCommissionPrice(vendorModel.value, productModel.price.toString());
      String disPrice = double.parse(productModel.disPrice.toString()) <= 0 ? "0" : Constant.productCommissionPrice(vendorModel.value, productModel.disPrice.toString());
      if (double.parse(disPrice) <= 0) {
        variantPrice = price;
      } else {
        variantPrice = disPrice;
      }
    }

    // Each add-on at its own quantity - not multiplied by the product's.
    adOnsPrice = selectedAddonLines(productModel).fold(0.0, (sum, e) => sum + e.subtotal).toString();
    // Wholesale tier for the chosen quantity when it is cheaper (spec 8.2).
    final double unit = LinePrice.resolve(
      retail: WholesalePricing.retailPrice(productModel, vendorModel.value, variantId: selectedVariantId(productModel)),
      tiers: WholesalePricing.customerTiers(productModel, vendorModel.value, variantId: selectedVariantId(productModel)),
      quantity: quantity.value,
    ).unit;
    if (productModel.itemAttribute == null || double.parse(variantPrice) > 0) variantPrice = unit.toString();
    mainPrice = ((double.parse(variantPrice.toString()) * double.parse(quantity.value.toString())) + double.parse(adOnsPrice.toString())).toString();
    return mainPrice;
  }

  /// Variant id of the options currently selected in the product sheet.
  String? selectedVariantId(ProductModel productModel) {
    final variant = productModel.itemAttribute?.variants?.firstWhereOrNull((element) => element.variantSku == selectedVariants.join('-'));
    return variant?.variantId;
  }

  // ---------------- Delivery / TakeAway filter (spec 7.3) ----------------

  /// The store's published products paged in so far (before the order-type
  /// filter).
  List<ProductModel> storeProducts = <ProductModel>[];

  /// The order type this store page is filtered by (the app-wide mode).
  RxString orderType = OrderTypeMode.current.obs;

  /// Product whose details dropdown is open on its card ("" = none).
  RxString expandedProductId = ''.obs;

  void setOrderType(String value) {
    final String type = OrderTypeMode.normalise(value);
    if (orderType.value == type) return;
    orderType.value = type;
    OrderTypeMode.set(type);
    // Keep the section home's toggle in step (same app-wide mode).
    if (Get.isRegistered<FoodHomeController>()) Get.find<FoodHomeController>().selectedOrderTypeValue.value = type;
    if (Get.isRegistered<HomeECommerceController>()) Get.find<HomeECommerceController>().selectedOrderTypeValue.value = type;
    applyOrderTypeFilter();
  }

  void applyOrderTypeFilter() {
    allProductList.value = storeProducts.where((p) => p.allowsFoodType(orderType.value)).toList();
    final String search = searchEditingController.value.text;
    if (search.isNotEmpty) {
      searchProduct(search);
    } else {
      filterRecord();
    }
    update();
  }

  Future<void> getAttributeData() async {
    await FireStoreUtils.getAttributes().then((value) {
      if (value != null) {
        attributesList.value = value;
      }
    });
  }

  Future<void> addToCart({required ProductModel productModel, required String price, required String discountPrice, required bool isIncrement, required int quantity, VariantInfo? variantInfo}) async {
    CartProductModel cartProductModel = CartProductModel();
    // A `saleType: wholesale` line is not sold singly: the floor is the ENTRY
    // tier of this line (the selected variant's, when it carries its own).
    // The quantity box is a courtesy - the request is what decides - but zero
    // still removes the line.
    final int floor = WholesalePricing.minOrderQuantityFor(productModel, vendorModel.value, variantId: variantInfo?.variantId);
    if (quantity > 0 && quantity < floor) quantity = floor;

    final List<CartAddon> addons = selectedAddonLines(productModel);

    if (variantInfo != null) {
      cartProductModel.id = "${productModel.id!}~${variantInfo.variantId.toString()}";
      cartProductModel.name = productModel.name!;
      cartProductModel.photo = productModel.photo!;
      cartProductModel.categoryId = productModel.categoryID!;
      cartProductModel.price = price;
      cartProductModel.discountPrice = discountPrice;
      cartProductModel.vendorID = vendorModel.value.id;
      cartProductModel.quantity = quantity;
      cartProductModel.variantInfo = variantInfo;
      cartProductModel.addons = addons;
      cartProductModel.extras = addons.map((e) => e.name).toList();
      cartProductModel.extrasPrice = "0";
      cartProductModel.taxSetting =
          (Constant.taxScope == "order" ? [] : Constant.taxProductList?.where((activeTax) => productModel.taxSetting?.any((productTax) => productTax.id == activeTax.id) ?? false).toList())!;
    } else {
      cartProductModel.id = productModel.id!;
      cartProductModel.name = productModel.name!;
      cartProductModel.photo = productModel.photo!;
      cartProductModel.categoryId = productModel.categoryID!;
      cartProductModel.price = price;
      cartProductModel.discountPrice = discountPrice;
      cartProductModel.vendorID = vendorModel.value.id;
      cartProductModel.quantity = quantity;
      cartProductModel.variantInfo = VariantInfo();
      cartProductModel.addons = addons;
      cartProductModel.extras = addons.map((e) => e.name).toList();
      cartProductModel.extrasPrice = "0";
      cartProductModel.taxSetting =
          (Constant.taxScope == "order" ? [] : Constant.taxProductList?.where((activeTax) => productModel.taxSetting?.any((productTax) => productTax.id == activeTax.id) ?? false).toList())!;
    }

    // Wholesale tiers / sale type / fulfilment, so the cart reprices by quantity.
    cartProductModel.lineMeta = WholesalePricing.metaFor(productModel, vendorModel.value, variantId: variantInfo?.variantId);

    if (isIncrement) {
      await cartProvider.addToCart(Get.context!, cartProductModel, quantity);
    } else {
      await cartProvider.removeFromCart(cartProductModel, quantity);
    }
    log("===> new ${cartItem.length}");
    update();
  }
}
