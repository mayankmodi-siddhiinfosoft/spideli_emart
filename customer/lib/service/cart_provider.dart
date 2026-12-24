import 'dart:async';
import 'dart:developer';
import 'package:customer/constant/constant.dart';
import 'package:customer/models/cart_product_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/service/database_helper.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/multi_store_cart.dart';
import 'package:customer/themes/custom_dialog_box.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:customer/utils/section_words.dart';

class CartProvider with ChangeNotifier {
  final _cartStreamController = StreamController<List<CartProductModel>>.broadcast();
  List<CartProductModel> _cartItems = [];

  Stream<List<CartProductModel>> get cartStream => _cartStreamController.stream;

  CartProvider() {
    _initCart();
  }

  Future<void> _initCart() async {
    _cartItems = await DatabaseHelper.instance.fetchCartProducts();
    _cartStreamController.sink.add(_cartItems);
  }

  /// Re-reads the cart for this provider's listeners: each screen has its own
  /// provider, so a change made on another screen reaches them only this way.
  Future<void> reload() => _initCart();

  Future<void> addToCart(BuildContext context, CartProductModel product, int quantity) async {
    _cartItems = await DatabaseHelper.instance.fetchCartProducts();
    if ((_cartItems.where((item) => item.id == product.id)).isNotEmpty) {
      var index = _cartItems.indexWhere((item) => item.id == product.id);
      _cartItems[index].quantity = quantity;
      // Fresher product data (wholesale tiers, fulfilment) when re-added from the store page.
      if (product.lineMeta != null) _cartItems[index].lineMeta = product.lineMeta;
      // The add-ons as last chosen, each at its own quantity - the product's
      // quantity above does not change them.
      _cartItems[index].extras = product.extras ?? [];
      _cartItems[index].extrasPrice = product.extrasPrice ?? "0";
      _cartItems[index].addons = product.addons;
      await DatabaseHelper.instance.updateCartProduct(_cartItems[index]);
    } else {
      // Client point 115: another store of the same service joins the cart,
      // up to the admin's limit (MultiStoreCart).
      final MultiStoreAdd fit = await _fit(product);
      if (fit == MultiStoreAdd.sameStore || fit == MultiStoreAdd.newStore) {
        product.quantity = quantity;
        _cartItems.add(product);
        cartItem.add(product);
        await DatabaseHelper.instance.insertCartProduct(product);
        log("===> insert");
      } else {
        if (!context.mounted) return;
        showDialog(
          context: context,
          builder: (BuildContext context) {
            return CustomDialogBox(
              title: "Alert".tr,
              descriptions: _replaceMessage(fit),
              positiveString: "Add".tr,
              negativeString: "Cancel".tr,
              positiveClick: () async {
                cartItem.clear();
                _cartItems.clear();
                DatabaseHelper.instance.deleteAllCartProducts();
                addToCart(context, product, quantity);
                Get.back();
              },
              negativeClick: () {
                Get.back();
              },
              img: null,
            );
          },
        );
      }
    }
    _initCart();
  }

  /// The service of each store met, for the multi-store check.
  static final Map<String, String?> _sectionOfStore = {};

  /// The section of [vendorId]'s store; null when it cannot be read.
  static Future<String?> sectionOfStore(String vendorId) async {
    if (_sectionOfStore.containsKey(vendorId)) return _sectionOfStore[vendorId];
    final VendorModel? store = await FireStoreUtils.getVendorById(vendorId);
    if (store != null) _sectionOfStore[vendorId] = store.sectionId;
    return store?.sectionId;
  }

  /// Where [product] stands against the cart as it is (client point 115).
  Future<MultiStoreAdd> _fit(CartProductModel product) async {
    final List<String> stores = MultiStoreCart.storeIds(_cartItems, (CartProductModel l) => l.vendorID);
    final String vendorId = product.vendorID ?? '';
    if (stores.isEmpty || stores.contains(vendorId)) return MultiStoreAdd.sameStore;
    _limit = (await MultiStoreCartSettings.current()).storeLimit;
    if (_limit <= 1) return MultiStoreAdd.overLimit;
    final List<String?> sections = await Future.wait([sectionOfStore(stores.first), sectionOfStore(vendorId)]);
    return MultiStoreCart.canAdd(cartVendorIds: stores, cartSectionId: sections[0], vendorId: vendorId, sectionId: sections[1], storeLimit: _limit);
  }

  /// The store limit [_fit] last read.
  int _limit = 1;

  String _replaceMessage(MultiStoreAdd fit) {
    if (fit == MultiStoreAdd.overLimit && _limit > 1) {
      return multiStoreFullMessage.trParams({'count': '$_limit'});
    }
    if (fit == MultiStoreAdd.otherService && _limit > 1) {
      return otherServiceMessage.tr;
    }
    return SectionWords.pick(
      "Your cart already contains items from another restaurant. Would you like to replace them with items from this restaurant instead?",
      "Your cart already contains items from another store. Would you like to replace them with items from this store instead?",
    );
  }

  static const String multiStoreFullMessage = "Your cart already has products from @count stores, the most for one order. Would you like to empty it and add this product instead?";
  static const String otherServiceMessage = "Your cart has products from another service. Would you like to replace them with this product instead?";

  Future<void> removeFromCart(CartProductModel product, int quantity) async {
    _cartItems = await DatabaseHelper.instance.fetchCartProducts();
    var index = _cartItems.indexWhere((item) => item.id == product.id);
    if (index >= 0) {
      _cartItems[index].quantity = quantity;
      if (_cartItems[index].quantity == 0) {
        await DatabaseHelper.instance.deleteCartProduct(product.id!);
        _cartItems.removeAt(index);
        cartItem.removeAt(index);
      } else {
        await DatabaseHelper.instance.updateCartProduct(_cartItems[index]);
      }
    }
    _initCart();
  }

  Future<void> clearDatabase() async {
    _cartItems.clear();
    cartItem.clear();
    _cartStreamController.sink.add(_cartItems);
  }
}
