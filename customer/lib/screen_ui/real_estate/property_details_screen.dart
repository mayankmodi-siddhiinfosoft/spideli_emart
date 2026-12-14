import 'package:customer/constant/constant.dart';
import 'package:customer/models/real_estate_model.dart';
import 'package:customer/screen_ui/real_estate/property_request_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart';
import 'package:customer/service/real_estate_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/real_estate_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 4.2): a
// property's page. Its photos, title, type and purpose, the prices in the
// region's currency, when it is available, the description, the features
// given, the address and its map, the video link and who lists it. The
// buttons send the requests it accepts (spec 3).
//
// Archetype **B - detail**: photos on top, the facts, then the lister.

class PropertyDetailsScreen extends StatefulWidget {
  final String propertyId;

  /// The property as a list read it, shown at once while the page reads it
  /// again.
  final ReProperty? initial;

  const PropertyDetailsScreen({super.key, required this.propertyId, this.initial});

  @override
  State<PropertyDetailsScreen> createState() => _PropertyDetailsScreenState();
}

class _PropertyDetailsScreenState extends State<PropertyDetailsScreen> {
  ReProperty? _property;
  bool _loading = true;
  ReAgency? _agency;
  ReOwnerPublic? _owner;
  String _typeName = '';
  int _photo = 0;

  @override
  void initState() {
    super.initState();
    _property = widget.initial;
    _load();
  }

  Future<void> _load() async {
    ReProperty? p;
    try {
      p = await RealEstateService.property(widget.propertyId);
    } catch (e) {
      debugPrint('real estate: property not read: ${e.runtimeType}');
      p = _property;
    }
    // Only a published property is shown to clients.
    if (p != null && !p.isPublished) p = null;
    if (!mounted) return;
    setState(() {
      _property = p;
      _loading = false;
      if (p != null && _photo >= p.photos.length) _photo = 0;
    });
    final ReProperty? read = p;
    if (read == null) return;
    final String language = Get.locale?.languageCode ?? 'en';
    final types = RealEstateService.types().catchError((Object e) => <RePropertyType>[]);
    final agency = read.managedByAgency ? RealEstateService.agency(read.agencyId).catchError((Object e) => null) : Future<ReAgency?>.value(null);
    final owner = read.managedByAgency ? Future<ReOwnerPublic?>.value(null) : RealEstateService.owner(read.ownerId);
    final List<RePropertyType> t = await types;
    final ReAgency? a = await agency;
    final ReOwnerPublic? o = await owner;
    if (!mounted) return;
    setState(() {
      _typeName = t.where((x) => x.id == read.typeId).map((x) => x.name(language)).firstOrNull ?? '';
      _agency = a;
      _owner = o;
    });
  }

  Future<void> _request(ReProperty p, String kind) async {
    if (Constant.userModel == null) {
      await askToSignInForRequest();
      return;
    }
    await Get.to<String>(() => PropertyRequestScreen(property: p, kind: kind));
  }

