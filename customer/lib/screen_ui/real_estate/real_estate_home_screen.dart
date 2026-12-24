import 'package:customer/constant/constant.dart';
import 'package:customer/models/banner_model.dart';
import 'package:customer/models/real_estate_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/real_estate/my_property_requests_screen.dart';
import 'package:customer/screen_ui/real_estate/my_rentals_screen.dart';
import 'package:customer/screen_ui/real_estate/re_projects_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_map_view.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart';
import 'package:customer/service/re_projects_service.dart';
import 'package:customer/service/real_estate_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/real_estate_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:customer/screen_ui/service_home_screen/service_switch_button.dart';

// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 4.1): the home
// of a Real Estate section. The section's banners, "To rent / To buy", the
// property types as chips, the new projects and their units offered before
// completion (RE6 3.1), then the published properties (featured first), as
// a list (or on a map, its own screen), with filters for the city, the price
// range and the bedrooms.

class RealEstateHomeScreen extends StatefulWidget {
  final SectionModel section;

  const RealEstateHomeScreen({super.key, required this.section});

  @override
  State<RealEstateHomeScreen> createState() => RealEstateHomeScreenState();
}

class RealEstateHomeScreenState extends State<RealEstateHomeScreen> {
  bool _loading = true;
  bool _failed = false;
  List<ReProperty> _properties = const [];
  List<RePropertyType> _types = const [];

  /// The public projects (RE6 3.1); none when they cannot be read.
  List<ReProjectCard> _projects = const [];
  ({List<BannerModel> top, List<BannerModel> middle, List<BannerModel> bottom}) _banners = (top: <BannerModel>[], middle: <BannerModel>[], bottom: <BannerModel>[]);

  /// The search (spec 4.1).
  ReSearch _search = const ReSearch();

  /// The search, for tests.
  @visibleForTesting
  ReSearch get search => _search;

