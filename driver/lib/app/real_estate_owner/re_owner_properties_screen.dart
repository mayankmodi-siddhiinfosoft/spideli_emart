import 'package:driver/app/real_estate_owner/re_owner_records_widgets.dart';
import 'package:driver/app/real_estate_owner/re_owner_widgets.dart';
import 'package:driver/app/real_estate_owner/re_property_form_screen.dart';
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/models/real_estate_records.dart';
import 'package:driver/services/real_estate_owner_records_service.dart';
import 'package:driver/services/real_estate_owner_service.dart';
import 'package:driver/utils/real_estate_records_rules.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 5.4): the
/// owner's properties (`ownerId == uid`) by status, the refusal reason when
/// refused and the "Managed by an agency" mark (read-only). Add one, or open
/// one to change it (or to read it when it is locked or an agency's).
///
/// Archetype **A - list**. [standalone]: its own screen (from the company
/// owner's drawer); else the owner mode's page.
class ReOwnerPropertiesScreen extends StatefulWidget {
  final bool standalone;

  const ReOwnerPropertiesScreen({super.key, this.standalone = false});

  @override
  State<ReOwnerPropertiesScreen> createState() => _ReOwnerPropertiesScreenState();
}

class _ReOwnerPropertiesScreenState extends State<ReOwnerPropertiesScreen> {
  late Stream<List<ReProperty>> _properties = RealEstateOwnerService.myProperties();
  late Stream<List<ReMandate>> _mandates = ReOwnerRecordsService.myMandates();
  Map<String, String> _typeNames = const {};
  int _filter = 0;

  /// The filters: all, drafts, waiting, published, refused, closed.
  static const List<Set<String>?> _filters = [
    null,
    {ReStatus.draft},
    {ReStatus.pending},
    {ReStatus.published},
    {ReStatus.refused},
    ReStatus.locked,
  ];

  @override
  void initState() {
    super.initState();
    _loadTypes();
  }

  Future<void> _loadTypes() async {
    try {
      final types = await RealEstateOwnerService.types();
      final String language = Get.locale?.languageCode ?? 'en';
      if (mounted) setState(() => _typeNames = {for (final t in types) t.id: t.name(language)});
    } catch (e) {
      debugPrint('real estate: types not read: ${e.runtimeType}');
    }
  }

  void _reload() => setState(() {
        _properties = RealEstateOwnerService.myProperties();
        _mandates = ReOwnerRecordsService.myMandates();
      });

  @override
  Widget build(BuildContext context) {
    final Widget body = StreamBuilder<List<ReMandate>>(
      // The agency managing a property, and until when (RE4 3.2); a list
      // that cannot be read only leaves that line out.
      stream: _mandates,
      builder: (context, mandatesSnap) => StreamBuilder<List<ReProperty>>(
      stream: _properties,
      builder: (context, snap) {
        final List<ReMandate> mandates = mandatesSnap.data ?? const [];
        if (snap.hasError) return DsErrorState(message: "Could not load your properties. Check your connection and try again.".tr, onRetry: _reload);
        if (!snap.hasData) return const DsSkeletonList(itemCount: 4);
        final List<ReProperty> all = snap.data!;
        final Set<String>? wanted = _filters[_filter];
        final List<ReProperty> shown = wanted == null ? all : all.where((p) => wanted.contains(p.status)).toList();
        int n(Set<String>? s) => s == null ? all.length : all.where((p) => s.contains(p.status)).length;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.sm),
              child: DsSegmentedTabs(
                scrollable: true,
                index: _filter,
                onChanged: (i) => setState(() => _filter = i),
                segments: [
                  DsSegment("All".tr, count: n(_filters[0])),
                  DsSegment("Drafts".tr, count: n(_filters[1])),
                  DsSegment("Waiting for review".tr, count: n(_filters[2])),
                  DsSegment("Published".tr, count: n(_filters[3])),
                  DsSegment("Refused".tr, count: n(_filters[4])),
                  // "Closed" properties (rented, sold, archived): their own key, the
                  // requests' "Closed" is another word in French.
                  DsSegment("re_closed_properties".tr, count: n(_filters[5])),
                ],
              ),
            ),
            Expanded(
              child: shown.isEmpty
                  ? DsEmptyState(
                      icon: Icons.home_work_outlined,
                      title: all.isEmpty ? "No property yet".tr : "No property here".tr,
                      message: all.isEmpty ? "Add your first property: the admin checks it before it is published.".tr : null,
                      actionLabel: all.isEmpty ? "Add a property".tr : null,
                      onAction: all.isEmpty ? () => Get.to(() => const RePropertyFormScreen()) : null,
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.sm, DsSpace.lg, 96),
                      itemCount: shown.length,
                      itemBuilder: (context, i) => ReOwnerPropertyCard(
                        key: ValueKey(shown[i].id),
                        property: shown[i],
                        typeName: _typeNames[shown[i].typeId] ?? '',
                        managedLine: reManagedLine(shown[i], ReMandateRules.of(shown[i], mandates)),
                        onTap: () => Get.to(() => RePropertyFormScreen(property: shown[i]), preventDuplicates: false),
                      ),
                    ),
            ),
          ],
        );
      },
      ),
    );
    final Widget add = FloatingActionButton.extended(
      key: const Key('re_owner_properties_add'),
      heroTag: 're_owner_properties_add',
      onPressed: () => Get.to(() => const RePropertyFormScreen()),
      icon: const Icon(Icons.add_home_outlined),
      label: Text("Add a property".tr),
    );
    if (widget.standalone) return DsScaffold(title: "My properties".tr, body: body, floatingActionButton: add);
    return Scaffold(backgroundColor: Colors.transparent, body: body, floatingActionButton: add);
  }
}
