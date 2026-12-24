import 'package:driver/app/widgets/dashboard_back.dart';
import 'package:driver/app/widgets/export_orders_pdf_button.dart';
import 'package:driver/controllers/owner_order_list_controller.dart';
import 'package:driver/services/order_history_export_service.dart';
import 'package:driver/app/parcel_screen/parcel_tracking/parcel_run_screen.dart';
import 'package:driver/app/widgets/delete_account_flow.dart';
import 'package:driver/app/change_language/change_language_screen.dart';
import 'package:driver/app/change_password_screen/change_password_screen.dart';
import 'package:driver/app/chat_screens/driver_inbox_screen.dart';
import 'package:driver/app/edit_profile_screen/edit_profile_screen.dart';
import 'package:driver/app/change_section_screen/change_section_screen.dart';
import 'package:driver/app/owner_screen/carrier_settings_screen.dart';
import 'package:driver/app/owner_screen/company_reports_screen.dart';
import 'package:driver/app/owner_screen/owner_cash_settlements_screen.dart';
import 'package:driver/app/owner_screen/owner_driver_verification_list_screen.dart';
import 'package:driver/app/owner_screen/driver_location_screen.dart';
import 'package:driver/app/owner_screen/owner_home_screen.dart';
import 'package:driver/app/company_routes/company_route_menus.dart';
import 'package:driver/app/real_estate_owner/re_owner_agencies_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_leases_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_projects_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_properties_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_region_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_repairs_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_requests_screen.dart';
import 'package:driver/app/real_estate_owner/re_owner_statements_screen.dart';
import 'package:driver/services/online_status_rules.dart';
import 'package:driver/app/terms_and_condition/terms_and_condition_screen.dart';
import 'package:driver/app/verification_screen/verification_screen.dart';
import 'package:driver/app/wallet_screen/wallet_screen.dart';
import 'package:driver/app/withdraw_method_setup_screens/withdraw_method_setup_screen.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/controllers/owner_dashboard_controller.dart';
import 'package:driver/themes/custom_dialog_box.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/themes/theme_controller.dart';
import 'package:flutter/material.dart';
import 'package:driver/utils/carrier_setup_form.dart';
import 'package:driver/utils/account_status.dart';
import 'package:driver/utils/driver_verified_badge.dart';
import 'package:get/get.dart';

import 'owner_order_list.dart';
import 'package:driver/controllers/dash_board_controller.dart';
import 'package:driver/widget/app_link_actions.dart';

/// Archetype K – drawer shell for the fleet / company owner.
class OwnerDashboardScreen extends StatelessWidget {
  const OwnerDashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeController = Get.find<ThemeController>();
    return Obx(() {
      themeController.isDark.value;
      final c = context.dsColors;
      final t = context.dsText;
      return GetX(
        init: OwnerDashboardController(),
        builder: (controller) {
          return Scaffold(
            backgroundColor: c.background,
            drawerEnableOpenDragGesture: false,
            appBar: DsAppBar(
              showBack: false,
              titleWidget: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Welcome Back 👋'.tr, style: t.caption),
                  AccountName(
                    mark: DriverVerifiedBadge.mark(controller.userModel.value),
                    child: Text(
                      Constant.userModel!.fullName().tr,
                      style: t.titleSm,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  )
                ],
              ),
              actions: [
                // Fleet order history: export a period to PDF, for the
                // driver picked in the list's filter (all drivers otherwise).
                if (controller.drawerIndex.value == 1) ...[
                  ExportOrdersPdfButton(
                    scope: () => OwnerExportScope(
                      driver: Get.isRegistered<OwnerOrderListController>() ? Get.find<OwnerOrderListController>().selectedDriver.value : null,
                    ),
                  ),
                  const DsGap(DsSpace.sm),
                ],
                DsIconButton(
                  icon: Icons.location_on_outlined,
                  semanticLabel: 'Driver Locations'.tr,
                  variant: DsIconButtonVariant.tonal,
                  onPressed: () {
                    Get.to(() => const DriverLocationScreen());
                  },
                ),
                const DsGap(DsSpace.sm),
                Constant.userModel?.vendorID?.isEmpty == true
                    ? DsIconButton(
                        icon: Icons.account_balance_wallet_outlined,
                        semanticLabel: 'Wallet'.tr,
                        variant: DsIconButtonVariant.tonal,
                        onPressed: () {
                          Get.to(const WalletScreen(isAppBarShow: true));
                        },
                      )
                    : const SizedBox(),
                const DsGap(DsSpace.sm),
                DsIconButton(
                  icon: Icons.person_outline_rounded,
                  semanticLabel: 'Profile'.tr,
                  variant: DsIconButtonVariant.tonal,
                  onPressed: () {
                    Get.to(const EditProfileScreen());
                  },
                ),
                const DsGap(DsSpace.sm),
              ],
              leading: Builder(builder: (context) {
                return Padding(
                  padding: const EdgeInsets.all(DsSpace.sm),
                  child: DsIconButton(
                    icon: Icons.menu_rounded,
                    semanticLabel: 'Menu'.tr,
                    variant: DsIconButtonVariant.tonal,
                    onPressed: () {
                      Scaffold.of(context).openDrawer();
                    },
                  ),
                );
              }),
            ),
            drawer: const DrawerView(),
            body: DashboardBack(
              atHome: controller.drawerIndex.value == 0,
              toHome: () => controller.drawerIndex.value = 0,
              child: controller.drawerIndex.value == 0
                  ? const OwnerHomeScreen()
                  : controller.drawerIndex.value == 1
                      ? OwnerOrderListScreen()
                      : controller.drawerIndex.value == 2
                          ? const WalletScreen(
                              isAppBarShow: false,
                            )
                          : controller.drawerIndex.value == 3
                              ? const WithdrawMethodSetupScreen()
                              : controller.drawerIndex.value == 4
                                  ? const VerificationScreen()
                                  : controller.drawerIndex.value == 5
                                      ? const DriverInboxScreen()
                                      : controller.drawerIndex.value == 6
                                          ? const ChangeLanguageScreen()
                                          : controller.drawerIndex.value == 7
                                              ? const TermsAndConditionScreen(type: "temsandcondition")
                                              : controller.drawerIndex.value == 8
                                                  ? const TermsAndConditionScreen(type: "privacy")
                                                  // 9: Change Password (this menu has no Help &
                                                  // Support, so its items sit one lower than the
                                                  // delivery dashboard's). It opened Terms before.
                                                  : ChangePasswordScreen(),
            ),
          );
        },
      );
    });
  }
}

