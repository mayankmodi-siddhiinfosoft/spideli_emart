import 'dart:async';

import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/constant/show_toast_dialog.dart';
import 'package:spideliprovider/controller/booking_details_controller.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/services/booking_notifier.dart';
import 'package:spideliprovider/services/booking_push.dart';
import 'package:spideliprovider/themes/app_colors.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

class CommonUI {
  /// Shared app bar. Visuals follow the design system (DS surface, title
  /// style, 48dp back button with a screen-reader label); the parameters and
  /// back behaviour (`onBackTap ?? Get.back()`) are unchanged.
  static AppBar customAppBar(
    BuildContext context, {
    Widget? title,
    bool isBack = true,
    Color? backgroundColor,
    Color iconColor = AppColors.assetColorLightGrey1000,
    Color textColor = AppColors.assetColorLightGrey600,
    List<Widget>? actions,
    Function()? onBackTap,
  }) {
    // Listen to the theme provider so the bar rebuilds on theme changes.
    Provider.of<DarkThemeProvider>(context);
    final c = context.dsColors;
    // The legacy default icon color is a mid grey; map it to the DS icon color
    // so it is readable in both light and dark mode.
    final resolvedIconColor = c.isDark ? c.textPrimary : (iconColor == AppColors.assetColorLightGrey1000 ? c.textPrimary : iconColor);
    return AppBar(
      title: title != null
          ? DefaultTextStyle.merge(style: DsTypography.title.copyWith(color: c.textPrimary), child: title)
          : Text(
              "",
              style: DsTypography.title.copyWith(color: textColor),
            ),
      backgroundColor: backgroundColor ?? c.background,
      surfaceTintColor: Colors.transparent,
      automaticallyImplyLeading: isBack,
      elevation: 0,
      scrolledUnderElevation: 0.6,
      centerTitle: false,
      titleSpacing: isBack == true ? 0 : 16,
      iconTheme: IconThemeData(color: resolvedIconColor),
      actionsIconTheme: IconThemeData(color: c.textPrimary),
      leading: isBack
          ? IconButton(
              tooltip: 'Back'.tr,
              onPressed: onBackTap ??
                  () {
                    Get.back();
                  },
              icon: Icon(Icons.arrow_back_rounded, color: resolvedIconColor),
            )
          : null,
      actions: actions,
    );
  }

  /// Closes [route] (a form whose late answer says it is done), also under another.
  static void closeIfOpen(ModalRoute<dynamic>? route) {
    final NavigatorState? navigator = route?.navigator;
    if (route == null || navigator == null || !route.isActive) return;
    route.isCurrent ? navigator.pop() : navigator.removeRoute(route);
  }

  static showAddExtraChargesDialog(BuildContext context, BookingDetailsController controller, OnProviderOrderModel onProviderOrder) {
    final c = context.dsColors;
    final RxBool sending = false.obs;
    Get.defaultDialog(
        title: 'Add Charges Detail'.tr,
        titleStyle: DsTypography.title.copyWith(color: c.textPrimary),
        titlePadding: const EdgeInsets.only(top: DsSpace.xxl, left: DsSpace.xxl, right: DsSpace.xxl),
        contentPadding: const EdgeInsets.only(bottom: DsSpace.xxl),
        backgroundColor: c.surfaceRaised,
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: double.infinity),
                child: Padding(
                  padding: const EdgeInsets.only(top: 16.0, right: 16.0, left: 16.0),
                  child: TextField(
                      controller: controller.descriptionController.value,
                      keyboardType: TextInputType.text,
                      maxLines: 1,
                      cursorColor: c.brand,
                      style: DsTypography.bodyStrong.copyWith(color: c.textPrimary),
                      decoration: DsInputDecoration.of(context, hint: 'Description'.tr, prefixIcon: Icons.notes_rounded)),
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: double.infinity),
                child: Padding(
                  padding: const EdgeInsets.only(top: 16.0, right: 16.0, left: 16.0),
                  child: TextField(
                      controller: controller.chargesController.value,
                      keyboardType: TextInputType.number,
                      maxLines: 1,
                      cursorColor: c.brand,
                      style: DsTypography.bodyStrong.tabular.copyWith(color: c.textPrimary),
                      decoration: DsInputDecoration.of(
                        context,
                        hint: 'Extra Charges Amount'.tr,
                        prefix: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          child: Text(
                            RegionService.currencyForBooking(onProviderOrder.regionId)?.symbol ?? currencyData?.symbol ?? "",
                            style: DsTypography.bodyStrong.copyWith(color: c.textSecondary),
                          ),
                        ),
                      )),
                ),
              ),
              const SizedBox(
                height: DsSpace.xxl,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Builder(
                  builder: (dialogContext) => Obx(
                    () => DsButton.primary(
                      label: 'Add'.tr,
                      icon: Icons.add_rounded,
                      expand: true,
                      loading: sending.value,
                      onPressed: () async {
                        if (sending.value) return;
                        final double amount = double.tryParse(controller.chargesController.value.text.trim().replaceAll(',', '.')) ?? 0;
                        if (amount <= 0) {
                          ShowToastDialog.showToast("Please enter an amount above zero".tr);
                          return;
                        }
                        // The dialog, when it is still the one on top at the end.
                        final ModalRoute<dynamic>? dialog = ModalRoute.of(dialogContext);
                        void done(ExtraCharge charge) {
                          onProviderOrder.extraChargesList = [...onProviderOrder.extraChargeItems, charge];
                          onProviderOrder.extraPaymentStatus = false;
                          // The write is done: the push never blocks or undoes it.
                          unawaited(BookingNotifier.notify(ProviderBookingAction.extraCharges, onProviderOrder));
                        }

                        // Known only later: the dialog must not add it a second time.
                        void late(ExtraCharge charge) {
                          done(charge);
                          controller.chargesController.value.clear();
                          controller.descriptionController.value.clear();
                          closeIfOpen(dialog);
                        }

                        sending.value = true;
                        ShowToastDialog.showLoader('Please wait...'.tr);
                        ExtraCharge? charge;
                        Object? failure;
                        try {
                          // Added after the booking's other charges (several are allowed).
                          charge = await FireStoreUtils.addExtraCharge(onProviderOrder.id, amount: amount, description: controller.descriptionController.value.text.trim(), onLate: late);
                        } catch (e) {
                          failure = e;
                        } finally {
                          sending.value = false;
                          ShowToastDialog.closeLoader();
                        }
                        if (charge == null) {
                          TransactionGuard.show(failure!, refused: "Something went wrong, please try again.");
                          return;
                        }
                        done(charge);
                        controller.chargesController.value.clear();
                        controller.descriptionController.value.clear();
                        if (dialog?.isCurrent ?? false) Get.back();
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        radius: DsRadius.xl);
  }
}
