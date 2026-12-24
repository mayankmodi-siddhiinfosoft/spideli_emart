import 'dart:async';
import 'dart:math';

import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/carpool/carpool_profile_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_vehicle_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/screen_ui/carpool/driver_ride_screen.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:customer/utils/real_estate_rules.dart' show ReMoney;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

// Spideli Carpool for people: Publish a ride (APP-SPEC-CARPOOL-PEOPLE.md
// 2.5, 3.5; "publishing a ride stays in the app"). From, up to 5
// stop-overs, to (Google's place search, the map, or a published ride's
// place); the day and time; the car (one of the customer's, added here if
// none); the seats (at most the car's seats but the driver's); the price of
// a seat for each leg, pre-filled with the suggested price (the leg's
// distance × the price per km of the car's vehicle type) and refused
// outside the section's range; luggage; women only (a woman driver);
// notes. The distances come from Google's route, else are estimated. The
// ride is priced in the currency of the region where it starts, the one
// rule for a carpool place (APP-SPEC-F68-CARPOOL-DEPARTURE-SERVED 3,
// CpRules.servedRegion): a published region of the section whose published
// zone contains the start, the customer's own first, else the smallest
// zone's, never one of another country than the start's (its place's, else
// its position geocoded); a start that no such region serves is refused.
// The destination and the stop-overs need not be served. Only when
// the section allows it: approved documents (Verify Publish) and the hours
// between two departures; the service checks again against the server's
// data. Publishing writes the ride only, never `bookedSeats` (phase 2 2.4).
// Phase 5 (APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5 3.1): "I can carry parcels"
// lists the admin's published item types (icon, name, unit, in order); for
// each one ticked, the price per unit within the region's limits and the
// room. It writes `parcelOffers`, never `parcelBooked` nor `parcelSpace`.
//
// Archetype **D - form**.

class OfferRideScreen extends StatefulWidget {
  final SectionModel section;

  const OfferRideScreen({super.key, required this.section});

  @override
  State<OfferRideScreen> createState() => _OfferRideScreenState();
}

class _OfferRideScreenState extends State<OfferRideScreen> {
  // What the form needs from the server.
  bool _loading = true;
  bool _loadFailed = false;
  CpSettings _settings = const CpSettings();
  CpProfile _me = const CpProfile();
  List<CpVehicle> _cars = const [];
  Map<String, CpVehicleType> _types = const {};
  List<DateTime> _myDepartures = const [];
  List<CpPoint> _known = const [];

  // The form.
  CpPoint? _from;
  CpPoint? _to;
  final List<CpPoint?> _stops = [];
  DateTime? _day;
  TimeOfDay? _time;
  CpVehicle? _car;
  int _seats = 3;
  int _luggage = 1;
  bool _womenOnly = false;
  final List<TextEditingController> _prices = [TextEditingController()];

  /// Whether the driver typed the price of each leg (never overwritten).
  final List<bool> _typed = [false];
  final TextEditingController _notes = TextEditingController();

  /// Parcels (phase 5 3.1): offered, the item types ticked, and for each its
  /// price per unit and room.
  bool _parcels = false;
  Map<String, CpItemType> _itemTypes = const {};
  final Set<String> _ticked = {};
  final Map<String, TextEditingController> _linePrice = {};
  final Map<String, TextEditingController> _lineRoom = {};

  // The route through the places.
  CpRouteInfo? _route;
  String _routeKey = '';
  bool _measuring = false;

  bool _saving = false;
  String? _problem;

