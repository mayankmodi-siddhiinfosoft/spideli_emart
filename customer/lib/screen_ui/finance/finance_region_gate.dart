import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_region_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spideli Finance where the customer's region does not offer it
/// ([FinanceRegionStatus.notOffered]), or where the app cannot tell the
/// region ([FinanceRegionStatus.unresolved]); [onRetry] resolves it again, and
/// the customer can choose another region.
class FinanceRegionUnavailable extends StatelessWidget {
  final FinanceRegionPick pick;
  final VoidCallback onRetry;

  const FinanceRegionUnavailable({super.key, required this.pick, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final bool unresolved = pick.status == FinanceRegionStatus.unresolved;
    return FinScaffold(
      title: "Spideli Finance".tr,
      body: FinBody(children: [
        FinState.empty(
          unresolved ? Icons.location_searching_rounded : Icons.public_off_rounded,
          unresolved ? "We could not tell which region you are in.".tr : "Spideli Finance is not available in this region.".tr,
          message: unresolved
              ? "Choose your delivery location, then try again.".tr
              : "It will appear here as soon as it opens where you are.".tr,
          actionLabel: "Try again".tr,
          onAction: onRetry,
        ),
        if (FinanceRegion.regions.isNotEmpty) DsButton.ghost(label: "Change region".tr, expand: true, onPressed: chooseFinanceRegion),
      ]),
    );
  }
}

/// The Finance region in use (its settings, limits and fees apply, and the
/// wallet shows its currency), on the Profile tab; a tap changes it.
class FinanceRegionTile extends StatelessWidget {
  const FinanceRegionTile({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<FinanceRegionPick>(
      stream: FinanceRegion.watch(),
      builder: (context, snap) {
        final pick = snap.data;
        final String? id = pick?.regionId;
        if (pick == null || id == null) return const SizedBox.shrink();
        final String currency = RegionService.currencyForRegion(id)?.code ?? '';
        final bool canSwitch = FinanceRegion.regions.length > 1;
        return FinListTile(
          icon: Icons.public_rounded,
          iconTone: DsTone.brand,
          title: "Region".tr,
          subtitle: [FinanceRegion.nameOf(id), if (currency.isNotEmpty) currency].join(' · '),
          chevron: canSwitch,
          onTap: canSwitch ? chooseFinanceRegion : null,
        );
      },
    );
  }
}

/// The customer chooses the region Spideli Finance works in (client point 97):
/// any published region, or where they are. A region without Finance says so
/// ([FinanceRegionUnavailable]), with this same choice to come back.
Future<void> chooseFinanceRegion() async {
  final String? own = FinanceRegion.chosenId;
  // A region's id, or '' for where the customer is.
  final String? chosen = await finSheet<String>(
    title: "Region".tr,
    child: Builder(builder: (context) {
      Widget option({required bool on, required String title, String? subtitle, required String result}) => FinListTile(
            icon: on ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
            iconTone: on ? DsTone.brand : DsTone.neutral,
            title: title,
            subtitle: subtitle,
            onTap: () => Get.back(result: result),
          );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: DsSpace.sm),
            child: Text(
              "The services, limits and fees of the region you choose apply, and your wallet shows its currency.".tr,
              style: DsTypography.caption.copyWith(color: DsColors.of(context).textSecondary),
            ),
          ),
          option(on: own == null, title: "Use my location".tr, result: ''),
          for (final r in FinanceRegion.regions)
            option(
              on: r.id == own,
              title: FinanceRegion.nameOf(r.id!),
              subtitle: [
                RegionService.currencyForRegion(r.id)?.code ?? '',
                if (!FinanceRegion.offersFinance(r.id!)) "Spideli Finance is not available".tr,
              ].where((s) => s.isNotEmpty).join(' · '),
              result: r.id!,
            ),
        ],
      );
    }),
  );
  if (chosen != null && chosen != (own ?? '')) await FinanceRegion.choose(chosen.isEmpty ? null : chosen);
}