  String get _sectionId => widget.section.id ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted && !_loading) setState(() => _failed = false);
    // The banners and the types are extras: the properties show without them.
    final Future<List<RePropertyType>> types = RealEstateService.types().catchError((Object e) {
      debugPrint('real estate: types not read: ${e.runtimeType}');
      return <RePropertyType>[];
    });
    final banners = RealEstateService.banners(_sectionId).catchError((Object e) {
      debugPrint('real estate: banners not read: ${e.runtimeType}');
      return (top: <BannerModel>[], middle: <BannerModel>[], bottom: <BannerModel>[]);
    });
    // The projects are an extra too.
    final Future<List<ReProjectCard>> projects = ReProjectsService.projects(_sectionId).catchError((Object e) {
      debugPrint('real estate: projects not read: ${e.runtimeType}');
      return <ReProjectCard>[];
    });
    List<ReProperty>? properties;
    try {
      properties = await RealEstateService.properties(_sectionId);
    } catch (e) {
      debugPrint('real estate: properties not read: ${e.runtimeType}');
    }
    final List<RePropertyType> t = await types;
    final b = await banners;
    final List<ReProjectCard> p = await projects;
    if (!mounted) return;
    setState(() {
      _projects = p;
      _loading = false;
      _failed = properties == null;
      _properties = properties ?? _properties;
      // Only the types that have a property here, so no chip shows nothing.
      final Set<String> used = {for (final p in _properties) p.typeId};
      _types = t.where((x) => used.contains(x.id)).toList();
      if (_search.typeId != null && !used.contains(_search.typeId)) _search = _with(typeId: null, clearType: true);
      _banners = b;
    });
  }

  String get _language => Get.locale?.languageCode ?? 'en';

  /// The type names by id, in the app's language.
  Map<String, String> get _typeNames => {for (final t in _types) t.id: t.name(_language)};

  List<ReProperty> get _matching => _properties.where((p) => ReRules.matches(p, _search)).toList();

  bool get _filtered => _search.purpose != null || _search.filterCount > 0;

  ReSearch _with({String? purpose, bool clearPurpose = false, String? typeId, bool clearType = false}) => ReSearch(
        purpose: clearPurpose ? null : (purpose ?? _search.purpose),
        typeId: clearType ? null : (typeId ?? _search.typeId),
        city: _search.city,
        minPrice: _search.minPrice,
        maxPrice: _search.maxPrice,
        minBedrooms: _search.minBedrooms,
      );

  Future<void> _openFilters() async {
    final ReSearch? chosen = await DsBottomSheet.show<ReSearch>(
      title: "Filters".tr,
      child: ReFiltersSheet(search: _search, cities: ReRules.cities(_properties)),
    );
    if (chosen != null && mounted) setState(() => _search = chosen);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final List<ReProperty> matching = _matching;
    final Map<String, String> typeNames = _typeNames;
    // F62: the admin's French or English name; the typed title without one.
    final String shown = widget.section.displayName;
    final String title = shown.isEmpty ? "Real Estate".tr : shown;
    final int purposeIndex = switch (_search.purpose) { RePurpose.rent => 1, RePurpose.sale => 2, _ => 0 };

    Widget pad(Widget child) => SliverToBoxAdapter(child: DsResponsive(maxWidth: DsLayout.wideMax, child: Padding(padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg), child: child)));

    final List<Widget> controls = [
      pad(Padding(
        padding: const EdgeInsets.only(bottom: DsSpace.sm),
        child: Row(children: [
          Expanded(
            child: DsSegmentedTabs(
              segments: [DsSegment("All".tr), DsSegment("To rent".tr), DsSegment("To buy".tr)],
              index: purposeIndex,
              onChanged: (i) => setState(() => _search = i == 0 ? _with(clearPurpose: true) : _with(purpose: i == 1 ? RePurpose.rent : RePurpose.sale)),
            ),
          ),
          const DsGap(DsSpace.sm),
          Badge(
            isLabelVisible: _search.filterCount > 0,
            label: Text('${_search.filterCount}'),
            child: DsIconButton(key: const Key('re_filters'), icon: Icons.tune_rounded, semanticLabel: "Filters".tr, variant: DsIconButtonVariant.tonal, onPressed: _openFilters),
          ),
        ]),
      )),
      if (_types.isNotEmpty)
        pad(Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.sm),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: DsSpace.xs),
                child: ChoiceChip(label: Text("All types".tr), selected: _search.typeId == null, onSelected: (_) => setState(() => _search = _with(clearType: true))),
              ),
              for (final RePropertyType t in _types)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: DsSpace.xs),
                  child: ChoiceChip(
                    avatar: t.photo.isEmpty ? null : CircleAvatar(backgroundImage: NetworkImage(t.photo)),
                    label: Text(t.name(_language)),
                    selected: _search.typeId == t.id,
                    onSelected: (_) => setState(() => _search = _search.typeId == t.id ? _with(clearType: true) : _with(typeId: t.id)),
                  ),
                ),
            ]),
          ),
        )),
    ];

    return DsScaffold.collapsing(
      title: title,
      onRefresh: _load,
      actions: [
        const ServiceSwitchButton(),
        DsIconButton(
          key: const Key('re_map'),
          icon: Icons.map_outlined,
          semanticLabel: "Map".tr,
          onPressed: _loading ? null : () => Get.to(() => ReMapScreen(properties: _matching, typeNames: _typeNames, purpose: _search.purpose)),
        ),
        if (Constant.userModel != null)
          DsIconButton(
            key: const Key('re_my_rentals'),
            icon: Icons.key_outlined,
            semanticLabel: "My rentals".tr,
            onPressed: () => Get.to(() => const MyRentalsScreen()),
          ),
        if (Constant.userModel != null)
          DsIconButton(
            key: const Key('re_my_requests'),
            icon: Icons.assignment_outlined,
            semanticLabel: "My property requests".tr,
            onPressed: () => Get.to(() => const MyPropertyRequestsScreen()),
          ),
      ],
      slivers: [
        if (_loading)
          pad(const DsSkeletonDashboard())
        else ...[
          if (_banners.top.isNotEmpty && !_filtered) pad(Padding(padding: const EdgeInsets.only(bottom: DsSpace.md), child: ReBannerRail(banners: _banners.top))),
          ...controls,
          if (_projects.isNotEmpty && !_filtered) pad(ReProjectsRail(projects: _projects, sectionId: _sectionId)),
          if (_failed && _properties.isEmpty)
            pad(DsErrorState(message: "Could not load the properties. Check your connection and try again.".tr, onRetry: _load))
          else if (matching.isEmpty)
            pad(Padding(
              padding: const EdgeInsets.only(top: DsSpace.xl),
              child: DsEmptyState(
                icon: Icons.home_work_outlined,
                title: _filtered ? "No property matches your search".tr : "No property yet".tr,
                message: _filtered ? null : "New properties will show here.".tr,
                actionLabel: _filtered ? "Clear the filters".tr : null,
                onAction: _filtered ? () => setState(() => _search = const ReSearch()) : null,
                compact: true,
              ),
            ))
          else ...[
            pad(DsSectionHeader(
              title: _filtered ? "Results".tr : "Properties".tr,
              icon: Icons.home_work_outlined,
              trailing: Text('${matching.length}', style: context.dsText.caption.copyWith(color: c.textMuted)),
            )),
            SliverToBoxAdapter(
              child: DsResponsive(
                maxWidth: DsLayout.wideMax,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
                  child: Column(children: [
                    for (int i = 0; i < matching.length; i++) ...[
                      DsFadeSlideIn(index: i, child: PropertyCard(property: matching[i], typeName: typeNames[matching[i].typeId] ?? '', purpose: _search.purpose)),
                      // The middle banners after the first few properties.
                      if (i == 2 && _banners.middle.isNotEmpty && !_filtered) Padding(padding: const EdgeInsets.only(bottom: DsSpace.md), child: ReBannerRail(banners: _banners.middle, height: 140)),
                    ],
                  ]),
                ),
              ),
            ),
          ],
          if (_banners.bottom.isNotEmpty && !_filtered) pad(Padding(padding: const EdgeInsets.only(top: DsSpace.sm, bottom: DsSpace.lg), child: ReBannerRail(banners: _banners.bottom, height: 140))),
        ],
      ],
    );
  }
}

