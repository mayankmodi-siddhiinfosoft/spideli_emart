import 'package:driver/app/company_routes/handovers_screen.dart';
import 'package:driver/app/company_routes/my_routes_screen.dart';
import 'package:driver/services/company_route_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4 3):
// the drawer entries. An approved delivery company (not a Real Estate one
// only) gets "My routes" and "Handovers"; a driver of a company gets
// "Parcels to collect". Only where the region turned routes between
// companies on (`regions.companyRoutes.enabled`).

/// The owner drawer's "Company routes" group.
class CrOwnerMenu extends StatefulWidget {
  const CrOwnerMenu({super.key});

  @override
  State<CrOwnerMenu> createState() => _CrOwnerMenuState();
}

class _CrOwnerMenuState extends State<CrOwnerMenu> {
  late final Future<bool> _offered = CompanyRouteService.offeredToMe(asOwner: true).catchError((Object e) => false);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _offered,
      builder: (context, s) {
        if (s.data != true) return const SizedBox.shrink();
        return DsTileGroup(
          title: 'Company routes'.tr,
          children: [
            DsListTile(
              key: const Key('cr_menu_routes'),
              leadingIcon: Icons.alt_route_rounded,
              title: 'My routes'.tr,
              showChevron: true,
              onTap: () {
                Get.back();
                Get.to(() => const CrMyRoutesScreen());
              },
            ),
            DsListTile(
              key: const Key('cr_menu_handovers'),
              leadingIcon: Icons.swap_horiz_rounded,
              title: 'Handovers'.tr,
              showChevron: true,
              onTap: () {
                Get.back();
                Get.to(() => const CrHandoversScreen());
              },
            ),
          ],
        );
      },
    );
  }
}

/// The parcel drawer's "Parcels to collect" for a company's driver.
class CrDriverMenu extends StatefulWidget {
  const CrDriverMenu({super.key});

  @override
  State<CrDriverMenu> createState() => _CrDriverMenuState();
}

class _CrDriverMenuState extends State<CrDriverMenu> {
  late final Future<bool> _offered = CompanyRouteService.offeredToMe(asOwner: false).catchError((Object e) => false);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _offered,
      builder: (context, s) {
        if (s.data != true) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.lg),
          child: DsTileGroup(
            title: 'Company routes'.tr,
            children: [
              DsListTile(
                key: const Key('cr_menu_collect'),
                title: 'Parcels to collect'.tr,
                leadingIcon: Icons.inventory_2_outlined,
                leadingTone: DsTone.brand,
                showChevron: true,
                onTap: () {
                  Get.back();
                  Get.to(() => const CrCollectionsScreen());
                },
              ),
            ],
          ),
        );
      },
    );
  }
}
