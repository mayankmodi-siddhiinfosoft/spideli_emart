import 'package:spideliworker/constant/constants.dart';
import 'package:spideliworker/constant/show_toast_dialog.dart';
import 'package:spideliworker/controller/booking_details_controller.dart';
import 'package:spideliworker/model/onprovider_order_model.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/services/push_message.dart';
import 'package:spideliworker/themes/app_colors.dart';
import 'package:spideliworker/ui/booking_list/job_actions.dart';
import 'package:spideliworker/utils/dark_theme_provider.dart';
import 'package:spideliworker/utils/region_service.dart';
import 'package:spideliworker/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:spideliworker/themes/ds/ds.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

class CommonUI {
  /// Shared app bar. Constructor API and behaviour are unchanged (back tap
  /// runs [onBackTap] or `Get.back()`); visuals follow the design system:
  /// DS background, 48dp labelled back button, soft separator on scroll.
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
    final themeChange = Provider.of<DarkThemeProvider>(context);
    final isDark = themeChange.getTheme();
    final c = DsColors.resolve(isDark);
    // Default icon color follows the DS text color; an explicit iconColor is
    // still honoured in light mode (as before, dark mode always uses light).
    final Color backColor = isDark || iconColor == AppColors.assetColorLightGrey1000 ? c.textPrimary : iconColor;
    return AppBar(
      title: title ?? Text("", style: DsTypography.title.copyWith(color: textColor)),
      titleTextStyle: DsTypography.title.copyWith(color: c.textPrimary),
      backgroundColor: backgroundColor ?? c.background,
      foregroundColor: c.textPrimary,
      surfaceTintColor: Colors.transparent,
      automaticallyImplyLeading: isBack,
      elevation: 0,
      scrolledUnderElevation: 0.6,
      shadowColor: c.shadow.withValues(alpha: 0.25),
      systemOverlayStyle: isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      centerTitle: false,
      titleSpacing: isBack == true ? 0 : 16,
      leadingWidth: isBack ? 56 : null,
      leading: isBack
          ? DsBackButton(
              color: backColor,
              onPressed:
                  onBackTap ??
                  () {
                    Get.back();
                  },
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

  static void showAddExtraChargesDialog(BuildContext context, BookingDetailsController controller, OnProviderOrderModel onProviderOrder) {
    final RxBool sending = false.obs;
    Get.defaultDialog(
      title: 'Add Charges Detail'.tr,
      titleStyle: DsTypography.title.copyWith(color: DsColors.of(context).textPrimary),
      backgroundColor: DsColors.of(context).surfaceRaised,
      titlePadding: const EdgeInsets.fromLTRB(DsSpace.xl, DsSpace.xl, DsSpace.xl, 0),
      contentPadding: const EdgeInsets.fromLTRB(DsSpace.xs, 0, DsSpace.xs, DsSpace.lg),
      content: Column(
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
                style: DsTypography.bodyStrong.copyWith(color: DsColors.of(context).textPrimary),
                decoration: DsInputDecoration.of(context, hint: 'Description'.tr, prefixIcon: Icons.notes_rounded),
              ),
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
                style: DsTypography.bodyStrong.copyWith(color: DsColors.of(context).textPrimary).tabular,
                decoration: DsInputDecoration.of(
                  context,
                  hint: 'Extra Charges Amount'.tr,
                  prefix: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: 14),
                    child: Text(
                      (RegionService.currencyForRegion(onProviderOrder.regionId) ?? currencyData!).symbol.toString(),
                      style: DsTypography.label.copyWith(color: DsColors.of(context).textSecondary),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: DsSpace.xxl),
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
                      // After the write, never holding it up (event 10, customer).
                      JobActions.notifyCustomer(onProviderOrder, OnDemandEvent.serviceCharges);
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
      radius: DsRadius.xl,
    );
  }
}
