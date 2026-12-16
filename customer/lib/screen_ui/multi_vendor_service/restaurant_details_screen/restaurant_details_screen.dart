import 'package:customer/utils/region_service.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/restaurant_details_controller.dart';
import 'package:customer/models/cart_product_model.dart';
import 'package:customer/models/coupon_model.dart';
import 'package:customer/models/favourite_item_model.dart';
import 'package:customer/models/favourite_model.dart';
import 'package:customer/models/product_model.dart';
import 'package:customer/models/vendor_category_model.dart';
import 'package:customer/models/vendor_model.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/widget/quantity_stepper.dart';
import 'package:customer/widget/store_logo_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:get/get.dart';

import '../../../service/fire_store_utils.dart';
import '../../../themes/show_toast_dialog.dart';
import '../../../utils/wholesale_pricing.dart';
import '../../../widget/shop_widgets.dart';
import '../../subscriptions/store_plans_section.dart';
import '../cart_screen/cart_screen.dart';
import '../dine_in_screeen/dine_in_details_screen.dart';
import '../review_list_screen/review_list_screen.dart';
import '../verified_names.dart';
import 'package:customer/utils/section_words.dart';

/// Archetype B — store detail. Full-bleed photo hero with floating controls,
/// an overlapping identity card (name, rating, open/closed, timings), then the
/// Delivery/TakeAway switch, offers, plans and the menu with category
/// accordions. A sticky "View cart" bar appears as soon as the cart has items.
class RestaurantDetailsScreen extends StatelessWidget {
  /// Opened from checkout's "Add more": its cart buttons go back to that
  /// checkout instead of opening a second one, and the page has its own
  /// controller ([checkoutTag]) - a store page further down may show another
  /// store, and would otherwise lend it its controller.
  final bool returnToCart;

  const RestaurantDetailsScreen({super.key, this.returnToCart = false});

  /// Controller tag of a store page opened from checkout.
  static const String checkoutTag = 'checkout';

  /// To the cart: back to the checkout this page was opened from, or a new one.
  void _openCart() {
    if (returnToCart) {
      Get.back();
    } else {
      Get.to(const CartScreen());
    }
  }

