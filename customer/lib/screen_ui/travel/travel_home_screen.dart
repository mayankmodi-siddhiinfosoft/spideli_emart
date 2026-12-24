import 'dart:async';

import 'package:customer/models/commodities_model.dart' show ComRegion;
import 'package:customer/models/section_model.dart';
import 'package:customer/models/travel_model.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart' show reIso;
import 'package:customer/screen_ui/travel/travel_departure_screen.dart';
import 'package:customer/screen_ui/travel/travel_widgets.dart';
import 'package:customer/service/travel_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/travel_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:customer/screen_ui/service_home_screen/service_switch_button.dart';

/// Spideli Travel (APP-SPEC-TR-TRAVEL section 3.1; design
/// .qa/specs/TRAVEL-DESIGN.md T-D2, T-D3, T-D5, T-D11, T-D12): the Travel
/// home, opened from the section list: "Book a bus ticket" with Leaving from
/// / Going to (the cities of the active routes of the customer's region,
/// a searchable sheet each, a swap button), the day (Today, Tomorrow, or a
/// day up to TrRules.maxDaysAhead ahead), the routes served as shortcuts,
/// and that day's departures on sale, live, by time. A departure opens its
/// page; the app bar's action opens My bus tickets. A guest sees the Log in
/// state (T-D3).
///
/// The customer's region (T-D2: Commodities' rule) keeps the routes and
/// departures of that region; none known: every region of the section.
/// Today is the phone's date (the region's time zone is not readable).
/// Without [section] (a push, a notice), the Travel section is found
/// (T-D11); none: "Spideli Travel is not open yet.".
class TravelHomeScreen extends StatefulWidget {
  final SectionModel? section;

  const TravelHomeScreen({super.key, this.section});

  @override
  State<TravelHomeScreen> createState() => TravelHomeScreenState();
}

class TravelHomeScreenState extends State<TravelHomeScreen> {
  bool _loading = true;

  /// The Travel section (given, else found); null once looked for: none.
  SectionModel? _section;

  /// The customer's region (T-D2); null: none known, every region.
  ComRegion? _region;

  /// One listener per stream: kept here, made again on a refresh, a retry
  /// or another day.
  Stream<List<TrRoute>>? _routes;
  Stream<List<TrDeparture>>? _departures;

  /// The search: the cities (null: not chosen) and the day.
  String? _from;
  String? _to;
  late DateTime _day;

  /// Bumped by each load, so an older load's answer is dropped.
  int _generation = 0;

  /// The results' header, scrolled to by "See the departures".
  final GlobalKey _resultsKey = GlobalKey();

  bool get _signedIn => TrService.uid.isNotEmpty;

  String get _sectionId => _section?.id ?? '';

  /// The search, for tests.
  @visibleForTesting
  ({String? from, String? to, DateTime day, String? regionId}) get search => (from: _from, to: _to, day: _day, regionId: _region?.id);

  /// The first and last days the search offers, from the phone's date now.
  ({DateTime first, DateTime last}) get _days => TrRules.searchDays(TrService.clock());

  @override
  void initState() {
    super.initState();
    _day = _days.first;
    _load();
  }

