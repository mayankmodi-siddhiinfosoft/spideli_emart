import 'package:customer/controllers/restaurant_details_controller.dart';
import 'package:customer/models/product_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/screen_ui/multi_vendor_service/cart_screen/cart_screen.dart';
import 'package:customer/screen_ui/multi_vendor_service/restaurant_details_screen/restaurant_details_screen.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/widget/verified_badge.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spec F48: a product found by search opens on its own page, not its
/// store's. Its store is read from the product's `vendorID` by the store
/// page's own controller (in its product mode), so the card, the options
/// sheet and Add to cart follow the same rules as on the store: commission
/// and currency, closed store, deleted owner, one-store or multi-store cart.
/// Back returns to the results, which keep their text and scroll position.
class SearchProductScreen extends StatelessWidget {
  final ProductModel product;

  const SearchProductScreen({super.key, required this.product});

  /// Each opened product has its own controller, removed when the page closes.
  static String tagFor(String productId) => 'search-product:$productId';

  /// Opens [product]'s page, built from its own id and its own store.
  static Future<dynamic>? open(ProductModel product) => Get.to(
        () => SearchProductScreen(product: product),
        arguments: {'vendorModel': VendorModel(id: product.vendorID), 'productId': product.id},
        preventDuplicates: false,
      );

  @override
  Widget build(BuildContext context) {
    return GetX<RestaurantDetailsController>(
      init: RestaurantDetailsController(),
      tag: tagFor(product.id ?? ''),
      builder: (controller) {
        final c = context.dsColors;
        final t = context.dsText;
        // Read here so the card is rebuilt when they settle.
        final bool isLoading = controller.isLoading.value;
        final ProductModel? opened = controller.openedProduct.value;
        final VendorModel store = controller.vendorModel.value;
        final bool isOpen = controller.isOpen.value;
        final bool ownerDeleted = store.ownerDeleted || controller.storeMark.value.isDeleted;
        final int cartCount = cartItem.length;
        final bool available = opened != null && controller.storeFound.value && !ownerDeleted;

        return DsScaffold(
          maxContentWidth: DsLayout.contentMax,
          appBar: DsAppBar(title: (opened ?? product).name ?? ''),
          bottomBar: cartCount == 0 || !available
              ? null
              : DsStickyBar(
                  child: DsButton(
                    label: '${'View Cart'.tr} · $cartCount ${"items".tr}',
                    trailingIcon: Icons.arrow_forward_rounded,
                    onPressed: () => Get.to(const CartScreen()),
                  ),
                ),
          body: isLoading
              ? const DsSkeletonList(itemCount: 2)
              : !available
              ? DsEmptyState(icon: Icons.remove_shopping_cart_outlined, title: "This product is no longer available.".tr)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.lg, DsSpace.lg, DsSpace.xxl),
                  children: [
                    StoreProductCard(controller: controller, product: opened),
                    // Spec F48 §3.5: the way to the rest of the store.
                    DsCard.outlined(
                      semanticLabel: "Visit the store".tr,
                      padding: const EdgeInsets.all(DsSpace.md),
                      onTap: () => Get.to(const RestaurantDetailsScreen(), arguments: {'vendorModel': store}),
                      child: Row(
                        children: [
                          DsImage(url: store.photo.toString(), width: 48, height: 48, radius: DsRadius.md, errorIcon: Icons.storefront_outlined),
                          const DsGap(DsSpace.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text("Visit the store".tr, style: t.labelSm.withColor(c.brandStrong)),
                                StoreAccountName(vendor: store, child: Text(store.title ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSm)),
                              ],
                            ),
                          ),
                          DsStatusChip(label: isOpen ? "Open".tr : "Closed".tr, tone: isOpen ? DsTone.success : DsTone.danger),
                          const DsGap(DsSpace.xs),
                          Icon(Icons.chevron_right_rounded, color: c.textMuted),
                        ],
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}