  @override
  Widget build(BuildContext context) {
    final ReProperty? p = _property;
    if (p == null) {
      return DsScaffold(
        title: "Property".tr,
        body: _loading
            ? const DsSkeletonDetail()
            : DsEmptyState(icon: Icons.home_work_outlined, title: "This property is no longer available".tr, actionLabel: "Back".tr, onAction: () => Get.back()),
      );
    }
    final String uid = Constant.userModel?.id ?? '';
    final bool own = ReRules.isOwnProperty(p, uid);
    return DsScaffold(
      title: p.title.isEmpty ? "Property".tr : reIso(p.title),
      maxContentWidth: DsLayout.contentMax,
      bottomBar: own ? null : DsStickyBar(child: _buttons(context, p)),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
          children: [
            _gallery(context, p),
            const DsGap(DsSpace.md),
            _header(context, p),
            if (own) ...[
              const DsGap(DsSpace.md),
              DsInlineAlert(tone: DsTone.info, message: "This is your property: clients send their requests from this page.".tr),
            ],
            const DsGap(DsSpace.lg),
            _prices(context, p),
            if (p.description.isNotEmpty) ...[
              DsSectionHeader(title: "Description".tr, icon: Icons.notes_rounded),
              Text(reIso(p.description), style: context.dsText.body),
            ],
            if (!p.features.isEmpty) ...[
              DsSectionHeader(title: "Features".tr, icon: Icons.checklist_rounded),
              _features(context, p.features),
            ],
            DsSectionHeader(title: "Address".tr, icon: Icons.place_outlined),
            _address(context, p),
            if (p.videoUrl.isNotEmpty) ...[
              const DsGap(DsSpace.md),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: DsButton.tonal(label: "Watch the video".tr, icon: Icons.play_circle_outline_rounded, size: DsButtonSize.sm, onPressed: () => openReLink(p.videoUrl)),
              ),
            ],
            const DsGap(DsSpace.lg),
            ReListerCard(property: p, agency: _agency, owner: _owner),
          ],
        ),
      ),
    );
  }

  /// The photos, swiped; a tap opens them full screen.
  Widget _gallery(BuildContext context, ReProperty p) {
    if (p.photos.isEmpty) {
      return AspectRatio(aspectRatio: 16 / 9, child: DsImage(url: '', radius: DsRadius.lg, errorIcon: Icons.home_work_outlined));
    }
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(DsRadius.lg),
        child: Stack(
          children: [
            PageView.builder(
              itemCount: p.photos.length,
              onPageChanged: (i) => setState(() => _photo = i),
              itemBuilder: (context, i) => GestureDetector(
                onTap: () => Get.to(() => RePhotoViewer(photos: p.photos, initial: i)),
                child: DsImage(url: p.photos[i], radius: 0, errorIcon: Icons.home_work_outlined, semanticLabel: '${p.title} ${i + 1}/${p.photos.length}'),
              ),
            ),
            if (p.photos.length > 1)
              PositionedDirectional(
                bottom: DsSpace.sm,
                end: DsSpace.sm,
                child: DsBadge(label: '${_photo + 1}/${p.photos.length}', tone: DsTone.neutral, style: DsBadgeStyle.solid, small: true),
              ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, ReProperty p) {
    final c = context.dsColors;
    final t = context.dsText;
    final String place = rePlaceLine(p);
    final DateTime? from = p.availableFrom;
    final DateTime today = DateTime.now();
    final bool availableNow = from == null || !DateTime(from.year, from.month, from.day).isAfter(DateTime(today.year, today.month, today.day));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xs, children: [
          if (_typeName.isNotEmpty) DsBadge(label: _typeName, tone: DsTone.brand),
          DsBadge(label: rePurposeLabel(p.purpose), tone: DsTone.neutral),
          if (p.featured) DsBadge(label: "Featured".tr, tone: DsTone.warning, icon: Icons.star_rounded),
        ]),
        const DsGap(DsSpace.sm),
        Text(p.title.isEmpty ? '-' : reIso(p.title), style: t.headline),
        if (place.isNotEmpty) ...[
          const DsGap(DsSpace.xs),
          Row(children: [
            Icon(Icons.place_outlined, size: 18, color: c.brand),
            const DsGap(DsSpace.xs),
            Expanded(child: Text(place, style: t.body.copyWith(color: c.textSecondary))),
          ]),
        ],
        const DsGap(DsSpace.xs),
        Row(children: [
          Icon(Icons.event_available_rounded, size: 18, color: c.brand),
          const DsGap(DsSpace.xs),
          Text(availableNow ? "Available now".tr : 'Available from @date'.trParams({'date': reDay(from)}), style: t.body.copyWith(color: c.textSecondary)),
        ]),
      ],
    );
  }

  /// Rent per month with the deposit and charges; the sale price or "Price on
  /// request".
  Widget _prices(BuildContext context, ReProperty p) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReRent? rent = p.forRent ? p.rent : null;
    final ReSale? sale = p.forSale ? p.sale : null;
    Widget row(String label, String value, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: DsSpace.xxs),
          child: Row(children: [
            Expanded(child: Text(label, style: t.body.copyWith(color: c.textSecondary))),
            Text(value, style: (strong ? t.titleSm.copyWith(color: c.brandStrong) : t.body).tabular),
          ]),
        );
    return DsCard.outlined(
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (rent != null && rent.amount > 0) ...[
            row("Rent".tr, reRentLine(p), strong: true),
            if (rent.depositMonths > 0) row("re_deposit".tr, '@count months'.trParams({'count': '${rent.depositMonths}'})),
            if (rent.charges > 0) row("Charges".tr, '@amount / month'.trParams({'amount': rePropertyMoney(rent.charges, p)})),
          ],
          if (rent != null && rent.amount > 0 && sale != null) const DsDivider(spacing: DsSpace.sm),
          if (sale != null) row("Sale price".tr, reSaleLine(p), strong: true),
          if (rent == null && sale == null) Text("Price on request".tr, style: t.body),
        ],
      ),
    );
  }

  /// The features given only (spec 4.2): areas in m², yes / no as "Yes".
  Widget _features(BuildContext context, ReFeatures f) {
    final c = context.dsColors;
    final t = context.dsText;
    final List<(IconData, String, String)> items = [
      if (f.area != null) (Icons.square_foot_rounded, "Area".tr, '${reArea(f.area!)} m²'),
      if (f.landArea != null) (Icons.landscape_outlined, "Land area".tr, '${reArea(f.landArea!)} m²'),
      if (f.bedrooms != null) (Icons.bed_outlined, "Bedrooms".tr, '${f.bedrooms}'),
      if (f.bathrooms != null) (Icons.bathtub_outlined, "Bathrooms".tr, '${f.bathrooms}'),
      if (f.floors != null) (Icons.layers_outlined, "Floors".tr, '${f.floors}'),
      if (f.furnished) (Icons.chair_outlined, "Furnished".tr, "Yes".tr),
      if (f.parking) (Icons.local_parking_rounded, "Parking".tr, "Yes".tr),
      if (f.water) (Icons.water_drop_outlined, "Water".tr, "Yes".tr),
      if (f.electricity) (Icons.bolt_rounded, "Electricity".tr, "Yes".tr),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: DsSpace.sm,
          runSpacing: DsSpace.sm,
          children: [
            for (final (IconData icon, String label, String value) in items)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
                decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: BorderRadius.circular(DsRadius.md)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, size: 18, color: c.brand),
                  const DsGap(DsSpace.xs),
                  Text('$label: ', style: t.bodySm.copyWith(color: c.textSecondary)),
                  Text(value, style: t.bodySm.copyWith(color: c.textPrimary, fontWeight: FontWeight.w600)),
                ]),
              ),
          ],
        ),
        if (f.other.isNotEmpty) ...[
          const DsGap(DsSpace.sm),
          Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xs, children: [for (final String o in f.other) DsBadge(label: o, tone: DsTone.neutral)]),
        ],
      ],
    );
  }

  Widget _address(BuildContext context, ReProperty p) {
    final c = context.dsColors;
    final String line = reAddressLine(p);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(line.isEmpty ? '-' : line, style: context.dsText.body.copyWith(color: c.textPrimary)),
        if (p.location != null) ...[
          const DsGap(DsSpace.sm),
          DsButton.tonal(label: "Open in maps".tr, icon: Icons.map_outlined, size: DsButtonSize.sm, onPressed: () => openReLink(reMapsLink(p.location!))),
        ],
      ],
    );
  }

  /// The requests the property accepts (spec 3).
  Widget _buttons(BuildContext context, ReProperty p) {
    final List<String> kinds = ReRules.kindsAccepted(p);
    final List<Widget> others = [
      if (kinds.contains(ReRequestKind.rent))
        Expanded(child: DsButton.secondary(key: const Key('re_ask_rent'), label: "I want to rent it".tr, onPressed: () => _request(p, ReRequestKind.rent))),
      if (kinds.contains(ReRequestKind.buy))
        Expanded(child: DsButton.secondary(key: const Key('re_ask_buy'), label: "I want to buy it".tr, onPressed: () => _request(p, ReRequestKind.buy))),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DsButton.primary(key: const Key('re_ask_visit'), label: "Ask for a visit".tr, icon: Icons.event_rounded, expand: true, onPressed: () => _request(p, ReRequestKind.visit)),
        if (others.isNotEmpty) ...[
          const DsGap(DsSpace.sm),
          Row(children: [
            for (int i = 0; i < others.length; i++) ...[
              if (i > 0) const DsGap(DsSpace.sm),
              others[i],
            ],
          ]),
        ],
      ],
    );
  }
}

/// A property's photos full screen, swiped and zoomed.
class RePhotoViewer extends StatefulWidget {
  final List<String> photos;
  final int initial;

  const RePhotoViewer({super.key, required this.photos, this.initial = 0});

  @override
  State<RePhotoViewer> createState() => _RePhotoViewerState();
}

class _RePhotoViewerState extends State<RePhotoViewer> {
  late final PageController _pages = PageController(initialPage: widget.initial);
  late int _index = widget.initial;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        // The app's app bar theme draws dark icons, title and status bar
        // icons, which win over foregroundColor: they were black on black.
        iconTheme: const IconThemeData(color: Colors.white),
        titleTextStyle: DsTypography.title.copyWith(color: Colors.white),
        systemOverlayStyle: SystemUiOverlayStyle.light,
        title: Text('${_index + 1}/${widget.photos.length}'),
      ),
      body: PageView.builder(
        controller: _pages,
        itemCount: widget.photos.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (context, i) => InteractiveViewer(
          maxScale: 4,
          child: Center(child: DsImage(url: widget.photos[i], radius: 0, fit: BoxFit.contain, errorIcon: Icons.broken_image_outlined)),
        ),
      ),
    );
  }
}
