import 'package:driver/app/real_estate_owner/re_owner_widgets.dart';
import 'package:driver/app/real_estate_owner/re_property_form_screen.dart';
import 'package:driver/controllers/real_estate_owner_controller.dart';
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/models/real_estate_records.dart';
import 'package:driver/services/real_estate_owner_records_service.dart';
import 'package:driver/services/real_estate_owner_service.dart';
import 'package:driver/utils/real_estate_records_rules.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 5.2): the
/// owner mode's home. Whether the owner is approved (else what to do), their
/// properties by status, how many an agency manages for them, the new
/// requests they answer, and the management pages (RE4-RE9) with what waits
/// for them: repairs to approve, an agency's projects to answer.
///
/// Archetype **D - dashboard**.
class ReOwnerHomeScreen extends StatefulWidget {
  /// Opens a drawer page ([ReOwnerPage]).
  final ValueChanged<int> onOpen;

  const ReOwnerHomeScreen({super.key, required this.onOpen});

  @override
  State<ReOwnerHomeScreen> createState() => _ReOwnerHomeScreenState();
}

class _ReOwnerHomeScreenState extends State<ReOwnerHomeScreen> {
  late Stream<ReOwnerProfile?> _profile = RealEstateOwnerService.profile();
  late Stream<List<ReProperty>> _properties = RealEstateOwnerService.myProperties();
  late Stream<List<ReRequest>> _requests = RealEstateOwnerService.requestsToAnswer();
  late Stream<List<ReRepair>> _repairs = ReOwnerRecordsService.myRepairs();
  late Stream<List<ReProject>> _projects = ReOwnerRecordsService.myProjects();

  Future<void> _refresh() async {
    setState(() {
      _profile = RealEstateOwnerService.profile();
      _properties = RealEstateOwnerService.myProperties();
      _requests = RealEstateOwnerService.requestsToAnswer();
      _repairs = ReOwnerRecordsService.myRepairs();
      _projects = ReOwnerRecordsService.myProjects();
    });
  }