  @override
  Widget build(BuildContext context) {
    return GetX(
      init: RestaurantDetailsController(),
      autoRemove: false,
      tag: returnToCart ? checkoutTag : null,
      builder: (controller) {
        final c = context.dsColors;
        final t = context.dsText;
        final isDark = context.dsIsDark;

        // Every observable this screen reacts to is read here, inside the
        // tracked builder (child widgets/builders get plain values).
        final bool isLoading = controller.isLoading.value;
        final VendorModel vendor = controller.vendorModel.value;
        final bool isOpen = controller.isOpen.value;
        final bool isVeg = controller.isVag.value;
        final bool isNonVeg = controller.isNonVag.value;
        final int cartCount = cartItem.length;
        final List<CouponModel> coupons = controller.couponList.toList();
        final List<dynamic>? photos = vendor.photos;
        final double heroHeight = (MediaQuery.sizeOf(context).height * 0.32).clamp(220.0, 360.0);

        return DsScaffold(
          maxContentWidth: null,
          bottomBar: cartCount == 0
              ? null
              : DsStickyBar(
                  child: DsPressable(
                    onTap: _openCart,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: DsSpace.xl, vertical: DsSpace.lg),
                      decoration: BoxDecoration(
                        gradient: DsGradients.brand(context),
                        borderRadius: DsRadius.brLg,
                        boxShadow: DsShadows.glow(context, color: c.brand),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('$cartCount ${"items".tr}', style: t.bodyStrong.withColor(c.onBrand)),
                          Row(
                            children: [
                              Text('View Cart'.tr, style: t.label.withColor(c.onBrand)),
                              const DsGap(DsSpace.xs),
                              Icon(Icons.arrow_forward_rounded, size: 18, color: c.onBrand),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
          // The next page of products as the customer nears the end.
          body: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.metrics.axis == Axis.vertical && notification.metrics.extentAfter < 800) controller.loadMoreProducts();
              return false;
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              slivers: [
                SliverAppBar(
                  expandedHeight: heroHeight,
                  floating: true,
                  pinned: true,
                  automaticallyImplyLeading: false,
                  backgroundColor: c.brand,
                  foregroundColor: Colors.white,
                  surfaceTintColor: Colors.transparent,
                  title: Row(
                    children: [
                      DsIconButton(
                        icon: Icons.arrow_back_rounded,
                        semanticLabel: 'Back'.tr,
                        variant: DsIconButtonVariant.plain,
                        color: Colors.white,
                        onPressed: () {
                          Get.back();
                        },
                      ),
                      const Expanded(child: SizedBox()),
                      if (vendor.isSelfDelivery == true && Constant.isSelfDeliveryFeature == true) ...[
                        DsBadge(label: "Free Delivery".tr, tone: DsTone.success, style: DsBadgeStyle.solid, icon: Icons.delivery_dining_outlined, small: true),
                        const DsGap(DsSpace.sm),
                      ],
                      // Favourite state is observable: its own observer keeps the
                      // heart in sync without rebuilding the bar.
                      Obx(() {
                        // No favourite for a store whose owner deleted the account (F33).
                        if (controller.storeMark.value.isDeleted || controller.vendorModel.value.ownerDeleted) return const SizedBox.shrink();
                        final bool favourite = controller.favouriteList.where((p0) => p0.restaurantId == controller.vendorModel.value.id).isNotEmpty;
                        return DsIconButton(
                          semanticLabel: "Favourite Store".tr,
                          variant: DsIconButtonVariant.plain,
                          onPressed: () async {
                            if (controller.favouriteList.where((p0) => p0.restaurantId == controller.vendorModel.value.id).isNotEmpty) {
                              FavouriteModel favouriteModel = FavouriteModel(restaurantId: controller.vendorModel.value.id, userId: FireStoreUtils.getCurrentUid());
                              controller.favouriteList.removeWhere((item) => item.restaurantId == controller.vendorModel.value.id);
                              await FireStoreUtils.removeFavouriteRestaurant(favouriteModel);
                            } else {
                              FavouriteModel favouriteModel = FavouriteModel(restaurantId: controller.vendorModel.value.id, userId: FireStoreUtils.getCurrentUid());
                              controller.favouriteList.add(favouriteModel);
                              await FireStoreUtils.setFavouriteRestaurant(favouriteModel);
                            }
                          },
                          child: favourite
                              ? SvgPicture.asset("assets/icons/ic_like_fill.svg", colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn))
                              : SvgPicture.asset("assets/icons/ic_like.svg"),
                        );
                      }),
                      Obx(
                        () => DsIconButton(
                          semanticLabel: 'View Cart'.tr,
                          variant: DsIconButtonVariant.plain,
                          badgeCount: cartItem.length,
                          onPressed: _openCart,
                          child: SvgPicture.asset("assets/icons/ic_shoping_cart.svg", width: 24, height: 24, colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn)),
                        ),
                      ),
                    ],
                  ),
                  flexibleSpace: FlexibleSpaceBar(
                    background: _StoreHeroMedia(controller: controller, vendor: vendor, photos: photos, height: heroHeight),
                  ),
                ),
                if (isLoading)
                  const SliverToBoxAdapter(child: DsSkeletonDetail(mediaHeight: 0))
                else ...[
                  DsSliverResponsive(
                    top: DsSpace.lg,
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: DsFadeSlideIn.stagger([
                          _StoreIdentityCard(vendor: vendor, isOpen: isOpen, controller: controller),
                          Padding(
                            padding: const EdgeInsets.only(top: DsSpace.lg),
                            // The toggle owns its own observer so the selection
                            // animates without rebuilding the page.
                            child: Obx(() => OrderTypeToggle(value: controller.orderType.value, isDark: isDark, onChanged: controller.setOrderType)),
                          ),
                          // Table booking: the section's dine-in switch, not its name.
                          if (SectionWords.offersDineIn(Constant.sectionConstantModel) && (vendor.dineInActive == true || (vendor.openDineTime != null && vendor.openDineTime!.isNotEmpty)))
                            _TableBookingCard(
                              onTap: () {
                                Get.to(const DineInDetailsScreen(), arguments: {"vendorModel": controller.vendorModel.value});
                              },
                            )
                          else
                            const SizedBox(),
                          if (coupons.isNotEmpty)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                DsSectionHeader(
                                  title: "Additional Offers".tr,
                                  icon: Icons.local_offer_outlined,
                                  padding: const EdgeInsets.only(top: DsSpace.xl, bottom: DsSpace.sm),
                                ),
                                CouponListView(controller: controller),
                              ],
                            )
                          else
                            const SizedBox(),
                          if (!vendor.ownerDeleted) StorePlansSection(vendor: vendor),
                          DsSectionHeader(title: SectionWords.pick("Menu", "Products"), icon: Icons.menu_book_outlined),
                          DsSearchBar(
                            controller: controller.searchEditingController.value,
                            hint: 'Search the item and more...'.tr,
                            onChanged: (value) {
                              controller.searchProduct(value);
                            },
                          ),
                          // Veg / non-veg: restaurant words (client point 44).
                          if (Constant.sectionConstantModel!.isProductDetails == false || !SectionWords.restaurant)
                            const SizedBox()
                          else
                            Padding(
                              padding: const EdgeInsets.only(top: DsSpace.md),
                              child: Row(
                                children: [
                                  _DietChip(
                                    asset: "assets/icons/ic_veg.svg",
                                    label: 'Veg'.tr,
                                    selected: isVeg,
                                    onTap: () {
                                      if (controller.isVag.value == true) {
                                        controller.isVag.value = false;
                                      } else {
                                        controller.isVag.value = true;
                                      }
                                      controller.filterRecord();
                                    },
                                  ),
                                  const DsGap(DsSpace.sm),
                                  _DietChip(
                                    asset: "assets/icons/ic_nonveg.svg",
                                    label: 'Non Veg'.tr,
                                    selected: isNonVeg,
                                    onTap: () {
                                      if (controller.isNonVag.value == true) {
                                        controller.isNonVag.value = false;
                                      } else {
                                        controller.isNonVag.value = true;
                                      }
                                      controller.filterRecord();
                                    },
                                  ),
                                ],
                              ),
                            ),
                        ]),
                      ),
                    ),
                  ),
                  DsSliverResponsive(
                    top: DsSpace.lg,
                    bottom: DsSpace.xxl,
                    sliver: ProductListView(controller: controller),
                  ),
                  // A page on its way.
                  SliverToBoxAdapter(
                    child: Obx(
                      () => controller.isLoadingMore.value && controller.storeProducts.isNotEmpty
                          ? const Padding(padding: EdgeInsets.only(bottom: DsSpace.xxl), child: Center(child: DsSpinner(size: 24)))
                          : const SizedBox.shrink(),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Future timeShowBottomSheet(BuildContext context, RestaurantDetailsController productModel) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      isDismissible: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: DsRadius.sheetTop),
      clipBehavior: Clip.antiAliasWithSaveLayer,
      builder: (context) => StatefulBuilder(
        builder: (context1, setState) {
          final c = DsColors.of(context1);
          final t = DsTextTheme(c);
          return DsSheet(
            title: "View Timings".tr,
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.sm, DsSpace.lg, DsSpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.zero,
                  itemCount: productModel.vendorModel.value.workingHours!.length,
                  itemBuilder: (context, dayIndex) {
                    WorkingHours workingHours = productModel.vendorModel.value.workingHours![dayIndex];
                    return DsCard.outlined(
                      margin: const EdgeInsets.only(bottom: DsSpace.md),
                      padding: const EdgeInsets.all(DsSpace.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text("${workingHours.day}", maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSm),
                          const DsGap(DsSpace.sm),
                          workingHours.timeslot == null || workingHours.timeslot!.isEmpty
                              ? const SizedBox()
                              : ListView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  padding: EdgeInsets.zero,
                                  itemCount: workingHours.timeslot!.length,
                                  itemBuilder: (context, timeIndex) {
                                    Timeslot timeSlotModel = workingHours.timeslot![timeIndex];
                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: DsSpace.sm),
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Expanded(child: _SlotBox(label: timeSlotModel.from.toString())),
                                          const DsGap(DsSpace.sm),
                                          Icon(Icons.arrow_forward_rounded, size: 16, color: c.textMuted),
                                          const DsGap(DsSpace.sm),
                                          Expanded(child: _SlotBox(label: timeSlotModel.to.toString())),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SlotBox extends StatelessWidget {
  final String label;
  const _SlotBox({required this.label});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.md, horizontal: DsSpace.sm),
      decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: DsRadius.brMd),
      child: Center(child: Text(label, style: t.bodySm.tabular)),
    );
  }
}

/// Hero media: the store photo carousel (or a single photo) under a scrim,
/// with page dots.
class _StoreHeroMedia extends StatelessWidget {
  final RestaurantDetailsController controller;
  final VendorModel vendor;
  final List<dynamic>? photos;
  final double height;
  const _StoreHeroMedia({required this.controller, required this.vendor, required this.photos, required this.height});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    // Child build: observe so `pageController` / `currentPage` reads here stay
    // reactive (the parent observer has already returned).
    return DsObserve(
      builder: (context) => Stack(
        fit: StackFit.expand,
        children: [
          photos == null || photos!.isEmpty
              ? DsImage(url: vendor.photo.toString(), fit: BoxFit.cover, radius: 0, errorIcon: Icons.storefront_outlined)
              : PageView.builder(
                  physics: const BouncingScrollPhysics(),
                  controller: controller.pageController.value,
                  scrollDirection: Axis.horizontal,
                  itemCount: photos!.length,
                  padEnds: false,
                  pageSnapping: true,
                  allowImplicitScrolling: true,
                  itemBuilder: (BuildContext context, int index) {
                    String image = photos![index];
                    return DsImage(url: image.toString(), fit: BoxFit.cover, radius: 0, errorIcon: Icons.storefront_outlined);
                  },
                ),
          const DecoratedBox(decoration: BoxDecoration(gradient: DsGradients.imageScrim)),
          if (photos != null && photos!.isNotEmpty)
            Positioned(
              bottom: DsSpace.md,
              right: 0,
              left: 0,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: List.generate(photos!.length, (index) {
                  // Own observer per dot: `currentPage` changes as the hero pages.
                  return Obx(
                    () => AnimatedContainer(
                      duration: DsMotion.of(context, DsMotion.fast),
                      margin: const EdgeInsets.only(right: DsSpace.xs),
                      height: 8,
                      width: controller.currentPage.value == index ? 20 : 8,
                      decoration: BoxDecoration(borderRadius: DsRadius.brPill, color: controller.currentPage.value == index ? c.brand : Colors.white70),
                    ),
                  );
                }),
              ),
            ),
        ],
      ),
    );
  }
}

/// Name, address, rating and open/closed state — the card that overlaps the
/// hero and anchors the page.
class _StoreIdentityCard extends StatelessWidget {
  final VendorModel vendor;
  final bool isOpen;
  final RestaurantDetailsController controller;
  const _StoreIdentityCard({required this.vendor, required this.isOpen, required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return DsCard(
      padding: const EdgeInsets.all(DsSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The company's logo beside its name (client point 46, spec F46).
              StoreLogoBadge(vendor: vendor, gap: DsSpace.md),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    StoreMarkBuilder(
                      vendor: vendor,
                      builder: (context, mark) =>
                          MarkedRichName(name: vendor.title.toString(), mark: mark, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.headline, size: 20),
                    ),
                    const DsGap(DsSpace.xxs),
                    Text(vendor.locationText, style: t.bodySm),
                  ],
                ),
              ),
              const DsGap(DsSpace.md),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.xs),
                    decoration: BoxDecoration(color: c.warningSoft, borderRadius: DsRadius.brPill),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.star_rounded, size: 16, color: c.warningStrong),
                        const DsGap(DsSpace.xxs),
                        Text(
                          Constant.calculateReview(reviewCount: vendor.reviewsCount.toString(), reviewSum: vendor.reviewsSum.toString()),
                          style: t.labelSm.tabular.withColor(c.warningStrong),
                        ),
                      ],
                    ),
                  ),
                  const DsGap(DsSpace.xxs),
                  DsButton.ghost(
                    label: "${vendor.reviewsCount} ${'Ratings'.tr}",
                    size: DsButtonSize.sm,
                    trailingIcon: Icons.chevron_right_rounded,
                    onPressed: () {
                      Get.to(const ReviewListScreen(), arguments: {"vendorModel": controller.vendorModel.value});
                    },
                  ),
                ],
              ),
            ],
          ),
          if (Constant.sectionConstantModel!.serviceTypeFlag == "ecommerce-service")
            const SizedBox()
          else ...[
            const DsGap(DsSpace.md),
            Row(
              children: [
                DsStatusChip(label: isOpen ? "Open".tr : "Closed".tr, tone: isOpen ? DsTone.success : DsTone.danger, pulse: isOpen),
                const DsGap(DsSpace.md),
                DsButton.ghost(
                  label: "View Timings".tr,
                  size: DsButtonSize.sm,
                  icon: Icons.schedule_rounded,
                  onPressed: () {
                    if (controller.vendorModel.value.workingHours!.isEmpty) {
                      ShowToastDialog.showToast("Timing is not added by store".tr);
                    } else {
                      const RestaurantDetailsScreen().timeShowBottomSheet(context, controller);
                    }
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _TableBookingCard extends StatelessWidget {
  final VoidCallback onTap;
  const _TableBookingCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DsSectionHeader(
          title: "Also applicable on table booking".tr,
          icon: Icons.table_restaurant_outlined,
          padding: const EdgeInsets.only(top: DsSpace.xl, bottom: DsSpace.sm),
        ),
        DsCard.tinted(
          onTap: onTap,
          semanticLabel: "Table Booking".tr,
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Image.asset("assets/images/ic_table.gif", height: 52),
              const DsGap(DsSpace.md),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("Table Booking".tr, style: t.titleSm),
                    Text("Quick Confirmations".tr, style: t.caption),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: c.brandStrong),
            ],
          ),
        ),
      ],
    );
  }
}

