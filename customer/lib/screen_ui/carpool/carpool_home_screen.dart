import 'dart:async';
import 'dart:math' show max;

import 'package:customer/constant/constant.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_profile_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_request_form_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_request_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_ride_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/screen_ui/carpool/my_carpool_rides_screen.dart';
import 'package:customer/screen_ui/carpool/my_carpool_trips_screen.dart';
import 'package:customer/screen_ui/carpool/offer_ride_screen.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:customer/screen_ui/service_home_screen/service_switch_button.dart';

// Spideli Carpool for people (OF3 a; APP-SPEC-CARPOOL-PEOPLE 3.1, 3.3;
// APP-SPEC-CARPOOL-PEOPLE-2 section 1), Poolmate's home: Find a ride. From,
// to (Google's place search, the map, or a published ride's place), the day
// and the seats; the published rides of the customer's regions that match
// within the section's search radius, soonest first, each with the
// passenger's pick-up and drop-off and the price of the seats asked;
// women-only rides hidden from men. Publish a ride, My trips (the
// passenger's bookings), My rides (the driver's) and the carpool profile. A
// guest is asked to sign in (the rides carry the car's plate: signed-in
// users only). Phase 5 (APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5 3.4.1, which
// replaces phase 3's weight search): when the section takes parcels, "Send a
// parcel" has two tabs. Trips: the rides with an item type left, searched by
// place, day, item type and quantity, each with its item types (icon, price
// per unit, what is left) and the price of the parcel asked. Shipping
// requests: the open requests of the customer's region, newest first, 6 then
// More, and "Post a shipping request".
//
// Client point 70 (16 Dec 2026): the two services as two cards (icon,
// colour, what it is; the chosen one filled and checked), How it works for
// the chosen one, Trips | Shipping requests as underline tabs, and one
// action per service in a bar at the bottom: no floating button. Passengers
// in the section's colour, parcels in the info blue (amber beside a blue
// section: CpModeColors); the search and the lists take the chosen
// service's colour.
//
// Archetype **A - service home**.

class CarpoolHomeScreen extends StatefulWidget {
  final SectionModel section;

  const CarpoolHomeScreen({super.key, required this.section});

  @override
  State<CarpoolHomeScreen> createState() => _CarpoolHomeScreenState();
}

class _CarpoolHomeScreenState extends State<CarpoolHomeScreen> {
  List<CpRide> _rides = const [];
  bool _loading = true;
  bool _failed = false;
  CpSearch _search = const CpSearch();
  CpSettings _settings = const CpSettings();
  String _gender = '';

  /// Sending a parcel (phase 5): the Shipping requests tab or Trips, the
  /// item type searched (any: null) and its quantity as typed.
  bool _parcel = false;
  bool _requestsTab = false;
  Map<String, CpItemType> _itemTypes = const {};
  String? _typeId;
  final TextEditingController _qty = TextEditingController();

  /// The customer's region for requests (null: none; not known until read).
  ({String regionId, String currency, String name, String dialCode})? _region;
  bool _regionKnown = false;
  Stream<List<CpParcelRequest>>? _requests;
  int _shown = CpRules.requestsPage;

  CpItemType? get _type => _typeId == null ? null : _itemTypes[_typeId];

  num? get _quantity => _type == null ? null : CpRules.parseQuantity(_qty.text, _type!.countUnit);

  @override
  void dispose() {
    _qty.dispose();
    super.dispose();
  }

  String get _sectionId => widget.section.id ?? '';