  /// The section (given, else found), then the customer's region (it filters
  /// the routes and departures), then the routes and the day's departures,
  /// live.
  Future<void> _load() async {
    final int generation = ++_generation;
    if (!_signedIn) {
      setState(() {
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
    });
    final SectionModel? section = widget.section ?? await TrService.section();
    ComRegion? region;
    if (section != null) {
      try {
        region = await TrService.customerRegion(section);
      } catch (e) {
        debugPrint('travel: region not read (${e.runtimeType})');
      }
    }
    if (!mounted || generation != _generation) return;
    // A day already past (the screen left open over midnight) moves to today.
    final DateTime first = _days.first;
    setState(() {
      _section = section;
      _region = region;
      if (_day.isBefore(first)) _day = first;
      _routes = section == null ? null : TrService.watchRoutes(_sectionId);
      _departures = section == null ? null : TrService.watchDepartures(_sectionId, TrRules.dayKey(_day));
      _loading = false;
    });
  }

  void _retryRoutes() {
    setState(() {
      _routes = TrService.watchRoutes(_sectionId);
    });
  }

  void _retryDepartures() {
    setState(() {
      _departures = TrService.watchDepartures(_sectionId, TrRules.dayKey(_day));
    });
  }

  void _setDay(DateTime day) {
    final DateTime d = DateTime(day.year, day.month, day.day);
    if (d == _day) return;
    setState(() {
      _day = d;
      _departures = TrService.watchDepartures(_sectionId, TrRules.dayKey(d));
    });
  }

  Future<void> _pickDay() async {
    final ({DateTime first, DateTime last}) days = _days;
    final DateTime initial = _day.isBefore(days.first) ? days.first : (_day.isAfter(days.last) ? days.last : _day);
    final DateTime? day = await showDatePicker(context: context, initialDate: initial, firstDate: days.first, lastDate: days.last, helpText: "Choose a day".tr);
    if (day != null && mounted) _setDay(day);
  }

  Future<void> _pickCity({required bool from, required List<String> cities}) async {
    final String? city = await DsBottomSheet.show<String>(
      title: (from ? "Leaving from" : "Going to").tr,
      child: _TrCitySheet(cities: cities, selected: from ? _from : _to),
    );
    if (city == null || city.isEmpty || !mounted) return;
    setState(() {
      if (from) {
        _from = city;
      } else {
        _to = city;
      }
    });
  }

  void _swap() {
    setState(() {
      final String? from = _from;
      _from = _to;
      _to = from;
    });
  }

  void _shortcut(({String from, String to}) route) {
    setState(() {
      _from = route.from;
      _to = route.to;
    });
    _showResults();
  }

  /// Scrolls the results into view (after the frame that builds them).
  void _showResults() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? ctx = _resultsKey.currentContext;
      if (ctx == null || !mounted) return;
      Scrollable.ensureVisible(ctx, duration: DsMotion.base, curve: Curves.easeOutCubic, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    });
  }

  void _see(List<String> fromCities) {
    if (_from == null && _to == null) {
      _pickCity(from: true, cities: fromCities);
      return;
    }
    _showResults();
  }

  void _choose(TrDeparture d) {
    Get.to(() => TravelDepartureScreen(departureId: d.id, section: _section), preventDuplicates: false);
  }

  Widget _pad(Widget child) => SliverToBoxAdapter(
        child: DsResponsive(
          maxWidth: DsLayout.wideMax,
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg), child: child),
        ),
      );

  @override
  Widget build(BuildContext context) {
    // F62: the admin's French or English name; the screen's own words
    // without one.
    final String shown = _section?.displayName ?? widget.section?.displayName ?? '';
    final String title = shown.isEmpty ? "Book a bus ticket".tr : shown;

    if (!_signedIn) {
      return DsScaffold.collapsing(
        title: title,
        slivers: [
          _pad(const Padding(padding: EdgeInsets.only(top: DsSpace.xl), child: TrGuestState())),
        ],
      );
    }

    if (_loading) {
      return DsScaffold.collapsing(
        title: title,
        slivers: [
          _pad(const Padding(
            padding: EdgeInsets.only(top: DsSpace.lg),
            child: DsSkeletonList(key: Key('tr_loading'), itemCount: 3, leading: false, trailing: false),
          )),
        ],
      );
    }

    if (_section == null) {
      return DsScaffold.collapsing(
        title: title,
        onRefresh: _load,
        slivers: [
          _pad(Padding(
            padding: const EdgeInsets.only(top: DsSpace.xl),
            child: DsEmptyState(key: const Key('tr_no_section'), icon: Icons.directions_bus_outlined, title: TrRules.noSectionKey.tr, compact: true),
          )),
        ],
      );
    }

    return DsScaffold.collapsing(
      title: title,
      onRefresh: _load,
      actions: [
        const ServiceSwitchButton(),
        DsIconButton(
          key: const Key('tr_my_tickets'),
          icon: Icons.confirmation_number_outlined,
          semanticLabel: "My bus tickets".tr,
          onPressed: () => trOpenMyTickets(section: _section),
        ),
      ],
      slivers: [
        StreamBuilder<List<TrRoute>>(
          stream: _routes,
          builder: (context, snap) {
            if (snap.hasError) {
              return _pad(Padding(
                padding: const EdgeInsets.only(top: DsSpace.lg),
                child: DsErrorState(
                  key: const Key('tr_routes_error'),
                  message: "Could not load the routes. Check your connection and try again.".tr,
                  onRetry: _retryRoutes,
                  compact: true,
                ),
              ));
            }
            if (!snap.hasData) {
              return _pad(const Padding(
                padding: EdgeInsets.only(top: DsSpace.lg),
                child: DsSkeletonList(key: Key('tr_loading'), itemCount: 2, leading: false, trailing: false),
              ));
            }
            return SliverMainAxisGroup(slivers: _page(context, snap.data!));
          },
        ),
        const SliverToBoxAdapter(child: DsGap(DsSpace.xl)),
      ],
    );
  }

  List<Widget> _page(BuildContext context, List<TrRoute> routes) {
    final String? regionId = _region?.id;
    final ({List<String> from, List<String> to}) cities = TrRules.cities(routes, regionId);
    final List<({String from, String to})> shortcuts = TrRules.shortcuts(routes, regionId);
    if (cities.from.isEmpty && cities.to.isEmpty) {
      return [
        _pad(Padding(
          padding: const EdgeInsets.only(top: DsSpace.xl),
          child: DsEmptyState(key: const Key('tr_no_routes'), icon: Icons.alt_route_rounded, title: "No bus route is open in your region yet.".tr, compact: true),
        )),
      ];
    }
    return [
      _pad(Padding(padding: const EdgeInsets.only(top: DsSpace.md), child: _searchCard(context, cities))),
      if (shortcuts.isNotEmpty) ...[
        _pad(DsSectionHeader(
          key: const Key('tr_shortcuts_header'),
          title: "Routes served".tr,
          icon: Icons.alt_route_rounded,
          padding: const EdgeInsets.only(top: DsSpace.lg, bottom: DsSpace.sm),
        )),
        _pad(Wrap(
          key: const Key('tr_shortcuts'),
          spacing: DsSpace.xs,
          runSpacing: DsSpace.xs,
          children: [
            for (final ({String from, String to}) r in shortcuts)
              ChoiceChip(
                key: Key('tr_shortcut:${TrRules.cityKey(r.from)}>${TrRules.cityKey(r.to)}'),
                showCheckmark: false,
                selected: _from != null && _to != null && TrRules.sameCity(_from!, r.from) && TrRules.sameCity(_to!, r.to),
                label: TrRouteLine(from: TrPlace(city: r.from), to: TrPlace(city: r.to), style: context.dsText.labelSm),
                onSelected: (_) => _shortcut(r),
              ),
          ],
        )),
      ],
      ..._results(context),
    ];
  }

  /// "Book a bus ticket": the cities, the swap, the day, See the departures.
  Widget _searchCard(BuildContext context, ({List<String> from, List<String> to}) cities) {
    final c = context.dsColors;
    final t = context.dsText;
    final ({DateTime first, DateTime last}) days = _days;
    final DateTime today = days.first;
    final DateTime tomorrow = DateTime(today.year, today.month, today.day + 1);
    final bool otherDay = _day != today && _day != tomorrow;

    Widget field({required Key key, required IconData icon, required String label, required String? value, required VoidCallback onTap, VoidCallback? onClear}) => InkWell(
          key: key,
          onTap: onTap,
          borderRadius: DsRadius.brMd,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
              child: Row(children: [
                Icon(icon, size: 20, color: c.brandStrong),
                const DsGap(DsSpace.sm),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(label, style: t.caption.copyWith(color: c.textMuted)),
                    Text(
                      value == null ? "Choose a city".tr : reIso(value),
                      style: value == null ? t.body.copyWith(color: c.textMuted) : t.bodyStrong,
                    ),
                  ]),
                ),
                if (onClear != null) DsIconButton(key: Key('${(key as ValueKey<String>).value}_clear'), icon: Icons.close_rounded, semanticLabel: "Clear".tr, size: 36, onPressed: onClear),
              ]),
            ),
          ),
        );

    Widget day({required Key key, required String label, required bool selected, required VoidCallback onTap, IconData? icon}) => ChoiceChip(
          key: key,
          avatar: icon == null ? null : Icon(icon, size: 18),
          label: Text(label),
          selected: selected,
          showCheckmark: icon == null,
          onSelected: (_) => onTap(),
        );

    return DsCard.outlined(
      key: const Key('tr_search'),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.directions_bus_outlined, size: 22, color: c.brandStrong),
          const DsGap(DsSpace.sm),
          Expanded(child: Semantics(header: true, child: Text("Book a bus ticket".tr, style: t.titleSm))),
        ]),
        const DsGap(DsSpace.sm),
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              field(
                key: const Key('tr_from'),
                icon: Icons.trip_origin_rounded,
                label: "Leaving from".tr,
                value: _from,
                onTap: () => _pickCity(from: true, cities: cities.from),
                onClear: _from == null ? null : () => setState(() => _from = null),
              ),
              const DsDivider(spacing: 0),
              field(
                key: const Key('tr_to'),
                icon: Icons.place_rounded,
                label: "Going to".tr,
                value: _to,
                onTap: () => _pickCity(from: false, cities: cities.to),
                onClear: _to == null ? null : () => setState(() => _to = null),
              ),
            ]),
          ),
          const DsGap(DsSpace.xs),
          DsIconButton(
            key: const Key('tr_swap'),
            icon: Icons.swap_vert_rounded,
            semanticLabel: "Swap the cities".tr,
            variant: DsIconButtonVariant.tonal,
            onPressed: _from == null && _to == null ? null : _swap,
          ),
        ]),
        const DsGap(DsSpace.md),
        Text("tr_day".tr, style: t.caption.copyWith(color: c.textMuted)),
        const DsGap(DsSpace.xs),
        Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xs, children: [
          day(key: const Key('tr_day_today'), label: "Today".tr, selected: _day == today, onTap: () => _setDay(today)),
          day(key: const Key('tr_day_tomorrow'), label: "Tomorrow".tr, selected: _day == tomorrow, onTap: () => _setDay(tomorrow)),
          day(key: const Key('tr_day_pick'), label: otherDay ? trDay(_day) : "Choose a day".tr, selected: otherDay, icon: Icons.event_rounded, onTap: _pickDay),
        ]),
        const DsGap(DsSpace.md),
        DsButton.primary(
          key: const Key('tr_see'),
          label: "See the departures".tr,
          icon: Icons.search_rounded,
          expand: true,
          onPressed: () => _see(cities.from),
        ),
      ]),
    );
  }

  /// The day's departures on sale (T-D5), live, checked again at each
  /// build (a departure stays `scheduled` until the hourly job).
  List<Widget> _results(BuildContext context) {
    final c = context.dsColors;
    final ComRegion? region = _region;
    final String regionName = region == null ? '' : (region.name.isEmpty ? region.id : region.name);
    Widget header(int? count) => DsSectionHeader(
          key: _resultsKey,
          title: 'Departures on @date'.trParams({'date': trDay(_day)}),
          subtitle: region == null ? "All regions".tr : 'Departures in @region'.trParams({'region': reIso(regionName)}),
          icon: Icons.departure_board_rounded,
          padding: const EdgeInsets.only(top: DsSpace.lg, bottom: DsSpace.md),
          trailing: count == null
              ? null
              : Text(count == 0 ? "tr_departures_zero".tr : count == 1 ? "1 departure".tr : '@n departures'.trParams({'n': '$count'}), key: const Key('tr_count'), style: context.dsText.caption.copyWith(color: c.textMuted)),
        );

    if (_from == null && _to == null) {
      return [
        _pad(header(null)),
        _pad(DsEmptyState(key: const Key('tr_choose_cities'), icon: Icons.alt_route_rounded, title: "Choose where you leave from and where you go.".tr, compact: true)),
      ];
    }
    return [
      StreamBuilder<List<TrDeparture>>(
        stream: _departures,
        builder: (context, snap) {
          if (snap.hasError) {
            return SliverMainAxisGroup(slivers: [
              _pad(header(null)),
              _pad(DsErrorState(
                key: const Key('tr_error'),
                message: "Could not load the departures. Check your connection and try again.".tr,
                onRetry: _retryDepartures,
                compact: true,
              )),
            ]);
          }
          if (!snap.hasData) {
            return SliverMainAxisGroup(slivers: [
              _pad(header(null)),
              _pad(const DsSkeletonList(key: Key('tr_results_loading'), itemCount: 2, leading: false, trailing: false)),
            ]);
          }
          final List<TrDeparture> shown = TrRules.results(snap.data!, regionId: region?.id, from: _from, to: _to, now: TrService.clock());
          return SliverMainAxisGroup(slivers: [
            _pad(header(shown.length)),
            if (shown.isEmpty)
              _pad(DsEmptyState(key: const Key('tr_empty'), icon: Icons.event_busy_outlined, title: "No departure for this day. Try another date.".tr, compact: true))
            else
              _pad(Column(children: [
                for (int i = 0; i < shown.length; i++)
                  DsFadeSlideIn(
                    index: i,
                    child: TrDepartureCard(departure: shown[i], onChoose: () => _choose(shown[i])),
                  ),
              ])),
          ]);
        },
      ),
    ];
  }
}