class DrawerView extends StatelessWidget {
  const DrawerView({super.key});

  @override
  Widget build(BuildContext context) {
    final themeController = Get.find<ThemeController>();
    return Obx(() {
      themeController.isDark.value;
      final c = context.dsColors;
      final t = context.dsText;
      return GetX(
          init: OwnerDashboardController(),
          builder: (controller) {
            return Drawer(
              backgroundColor: c.background,
              child: Padding(
                padding: EdgeInsets.only(top: MediaQuery.of(context).viewPadding.top + DsSpace.xl, left: DsSpace.lg, right: DsSpace.lg),
                child: ListView(
                  padding: EdgeInsets.zero,
                  children: <Widget>[
                    DsCard(
                      padding: const EdgeInsets.all(DsSpace.md),
                      child: Row(
                        children: [
                          DsAvatar(
                            imageUrl: Constant.userModel == null ? "" : Constant.userModel!.profilePictureURL.toString(),
                            name: Constant.userModel?.fullName(),
                            size: 55,
                            ring: true,
                          ),
                          const DsGap(DsSpace.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text.rich(
                                  TextSpan(children: [
                                    TextSpan(text: Constant.userModel!.fullName().tr),
                                    AccountBadge.span(DriverVerifiedBadge.mark(controller.userModel.value), size: 18),
                                  ]),
                                  style: t.title,
                                ),
                                Text('${Constant.userModel!.email}'.tr, style: t.bodySm),
                              ],
                            ),
                          ),
                          DsBadge(label: 'Fleet Owner'.tr, tone: DsTone.brand, small: true),
                        ],
                      ),
                    ),
                    const DsGap(DsSpace.lg),
                    DsTileGroup(
                      title: 'About App'.tr,
                      children: [
                        DsListTile(
                          leadingIcon: Icons.home_outlined,
                          title: 'Home'.tr,
                          showChevron: true,
                          onTap: () {
                            Get.back();
                            controller.drawerIndex.value = 0;
                          },
                        ),
                        DsListTile(
                          leadingIcon: Icons.grid_view_rounded,
                          title: 'Change Section'.tr,
                          showChevron: true,
                          onTap: () {
                            Get.back();
                            Get.to(() => const ChangeSectionScreen());
                          },
                        ),
                        DsListTile(
                          leadingIcon: Icons.receipt_long_outlined,
                          title: 'Orders'.tr,
                          showChevron: true,
                          onTap: () {
                            Get.back();
                            controller.drawerIndex.value = 1;
                          },
                        ),
                        DsListTile(
                          leadingIcon: Icons.qr_code_scanner_rounded,
                          title: 'Parcel run'.tr,
                          showChevron: true,
                          onTap: () {
                            Get.back();
                            Get.to(() => const ParcelRunScreen());
                          },
                        ),
                        // The owner's "Carrier settings" (brief 12 Oct section 6):
                        // only for a company registered with the Parcel service.
                        Obx(() {
                          final owner = controller.userModel.value;
                          if (!CarrierSetupForm.offersCarrier(isOwner: owner.isOwner == true, serviceTypes: owner.serviceTypes)) {
                            return const SizedBox.shrink();
                          }
                          return DsListTile(
                            leadingIcon: Icons.local_shipping_outlined,
                            title: 'Carrier settings'.tr,
                            showChevron: true,
                            onTap: () {
                              Get.back();
                              Get.to(() => const CarrierSettingsScreen());
                            },
                          );
                        }),
                        DsListTile(
                          leadingIcon: Icons.verified_user_outlined,
                          title: 'Driver Verification'.tr,
                          showChevron: true,
                          onTap: () {
                            Get.back();
                            Get.to(() => const OwnerDriverVerificationListScreen());
                          },
                        ),
                        DsListTile(
                          leadingIcon: Icons.analytics_outlined,
                          title: 'Reports & Performance'.tr,
                          showChevron: true,
                          onTap: () {
                            Get.back();
                            Get.to(() => const CompanyReportsScreen());
                          },
                        ),
                        DsListTile(
                          leadingIcon: Icons.account_balance_outlined,
                          title: 'Cash Settlements'.tr,
                          showChevron: true,
                          onTap: () {
                            Get.back();
                            Get.to(() => const OwnerCashSettlementsScreen());
                          },
                        ),
                        if (Constant.userModel?.vendorID?.isEmpty == true)
                          DsListTile(
                            leadingIcon: Icons.account_balance_wallet_outlined,
                            title: 'Wallet'.tr,
                            showChevron: true,
                            onTap: () {
                              Get.back();
                              controller.drawerIndex.value = 2;
                            },
                          ),
                        if (Constant.userModel?.vendorID?.isEmpty == true)
                          DsListTile(
                            leadingIcon: Icons.settings_outlined,
                            title: 'Withdrawal Method'.tr,
                            showChevron: true,
                            onTap: () {
                              Get.back();
                              controller.drawerIndex.value = 3;
                            },
                          ),
                        // Always reachable (client point 25).
                          DsListTile(
                            leadingIcon: Icons.assignment_outlined,
                            leadingTone: DsTone.warning,
                            title: 'Document Verification'.tr,
                            showChevron: true,
                            onTap: () {
                              Get.back();
                              controller.drawerIndex.value = 4;
                            },
                          ),
                      ],
                    ),
                    // Routes between companies (COMPANY-ROUTES-4 3.1): an approved
                    // delivery company, where its region turned them on.
                    const CrOwnerMenu(),
                    // Spideli Real Estate (spec RE 5): an owner with the Real
                    // Estate service besides delivery ones reaches its pages here
                    // (an owner with Real Estate only has the owner mode).
                    Obx(() {
                      if (!OnlineStatusRules.hasRealEstate(controller.userModel.value.serviceModules)) return const SizedBox.shrink();
                      return DsTileGroup(
                        title: 'Real Estate'.tr,
                        children: [
                          DsListTile(
                            leadingIcon: Icons.home_work_outlined,
                            title: 'My properties'.tr,
                            showChevron: true,
                            onTap: () {
                              Get.back();
                              Get.to(() => const ReOwnerPropertiesScreen(standalone: true));
                            },
                          ),
                          DsListTile(
                            leadingIcon: Icons.assignment_outlined,
                            title: 'Requests received'.tr,
                            showChevron: true,
                            onTap: () {
                              Get.back();
                              Get.to(() => const ReOwnerRequestsScreen(standalone: true));
                            },
                          ),
                          DsListTile(
                            leadingIcon: Icons.place_outlined,
                            title: 'Region and address'.tr,
                            showChevron: true,
                            onTap: () {
                              Get.back();
                              Get.to(() => const ReOwnerRegionScreen(standalone: true));
                            },
                          ),
                          // Phase 2 (RE4-RE9): the management pages.
                          for (final (IconData icon, String title, Widget Function() page) p in <(IconData, String, Widget Function())>[
                            (Icons.apartment_rounded, 'Agency management', () => const ReOwnerAgenciesScreen(standalone: true)),
                            (Icons.key_outlined, 'Leases and rents', () => const ReOwnerLeasesScreen(standalone: true)),
                            (Icons.handyman_outlined, 'Repairs and reports', () => const ReOwnerRepairsScreen(standalone: true)),
                            (Icons.construction_rounded, 'My projects', () => const ReOwnerProjectsScreen(standalone: true)),
                            (Icons.receipt_long_outlined, 'Monthly statements', () => const ReOwnerStatementsScreen(standalone: true)),
                          ])
                            DsListTile(
                              leadingIcon: p.$1,
                              title: p.$2.tr,
                              showChevron: true,
                              onTap: () {
                                Get.back();
                                Get.to(p.$3);
                              },
                            ),
                        ],
                      );
                    }),
                    // Inbox stays hidden (as before); kept outside the group so it
                    // does not leave an empty divider in the card.
                    Visibility(
                      visible: false,
                      child: DsListTile(
                        leadingIcon: Icons.forum_outlined,
                        title: 'Inbox'.tr,
                        showChevron: true,
                        onTap: () {
                          Get.back();
                          controller.drawerIndex.value = 5;
                        },
                      ),
                    ),
                    DsTileGroup(
                      title: 'App Preferences'.tr,
                      children: [
                        DsListTile(
                          leadingIcon: Icons.translate_rounded,
                          title: 'Change Language'.tr,
                          showChevron: true,
                          onTap: () {
                            Get.back();
                            controller.drawerIndex.value = 6;
                          },
                        ),
                        DsListTile(
                          leadingIcon: Icons.dark_mode_outlined,
                          title: 'Dark Mode'.tr,
                          trailing: Switch(
                            value: controller.isDarkModeSwitch.value,
                            onChanged: (value) {
                              controller.toggleDarkMode(value);
                            },
                          ),
                        ),
                      ],
                    ),
                    DsTileGroup(
                      title: 'Social'.tr,
                      children: [
                        DsListTile(
                          leadingIcon: Icons.ios_share_rounded,
                          title: 'Share app'.tr,
                          showChevron: true,
                          onTap: () {
                            Get.back();
                            AppLinkActions.share();
                          },
                        ),
                        DsListTile(
                          leadingIcon: Icons.star_outline_rounded,
                          title: 'Rate the app'.tr,
                          showChevron: true,
                          onTap: () {
                            Get.back();
                            AppLinkActions.rate();
                          },
                        ),
                      ],
                    ),
                    DsTileGroup(
                      title: 'Legal'.tr,
                      children: [
                        DsListTile(
                          leadingIcon: Icons.description_outlined,
                          title: 'Terms and Conditions'.tr,
                          showChevron: true,
                          onTap: () {
                            Get.back();
                            controller.drawerIndex.value = 7;
                          },
                        ),
                        DsListTile(
                          leadingIcon: Icons.privacy_tip_outlined,
                          leadingTone: DsTone.danger,
                          title: 'Privacy Policy'.tr,
                          showChevron: true,
                          onTap: () {
                            Get.back();
                            controller.drawerIndex.value = 8;
                          },
                        ),
                        if (Constant.userModel?.provider != 'apple' && Constant.userModel?.provider != 'google')
                          DsListTile(
                            leadingIcon: Icons.mail_outline_rounded,
                            title: 'Change Password'.tr,
                            showChevron: true,
                            onTap: () {
                              Get.back();
                              controller.drawerIndex.value = 9;
                            },
                          ),
                      ],
                    ),
                    DsTileGroup(
                      children: [
                        DsListTile(
                          leadingIcon: Icons.logout_rounded,
                          title: 'Log out'.tr,
                          destructive: true,
                          showChevron: true,
                          onTap: () {
                            Get.back();
                            showDialog(
                                context: context,
                                builder: (BuildContext context) {
                                  return CustomDialogBox(
                                    title: "Log out".tr,
                                    descriptions: "Are you sure you want to log out? You will need to enter your credentials to log back in.".tr,
                                    positiveString: "Log out".tr,
                                    negativeString: "Cancel".tr,
                                    positiveClick: () async {
                                      await DriverSessions.signOutToLogin();
                                    },
                                    negativeClick: () {
                                      Get.back();
                                    },
                                    img: Image.asset(
                                      'assets/images/ic_logout.gif',
                                      height: 50,
                                      width: 50,
                                    ),
                                  );
                                });
                          },
                        ),
                        if (controller.userModel.value.canDeleteOwnAccount)
                          DsListTile(
                            leadingIcon: Icons.delete_outline_rounded,
                            title: 'Delete Account'.tr,
                            destructive: true,
                            onTap: DeleteAccountFlow.start,
                          ),
                      ],
                    ),
                    const DsGap(DsSpace.md),
                    Center(
                      child: Text("V : ${Constant.appVersion}", textAlign: TextAlign.center, style: t.caption),
                    ),
                    const DsGap(DsSpace.md),
                  ],
                ),
              ),
            );
          });
    });
  }
}