/// The filters of the Real Estate home (spec 4.1): city, price range and
/// bedrooms (the purpose and type stay on the home). Closes with the search.
class ReFiltersSheet extends StatefulWidget {
  final ReSearch search;
  final List<String> cities;

  const ReFiltersSheet({super.key, required this.search, required this.cities});

  @override
  State<ReFiltersSheet> createState() => _ReFiltersSheetState();
}

class _ReFiltersSheetState extends State<ReFiltersSheet> {
  String? _city;
  int? _bedrooms;
  late final TextEditingController _min;
  late final TextEditingController _max;
  String? _error;

  static String _text(num? v) => v == null ? '' : (v == v.roundToDouble() ? v.round().toString() : v.toString());

  @override
  void initState() {
    super.initState();
    _city = widget.search.city;
    _bedrooms = widget.search.minBedrooms;
    _min = TextEditingController(text: _text(widget.search.minPrice));
    _max = TextEditingController(text: _text(widget.search.maxPrice));
  }

  @override
  void dispose() {
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  void _apply() {
    final num? min = _min.text.trim().isEmpty ? null : ReMoney.parse(_min.text);
    final num? max = _max.text.trim().isEmpty ? null : ReMoney.parse(_max.text);
    if ((_min.text.trim().isNotEmpty && min == null) || (_max.text.trim().isNotEmpty && max == null)) {
      setState(() => _error = "Enter a valid amount.".tr);
      return;
    }
    if (min != null && max != null && min > max) {
      setState(() => _error = "The lowest price is above the highest.".tr);
      return;
    }
    Get.back(
      result: ReSearch(purpose: widget.search.purpose, typeId: widget.search.typeId, city: _city, minPrice: min, maxPrice: max, minBedrooms: _bedrooms),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<TextInputFormatter> amount = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DsDropdown<String>(
          key: const Key('re_filter_city'),
          label: "City".tr,
          hint: "All cities".tr,
          value: widget.cities.contains(_city) ? _city : null,
          items: [
            DropdownMenuItem<String>(value: null, child: Text("All cities".tr)),
            for (final String city in widget.cities) DropdownMenuItem<String>(value: city, child: Text(city)),
          ],
          onChanged: (v) => setState(() => _city = v),
        ),
        Row(children: [
          Expanded(child: DsTextField(key: const Key('re_filter_min'), controller: _min, label: "Lowest price".tr, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: amount)),
          const DsGap(DsSpace.md),
          Expanded(child: DsTextField(key: const Key('re_filter_max'), controller: _max, label: "Highest price".tr, keyboardType: const TextInputType.numberWithOptions(decimal: true), inputFormatters: amount)),
        ]),
        Text(widget.search.purpose == RePurpose.sale ? "The sale price.".tr : (widget.search.purpose == RePurpose.rent ? "The rent per month.".tr : "The rent per month or the sale price.".tr), style: context.dsText.caption),
        const DsGap(DsSpace.md),
        DsFieldLabel("Bedrooms".tr),
        const DsGap(DsSpace.xs),
        Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xs, children: [
          ChoiceChip(label: Text("Any".tr), selected: _bedrooms == null, onSelected: (_) => setState(() => _bedrooms = null)),
          for (final int n in const [1, 2, 3, 4, 5]) ChoiceChip(label: Text('$n+'), selected: _bedrooms == n, onSelected: (_) => setState(() => _bedrooms = n)),
        ]),
        if (_error != null) ...[
          const DsGap(DsSpace.md),
          DsInlineAlert(tone: DsTone.danger, message: _error!),
        ],
        const DsGap(DsSpace.lg),
        Row(children: [
          Expanded(
            child: DsButton.secondary(
              label: "Clear".tr,
              onPressed: () => Get.back(result: ReSearch(purpose: widget.search.purpose, typeId: widget.search.typeId)),
            ),
          ),
          const DsGap(DsSpace.md),
          Expanded(child: DsButton.primary(key: const Key('re_filter_apply'), label: "Show results".tr, onPressed: _apply)),
        ]),
      ],
    );
  }
}