  /// The management pages (RE4-RE9), with what waits for the owner. A page
  /// that cannot be read still opens (it shows its own error).
  Widget _management() {
    return StreamBuilder<List<ReRepair>>(
      stream: _repairs,
      builder: (context, repairsSnap) => StreamBuilder<List<ReProject>>(
        stream: _projects,
        builder: (context, projectsSnap) {
          final int repairs = (repairsSnap.data ?? const <ReRepair>[]).where((r) => r.waitingForOwner).length;
          final int projects = (projectsSnap.data ?? const <ReProject>[]).where(ReProjectRules.waitingForOwner).length;
          Widget? badge(int n) => n == 0 ? null : DsBadge(key: ValueKey('re_owner_waiting_$n'), label: '$n', tone: DsTone.warning, style: DsBadgeStyle.solid, small: true);
          DsListTile tile(int page, IconData icon, String title, String subtitle, {int waiting = 0, Key? key}) => DsListTile(
                key: key,
                leadingIcon: icon,
                leadingTone: waiting > 0 ? DsTone.warning : DsTone.brand,
                title: title,
                subtitle: subtitle,
                trailing: badge(waiting),
                showChevron: true,
                onTap: () => widget.onOpen(page),
              );
          return DsTileGroup(children: [
            tile(ReOwnerPage.agencies, Icons.apartment_rounded, "Agency management".tr, "Hand a property to an agency, or take it back.".tr, key: const Key('re_owner_home_agencies')),
            tile(ReOwnerPage.leases, Icons.key_outlined, "Leases and rents".tr, "Your tenants' leases and each month's rent.".tr, key: const Key('re_owner_home_leases')),
            tile(ReOwnerPage.repairs, Icons.handyman_outlined, "Repairs and reports".tr, repairs > 0 ? "Repairs wait for your approval.".tr : "The repairs and your tenants' reports.".tr,
                waiting: repairs, key: const Key('re_owner_home_repairs')),
            tile(ReOwnerPage.projects, Icons.construction_rounded, "My projects".tr, projects > 0 ? "An agency's project waits for your answer.".tr : "Your construction projects and their units.".tr,
                waiting: projects, key: const Key('re_owner_home_projects')),
            tile(ReOwnerPage.statements, Icons.receipt_long_outlined, "Monthly statements".tr, "What each month's rents brought you.".tr, key: const Key('re_owner_home_statements')),
          ]);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return StreamBuilder<ReOwnerProfile?>(
      stream: _profile,
      builder: (context, profileSnap) {
        final ReOwnerProfile? me = profileSnap.data;
        return StreamBuilder<List<ReProperty>>(
          stream: _properties,
          builder: (context, propertiesSnap) {
            return StreamBuilder<List<ReRequest>>(
              stream: _requests,
              builder: (context, requestsSnap) {
                if (profileSnap.hasError || propertiesSnap.hasError || requestsSnap.hasError) {
                  return DsErrorState(message: "Could not load your properties. Check your connection and try again.".tr, onRetry: _refresh);
                }
                if ((!profileSnap.hasData && profileSnap.connectionState == ConnectionState.waiting) || !propertiesSnap.hasData || !requestsSnap.hasData) {
                  return const Padding(padding: EdgeInsets.all(DsSpace.lg), child: DsSkeletonDashboard());
                }
                final List<ReProperty> properties = propertiesSnap.data!;
                final List<ReRequest> requests = requestsSnap.data!;
                final List<ReProperty> own = properties.where((p) => !p.managedByAgency).toList();
                int count(Set<String> statuses) => own.where((p) => statuses.contains(p.status)).length;
                final int agency = properties.length - own.length;
                final List<ReRequest> fresh = requests.where((r) => r.status == ReRequestStatus.newRequest).toList();
                final Map<String, String> titles = {for (final p in properties) p.id: p.title};
                return RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
                    children: [
                      if (me != null && !me.approved)
                        DsInlineAlert(
                          key: const Key('re_owner_waiting'),
                          tone: DsTone.warning,
                          title: "Waiting for approval".tr,
                          message: "Your account is waiting for the admin's check: send your documents. Your properties are published only after it.".tr,
                          actionLabel: "Send my documents".tr,
                          onAction: () => widget.onOpen(ReOwnerPage.documents),
                        )
                      else if (me != null)
                        DsInlineAlert(tone: DsTone.success, message: "Your account is approved: your properties are published once the admin has checked them.".tr),
                      if (me != null && me.regionId.isEmpty) ...[
                        const DsGap(DsSpace.sm),
                        DsInlineAlert(
                          tone: DsTone.danger,
                          message: "Choose your region before adding a property: its prices are in the region's currency.".tr,
                          actionLabel: "Choose my region".tr,
                          onAction: () => widget.onOpen(ReOwnerPage.regionAndAddress),
                        ),
                      ],
                      DsSectionHeader(title: "My properties".tr, icon: Icons.home_work_outlined, actionLabel: "See all".tr, onAction: () => widget.onOpen(ReOwnerPage.properties)),
                      GridView.count(
                        crossAxisCount: 2,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: DsSpace.md,
                        crossAxisSpacing: DsSpace.md,
                        childAspectRatio: 1.5,
                        children: [
                          DsStatTile(label: "Published".tr, value: '${count({ReStatus.published})}', icon: Icons.public_rounded, tone: DsTone.success, onTap: () => widget.onOpen(ReOwnerPage.properties)),
                          DsStatTile(label: "Waiting for review".tr, value: '${count({ReStatus.pending})}', icon: Icons.hourglass_top_rounded, tone: DsTone.info, onTap: () => widget.onOpen(ReOwnerPage.properties)),
                          DsStatTile(label: "Drafts".tr, value: '${count({ReStatus.draft})}', icon: Icons.edit_note_rounded, tone: DsTone.neutral, onTap: () => widget.onOpen(ReOwnerPage.properties)),
                          DsStatTile(label: "Refused".tr, value: '${count({ReStatus.refused})}', icon: Icons.report_gmailerrorred_rounded, tone: DsTone.danger, onTap: () => widget.onOpen(ReOwnerPage.properties)),
                          DsStatTile(label: "Rented, sold or archived".tr, value: '${count(ReStatus.locked)}', icon: Icons.lock_outline_rounded, tone: DsTone.warning, onTap: () => widget.onOpen(ReOwnerPage.properties)),
                          DsStatTile(label: "Managed by an agency".tr, value: '$agency', icon: Icons.apartment_rounded, tone: DsTone.brand, onTap: () => widget.onOpen(ReOwnerPage.agencies)),
                        ],
                      ),
                      const DsGap(DsSpace.md),
                      DsButton.primary(
                        key: const Key('re_owner_add_property'),
                        label: "Add a property".tr,
                        icon: Icons.add_home_outlined,
                        expand: true,
                        onPressed: me == null || me.regionId.isEmpty ? null : () => Get.to(() => const RePropertyFormScreen()),
                      ),
                      DsSectionHeader(title: "Management".tr, icon: Icons.business_center_outlined),
                      _management(),
                      DsSectionHeader(
                        title: "New requests".tr,
                        icon: Icons.mark_email_unread_outlined,
                        trailing: fresh.isEmpty ? null : DsBadge(label: '${fresh.length}', tone: DsTone.warning, style: DsBadgeStyle.solid, small: true),
                        actionLabel: "See all".tr,
                        onAction: () => widget.onOpen(ReOwnerPage.requests),
                      ),
                      if (fresh.isEmpty)
                        Text("No new request. Clients' visit, rent and purchase requests show here.".tr, style: t.bodySm.copyWith(color: c.textSecondary))
                      else
                        DsTileGroup(
                          children: [
                            for (final ReRequest r in fresh.take(3))
                              DsListTile(
                                leadingIcon: Icons.assignment_outlined,
                                leadingTone: DsTone.warning,
                                title: reOwnerKindLabel(r.kind),
                                subtitle: [reIso(titles[r.propertyId] ?? ''), if (r.createdAt != null) reOwnerDayTime(r.createdAt!)].where((x) => x.isNotEmpty).join(' · '),
                                showChevron: true,
                                onTap: () => widget.onOpen(ReOwnerPage.requests),
                              ),
                          ],
                        ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}