class _DietChip extends StatelessWidget {
  final String asset;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _DietChip({required this.asset, required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Semantics(
      selected: selected,
      button: true,
      child: DsPressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: DsMotion.of(context, DsMotion.fast),
          constraints: const BoxConstraints(minHeight: 44),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
          decoration: BoxDecoration(
            color: selected ? c.brandSoft : c.surfaceAlt,
            borderRadius: DsRadius.brPill,
            border: Border.all(color: selected ? c.brand : c.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SvgPicture.asset(asset, height: 20, width: 20),
              const DsGap(DsSpace.sm),
              Text(label, style: t.label.withColor(selected ? c.brandStrong : c.textPrimary)),
            ],
          ),
        ),
      ),
    );
  }
}

class CouponListView extends StatelessWidget {
  final RestaurantDetailsController controller;

  const CouponListView({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return SizedBox(
      height: 96,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.zero,
        itemCount: controller.couponList.length,
        itemBuilder: (BuildContext context, int index) {
          CouponModel offerModel = controller.couponList[index];
          return Padding(
            padding: const EdgeInsets.only(right: DsSpace.md),
            child: DsCard.outlined(
              padding: EdgeInsets.zero,
              child: SizedBox(
                width: 280,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: 68,
                      decoration: const BoxDecoration(
                        image: DecorationImage(image: AssetImage("assets/images/offer_gif.gif"), fit: BoxFit.fill),
                      ),
                      child: Center(
                        child: Text(
                          offerModel.discountType == "Fix Price"
                              ? Constant.amountShow(amount: offerModel.discount, currency: RegionService.currencyForVendor(controller.vendorModel.value))
                              : "${offerModel.discount}%",
                          textAlign: TextAlign.center,
                          style: t.labelSm.withColor(Colors.white),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(offerModel.description.toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
                            const DsGap(DsSpace.xs),
                            DsPressable(
                              onTap: () {
                                Clipboard.setData(ClipboardData(text: offerModel.code.toString())).then((value) {
                                  ShowToastDialog.showToast("Copied".tr);
                                });
                              },
                              child: Row(
                                children: [
                                  Flexible(
                                    child: Text(offerModel.code.toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelSm.withColor(c.brandStrong)),
                                  ),
                                  const DsGap(DsSpace.xs),
                                  SvgPicture.asset("assets/icons/ic_copy.svg"),
                                  const SizedBox(height: 12, child: VerticalDivider()),
                                  Flexible(
                                    child: Text(Constant.timestampToDateTime(offerModel.expiresAt!), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// One product's card, exactly as the store's list shows it (same prices,
/// cart buttons, options sheet and details), for a product opened on its own
/// (spec F48: from search). [controller] holds the product's store.
class StoreProductCard extends StatelessWidget {
  final RestaurantDetailsController controller;
  final ProductModel product;

  const StoreProductCard({super.key, required this.controller, required this.product});

  @override
  Widget build(BuildContext context) => ProductListView(controller: controller)._productItem(context, context.dsIsDark, product);
}

class ProductListView extends StatelessWidget {
  final RestaurantDetailsController controller;

  const ProductListView({super.key, required this.controller});

  /// The menu as a sliver whose rows - a category heading, then its
  /// products - are built only as they scroll into view, so a card and its
  /// image are not loaded before the customer gets to them.
  @override
  Widget build(BuildContext context) {
    final isDark = context.dsIsDark;
    return Obx(() {
      final List<_MenuRow> rows = <_MenuRow>[];
      for (final VendorCategoryModel category in controller.vendorCategoryList) {
        final List<ProductModel> products = controller.productList.where((p0) => p0.categoryID == category.id).toList();
        // Categories are kept for every product paged in; hide the ones the
        // Delivery / TakeAway filter (or the search) leaves empty.
        if (products.isEmpty) continue;
        final bool open = !controller.collapsedCategoryIds.contains(category.id);
        rows.add(_MenuRow.heading(category, products.length, open));
        if (open) rows.addAll(products.map(_MenuRow.product));
      }
      return SliverList.builder(
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final _MenuRow row = rows[index];
          if (row.product != null) return _productItem(context, isDark, row.product!);
          return _CategoryHeading(title: row.category!.title.toString(), count: row.count, open: row.open, onTap: () => controller.toggleCategory(row.category!.id));
        },
      );
    });
  }

  Widget _productItem(BuildContext context, bool isDark, ProductModel productModel) {
    final c = DsColors.of(context);
    final t = DsTextTheme(c);
    String price = "0.0";
    String disPrice = "0.0";
    String? defaultVariantId;
    List<String> selectedVariants = [];
    if (productModel.itemAttribute != null) {
      if (productModel.itemAttribute!.attributes!.isNotEmpty) {
        for (var element in productModel.itemAttribute!.attributes!) {
          if (element.attributeOptions!.isNotEmpty) {
            selectedVariants.add(productModel.itemAttribute!.attributes![productModel.itemAttribute!.attributes!.indexOf(element)].attributeOptions![0].toString());
          }
        }
      }
      final Variants? defaultVariant = productModel.itemAttribute!.variants!.firstWhereOrNull((element) => element.variantSku == selectedVariants.join('-'));
      if (defaultVariant != null) {
        price = Constant.productCommissionPrice(controller.vendorModel.value, defaultVariant.variantPrice ?? '0');
        disPrice = "0";
        defaultVariantId = defaultVariant.variantId;
      }
    } else {
      price = Constant.productCommissionPrice(controller.vendorModel.value, productModel.price.toString());
      disPrice = double.parse(productModel.disPrice.toString()) <= 0 ? "0" : Constant.productCommissionPrice(controller.vendorModel.value, productModel.disPrice.toString());
    }

    final currency = RegionService.currencyForVendor(controller.vendorModel.value);
    // Retail + wholesale tiers side by side (spec 8.2), in the store's currency.
    // Wholesale-only and the minimum are read for THIS variant: one that
    // carries `wholesaleEnabled: false` is retail-only and keeps its price
    // visible (STORE spec §3). Without that field nothing changes.
    final bool wholesaleOnly = WholesalePricing.isWholesaleOnlyFor(productModel, variantId: defaultVariantId);
    // Units this option holds (-1 = unlimited): a tier it cannot physically
    // reach is not advertised (WEB spec §10, 30 September).
    final int stock = WholesalePricing.stockFor(productModel, variantId: defaultVariantId);
    final List<PriceBand> bands = WholesalePricing.bands(
      retail: WholesalePricing.retailPrice(productModel, controller.vendorModel.value, variantId: defaultVariantId),
      tiers: WholesalePricing.customerTiers(productModel, controller.vendorModel.value, variantId: defaultVariantId),
      wholesaleOnly: wholesaleOnly,
      stock: stock,
    );
    final bool businessOnly = productModel.isBusinessOnlyProduct;
    final int minQty = WholesalePricing.minOrderQuantityFor(productModel, controller.vendorModel.value, variantId: defaultVariantId);
    // The entry-tier pill this listing advertises ("Sold in a minimum of N
    // units" on a wholesale-only line), worded as on every other listing.
    final String wholesaleBadge = WholesalePricing.listingBadgeLabel(productModel, controller.vendorModel.value, variantId: defaultVariantId, currency: currency);
    final bool hasOptions = selectedVariants.isNotEmpty || (productModel.addOnsTitle != null && productModel.addOnsTitle!.isNotEmpty);
    // A wholesale-only product with less stock than the smallest pack is a dead
    // end: the box will not go lower and the stock will not go higher. With
    // options the sheet says so per size; without them this card is the only
    // place to say it, and to stop the sale.
    final int shortfall = WholesalePricing.packShortfall(productModel, controller.vendorModel.value, variantId: defaultVariantId);
    final bool shortOfAPack = !hasOptions && shortfall > 0;
    final bool canBuy = controller.isOpen.value == true && Constant.userModel != null && !businessOnly && !shortOfAPack;

    /// Opens the options sheet (variants / add-ons), prefilled from the cart.
    void openOptions() {
      controller.selectedVariants.clear();
      controller.selectedIndexVariants.clear();
      controller.selectedIndexArray.clear();
      controller.addOnQuantities.clear();
      controller.quantity.value = 1;
      if (productModel.itemAttribute != null) {
        if (productModel.itemAttribute!.attributes!.isNotEmpty) {
          for (var element in productModel.itemAttribute!.attributes!) {
            if (element.attributeOptions!.isNotEmpty) {
              controller.selectedVariants.add(productModel.itemAttribute!.attributes![productModel.itemAttribute!.attributes!.indexOf(element)].attributeOptions![0].toString());
              controller.selectedIndexVariants.add('${productModel.itemAttribute!.attributes!.indexOf(element)} _${productModel.itemAttribute!.attributes![0].attributeOptions![0].toString()}');
              controller.selectedIndexArray.add('${productModel.itemAttribute!.attributes!.indexOf(element)}_0');
            }
          }
        }
        final String cartId =
            "${productModel.id}~${productModel.itemAttribute!.variants!.where((element) => element.variantSku == controller.selectedVariants.join('-')).isNotEmpty ? productModel.itemAttribute!.variants!.where((element) => element.variantSku == controller.selectedVariants.join('-')).first.variantId.toString() : ""}";
        final CartProductModel? element = cartItem.firstWhereOrNull((product) => product.id == cartId);
        if (element != null) {
          controller.quantity.value = element.quantity!;
          controller.prefillAddOns(element);
        }
      } else {
        final CartProductModel? element = cartItem.firstWhereOrNull((product) => product.id == "${productModel.id}");
        if (element != null) {
          controller.quantity.value = element.quantity!;
          controller.prefillAddOns(element);
        }
      }
      // Wholesale-only products start at their minimum quantity.
      if (controller.quantity.value < minQty) controller.quantity.value = minQty;
      controller.update();
      controller.calculatePrice(productModel);
      productDetailsBottomSheet(context, productModel);
    }

    /// Adds a product without options at its minimum quantity (or +1 when already in the cart).
    void addSimple() {
      final CartProductModel? inCart = cartItem.firstWhereOrNull((p0) => p0.id == productModel.id);
      final int target = inCart == null ? minQty : (inCart.quantity ?? 0) + 1;
      if (target <= (productModel.quantity ?? 0) || (productModel.quantity ?? 0) == -1) {
        controller.addToCart(productModel: productModel, price: price, discountPrice: disPrice, isIncrement: true, quantity: target);
      } else {
        ShowToastDialog.showToast("Out of stock".tr);
      }
    }

    void addToCartFromInfo() => hasOptions ? openOptions() : addSimple();

    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Constant.sectionConstantModel!.isProductDetails == false || !SectionWords.restaurant
                        ? const SizedBox()
                        : Row(
                            children: [
                              productModel.nonveg == true ? SvgPicture.asset("assets/icons/ic_nonveg.svg") : SvgPicture.asset("assets/icons/ic_veg.svg"),
                              const DsGap(DsSpace.xs),
                              Text(productModel.nonveg == true ? "Non Veg.".tr : "Pure veg.".tr, style: t.labelSm.withColor(productModel.nonveg == true ? c.dangerStrong : c.successStrong)),
                            ],
                          ),
                    const DsGap(DsSpace.xs),
                    Text(productModel.name.toString(), style: t.titleSm),
                    const DsGap(DsSpace.xxs),
                    // A LISTING card keeps the retail price with the wholesale
                    // badge beside it, as the website's cards do - the product
                    // detail is where a wholesale-only product shows the entry
                    // tier instead (WEB spec §10, 30 September).
                    double.parse(disPrice) <= 0
                        ? Text(
                            Constant.amountShow(amount: price, currency: currency),
                            style: t.titleSm.tabular.withColor(c.brandStrong),
                          )
                        : Row(
                            children: [
                              Text(
                                Constant.amountShow(amount: disPrice, currency: currency),
                                style: t.titleSm.tabular.withColor(c.brandStrong),
                              ),
                              const DsGap(DsSpace.xs),
                              Text(
                                Constant.amountShow(amount: price, currency: currency),
                                style: t.bodySm.tabular.strike,
                              ),
                            ],
                          ),
                    if (wholesaleOnly || bands.length > 1)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
                        child: PriceTiersView(bands: bands, currency: currency, isDark: isDark, compact: true),
                      ),
                    if (businessOnly)
                      _note(context, "Business customers only".tr, c.dangerStrong)
                    else if (shortOfAPack)
                      _note(context, WholesalePricing.shortfallLabel(stock, minQty), c.dangerStrong)
                    else if (wholesaleBadge.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: DsSpace.xxs),
                        child: WholesaleBadge(label: wholesaleBadge),
                      ),
                    Row(
                      children: [
                        Icon(Icons.star_rounded, size: 15, color: c.warning),
                        const DsGap(DsSpace.xs),
                        Text(
                          "${Constant.calculateReview(reviewCount: productModel.reviewsCount!.toStringAsFixed(0), reviewSum: productModel.reviewsSum.toString())} (${productModel.reviewsCount!.toStringAsFixed(0)})",
                          style: t.bodySm.tabular,
                        ),
                      ],
                    ),
                    const DsGap(DsSpace.xxs),
                    Text("${productModel.description}", maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySm),
                    const DsGap(DsSpace.xs),
                    // "Info" opens the details dropdown on the card (spec 7.3).
                    DsPressable(
                      onTap: () {
                        controller.expandedProductId.value = controller.expandedProductId.value == productModel.id ? '' : (productModel.id ?? '');
                        // The panel's brand is read the first time it opens.
                        if (controller.expandedProductId.value == productModel.id) controller.loadBrand(productModel.brandId);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.info_outline_rounded, color: c.brandStrong, size: 18),
                            const DsGap(DsSpace.sm),
                            Text("Info".tr, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.label.withColor(c.brandStrong)),
                            Obx(
                              () => AnimatedRotation(
                                duration: DsMotion.of(context, DsMotion.fast),
                                turns: controller.expandedProductId.value == productModel.id ? 0.5 : 0,
                                child: Icon(Icons.keyboard_arrow_down_rounded, color: c.brandStrong, size: 20),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const DsGap(DsSpace.md),
              SizedBox(
                width: 140,
                child: Stack(
                  children: [
                    ClipRRect(
                      borderRadius: DsRadius.brMd,
                      child: Stack(
                        children: [
                          DsImage(url: productModel.photo.toString(), fit: BoxFit.cover, height: 140, width: 140, radius: 0, errorIcon: Icons.fastfood_outlined),
                          const Positioned.fill(
                            child: DecoratedBox(decoration: BoxDecoration(gradient: DsGradients.imageScrim)),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      right: 0,
                      top: 0,
                      child: Obx(() {
                        final bool favourite = controller.favouriteItemList.where((p0) => p0.productId == productModel.id).isNotEmpty;
                        return DsIconButton(
                          semanticLabel: "Favourite Item".tr,
                          variant: DsIconButtonVariant.plain,
                          size: 32,
                          onPressed: () async {
                            if (controller.favouriteItemList.where((p0) => p0.productId == productModel.id).isNotEmpty) {
                              FavouriteItemModel favouriteModel = FavouriteItemModel(productId: productModel.id, storeId: controller.vendorModel.value.id, userId: FireStoreUtils.getCurrentUid());
                              controller.favouriteItemList.removeWhere((item) => item.productId == productModel.id);
                              await FireStoreUtils.removeFavouriteItem(favouriteModel);
                            } else {
                              FavouriteItemModel favouriteModel = FavouriteItemModel(productId: productModel.id, storeId: controller.vendorModel.value.id, userId: FireStoreUtils.getCurrentUid());
                              controller.favouriteItemList.add(favouriteModel);
                              await FireStoreUtils.setFavouriteItem(favouriteModel);
                            }
                          },
                          child: favourite ? SvgPicture.asset("assets/icons/ic_like_fill.svg") : SvgPicture.asset("assets/icons/ic_like.svg"),
                        );
                      }),
                    ),
                    canBuy == false
                        ? const SizedBox()
                        : Positioned(
                            bottom: DsSpace.xs,
                            left: 0,
                            right: 0,
                            child: hasOptions
                                ? Align(
                                    alignment: Alignment.centerRight,
                                    child: PlusButton(isDark: isDark, onTap: openOptions),
                                  )
                                : Obx(
                                    () => cartItem.where((p0) => p0.id == productModel.id).isNotEmpty
                                        ? QuantityStepper(
                                            quantity: cartItem.where((p0) => p0.id == productModel.id).first.quantity ?? 0,
                                            label: productModel.name ?? "Quantity".tr,
                                            minQuantity: minQty,
                                            maxQuantity: stock,
                                            // Zero still removes the line.
                                            allowZero: true,
                                            buttonSize: 30,
                                            minHeight: 36,
                                            alignment: MainAxisAlignment.spaceBetween,
                                            expand: true,
                                            decoration: BoxDecoration(color: context.dsColors.surface, borderRadius: DsRadius.brPill, boxShadow: DsShadows.sm(context)),
                                            onQuantity: (value) {
                                              final int current = cartItem.where((p0) => p0.id == productModel.id).first.quantity ?? 0;
                                              controller.addToCart(productModel: productModel, price: price, discountPrice: disPrice, isIncrement: value > current, quantity: value);
                                            },
                                            onRemove: () {
                                              final int next = cartItem.where((p0) => p0.id == productModel.id).first.quantity! - 1;
                                              // Below the minimum quantity the line is removed.
                                              controller.addToCart(productModel: productModel, price: price, discountPrice: disPrice, isIncrement: false, quantity: next < minQty ? 0 : next);
                                            },
                                            onAdd: addSimple,
                                          )
                                        : Align(
                                            alignment: Alignment.centerRight,
                                            child: PlusButton(isDark: isDark, onTap: addSimple),
                                          ),
                                  ),
                          ),
                  ],
                ),
              ),
            ],
          ),
          Obx(
            () => AnimatedSize(
              duration: DsMotion.of(context, DsMotion.base),
              curve: DsMotion.standard,
              alignment: Alignment.topCenter,
              child: controller.expandedProductId.value == productModel.id && productModel.id != null
                  ? _infoPanel(
                      context,
                      isDark,
                      productModel,
                      bands,
                      canBuy,
                      addToCartFromInfo,
                      WholesalePricing.headlineTierFor(productModel, controller.vendorModel.value, variantId: defaultVariantId),
                      shortOfAPack ? WholesalePricing.shortfallLabel(stock, minQty) : '',
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ),
        ],
      ),
    );
  }

  Widget _note(BuildContext context, String text, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpace.xxs),
      child: Text(text, style: DsTypography.labelSm.copyWith(color: color)),
    );
  }

  Future productDetailsBottomSheet(BuildContext context, ProductModel productModel) {
    // A wholesale-only product is refused outright to a customer without an
    // approved business account, with a pointer to the application (WEB spec
    // §19): the listings hide it, but a banner or a shared link does not go
    // through a listing.
    if (refuseWholesaleOnlyProduct(productModel)) return Future.value();
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      isDismissible: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: DsRadius.sheetTop),
      clipBehavior: Clip.antiAliasWithSaveLayer,
      builder: (context) => FractionallySizedBox(
        heightFactor: 0.85,
        child: StatefulBuilder(
          builder: (context1, setState) {
            return ProductDetailsView(productModel: productModel, controller: controller);
          },
        ),
      ),
    );
  }

  /// Product details as an expandable dropdown on the card (replaces the
  /// former "Info" popup): images, name, prices (retail + wholesale tiers),
  /// rating, store name and address, description, additional details and an
  /// Add to cart button.
  Widget _infoPanel(
    BuildContext context,
    bool isDark,
    ProductModel productModel,
    List<PriceBand> bands,
    bool canBuy,
    VoidCallback onAdd,
    WholesaleTier? headlineTier,
    String shortfallNote,
  ) {
    final c = DsColors.of(context);
    final t = DsTextTheme(c);
    final currency = RegionService.currencyForVendor(controller.vendorModel.value);
    final List<String> images = <String>[
      if ((productModel.photo ?? '').isNotEmpty) productModel.photo!,
      ...?productModel.photos?.map((e) => e.toString()).where((e) => e.isNotEmpty && e != productModel.photo),
    ];
    final TextStyle labelStyle = t.bodySm;
    final TextStyle valueStyle = t.bodyStrong;
    final bool showDetails = Constant.sectionConstantModel?.isProductDetails != false;

    Widget detailRow(String label, String value) {
      return Padding(
        padding: const EdgeInsets.only(bottom: DsSpace.xs),
        child: Row(
          children: [
            Expanded(child: Text(label, style: labelStyle)),
            Text(value, style: valueStyle.tabular),
          ],
        ),
      );
    }

    Widget heading(String text) {
      return Padding(
        padding: const EdgeInsets.only(top: DsSpace.md, bottom: DsSpace.xs),
        child: Text(text, style: t.label),
      );
    }

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      decoration: BoxDecoration(
        color: c.surfaceAlt,
        borderRadius: DsRadius.brLg,
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (images.isNotEmpty)
            SizedBox(
              height: 110,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: images.length,
                separatorBuilder: (_, _) => const DsGap(DsSpace.sm),
                itemBuilder: (context, i) => DsImage(url: images[i], height: 110, width: 110, fit: BoxFit.cover, radius: DsRadius.md, errorIcon: Icons.fastfood_outlined),
              ),
            ),
          const DsGap(DsSpace.md),
          Text(productModel.name ?? '', style: t.titleSm),
          const DsGap(DsSpace.xs),
          // A wholesale-only product's headline is the ENTRY tier, the only
          // price a customer can actually pay, with the minimum beneath it.
          // Retail and mixed products draw nothing here and keep the retail
          // headline of the card above (WEB spec §10, 30 September).
          if (headlineTier != null) ...[WholesaleOnlyHeadline(tier: headlineTier, currency: currency), const DsGap(DsSpace.xs)],
          if (bands.isNotEmpty) PriceTiersView(bands: bands, currency: currency, isDark: isDark),
          if (productModel.isBusinessOnlyProduct)
            Padding(
              padding: const EdgeInsets.only(top: DsSpace.xs),
              child: _note(context, "Business customers only".tr, c.dangerStrong),
            )
          else if (shortfallNote.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: DsSpace.xs),
              child: _note(context, shortfallNote, c.dangerStrong),
            ),
          const DsGap(DsSpace.sm),
          Row(
            children: [
              Icon(Icons.star_rounded, size: 16, color: c.warning),
              const DsGap(DsSpace.xs),
              Text(
                "${Constant.calculateReview(reviewCount: (productModel.reviewsCount ?? 0).toStringAsFixed(0), reviewSum: productModel.reviewsSum.toString())} (${(productModel.reviewsCount ?? 0).toStringAsFixed(0)} ${'Ratings'.tr})",
                style: valueStyle.tabular,
              ),
            ],
          ),
          heading("Store".tr),
          StoreMarkBuilder(
            vendor: controller.vendorModel.value,
            builder: (context, mark) => MarkedRichName(name: controller.vendorModel.value.title ?? '', mark: mark, style: valueStyle, size: 14),
          ),
          if (controller.vendorModel.value.locationText.isNotEmpty) Text(controller.vendorModel.value.locationText, style: labelStyle),
          if ((productModel.description ?? '').isNotEmpty) ...[heading("Description".tr), Text(productModel.description!, style: labelStyle)],
          // Wholesale terms typed in the store panel (HTML): rendered under the
          // description when the product has a tier, and SANITISED first - a
          // store account must not be able to run code, or pull remote content,
          // in a customer's app (WEB spec §10).
          if (productModel.hasWholesaleTier && WholesalePricing.safeDetailsHtml(productModel.wholesaleDetails).isNotEmpty) ...[
            heading("Wholesale details".tr),
            Html(
              shrinkWrap: true,
              data: WholesalePricing.safeDetailsHtml(productModel.wholesaleDetails),
              style: {
                "body": Style(margin: Margins.zero, padding: HtmlPaddings.zero, color: c.textSecondary, fontFamily: DsTypography.family, fontSize: FontSize(13), lineHeight: LineHeight.number(1.5)),
                "table": Style(border: Border.all(color: c.border)),
                "td": Style(padding: HtmlPaddings.all(4), border: Border.all(color: c.border)),
                "th": Style(padding: HtmlPaddings.all(4), border: Border.all(color: c.border), color: c.textPrimary),
                "a": Style(color: c.brandStrong),
              },
            ),
          ],
          if (showDetails && ((productModel.grams ?? 0) != 0 || (productModel.calories ?? 0) != 0 || (productModel.proteins ?? 0) != 0 || (productModel.fats ?? 0) != 0)) ...[
            heading("Additional details".tr),
            if ((productModel.grams ?? 0) != 0) detailRow("Gram".tr, productModel.grams.toString()),
            if ((productModel.calories ?? 0) != 0) detailRow("Calories".tr, productModel.calories.toString()),
            if ((productModel.proteins ?? 0) != 0) detailRow("Proteins".tr, productModel.proteins.toString()),
            if ((productModel.fats ?? 0) != 0) detailRow("Fats".tr, productModel.fats.toString()),
          ],
          if (productModel.productSpecification != null && productModel.productSpecification!.isNotEmpty) ...[
            heading("Specification".tr),
            ...productModel.productSpecification!.entries.map((e) => detailRow(e.key, e.value.toString())),
          ],
          if (productModel.brandId != null && productModel.brandId!.isNotEmpty && controller.getBrandName(productModel.brandId!).isNotEmpty) ...[
            heading("Brand".tr),
            Text(controller.getBrandName(productModel.brandId!), style: valueStyle),
          ],
          if (canBuy) ...[const DsGap(DsSpace.md), DsButton.primary(label: "Add to cart".tr, icon: Icons.add_shopping_cart_rounded, expand: true, onPressed: onAdd)],
        ],
      ),
    );
  }
}

/// Variant / add-on picker sheet with a quantity stepper and the live total.
class ProductDetailsView extends StatelessWidget {
  final ProductModel productModel;

  /// The store page's own controller (the page opened from checkout has a
  /// tagged one, which a global lookup would not find).
  final RestaurantDetailsController controller;

  const ProductDetailsView({super.key, required this.productModel, required this.controller});

  @override
  Widget build(BuildContext context) {
    return Obx(
      () {
        final c = context.dsColors;
        final t = context.dsText;
        // Read inside the GetX builder, so the note under the quantity box is
        // redrawn on every quantity change AND on every variant selection.
        final String? variantId = controller.selectedVariantId(productModel);
        final int lineMinQty = WholesalePricing.minOrderQuantityFor(productModel, controller.vendorModel.value, variantId: variantId);
        // Units the SELECTED option holds (-1 = unlimited), and the units it is
        // short of the smallest pack. A size that cannot make up a pack says so
        // and cannot be added; a tier it can never reach is not advertised
        // (WEB spec §10, 30 September).
        final int stock = WholesalePricing.stockFor(productModel, variantId: variantId);
        final int shortfall = WholesalePricing.packShortfall(productModel, controller.vendorModel.value, variantId: variantId);
        final WholesaleNote wholesaleNote = WholesalePricing.noteFor(
          retail: WholesalePricing.retailPrice(productModel, controller.vendorModel.value, variantId: variantId),
          tiers: WholesalePricing.customerTiers(productModel, controller.vendorModel.value, variantId: variantId),
          quantity: controller.quantity.value,
          stock: stock,
        );
        // The headline of a wholesale-only product, per selected size.
        final WholesaleTier? headlineTier = WholesalePricing.headlineTierFor(productModel, controller.vendorModel.value, variantId: variantId);
        final currency = RegionService.currencyForVendor(controller.vendorModel.value);
        return DsScaffold(
          backgroundColor: c.surfaceRaised,
          maxContentWidth: DsLayout.contentMax,
          body: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.md),
                  child: Row(
                    children: [
                      DsImage(url: productModel.photo.toString(), height: 72, width: 72, fit: BoxFit.cover, radius: DsRadius.md, errorIcon: Icons.fastfood_outlined),
                      const DsGap(DsSpace.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(productModel.name.toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSm),
                                ),
                                Obx(() {
                                  final bool favourite = controller.favouriteItemList.where((p0) => p0.productId == productModel.id).isNotEmpty;
                                  return DsIconButton(
                                    semanticLabel: "Favourite Item".tr,
                                    variant: DsIconButtonVariant.plain,
                                    size: 32,
                                    onPressed: () async {
                                      if (controller.favouriteItemList.where((p0) => p0.productId == productModel.id).isNotEmpty) {
                                        FavouriteItemModel favouriteModel = FavouriteItemModel(
                                          productId: productModel.id,
                                          storeId: controller.vendorModel.value.id,
                                          userId: FireStoreUtils.getCurrentUid(),
                                        );
                                        controller.favouriteItemList.removeWhere((item) => item.productId == productModel.id);
                                        await FireStoreUtils.removeFavouriteItem(favouriteModel);
                                      } else {
                                        FavouriteItemModel favouriteModel = FavouriteItemModel(
                                          productId: productModel.id,
                                          storeId: controller.vendorModel.value.id,
                                          userId: FireStoreUtils.getCurrentUid(),
                                        );
                                        controller.favouriteItemList.add(favouriteModel);

                                        await FireStoreUtils.setFavouriteItem(favouriteModel);
                                      }
                                    },
                                    child: favourite
                                        ? SvgPicture.asset("assets/icons/ic_like_fill.svg")
                                        : SvgPicture.asset("assets/icons/ic_like.svg", colorFilter: ColorFilter.mode(c.textMuted, BlendMode.srcIn)),
                                  );
                                }),
                              ],
                            ),
                            Text(productModel.description.toString(), style: t.bodySm),
                            // A wholesale-only product is not for sale singly,
                            // so its headline is the ENTRY tier of the size
                            // selected - not a retail price nobody can pay.
                            if (headlineTier != null) ...[const DsGap(DsSpace.xs), WholesaleOnlyHeadline(tier: headlineTier, currency: currency)],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const DsDivider(spacing: 0),
                const DsGap(DsSpace.md),
                productModel.itemAttribute == null || productModel.itemAttribute!.attributes!.isEmpty
                    ? const SizedBox()
                    : ListView.builder(
                        itemCount: productModel.itemAttribute!.attributes!.length,
                        shrinkWrap: true,
                        padding: EdgeInsets.zero,
                        physics: const NeverScrollableScrollPhysics(),
                        itemBuilder: (context, index) {
                          String title = "";
                          for (var element in controller.attributesList) {
                            if (productModel.itemAttribute!.attributes![index].attributeId == element.id) {
                              title = element.title.toString();
                            }
                          }
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(DsSpace.lg, 0, DsSpace.lg, DsSpace.md),
                            child: DsCard.outlined(
                              padding: const EdgeInsets.all(DsSpace.md),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.start,
                                children: [
                                  productModel.itemAttribute!.attributes![index].attributeOptions!.isNotEmpty
                                      ? Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(title, overflow: TextOverflow.ellipsis, style: t.titleSm),
                                            Text("Required • Select any 1 option".tr, overflow: TextOverflow.ellipsis, style: t.caption),
                                            const DsDivider(spacing: DsSpace.md),
                                          ],
                                        )
                                      : const Offstage(),
                                  Wrap(
                                    spacing: DsSpace.sm,
                                    runSpacing: DsSpace.sm,
                                    children: List.generate(productModel.itemAttribute!.attributes![index].attributeOptions!.length, (i) {
                                      final bool selected = controller.selectedVariants.contains(productModel.itemAttribute!.attributes![index].attributeOptions![i].toString());
                                      return _OptionChip(
                                        label: productModel.itemAttribute!.attributes![index].attributeOptions![i].toString(),
                                        selected: selected,
                                        onTap: () async {
                                          if (controller.selectedIndexVariants.where((element) => element.contains('$index _')).isEmpty) {
                                            controller.selectedVariants.insert(index, productModel.itemAttribute!.attributes![index].attributeOptions![i].toString());
                                            controller.selectedIndexVariants.add('$index _${productModel.itemAttribute!.attributes![index].attributeOptions![i].toString()}');
                                            controller.selectedIndexArray.add('${index}_$i');
                                          } else {
                                            controller.selectedIndexArray.remove(
                                              '${index}_${productModel.itemAttribute!.attributes![index].attributeOptions?.indexOf(controller.selectedIndexVariants.where((element) => element.contains('$index _')).first.replaceAll('$index _', ''))}',
                                            );
                                            controller.selectedVariants.removeAt(index);
                                            controller.selectedIndexVariants.remove(controller.selectedIndexVariants.where((element) => element.contains('$index _')).first);
                                            controller.selectedVariants.insert(index, productModel.itemAttribute!.attributes![index].attributeOptions![i].toString());
                                            controller.selectedIndexVariants.add('$index _${productModel.itemAttribute!.attributes![index].attributeOptions![i].toString()}');
                                            controller.selectedIndexArray.add('${index}_$i');
                                          }

                                          final bool productIsInList = cartItem.any(
                                            (product) =>
                                                product.id ==
                                                "${productModel.id}~${productModel.itemAttribute!.variants!.where((element) => element.variantSku == controller.selectedVariants.join('-')).isNotEmpty ? productModel.itemAttribute!.variants!.where((element) => element.variantSku == controller.selectedVariants.join('-')).first.variantId.toString() : ""}",
                                          );
                                          if (productIsInList) {
                                            CartProductModel element = cartItem.firstWhere(
                                              (product) =>
                                                  product.id ==
                                                  "${productModel.id}~${productModel.itemAttribute!.variants!.where((element) => element.variantSku == controller.selectedVariants.join('-')).isNotEmpty ? productModel.itemAttribute!.variants!.where((element) => element.variantSku == controller.selectedVariants.join('-')).first.variantId.toString() : ""}",
                                            );
                                            controller.quantity.value = element.quantity!;
                                          } else {
                                            controller.quantity.value = 1;
                                          }
                                          // The box opens at the floor of the
                                          // variant now selected: a wholesale-only
                                          // line is not sold below its entry tier.
                                          final int floor = WholesalePricing.minOrderQuantityFor(
                                            productModel,
                                            controller.vendorModel.value,
                                            variantId: controller.selectedVariantId(productModel),
                                          );
                                          if (controller.quantity.value < floor) controller.quantity.value = floor;

                                          controller.update();
                                          controller.calculatePrice(productModel);
                                        },
                                      );
                                    }).toList(),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                productModel.addOnsTitle == null || productModel.addOnsTitle!.isEmpty
                    ? const SizedBox()
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(DsSpace.lg, 0, DsSpace.lg, DsSpace.md),
                        child: DsCard.outlined(
                          padding: const EdgeInsets.all(DsSpace.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text("Addons".tr, overflow: TextOverflow.ellipsis, style: t.titleSm),
                              const DsDivider(spacing: DsSpace.md),
                              ListView.builder(
                                itemCount: productModel.addOnsTitle!.length,
                                physics: const NeverScrollableScrollPhysics(),
                                shrinkWrap: true,
                                padding: EdgeInsets.zero,
                                itemBuilder: (context, index) {
                                  final String title = productModel.addOnsTitle![index].toString();
                                  final String unitPrice = controller.addOnUnitPrice(productModel, index);
                                  final currency = RegionService.currencyForVendor(controller.vendorModel.value);
                                  // Each add-on has its own quantity: it is not
                                  // tied to, or multiplied by, the product's.
                                  return Obx(() {
                                    final int addOnQty = controller.addOnQuantity(title);
                                    return Padding(
                                      padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.body),
                                                Text(
                                                  "${Constant.amountShow(amount: unitPrice, currency: currency)} ${'each'.tr}",
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: t.caption.tabular,
                                                ),
                                                if (addOnQty > 0)
                                                  Text(
                                                    "$addOnQty × ${Constant.amountShow(amount: unitPrice, currency: currency)} = ${Constant.amountShow(amount: ((double.tryParse(unitPrice) ?? 0) * addOnQty).toString(), currency: currency)}",
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: t.labelSm.tabular.withColor(c.brandStrong),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          const DsGap(DsSpace.sm),
                                          QuantityStepper(
                                            quantity: addOnQty,
                                            label: title,
                                            minQuantity: 0,
                                            allowZero: true,
                                            buttonSize: 28,
                                            minHeight: 32,
                                            onQuantity: (value) => controller.setAddOnQuantity(title, value),
                                            onRemove: () {
                                              if (addOnQty > 0) controller.setAddOnQuantity(title, addOnQty - 1);
                                            },
                                            onAdd: () => controller.setAddOnQuantity(title, addOnQty + 1),
                                          ),
                                        ],
                                      ),
                                    );
                                  });
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
              ],
            ),
          ),
          bottomBar: DsStickyBar(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Where this quantity stands on the wholesale ladder: the tier
                // in force, then the next one and how many more units reach it
                // (suppressed when it would not actually cost less).
                if (lineMinQty > 1)
                  Padding(
                    padding: const EdgeInsets.only(bottom: DsSpace.xs),
                    child: Text(WholesalePricing.minimumLabel(lineMinQty), style: t.labelSm.withColor(c.brandStrong)),
                  ),
                // This size cannot make up a pack: say which size is short and
                // by how much, and do not let it be added.
                PackShortfallNote(stock: stock, minQty: lineMinQty, shortfall: shortfall),
                if (wholesaleNote.applied != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: DsSpace.xxs),
                    child: Text(
                      "${'Wholesale price applied'.tr} — ${Constant.amountShow(amount: wholesaleNote.applied!.unit.toString(), currency: currency)} ${'each'.tr}",
                      style: t.labelSm.withColor(c.successStrong),
                    ),
                  ),
                if (wholesaleNote.next != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: DsSpace.xs),
                    child: Text("${WholesalePricing.entryLabel(wholesaleNote.next!, currency)} · ${'add'.tr} ${wholesaleNote.unitsToNext} ${'more'.tr}", style: t.caption),
                  ),
                Row(
                  children: [
                    // Its own width, not a share of the bar: two 48dp tap
                    // targets and the number do not fit a third of a phone's
                    // width (it overflowed). "Add item" takes the rest.
                    // Tapping the number types a quantity straight in (#21);
                    // the minimum is this variant's pack floor and the cap is
                    // its stock, exactly what +/- enforce below.
                    QuantityStepper(
                      quantity: controller.quantity.value,
                      label: productModel.name ?? "Quantity".tr,
                      minQuantity: lineMinQty,
                      maxQuantity: stock,
                      buttonSize: 36,
                      minHeight: 48,
                      decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: DsRadius.brPill),
                      onQuantity: (value) {
                        controller.quantity.value = value;
                        controller.update();
                      },
                      onRemove: () {
                        // Wholesale-only products can't go below their minimum quantity
                        // (the SELECTED variant's, when it carries its own threshold).
                        if (controller.quantity.value >
                            WholesalePricing.minOrderQuantityFor(productModel, controller.vendorModel.value, variantId: controller.selectedVariantId(productModel))) {
                          controller.quantity.value -= 1;
                          controller.update();
                        }
                      },
                      onAdd: () {
                        if (productModel.itemAttribute == null) {
                          if (controller.quantity.value < (productModel.quantity ?? 0) || (productModel.quantity ?? 0) == -1) {
                            controller.quantity.value += 1;
                            controller.update();
                          } else {
                            ShowToastDialog.showToast("Out of stock".tr);
                          }
                        } else {
                          int totalQuantity = int.parse(
                            productModel.itemAttribute!.variants!.where((element) => element.variantSku == controller.selectedVariants.join('-')).first.variantQuantity.toString(),
                          );
                          if (controller.quantity.value < totalQuantity || totalQuantity == -1) {
                            controller.quantity.value += 1;
                            controller.update();
                          } else {
                            ShowToastDialog.showToast("Out of stock".tr);
                          }
                        }
                      },
                    ),
                    const DsGap(DsSpace.md),
                    Expanded(
                      child: DsButton.primary(
                        label: "${'Add item'.tr} ${Constant.amountShow(amount: controller.calculatePrice(productModel), currency: RegionService.currencyForVendor(controller.vendorModel.value))}".tr,
                        size: DsButtonSize.lg,
                        expand: true,
                        // Disabled until a workable option is chosen: this size
                        // cannot make up the smallest pack, and every route out
                        // of it is a dead end (WEB spec §10, 30 September).
                        onPressed: shortfall > 0
                            ? null
                            : () async {
                                if (productModel.itemAttribute == null) {
                                  await controller.addToCart(
                                    productModel: productModel,
                                    price: Constant.productCommissionPrice(controller.vendorModel.value, productModel.price.toString()),
                                    discountPrice: double.parse(productModel.disPrice.toString()) <= 0
                                        ? "0"
                                        : Constant.productCommissionPrice(controller.vendorModel.value, productModel.disPrice.toString()),
                                    isIncrement: true,
                                    quantity: controller.quantity.value,
                                  );
                                } else {
                                  String variantPrice = "0";
                                  if (productModel.itemAttribute!.variants!.any((e) => e.variantSku == controller.selectedVariants.join('-'))) {
                                    variantPrice = Constant.productCommissionPrice(
                                      controller.vendorModel.value,
                                      productModel.itemAttribute!.variants!.firstWhere((e) => e.variantSku == controller.selectedVariants.join('-')).variantPrice ?? '0',
                                    );
                                  }

                                  Map<String, String> mapData = {};
                                  for (var element in productModel.itemAttribute!.attributes!) {
                                    mapData.addEntries([
                                      MapEntry(
                                        controller.attributesList.firstWhere((e) => e.id == element.attributeId).title.toString(),
                                        controller.selectedVariants[productModel.itemAttribute!.attributes!.indexOf(element)],
                                      ),
                                    ]);
                                  }

                                  VariantInfo variantInfo = VariantInfo(
                                    variantPrice: productModel.itemAttribute!.variants!.firstWhere((e) => e.variantSku == controller.selectedVariants.join('-')).variantPrice ?? '0',
                                    variantSku: controller.selectedVariants.join('-'),
                                    variantOptions: mapData,
                                    variantImage: productModel.itemAttribute!.variants!.firstWhere((e) => e.variantSku == controller.selectedVariants.join('-')).variantImage ?? '',
                                    variantId: productModel.itemAttribute!.variants!.firstWhere((e) => e.variantSku == controller.selectedVariants.join('-')).variantId ?? '0',
                                  );

                                  await controller.addToCart(
                                    productModel: productModel,
                                    price: variantPrice,
                                    discountPrice: "0",
                                    isIncrement: true,
                                    variantInfo: variantInfo,
                                    quantity: controller.quantity.value,
                                  );
                                }
                                controller.update();
                                Get.back();
                              },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// One row of the menu sliver: a category heading, or one of its products.
class _MenuRow {
  final VendorCategoryModel? category;
  final int count;
  final bool open;
  final ProductModel? product;

  const _MenuRow._({this.category, this.count = 0, this.open = true, this.product});

  factory _MenuRow.heading(VendorCategoryModel category, int count, bool open) => _MenuRow._(category: category, count: count, open: open);

  factory _MenuRow.product(ProductModel product) => _MenuRow._(product: product);
}

/// A category heading on the menu: its name, how many products it shows, and
/// a chevron that folds them away.
class _CategoryHeading extends StatelessWidget {
  final String title;
  final int count;
  final bool open;
  final VoidCallback onTap;

  const _CategoryHeading({required this.title, required this.count, required this.open, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Semantics(
      button: true,
      expanded: open,
      child: DsPressable(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Row(
            children: [
              Expanded(child: Text(title, style: t.title)),
              DsBadge(label: "$count", small: true),
              const DsGap(DsSpace.sm),
              AnimatedRotation(
                turns: open ? 0.5 : 0,
                duration: DsMotion.of(context, DsMotion.fast),
                child: Icon(Icons.expand_more_rounded, color: open ? c.brandStrong : c.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OptionChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _OptionChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Semantics(
      selected: selected,
      button: true,
      child: DsPressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: DsMotion.of(context, DsMotion.fast),
          constraints: const BoxConstraints(minHeight: 40),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: DsSpace.sm),
          decoration: BoxDecoration(
            color: selected ? c.brand : c.surfaceAlt,
            borderRadius: DsRadius.brPill,
            border: Border.all(color: selected ? c.brand : c.border),
          ),
          child: Text(label, overflow: TextOverflow.ellipsis, style: t.bodyStrong.withColor(selected ? c.onBrand : c.textPrimary)),
        ),
      ),
    );
  }
}
