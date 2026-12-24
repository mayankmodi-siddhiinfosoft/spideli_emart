import 'package:customer/constant/constant.dart';
import 'package:customer/models/product_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/utils/search_text.dart';
import '../service/fire_store_utils.dart';
import 'package:get/get.dart';

class SearchScreenController extends GetxController {
  @override
  void onInit() {
    // TODO: implement onInit
    getArgument();
    super.onInit();
  }

  RxBool isLoading = true.obs;
  RxList<VendorModel> vendorList = <VendorModel>[].obs;
  RxList<VendorModel> vendorSearchList = <VendorModel>[].obs;

  RxList<ProductModel> productList = <ProductModel>[].obs;
  RxList<ProductModel> productSearchList = <ProductModel>[].obs;

  Future<void> getArgument() async {
    dynamic argumentData = Get.arguments;
    if (argumentData != null) {
      vendorList.value = argumentData['vendorList'];
      productList.clear();
    }
    isLoading.value = false;

    for (var element in vendorList) {
      await FireStoreUtils.getProductByVendorId(element.id.toString()).then((value) {
        if ((Constant.isSubscriptionModelApplied == true || element.adminCommission?.isEnabled == true) && element.subscriptionPlan != null) {
          if (element.subscriptionPlan?.itemLimit == '-1') {
            productList.addAll(value);
          } else {
            int selectedProduct = value.length < int.parse(element.subscriptionPlan?.itemLimit ?? '0') ? (value.isEmpty ? 0 : (value.length)) : int.parse(element.subscriptionPlan?.itemLimit ?? '0');
            productList.addAll(value.sublist(0, selectedProduct));
          }
        } else {
          productList.addAll(value);
        }
      });
    }
  }

  void onSearchTextChanged(String text) {
    if (text.isEmpty) {
      return;
    }
    final found = results(text, vendorList, productList);
    vendorSearchList.assignAll(found.stores);
    productSearchList.assignAll(found.products);
  }

  /// Spec F48: the products whose name holds [text], and the stores whose
  /// name holds it followed by every store selling one of those products,
  /// each listed once.
  static ({List<VendorModel> stores, List<ProductModel> products}) results(String text, List<VendorModel> vendors, List<ProductModel> products) {
    // F87: case and accents ignored ("buche" finds "Bûche"), as on the website.
    final String query = SearchText.fold(text);
    if (query.isEmpty) return (stores: <VendorModel>[], products: <ProductModel>[]);
    final List<ProductModel> found = [for (final p in products) if (SearchText.fold(p.name).contains(query)) p];
    final Map<String?, VendorModel> byId = {for (final v in vendors) v.id: v};
    final Set<String?> listed = {};
    final List<VendorModel> stores = [
      for (final v in vendors)
        if (SearchText.fold(v.title).contains(query) && listed.add(v.id)) v,
      for (final p in found)
        if (byId[p.vendorID] != null && listed.add(p.vendorID)) byId[p.vendorID]!,
    ];
    return (stores: stores, products: found);
  }

  /// Spec F48: a product found opens its own page, unless its store is not
  /// in the list or its owner deleted the account (shown greyed, not opened).
  bool canOpen(ProductModel product) => openable(product, vendorList);

  static bool openable(ProductModel product, List<VendorModel> vendors) {
    final VendorModel? store = vendors.firstWhereOrNull((v) => v.id == product.vendorID);
    return (product.id ?? '').isNotEmpty && store != null && !store.ownerDeleted;
  }

  @override
  void dispose() {
    vendorSearchList.clear();
    productSearchList.clear();
    super.dispose();
  }
}