  bool get _signedIn => Constant.userModel != null && CarpoolService.uid.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!_signedIn) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final List<Object> got = await Future.wait<Object>([
        CarpoolService.rides(_sectionId),
        CarpoolService.settings(_sectionId),
        CarpoolService.profile(CarpoolService.uid),
        CarpoolService.itemTypes(),
      ]);
      if (!mounted) return;
      setState(() {
        _rides = got[0] as List<CpRide>;
        _settings = got[1] as CpSettings;
        _gender = (got[2] as CpProfile).gender;
        _itemTypes = got[3] as Map<String, CpItemType>;
        if (_type?.publish != true) _typeId = null;
        _loading = false;
      });
      if (_settings.parcel.enabled) unawaited(_loadRegion());
    } catch (e) {
      debugPrint('carpool: rides not read (${e.runtimeType})');
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  /// The customer's region and its open requests (phase 5 3.4.1).
  Future<void> _loadRegion() async {
    final region = await CarpoolService.requestRegion(_settings);
    if (!mounted) return;
    setState(() {
      final bool changed = region?.regionId != _region?.regionId || _requests == null;
      _region = region;
      _regionKnown = true;
      if (changed) _requests = region == null ? null : CarpoolService.watchOpenRequests(_sectionId, region.regionId);
    });
  }

  Future<void> _postRequest() async {
    await Get.to(() => CarpoolRequestFormScreen(section: widget.section));
    if (mounted) _load();
  }

  Future<void> _openRequest(CpParcelRequest r) async {
    await Get.to(() => CarpoolRequestScreen(requestId: r.id, initial: r), preventDuplicates: false);
    if (mounted) _load();
  }

  Future<void> _pickPlace({required bool from}) async {
    final CpPoint? p = await pickCarpoolPlace(title: (from ? "Leaving from" : "Going to").tr, known: cpKnownPlaces(_rides));
    if (p == null || !mounted) return;
    setState(() => _search = from ? _search.copyWith(from: p) : _search.copyWith(to: p));
  }

  Future<void> _pickDay() async {
    final DateTime today = DateUtils.dateOnly(DateTime.now());
    final DateTime? day = await showDatePicker(context: context, initialDate: _search.day ?? today, firstDate: today, lastDate: today.add(CpRules.maxAhead), helpText: "Day of the ride".tr);
    if (day != null && mounted) setState(() => _search = _search.copyWith(day: day));
  }

  Future<void> _open(CpMatch m) async {
    final bool parcel = _parcelSearch;
    await Get.to(
      () => CarpoolRideScreen(
        rideId: m.ride.id,
        initial: m.ride,
        pickupIndex: m.pickupIndex,
        dropoffIndex: m.dropoffIndex,
        seats: _search.seats,
        parcel: parcel,
        itemTypeId: parcel ? _typeId : null,
        quantity: parcel ? _quantity : null,
      ),
      preventDuplicates: false,
    );
    if (mounted) _load();
  }

  /// A parcel search: the section takes parcels and the sender chose it.
  bool get _parcelSearch => _parcel && _settings.parcel.enabled;

  Future<void> _offer() async {
    await Get.to(() => OfferRideScreen(section: widget.section));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    // F62: the admin's French or English name; the typed title without one.
    final String shown = widget.section.displayName;
    final String title = shown.isEmpty ? "Carpool".tr : shown;
    final bool parcel = _parcelSearch;
    final bool requests = parcel && _requestsTab;
    // Client point 70: each service's colour, from this page's colours (the
    // DsAccentScope below makes the chosen one the brand of what it holds).
    final DsToneColors rideAccent = CpModeColors.ride(c);
    final DsToneColors parcelAccent = CpModeColors.parcel(c);
    final DsToneColors accent = parcel ? parcelAccent : rideAccent;
    final ({Color fill, Color on}) solid = CpModeColors.solid(accent);
    final CpItemType? type = _type;
    final num? quantity = _quantity;
    // Before the quantity is typed: the rides with any room for the type.
    final CpSearch search = parcel ? _search.copyWith(parcel: true, itemTypeId: type?.id, quantity: quantity, clearType: type == null, clearQuantity: quantity == null) : _search;
    final List<CpMatch> matches = requests ? const [] : CarpoolService.matches(_rides, search, sectionId: _sectionId, settings: _settings, gender: _gender, itemTypes: _itemTypes);
    final bool badQuantity = parcel && type != null && _qty.text.trim().isNotEmpty && (quantity == null || !CpRules.quantityAllowed(type, quantity));
    final List<CpItemType> published = CpRules.publishedTypes(_itemTypes.values);

    Widget pad(Widget child) => SliverToBoxAdapter(
      child: DsResponsive(
        maxWidth: DsLayout.wideMax,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
          child: child,
        ),
      ),
    );

    Widget field({required Key key, required IconData icon, required String label, required String value, required VoidCallback onTap, VoidCallback? onClear}) => InkWell(
      key: key,
      borderRadius: BorderRadius.circular(DsRadius.md),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
        child: Row(
          children: [
            Icon(icon, size: 22, color: accent.strong),
            const DsGap(DsSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: t.caption.copyWith(color: c.textMuted)),
                  Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
                ],
              ),
            ),
            if (onClear != null) DsIconButton(icon: Icons.close_rounded, semanticLabel: "Clear".tr, size: 32, onPressed: onClear),
          ],
        ),
      ),
    );

    final Widget searchCard = DsCard.outlined(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.xs),
      child: Column(
        children: [
          field(
            key: const Key('cp_search_from'),
            icon: Icons.trip_origin_rounded,
            label: "Leaving from".tr,
            value: _search.from?.name ?? "Anywhere".tr,
            onTap: () => _pickPlace(from: true),
            onClear: _search.from == null ? null : () => setState(() => _search = _search.copyWith(clearFrom: true)),
          ),
          const DsDivider(spacing: 0),
          field(
            key: const Key('cp_search_to'),
            icon: Icons.place_rounded,
            label: "Going to".tr,
            value: _search.to?.name ?? "Anywhere".tr,
            onTap: () => _pickPlace(from: false),
            onClear: _search.to == null ? null : () => setState(() => _search = _search.copyWith(clearTo: true)),
          ),
          const DsDivider(spacing: 0),
          Row(
            children: [
              Expanded(
                child: field(
                  key: const Key('cp_search_day'),
                  icon: Icons.event_rounded,
                  label: "Day".tr,
                  value: _search.day == null ? "Any day".tr : cpDay(_search.day!),
                  onTap: _pickDay,
                  onClear: _search.day == null ? null : () => setState(() => _search = _search.copyWith(clearDay: true)),
                ),
              ),
              if (!parcel)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text("Seats".tr, style: t.caption.copyWith(color: c.textMuted)),
                    CpSeatsStepper(
                      value: _search.seats,
                      max: CpRules.maxSeats,
                      onChanged: (n) => setState(() => _search = _search.copyWith(seats: n)),
                      keyPrefix: 'cp_search_seats',
                    ),
                  ],
                ),
            ],
          ),
          if (parcel) ...[
            const DsDivider(spacing: 0),
            Padding(
              padding: const EdgeInsets.only(top: DsSpace.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: DsDropdown<String>(
                      key: const Key('cp_search_type'),
                      label: "Item type".tr,
                      value: type?.id ?? '',
                      bottomSpacing: DsSpace.sm,
                      items: [
                        DropdownMenuItem<String>(value: '', child: Text("Any item type".tr)),
                        for (final CpItemType x in published)
                          DropdownMenuItem<String>(
                            value: x.id,
                            // Client point 70: the open menu is a route of its
                            // own, outside the page's DsAccentScope below; its
                            // icons keep the service's colour.
                            child: DsAccentScope(
                              color: accent.main,
                              retheme: false,
                              child: Row(
                                children: [
                                  CpItemIcon(x.icon, size: 24),
                                  const DsGap(DsSpace.sm),
                                  Flexible(child: Text(x.title, overflow: TextOverflow.ellipsis)),
                                ],
                              ),
                            ),
                          ),
                      ],
                      onChanged: (id) => setState(() {
                        _typeId = id == null || id.isEmpty ? null : id;
                        _qty.clear();
                      }),
                    ),
                  ),
                  if (type != null) ...[
                    const DsGap(DsSpace.sm),
                    SizedBox(
                      width: 120,
                      child: DsTextField(
                        key: const Key('cp_search_qty'),
                        controller: _qty,
                        label: type.countUnit == CpUnit.kg ? "kg".tr : (type.countUnit == CpUnit.bag ? "Bags".tr : "Items".tr),
                        hint: CpRules.quantityText(CpRules.minQuantity(type)),
                        bottomSpacing: DsSpace.sm,
                        keyboardType: TextInputType.numberWithOptions(decimal: type.countUnit == CpUnit.kg),
                        inputFormatters: [FilteringTextInputFormatter.allow(type.countUnit == CpUnit.kg ? RegExp(r'[0-9.,]') : RegExp(r'[0-9]'))],
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (badQuantity)
              Padding(
                padding: const EdgeInsets.only(bottom: DsSpace.sm),
                child: Text(
                  type.countUnit == CpUnit.kg
                      ? 'A parcel of this type weighs at most @max kg.'.trParams({'max': CpRules.kgText(type.maxWeightKg ?? CpItemType.defaultMaxWeightKg)})
                      : "Enter a whole number.".tr,
                  key: const Key('cp_search_qty_error'),
                  style: t.bodySm.copyWith(color: c.dangerStrong),
                ),
              ),
          ],
        ],
      ),
    );

    final Widget page = DsScaffold.collapsing(
      title: title,
      onRefresh: _load,
      actions: [
        const ServiceSwitchButton(),
        if (_signedIn) ...[
          DsIconButton(key: const Key('cp_my_trips'), icon: Icons.hail_rounded, semanticLabel: "My carpool trips".tr, onPressed: () => Get.to(() => const MyCarpoolTripsScreen())),
          DsIconButton(
            key: const Key('cp_my_rides'),
            icon: Icons.directions_car_outlined,
            semanticLabel: "My carpool rides".tr,
            onPressed: () => Get.to(() => MyCarpoolRidesScreen(section: widget.section)),
          ),
          DsIconButton(
            key: const Key('cp_profile'),
            icon: Icons.account_circle_outlined,
            semanticLabel: "My carpool profile".tr,
            onPressed: () async {
              await Get.to(() => CarpoolProfileScreen(sectionId: _sectionId));
              if (mounted) _load();
            },
          ),
        ],
      ],
      bottomBar: _actionBar(parcel: parcel, solid: solid),
      slivers: [
        if (!_signedIn)
          pad(
            Padding(
              padding: const EdgeInsets.only(top: DsSpace.xl),
              child: DsEmptyState(
                icon: Icons.directions_car_filled_outlined,
                title: "Log in to find a ride or offer one".tr,
                message: "Share a car between towns: book a seat, or offer the empty seats of your car.".tr,
                actionLabel: "Log In".tr,
                onAction: () => Get.offAll(const LoginScreen()),
              ),
            ),
          )
        else ...[
          if (_settings.parcel.enabled)
            pad(
              Padding(
                padding: const EdgeInsets.only(top: DsSpace.sm),
                child: _CpModeCards(
                  key: const Key('cp_search_mode'),
                  parcel: parcel,
                  ride: rideAccent,
                  parcelAccent: parcelAccent,
                  onChanged: (p) => setState(() => _parcel = p),
                ),
              ),
            ),
          pad(
            Padding(
              padding: const EdgeInsets.only(top: DsSpace.md),
              child: _CpHowItWorks(parcel: parcel, accent: accent),
            ),
          ),
          if (parcel)
            pad(
              Padding(
                padding: const EdgeInsets.only(top: DsSpace.md),
                child: _CpParcelTabs(
                  key: const Key('cp_parcel_tabs'),
                  requests: requests,
                  accent: parcelAccent,
                  onChanged: (r) => setState(() => _requestsTab = r),
                ),
              ),
            ),
          if (requests)
            ..._requestSlivers(context, pad)
          else ...[
            pad(
              Padding(
                padding: const EdgeInsets.only(top: DsSpace.sm),
                child: searchCard,
              ),
            ),
            if (_loading)
              pad(
                const Padding(
                  padding: EdgeInsets.only(top: DsSpace.lg),
                  child: DsSkeletonList(itemCount: 3),
                ),
              )
            else if (_failed && _rides.isEmpty)
              pad(DsErrorState(message: "Could not load the rides. Check your connection and try again.".tr, onRetry: _load))
            else if (matches.isEmpty)
              pad(
                Padding(
                  padding: const EdgeInsets.only(top: DsSpace.xl),
                  // Client point 70: the bar at the bottom has the service's
                  // action, so an empty list does not repeat it.
                  child: parcel
                      ? DsEmptyState(
                          key: const Key('cp_no_parcel_ride'),
                          icon: Icons.inventory_2_outlined,
                          title: "No ride takes this parcel yet".tr,
                          message: "Try another day, a place nearby or another item type, or post a shipping request.".tr,
                          compact: true,
                        )
                      : _search.filtered
                      ? Column(
                          children: [
                            DsEmptyState(
                              icon: Icons.directions_car_outlined,
                              title: "No ride matches your search".tr,
                              message: "Try another day or a place nearby.".tr,
                              compact: true,
                            ),
                            DsButton.ghost(
                              key: const Key('cp_search_clear'),
                              label: "Clear the search".tr,
                              icon: Icons.close_rounded,
                              onPressed: () => setState(() => _search = const CpSearch()),
                            ),
                          ],
                        )
                      : DsEmptyState(
                          icon: Icons.directions_car_outlined,
                          title: "No ride yet".tr,
                          message: "New rides will show here. You can offer one too.".tr,
                          compact: true,
                        ),
                ),
              )
            else ...[
              pad(
                DsSectionHeader(
                  title: _search.filtered || parcel ? "Results".tr : "Coming rides".tr,
                  icon: Icons.directions_car_outlined,
                  trailing: Text('${matches.length}', style: t.caption.copyWith(color: c.textMuted)),
                ),
              ),
              pad(
                Column(
                  children: [
                    for (int i = 0; i < matches.length; i++)
                      DsFadeSlideIn(
                        index: i,
                        child: CpRideCard(
                          match: matches[i],
                          seats: _search.seats,
                          parcel: parcel,
                          types: _itemTypes,
                          itemTypeId: parcel ? type?.id : null,
                          quantity: parcel ? quantity : null,
                          onTap: () => _open(matches[i]),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ],
    );
    return DsAccentScope(color: accent.main, child: page);
  }

  /// The chosen service's one action, in a bar at the bottom (client point
  /// 70): "Publish a ride" for passengers; "Post a shipping request" for
  /// parcels, on both tabs, waiting while the customer's region is read. No
  /// bar for a guest, nor for parcels when the customer has no region of the
  /// section (the Shipping requests tab says why).
  Widget? _actionBar({required bool parcel, required ({Color fill, Color on}) solid}) {
    if (!_signedIn || (parcel && _regionKnown && _region == null)) return null;
    return DsStickyBar(
      child: AnimatedSwitcher(
        duration: DsMotion.of(context, DsMotion.fast),
        child: parcel
            ? DsButton.primary(
                key: const Key('cp_post_request'),
                label: "Post a shipping request".tr,
                icon: Icons.post_add_rounded,
                size: DsButtonSize.lg,
                expand: true,
                color: solid.fill,
                loading: !_regionKnown,
                onPressed: _region == null ? null : _postRequest,
              )
            : DsButton.primary(
                key: const Key('cp_offer'),
                label: "Publish a ride".tr,
                icon: Icons.add_road_rounded,
                size: DsButtonSize.lg,
                expand: true,
                color: solid.fill,
                onPressed: _offer,
              ),
      ),
    );
  }

  /// The Shipping requests tab (phase 5 3.4.1): the open requests of the
  /// customer's region, newest first, [_shown] of them, then More.
  List<Widget> _requestSlivers(BuildContext context, Widget Function(Widget) pad) {
    final c = context.dsColors;
    final t = context.dsText;
    if (!_regionKnown) {
      return [
        pad(
          const Padding(
            padding: EdgeInsets.only(top: DsSpace.lg),
            child: DsSkeletonList(itemCount: 2),
          ),
        ),
      ];
    }
    final region = _region;
    if (region == null) {
      return [
        pad(
          Padding(
            padding: const EdgeInsets.only(top: DsSpace.xl),
            child: DsEmptyState(key: const Key('cp_requests_no_region'), icon: Icons.public_off_rounded, title: CpRules.noRegionKey.tr, compact: true),
          ),
        ),
      ];
    }
    return [
      pad(
        StreamBuilder<List<CpParcelRequest>>(
          stream: _requests,
          builder: (context, snap) {
            if (snap.hasError) {
              return DsErrorState(message: "Could not load the shipping requests. Check your connection and try again.".tr, onRetry: _loadRegion);
            }
            if (!snap.hasData) {
              return const Padding(
                padding: EdgeInsets.only(top: DsSpace.lg),
                child: DsSkeletonList(itemCount: 2),
              );
            }
            // Expired ones drop out as time passes.
            final List<CpParcelRequest> all = CpRules.openRequests(snap.data!, CarpoolService.clock());
            final List<CpParcelRequest> shown = all.take(_shown).toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DsSectionHeader(
                  // The region's name kept apart: in Arabic, 'Douala (QA)' lost its closing bracket to the start.
                  title: 'Shipping requests in @region'.trParams({'region': cpIsolate(context, region.name)}),
                  icon: Icons.post_add_rounded,
                  trailing: Text('${all.length}', style: t.caption.copyWith(color: c.textMuted)),
                ),
                if (all.isEmpty)
                  DsEmptyState(
                    key: const Key('cp_no_requests'),
                    icon: Icons.inventory_2_outlined,
                    title: "No shipping request yet".tr,
                    message: "Senders of your region post what they need to send here. Travellers make offers.".tr,
                    compact: true,
                  ),
                for (int i = 0; i < shown.length; i++)
                  DsFadeSlideIn(
                    index: i,
                    child: CpRequestCard(request: shown[i], onTap: () => _openRequest(shown[i])),
                  ),
                if (all.length > shown.length)
                  Center(
                    child: DsButton.ghost(key: const Key('cp_requests_more'), label: "View more".tr, icon: Icons.expand_more_rounded, onPressed: () => setState(() => _shown += CpRules.requestsPage)),
                  ),
              ],
            );
          },
        ),
      ),
    ];
  }
}

/// The two services side by side (client point 70): an icon, the service's
/// colour and what it is; the chosen one filled and checked, the other
/// outlined. A screen reader hears "Find a ride, Book a seat or offer your
/// empty seats, selected, button".
class _CpModeCards extends StatelessWidget {
  final bool parcel;
  final DsToneColors ride;
  final DsToneColors parcelAccent;
  final ValueChanged<bool> onChanged;

  const _CpModeCards({super.key, required this.parcel, required this.ride, required this.parcelAccent, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _CpModeCard(
              key: const Key('cp_mode_ride'),
              icon: Icons.people_alt_rounded,
              title: "Find a ride".tr,
              hint: "Book a seat or offer your empty seats".tr,
              accent: ride,
              selected: !parcel,
              onTap: () => onChanged(false),
            ),
          ),
          const DsGap(DsSpace.md),
          Expanded(
            child: _CpModeCard(
              key: const Key('cp_mode_parcel'),
              icon: Icons.inventory_2_rounded,
              title: "Send a parcel".tr,
              hint: "A traveller going there carries your parcel".tr,
              accent: parcelAccent,
              selected: parcel,
              onTap: () => onChanged(true),
            ),
          ),
        ],
      ),
    );
  }
}

class _CpModeCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String hint;
  final DsToneColors accent;
  final bool selected;
  final VoidCallback onTap;

  const _CpModeCard({super.key, required this.icon, required this.title, required this.hint, required this.accent, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ({Color fill, Color on}) solid = CpModeColors.solid(accent);
    return MergeSemantics(
      child: Semantics(
        selected: selected,
        inMutuallyExclusiveGroup: true,
        child: DsPressable(
          onTap: onTap,
          haptic: true,
          child: AnimatedContainer(
            duration: DsMotion.of(context, DsMotion.base),
            curve: DsMotion.emphasized,
            constraints: const BoxConstraints(minHeight: 112),
            // The chosen card's 2 dp border takes 1 dp of its padding, so
            // the content stays still when the choice changes.
            padding: EdgeInsets.all(selected ? DsSpace.md - 1 : DsSpace.md),
            decoration: BoxDecoration(
              color: selected ? solid.fill : c.surface,
              borderRadius: DsRadius.brLg,
              border: Border.all(color: selected ? solid.fill : c.border, width: selected ? 2 : 1),
              boxShadow: selected ? DsShadows.glow(context, color: solid.fill) : DsShadows.xs(context),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: selected ? solid.on.withValues(alpha: 0.14) : accent.soft, borderRadius: DsRadius.brMd),
                      child: Icon(icon, size: 26, color: selected ? solid.on : accent.strong),
                    ),
                    const Spacer(),
                    AnimatedSwitcher(
                      duration: DsMotion.of(context, DsMotion.fast),
                      transitionBuilder: (child, animation) => ScaleTransition(scale: animation, child: child),
                      child: Icon(
                        selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                        key: ValueKey<bool>(selected),
                        size: 22,
                        color: selected ? solid.on : c.textMuted,
                      ),
                    ),
                  ],
                ),
                const DsGap(DsSpace.sm),
                Text(title, style: t.titleSm.copyWith(color: selected ? solid.on : c.textPrimary)),
                const DsGap(DsSpace.xxs),
                Text(hint, style: t.bodySm.copyWith(color: selected ? solid.on : c.textSecondary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// How the chosen service works, in three steps on its soft tint (client
/// point 70).
class _CpHowItWorks extends StatelessWidget {
  final bool parcel;
  final DsToneColors accent;

  const _CpHowItWorks({required this.parcel, required this.accent});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ({Color fill, Color on}) solid = CpModeColors.solid(accent);
    final List<String> steps = parcel
        ? ["Choose a trip going there".tr, "Pay and hand over your parcel".tr, "The receiver gives the code".tr]
        : ["Search your route".tr, "Book and pay your seat".tr, "Travel together".tr];
    // A step's number in a circle that grows with the text size.
    final double circle = max(28.0, MediaQuery.textScalerOf(context).scale(20));
    return AnimatedSize(
      duration: DsMotion.of(context, DsMotion.base),
      curve: DsMotion.emphasized,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: DsMotion.of(context, DsMotion.base),
        child: Container(
          key: Key(parcel ? 'cp_how_parcel' : 'cp_how_ride'),
          width: double.infinity,
          padding: const EdgeInsets.all(DsSpace.md),
          decoration: BoxDecoration(color: accent.soft, borderRadius: DsRadius.brMd),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text("How it works".tr, style: t.labelSm.copyWith(color: DsColors.readableOn(accent.strong, accent.soft))),
              ),
              const DsGap(DsSpace.sm),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (int i = 0; i < steps.length; i++) ...[
                    if (i > 0) const DsGap(DsSpace.sm),
                    Expanded(
                      child: MergeSemantics(
                        child: Column(
                          children: [
                            Container(
                              width: circle,
                              height: circle,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(color: solid.fill, shape: BoxShape.circle),
                              child: Text('${i + 1}', style: t.labelSm.copyWith(color: solid.on)),
                            ),
                            const DsGap(DsSpace.xs),
                            Text(steps[i], textAlign: TextAlign.center, style: t.caption.copyWith(color: c.textPrimary)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Trips | Shipping requests (client point 70): light underline tabs in the
/// parcel colour, a second level under the service cards.
class _CpParcelTabs extends StatelessWidget {
  final bool requests;
  final DsToneColors accent;
  final ValueChanged<bool> onChanged;

  const _CpParcelTabs({super.key, required this.requests, required this.accent, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    Widget tab({required Key key, required IconData icon, required String label, required bool selected, required VoidCallback onTap}) {
      final Color fg = selected ? accent.strong : c.textSecondary;
      return MergeSemantics(
        key: key,
        child: Semantics(
          button: true,
          selected: selected,
          inMutuallyExclusiveGroup: true,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Column(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(DsSpace.sm),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(icon, size: 18, color: fg),
                          const DsGap(6),
                          Flexible(
                            child: Text(
                              label,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: t.label.copyWith(color: fg, fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  AnimatedContainer(
                    duration: DsMotion.of(context, DsMotion.base),
                    curve: DsMotion.emphasized,
                    height: 3,
                    decoration: BoxDecoration(color: selected ? accent.strong : Colors.transparent, borderRadius: const BorderRadius.vertical(top: Radius.circular(3))),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // Both tabs as tall as the taller, their lines on the divider.
    return DecoratedBox(
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.divider))),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: tab(key: const Key('cp_parcel_tab_trips'), icon: Icons.route_outlined, label: "Trips".tr, selected: !requests, onTap: () => onChanged(false)),
            ),
            Expanded(
              child: tab(key: const Key('cp_parcel_tab_requests'), icon: Icons.post_add_rounded, label: "Shipping requests".tr, selected: requests, onTap: () => onChanged(true)),
            ),
          ],
        ),
      ),
    );
  }
}
