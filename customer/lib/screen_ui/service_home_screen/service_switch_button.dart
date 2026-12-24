import 'package:customer/constant/constant.dart';
import 'package:customer/controllers/service_list_controller.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/service_home_screen/more_services_sheet.dart';
import 'package:customer/screen_ui/service_home_screen/service_list_screen.dart';
import 'package:customer/themes/ds/components/ds_buttons.dart';
import 'package:customer/utils/finance_section.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Client point 110 (24 Dec 2026): from inside a service, open another one
/// without going back to the home screen first. The button sits in each
/// service home's header and opens the "All services" sheet of the home.
class ServiceSwitchButton extends StatelessWidget {
  /// The service shown now; choosing it again only closes the sheet.
  final String? currentSectionId;

  /// White on the brand-coloured (hero) headers.
  final Color? color;

  /// The look of the header's other round buttons (the multi-vendor homes).
  final DsIconButtonVariant variant;
  final double size;

  const ServiceSwitchButton({super.key, this.currentSectionId, this.color, this.variant = DsIconButtonVariant.plain, this.size = 40});

  @override
  Widget build(BuildContext context) {
    return DsIconButton(
      key: const Key('service_switch'),
      icon: Icons.apps_rounded,
      semanticLabel: "Switch service".tr,
      color: color,
      variant: variant,
      size: size,
      onPressed: () => ServiceSwitch.open(context, currentSectionId: currentSectionId ?? Constant.sectionConstantModel?.id),
    );
  }
}

abstract final class ServiceSwitch {
  /// The id the routes of `ServiceListScreen` get from GetX.
  static const String listRoute = '/ServiceListScreen';

  /// Opens the services sheet over the current service.
  static Future<void> open(BuildContext context, {String? currentSectionId}) async {
    final ServiceListController controller = await _listController();
    if (!context.mounted) return;
    await MoreServicesSheet.show(
      context,
      controller: controller,
      isDark: Theme.of(context).brightness == Brightness.dark,
      onOpen: (SectionModel section) => switchTo(section, currentSectionId: currentSectionId),
    );
  }

  /// What choosing [section] does: nothing for the service already open;
  /// otherwise back to the services list, then the chosen service opens from
  /// there exactly as from the home (its taxes, cart check and login), so
  /// Back from it still lands on the home.
  static Future<void> switchTo(SectionModel section, {String? currentSectionId}) async {
    if (isSameService(section, currentSectionId)) return;
    // The cart alert, asked here before leaving this service: Cancel keeps
    // the customer where they are (it used to land them on the home).
    final ServiceListController asker = await _listController();
    if (await asker.cartHoldsOtherService(section)) {
      if (!await asker.askToEmptyCart()) return;
      await asker.emptyCart();
    }
    Get.until((route) => route.isFirst);
    if (Get.currentRoute != listRoute || !Get.isRegistered<ServiceListController>()) {
      // The service was opened in place of the list (e.g. after the cart
      // alert): put the list back first, with a fresh controller of its own.
      if (Get.isRegistered<ServiceListController>()) await Get.delete<ServiceListController>(force: true);
      Get.offAll(() => const ServiceListScreen());
      await WidgetsBinding.instance.endOfFrame;
    }
    final ServiceListController controller = Get.isRegistered<ServiceListController>() ? Get.find<ServiceListController>() : Get.put(ServiceListController());
    final BuildContext? context = Get.context;
    if (context == null || !context.mounted) return;
    await controller.onServiceTap(context, section);
  }

  /// Spideli Finance passes [FinanceSection.flag]: its section may be the
  /// admin's or the built-in one.
  static bool isSameService(SectionModel section, String? currentSectionId) {
    if (currentSectionId == null || currentSectionId.isEmpty) return false;
    if (currentSectionId == FinanceSection.flag) return FinanceSection.isFinance(section);
    return section.id == currentSectionId;
  }

  /// The home's controller while the home is under this service (the usual
  /// case); otherwise one made for the sheet only, not registered.
  static Future<ServiceListController> _listController() async {
    if (Get.isRegistered<ServiceListController>()) {
      final ServiceListController controller = Get.find<ServiceListController>();
      if (controller.isLoading.value) {
        await controller.isLoading.stream.firstWhere((loading) => !loading).timeout(const Duration(seconds: 15), onTimeout: () => false);
      }
      return controller;
    }
    final ServiceListController controller = ServiceListController();
    await controller.loadData();
    return controller;
  }
}