  String get _sectionId => widget.section.id ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final TextEditingController c in [..._prices, _notes, ..._linePrice.values, ..._lineRoom.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final List<Object> got = await Future.wait<Object>([
        CarpoolService.settings(_sectionId, fresh: true),
        CarpoolService.myProfileFromServer(),
        CarpoolService.myVehicles(),
        CarpoolService.vehicleTypes(),
        CarpoolService.myRides().first,
        CarpoolService.itemTypes(fresh: true),
      ]);
      if (!mounted) return;
      setState(() {
        _settings = got[0] as CpSettings;
        _me = got[1] as CpProfile;
        _cars = got[2] as List<CpVehicle>;
        _types = {for (final CpVehicleType x in got[3] as List<CpVehicleType>) x.id: x};
        _myDepartures = CpRules.otherDepartures(got[4] as List<CpRide>);
        _itemTypes = got[5] as Map<String, CpItemType>;
        _ticked.removeWhere((id) => _itemTypes[id]?.publish != true);
        _car = _cars.where((c) => c.id == _car?.id).firstOrNull ?? (_cars.isEmpty ? null : _cars.first);
        _seats = _seats.clamp(1, max(1, _maxSeats));
        _loading = false;
      });
      _prefillPrices();
    } catch (e) {
      debugPrint('carpool: publishing form not loaded (${e.runtimeType})');
      if (mounted) {
        setState(() {
          _loadFailed = true;
          _loading = false;
        });
      }
    }
    try {
      final List<CpRide> rides = await CarpoolService.rides(_sectionId);
      if (mounted) setState(() => _known = cpKnownPlaces(rides));
    } catch (e) {
      debugPrint('carpool: places not read (${e.runtimeType})');
    }
  }

  List<CpPoint?> get _points => [_from, ..._stops, _to];

  /// The most seats the chosen car offers.
  int get _maxSeats => min(CpRules.maxSeats, _car?.offerableSeats ?? CpRules.maxSeats);

  num get _pricePerKm => _types[_car?.vehicleTypeId]?.pricePerKm ?? 0;

  /// The ride's region and currency: its start's, among the section's
  /// regions (F68, as the service decides it); null before a start is
  /// chosen or when Spideli does not serve it.
  ({String regionId, String currency})? get _where => _from == null ? null : CarpoolService.regionOf(_from!, sectionRegionIds: _settings.regionIds, sectionActive: _settings.active);

  String get _currency => _where?.currency ?? '';

  String get _regionId => _where?.regionId ?? '';

  /// The route, when measured for the places on the form now.
  CpRouteInfo? get _currentRoute => _routeKey == _keyOf(_points) ? _route : null;

  static String _keyOf(List<CpPoint?> points) => points.any((p) => p == null || !p.located) ? '' : points.map((p) => '${p!.latitude},${p.longitude}').join('|');

  /// One price field per leg.
  void _syncPrices() {
    final int legs = _points.length - 1;
    while (_prices.length < legs) {
      _prices.add(TextEditingController());
      _typed.add(false);
    }
    while (_prices.length > legs) {
      _prices.removeLast().dispose();
      _typed.removeLast();
    }
  }

  num? _suggested(int k) {
    final CpRouteInfo? route = _currentRoute;
    if (route == null || k >= route.legKm.length) return null;
    return CpRules.suggestedPrice(route.legKm[k], _pricePerKm, _currency);
  }

  /// The suggested price in each leg the driver has not typed.
  void _prefillPrices() {
    _syncPrices();
    for (int k = 0; k < _prices.length; k++) {
      final num? s = _suggested(k);
      if (s != null && !_typed[k]) _prices[k].text = _plain(s);
    }
    if (mounted) setState(() {});
  }

  static String _plain(num v) => v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(2);

  /// Measures the route once every place is chosen.
  Future<void> _measure() async {
    final List<CpPoint?> points = _points;
    final String key = _keyOf(points);
    if (key.isEmpty || key == _routeKey) return;
    setState(() {
      _routeKey = key;
      _route = null;
      _measuring = true;
    });
    final CpRouteInfo info = await CarpoolService.measureRoute([for (final CpPoint? p in points) p!]);
    if (!mounted || key != _routeKey) return;
    setState(() {
      _route = info;
      _measuring = false;
    });
    _prefillPrices();
  }

  /// The places changed: the prices follow the new suggested prices.
  void _placesChanged() {
    _syncPrices();
    for (int k = 0; k < _typed.length; k++) {
      _typed[k] = false;
    }
    _problem = null;
    _measure();
  }

  Future<void> _pick(String title, void Function(CpPoint p) set) async {
    final CpPoint? p = await pickCarpoolPlace(title: title, known: _known);
    if (p == null || !mounted) return;
    setState(() => set(p));
    _placesChanged();
    unawaited(_findStartCountry());
  }

  /// The start's country when its place came without one (a published
  /// ride's place, or the map's address not found): its position geocoded
  /// (CarpoolService.withCountry, which the service uses too). The ride's
  /// region is never one of another country (F68).
  Future<void> _findStartCountry() async {
    final CpPoint? start = _from;
    if (start == null || !start.located || CpRules.isoCountry(start.countryCode).isNotEmpty) return;
    final CpPoint found = await CarpoolService.withCountry(start);
    if (!mounted || !identical(_from, start) || identical(found, start)) return;
    setState(() => _from = found);
    _prefillPrices();
  }

  Future<void> _pickDay() async {
    final DateTime today = DateUtils.dateOnly(DateTime.now());
    final DateTime? day = await showDatePicker(context: context, initialDate: _day ?? today, firstDate: today, lastDate: today.add(CpRules.maxAhead), helpText: "Day of the ride".tr);
    if (day == null || !mounted) return;
    setState(() => _day = day);
    if (_time == null) await _pickTime();
  }

  Future<void> _pickTime() async {
    final TimeOfDay? time = await showTimePicker(context: context, initialTime: _time ?? const TimeOfDay(hour: 8, minute: 0), helpText: "Departure time".tr);
    if (time != null && mounted) setState(() => _time = time);
  }

  DateTime? get _departure => _day == null || _time == null ? null : DateTime(_day!.year, _day!.month, _day!.day, _time!.hour, _time!.minute);

  Future<void> _addCar() async {
    final dynamic car = await Get.to(() => CarpoolVehicleScreen(sectionId: _sectionId));
    if (car is! CpVehicle || !mounted) return;
    setState(() {
      _cars = [car, ..._cars.where((c) => c.id != car.id)];
      _car = car;
      _seats = _seats.clamp(1, max(1, _maxSeats));
    });
    _prefillPrices();
  }

  CpRideDraft get _draft {
    final CpRouteInfo? route = _currentRoute;
    return CpRideDraft(
      from: _from ?? const CpPoint(),
      stopOvers: [for (final CpPoint? p in _stops) p ?? const CpPoint()],
      to: _to ?? const CpPoint(),
      legPrices: [for (final TextEditingController c in _prices) ReMoney.parse(c.text)],
      legDistancesKm: route?.legKm ?? const [],
      durationMin: route?.durationMin,
      departureAt: _departure,
      totalSeats: _seats,
      vehicle: _car,
      womenOnly: _womenOnly && _me.gender == CpGender.female,
      luggage: _luggage,
      notes: _notes.text,
      // Empty fields fail the checks ("Enter ...").
      parcelOffers: [
        if (_parcels && _settings.parcel.enabled)
          for (final CpItemType type in _publishedTypes)
            if (_ticked.contains(type.id))
              CpParcelLine(categoryId: type.id, price: ReMoney.parse(_field(_linePrice, type.id).text) ?? -1, quantity: CpRules.parseQuantity(_field(_lineRoom, type.id).text, type.countUnit) ?? 0),
      ],
    );
  }

  /// The item types a ride may carry, in the admin's order.
  List<CpItemType> get _publishedTypes => CpRules.publishedTypes(_itemTypes.values);

  TextEditingController _field(Map<String, TextEditingController> fields, String id) => fields.putIfAbsent(id, TextEditingController.new);

  Future<void> _publish() async {
    FocusScope.of(context).unfocus();
    if (_measuring) {
      ShowToastDialog.showToast("Measuring the route. Please wait a moment.".tr);
      return;
    }
    if (_from != null && _from!.located && CpRules.isoCountry(_from!.countryCode).isEmpty) {
      // The start's country is still being found, or was not found when the
      // place was chosen: found (again) before the region is checked.
      setState(() => _saving = true);
      await _findStartCountry();
      if (!mounted) return;
      // The problem or the publishing below rebuilds the form.
      _saving = false;
    }
    final CpRideDraft draft = _draft;
    final ({String regionId, String currency})? where = _where;
    final String? problem = _from != null && where == null
        ? CpRules.noStartRegionKey.tr
        : _parcels && _settings.parcel.enabled && _ticked.isEmpty
        ? "Tick at least one item type, or turn off parcels.".tr
        : (() {
            final CpProblem? p = CpRules.rideProblem(
              draft,
              now: DateTime.now(),
              currency: where?.currency ?? '',
              settings: _settings,
              pricePerKm: _pricePerKm,
              otherDepartures: _myDepartures,
              regionId: where?.regionId ?? '',
              itemTypes: _itemTypes,
            );
            return p == null ? null : cpProblemText(p);
          })();
    if (problem != null) {
      setState(() => _problem = problem);
      ShowToastDialog.showToast(problem);
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      // The service finds the region again, with the section as the server has it.
      final CpRide ride = await CarpoolService.publishRide(draft: draft, sectionId: _sectionId);
      ShowToastDialog.showToast("Your ride is published.".tr);
      Get.off(() => CarpoolDriverRideScreen(rideId: ride.id, initial: ride));
    } catch (e) {
      if (e is CpRideException) setState(() => _problem = cpProblemText(e.problem));
      cpShowError(e, refused: "Your ride could not be published. Please try again.");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loadFailed) {
      return DsScaffold(
        title: "Publish a ride".tr,
        body: DsErrorState(message: "Could not check your account. Check your connection and try again.".tr, onRetry: _load),
      );
    }
    if (_loading) return DsScaffold(title: "Publish a ride".tr, body: const DsSkeletonForm());
    if (!CpRules.mayPublish(_settings, approved: _me.approved)) {
      return DsScaffold(
        title: "Publish a ride".tr,
        body: DsEmptyState(
          key: const Key('cp_not_approved'),
          icon: Icons.verified_user_outlined,
          title: "Spideli must approve your carpool documents first".tr,
          message:
              (_me.documentVerify == false
                      ? "Your documents are waiting for Spideli's review, or one was refused. Open your carpool profile to see them."
                      : "Send your carpool documents from your carpool profile. You can publish rides once Spideli approves them.")
                  .tr,
          actionLabel: "My carpool profile".tr,
          onAction: () async {
            await Get.to(() => CarpoolProfileScreen(sectionId: _sectionId));
            if (mounted) _load();
          },
        ),
      );
    }
    return _form(context);
  }

  Widget _form(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    _syncPrices();
    final List<CpPoint?> points = _points;
    final String currency = _currency;
    final bool whole = currency.isEmpty || ReMoney.isWhole(currency);
    final num total = _prices.fold<num>(0, (sum, ctl) => sum + (ReMoney.parse(ctl.text) ?? 0));
    final CpRouteInfo? route = _currentRoute;
    final num? routeKm = route == null || route.legKm.any((x) => x == null) ? null : route.legKm.fold<num>(0, (a, b) => a + b!);
    String name(CpPoint? p, String fallback) => p == null || p.name.isEmpty ? fallback : p.name;
    // As the ride page shows amounts (FCFA for XAF); the price field keeps the code.
    String money(num v) => cpMoney(v, regionId: _regionId, currency: currency);

    return DsScaffold(
      title: "Publish a ride".tr,
      maxContentWidth: DsLayout.contentMax,
      bottomBar: DsStickyBar(
        avoidKeyboard: true,
        child: DsButton.primary(key: const Key('cp_publish'), label: "Publish the ride".tr, icon: Icons.check_rounded, expand: true, loading: _saving, onPressed: _saving ? null : _publish),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
        children: [
          DsFormSection(
            title: "Route".tr,
            icon: Icons.alt_route_rounded,
            children: [
              _TapField(
                key: const Key('cp_offer_from'),
                icon: Icons.trip_origin_rounded,
                label: "Leaving from".tr,
                value: name(_from, "Choose a place".tr),
                onTap: () => _pick("Leaving from".tr, (p) => _from = p),
              ),
              for (int k = 0; k < _stops.length; k++)
                _TapField(
                  key: Key('cp_offer_stop_$k'),
                  icon: Icons.more_vert_rounded,
                  label: 'Stop-over @n'.trParams({'n': '${k + 1}'}),
                  value: name(_stops[k], "Choose a place".tr),
                  onTap: () => _pick('Stop-over @n'.trParams({'n': '${k + 1}'}), (p) => _stops[k] = p),
                  onRemove: () {
                    setState(() => _stops.removeAt(k));
                    _placesChanged();
                  },
                ),
              _TapField(key: const Key('cp_offer_to'), icon: Icons.place_rounded, label: "Going to".tr, value: name(_to, "Choose a place".tr), onTap: () => _pick("Going to".tr, (p) => _to = p)),
              if (_stops.length < CpRules.maxStopOvers)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: DsButton.ghost(
                    key: const Key('cp_offer_add_stop'),
                    label: "Add a stop-over".tr,
                    icon: Icons.add_rounded,
                    size: DsButtonSize.sm,
                    onPressed: () {
                      setState(() => _stops.add(null));
                      _placesChanged();
                    },
                  ),
                ),
              if (_measuring)
                Padding(
                  padding: const EdgeInsets.only(top: DsSpace.xs),
                  child: Text(
                    "Measuring the route...".tr,
                    key: const Key('cp_offer_measuring'),
                    style: t.caption.copyWith(color: c.textMuted),
                  ),
                )
              else if (route != null && routeKm != null)
                Padding(
                  padding: const EdgeInsets.only(top: DsSpace.xs),
                  child: Text(
                    [
                      cpKm(routeKm),
                      if (route.durationMin != null) 'about @time'.trParams({'time': cpDuration(route.durationMin!)}),
                      if (!route.measured) "estimated".tr,
                    ].join(' · '),
                    key: const Key('cp_offer_distance'),
                    style: t.bodySm.copyWith(color: c.textSecondary),
                  ),
                ),
            ],
          ),
          DsFormSection(
            title: "Date and time of departure".tr,
            icon: Icons.event_rounded,
            children: [
              _TapField(key: const Key('cp_offer_day'), icon: Icons.calendar_today_rounded, label: "Day".tr, value: _day == null ? "Choose the day".tr : cpDay(_day!), onTap: _pickDay),
              _TapField(
                key: const Key('cp_offer_time'),
                icon: Icons.schedule_rounded,
                label: "Time".tr,
                value: _time == null ? "Choose the time".tr : MaterialLocalizations.of(context).formatTimeOfDay(_time!, alwaysUse24HourFormat: true),
                onTap: _pickTime,
              ),
              if (_settings.hoursBetweenRides > 0)
                Text(
                  (_settings.hoursBetweenRides == 1 ? "Keep at least 1 hour between the departures of your rides." : 'Keep at least @n hours between the departures of your rides.').trParams({
                    'n': '${_settings.hoursBetweenRides}',
                  }),
                  style: t.caption.copyWith(color: c.textMuted),
                ),
            ],
          ),
          DsFormSection(
            title: "Car".tr,
            icon: Icons.directions_car_outlined,
            children: [
              if (_cars.isEmpty)
                DsInlineAlert(key: const Key('cp_offer_no_car'), tone: DsTone.info, message: "Add the car you drive: its make, model, colour and seats.".tr)
              else
                DsDropdown<String>(
                  key: const Key('cp_offer_car'),
                  label: "Car of the ride".tr,
                  value: _car?.id,
                  items: [
                    for (final CpVehicle car in _cars)
                      DropdownMenuItem(
                        value: car.id,
                        child: Text('${car.label} · ${car.plateNumber}', overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (id) {
                    setState(() {
                      _car = _cars.where((x) => x.id == id).firstOrNull;
                      _seats = _seats.clamp(1, max(1, _maxSeats));
                    });
                    _prefillPrices();
                  },
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: DsButton.ghost(key: const Key('cp_offer_add_car'), label: "Add a car".tr, icon: Icons.add_rounded, size: DsButtonSize.sm, onPressed: _addCar),
              ),
              Text("Passengers see the plate once you accept their booking.".tr, style: t.caption.copyWith(color: c.textMuted)),
            ],
          ),
          DsFormSection(
            title: "Seats and price".tr,
            icon: Icons.event_seat_outlined,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("Seats offered".tr, style: t.bodyStrong),
                        if (_car != null) Text('This car takes up to @n passengers'.trParams({'n': '$_maxSeats'}), style: t.caption.copyWith(color: c.textMuted)),
                      ],
                    ),
                  ),
                  CpSeatsStepper(value: _seats, max: max(1, _maxSeats), onChanged: (n) => setState(() => _seats = n), keyPrefix: 'cp_offer_seats'),
                ],
              ),
              const DsGap(DsSpace.md),
              for (int k = 0; k < _prices.length; k++) _priceField(context, k, points, currency, whole),
              if (_prices.length > 1)
                Text(
                  'Whole ride: @amount'.trParams({'amount': money(total)}),
                  key: const Key('cp_offer_total'),
                  style: t.bodySm.copyWith(color: c.textSecondary),
                ),
              Text("Passengers pay the seats of the legs they travel. You receive the price minus Spideli's commission once you finish the ride.".tr, style: t.caption.copyWith(color: c.textMuted)),
            ],
          ),
          DsFormSection(
            title: "Ride options".tr,
            icon: Icons.luggage_outlined,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("Luggage".tr, style: t.bodyStrong),
                        Text(
                          cpLuggage(_luggage),
                          key: const Key('cp_offer_luggage_text'),
                          style: t.caption.copyWith(color: c.textMuted),
                        ),
                      ],
                    ),
                  ),
                  CpSeatsStepper(
                    value: _luggage,
                    min: 0,
                    max: CpRules.maxLuggage,
                    onChanged: (n) => setState(() => _luggage = n),
                    keyPrefix: 'cp_offer_luggage',
                    lessLabel: "Fewer bags".tr,
                    moreLabel: "More bags".tr,
                  ),
                ],
              ),
              if (_me.gender == CpGender.female)
                SwitchListTile(
                  key: const Key('cp_offer_women_only'),
                  contentPadding: EdgeInsets.zero,
                  value: _womenOnly,
                  title: Text("Women only".tr, style: t.bodyStrong),
                  subtitle: Text("Only women see and book this ride.".tr, style: t.caption.copyWith(color: c.textSecondary)),
                  onChanged: (on) => setState(() => _womenOnly = on),
                ),
            ],
          ),
          if (_settings.parcel.enabled) _parcelSection(context, currency, whole),
          DsFormSection(
            title: "Notes (optional)".tr,
            icon: Icons.notes_rounded,
            children: [
              DsTextField(key: const Key('cp_offer_notes'), controller: _notes, directionFromText: true, hint: "Meeting point, breaks...".tr, maxLines: 4, minLines: 2, maxLength: CpRules.maxNotes),
            ],
          ),
          if (_problem != null) ...[const DsGap(DsSpace.sm), DsInlineAlert(key: const Key('cp_offer_problem'), tone: DsTone.danger, message: _problem!)],
        ],
      ),
    );
  }

  /// "I can carry parcels" (phase 5 3.1): the published item types (icon,
  /// name, unit); for each one ticked, the price per unit with the region's
  /// allowed range, and the room in its unit.
  Widget _parcelSection(BuildContext context, String currency, bool whole) {
    final c = context.dsColors;
    final t = context.dsText;
    final List<CpItemType> types = _publishedTypes;
    String money(num v) => cpMoney(v, regionId: _regionId, currency: currency);
    String? allowed(CpItemType type) {
      if (_regionId.isEmpty) return "Choose where the ride starts to see the allowed price.".tr;
      final ({num? min, num? max}) l = type.limitsFor(_regionId);
      if (l.min != null && l.max != null) return 'Allowed: from @min to @max'.trParams({'min': money(l.min!), 'max': money(l.max!)});
      if (l.min != null) return 'Allowed: at least @min'.trParams({'min': money(l.min!)});
      if (l.max != null) return 'Allowed: at most @max'.trParams({'max': money(l.max!)});
      return null;
    }

    String unitOf(CpItemType type) => switch (type.countUnit) {
      CpUnit.kg => "per kg".tr,
      CpUnit.bag => 'per bag of @kg kg'.trParams({'kg': CpRules.kgText(type.bagKg ?? 0)}),
      _ => "per item".tr,
    };
    Widget suffix(String text) => Center(
      widthFactor: 1,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(end: DsSpace.md),
        child: Text(text, style: t.bodySm.copyWith(color: c.textMuted)),
      ),
    );
    return DsFormSection(
      key: const Key('cp_offer_parcel_section'),
      title: "Parcels".tr,
      icon: Icons.inventory_2_outlined,
      children: [
        SwitchListTile(
          key: const Key('cp_offer_parcels'),
          contentPadding: EdgeInsets.zero,
          value: _parcels,
          title: Text("I can carry parcels".tr, style: t.bodyStrong),
          subtitle: Text("Choose what you carry. Senders pay per kg, per item or per bag, at your price.".tr, style: t.caption.copyWith(color: c.textSecondary)),
          onChanged: (on) => setState(() {
            _parcels = on;
          }),
        ),
        if (_parcels && types.isEmpty) DsInlineAlert(key: const Key('cp_offer_no_types'), tone: DsTone.info, message: "Spideli offers no parcel item types yet.".tr),
        if (_parcels)
          for (final CpItemType type in types) ...[
            CheckboxListTile(
              key: Key('cp_offer_type_${type.id}'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.trailing,
              value: _ticked.contains(type.id),
              title: CpItemTypeLabel(
                icon: type.icon,
                title: type.title,
                detail: [
                  unitOf(type),
                  if (type.countUnit == CpUnit.kg) 'at most @max kg a parcel'.trParams({'max': CpRules.kgText(type.maxWeightKg ?? CpItemType.defaultMaxWeightKg)}),
                ].join(' · '),
              ),
              onChanged: (on) => setState(() {
                if (on == true) {
                  _ticked.add(type.id);
                } else {
                  _ticked.remove(type.id);
                }
              }),
            ),
            if (_ticked.contains(type.id))
              Padding(
                padding: const EdgeInsetsDirectional.only(start: DsSpace.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DsTextField(
                      key: Key('cp_offer_type_price_${type.id}'),
                      controller: _field(_linePrice, type.id),
                      label: switch (type.countUnit) {
                        CpUnit.kg => "Price per kg".tr,
                        CpUnit.bag => "Price per bag".tr,
                        _ => "Price per item".tr,
                      },
                      helper: allowed(type),
                      suffix: currency.isEmpty ? null : suffix(currency),
                      keyboardType: TextInputType.numberWithOptions(decimal: !whole),
                      inputFormatters: [FilteringTextInputFormatter.allow(whole ? RegExp(r'[0-9]') : RegExp(r'[0-9.,]'))],
                      onChanged: (_) => setState(() {}),
                    ),
                    DsTextField(
                      key: Key('cp_offer_type_room_${type.id}'),
                      controller: _field(_lineRoom, type.id),
                      label: switch (type.countUnit) {
                        CpUnit.kg => "Room offered".tr,
                        CpUnit.bag => "Bags you can take".tr,
                        _ => "Items you can take".tr,
                      },
                      suffix: type.countUnit == CpUnit.kg ? suffix("kg".tr) : null,
                      keyboardType: TextInputType.numberWithOptions(decimal: type.countUnit == CpUnit.kg),
                      inputFormatters: [FilteringTextInputFormatter.allow(type.countUnit == CpUnit.kg ? RegExp(r'[0-9.,]') : RegExp(r'[0-9]'))],
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                ),
              ),
          ],
        if (_parcels) Text("You are paid for a parcel once Spideli confirms its delivery code, minus Spideli's parcel commission.".tr, style: t.caption.copyWith(color: c.textMuted)),
      ],
    );
  }

  Widget _priceField(BuildContext context, int k, List<CpPoint?> points, String currency, bool whole) {
    final c = context.dsColors;
    final t = context.dsText;
    String name(CpPoint? p) => p == null || p.name.isEmpty ? '?' : p.name;
    final CpRouteInfo? route = _currentRoute;
    final num? km = route != null && k < route.legKm.length ? route.legKm[k] : null;
    final num? suggested = _suggested(k);
    final ({num min, num max})? range = suggested == null ? null : CpRules.priceRange(suggested, _settings.priceVariationPercent, currency);
    // As the ride page shows amounts (FCFA for XAF); the price field keeps the code.
    String money(num v) => cpMoney(v, regionId: _regionId, currency: currency);
    final String label = [if (_prices.length == 1) "Price of a seat".tr else cpIsolate(context, '${name(points[k])} → ${name(points[k + 1])}'), if (km != null) cpKm(km)].join(' · ');
    return DsTextField(
      key: Key('cp_offer_price_$k'),
      controller: _prices[k],
      label: label,
      helper: suggested == null || range == null ? null : 'Suggested @price · from @min to @max'.trParams({'price': money(suggested), 'min': money(range.min), 'max': money(range.max)}),
      // The currency once, centred on the field's end side (as Finance's amounts).
      suffix: currency.isEmpty
          ? null
          : Center(
              widthFactor: 1,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: DsSpace.md),
                child: Text(currency, style: t.bodySm.copyWith(color: c.textMuted)),
              ),
            ),
      keyboardType: TextInputType.numberWithOptions(decimal: !whole),
      inputFormatters: [FilteringTextInputFormatter.allow(whole ? RegExp(r'[0-9]') : RegExp(r'[0-9.,]'))],
      onChanged: (_) => setState(() {
        if (k < _typed.length) _typed[k] = true;
      }),
    );
  }
}

/// A field the driver taps to choose its value (a place, the day, the time).
class _TapField extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  const _TapField({super.key, required this.icon, required this.label, required this.value, required this.onTap, this.onRemove});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpace.sm),
      child: Material(
        color: c.surfaceAlt,
        borderRadius: BorderRadius.circular(DsRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(DsRadius.md),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
            child: Row(
              children: [
                Icon(icon, size: 20, color: c.brand),
                const DsGap(DsSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: t.caption.copyWith(color: c.textMuted)),
                      Text(value, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
                    ],
                  ),
                ),
                if (onRemove != null) DsIconButton(icon: Icons.close_rounded, semanticLabel: "Remove".tr, size: 32, onPressed: onRemove),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