/// The cities to choose from (Leaving from or Going to), searchable (case
/// and accents ignored). Closes with the city chosen.
class _TrCitySheet extends StatefulWidget {
  final List<String> cities;
  final String? selected;

  const _TrCitySheet({required this.cities, this.selected});

  @override
  State<_TrCitySheet> createState() => _TrCitySheetState();
}

class _TrCitySheetState extends State<_TrCitySheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final String q = TrRules.cityKey(_query);
    final List<String> shown = [
      for (final String city in widget.cities)
        if (q.isEmpty || TrRules.cityKey(city).contains(q)) city,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DsSearchBar(
          key: const Key('tr_city_search'),
          hint: "Search a city".tr,
          onChanged: (v) {
            setState(() {
              _query = v;
            });
          },
        ),
        const DsGap(DsSpace.sm),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: DsSpace.xl),
            child: Text("No city found.".tr, key: const Key('tr_city_none'), textAlign: TextAlign.center, style: t.body.copyWith(color: c.textSecondary)),
          ),
        for (final String city in shown)
          InkWell(
            key: Key('tr_city:$city'),
            onTap: () => Navigator.of(context).pop(city),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
                child: Row(children: [
                  Icon(Icons.location_city_rounded, size: 18, color: c.textMuted),
                  const DsGap(DsSpace.sm),
                  Expanded(child: Text(reIso(city), style: (_isSelected(city) ? t.bodyStrong : t.body).copyWith(color: c.textPrimary))),
                  if (_isSelected(city)) Icon(Icons.check_rounded, color: c.brandStrong, semanticLabel: "Selected".tr),
                ]),
              ),
            ),
          ),
      ],
    );
  }

  bool _isSelected(String city) => widget.selected != null && TrRules.sameCity(widget.selected!, city);
}
