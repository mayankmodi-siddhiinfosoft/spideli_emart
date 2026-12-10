import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/screen_ui/carpool/driver_ride_screen.dart';
import 'package:customer/screen_ui/help_support_screen/help_support_screen.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:customer/utils/real_estate_rules.dart' show ReMoney;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

// Spideli Carpool for people: a driver offers the empty seats of their car
// (phase 1, "publishing a ride stays in the app"). From, up to 5
// stop-overs, to (a published ride's place or one on the map); the day and
// time; the seats; the price of a seat for each leg (the whole ride's
// price is their sum); the car (its plate is shown to a passenger once the
// driver accepts their booking); notes. The ride is priced in the currency
// of the region where it starts. Publishing writes the ride only, never
// `bookedSeats` (spec 2.4). Only a customer the admin approved for Carpool
// publishes (integration plan D2: users.carpoolDocumentVerify); the others
// are told so and pointed to Help & Support.
//
// Archetype **D - form**.

class OfferRideScreen extends StatefulWidget {
  final SectionModel section;

  const OfferRideScreen({super.key, required this.section});

  @override
  State<OfferRideScreen> createState() => _OfferRideScreenState();
}

class _OfferRideScreenState extends State<OfferRideScreen> {
  CpPoint? _from;
  CpPoint? _to;
  final List<CpPoint?> _stops = [];
  DateTime? _day;
  TimeOfDay? _time;
  int _seats = 3;
  final List<TextEditingController> _prices = [TextEditingController()];
  final TextEditingController _brand = TextEditingController();
  final TextEditingController _model = TextEditingController();
  final TextEditingController _color = TextEditingController();
  final TextEditingController _plate = TextEditingController();
  final TextEditingController _notes = TextEditingController();
  List<CpPoint> _known = const [];
  bool _saving = false;
  String? _problem;
  late Future<bool> _approved = CarpoolService.isApprovedDriver();

  String get _sectionId => widget.section.id ?? '';

  @override
  void initState() {
    super.initState();
    _prefill();
  }

  @override
  void dispose() {
    for (final TextEditingController c in [..._prices, _brand, _model, _color, _plate, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  /// The places of the published rides, and the car of the driver's last ride.
  Future<void> _prefill() async {
    try {
      final List<CpRide> rides = await CarpoolService.rides(_sectionId);
      if (mounted) setState(() => _known = cpKnownPlaces(rides));
    } catch (e) {
      debugPrint('carpool: places not read (${e.runtimeType})');
    }
    final CpCar? car = await CarpoolService.lastCar();
    if (car == null || !mounted) return;
    setState(() {
      if (_brand.text.isEmpty) _brand.text = car.brand;
      if (_model.text.isEmpty) _model.text = car.model;
      if (_color.text.isEmpty) _color.text = car.color;
      if (_plate.text.isEmpty) _plate.text = car.plate;
    });
  }

  List<CpPoint?> get _points => [_from, ..._stops, _to];

  /// One price field per leg, the values kept by position.
  void _syncPrices() {
    final int legs = _points.length - 1;
    while (_prices.length < legs) {
      _prices.add(TextEditingController());
    }
    while (_prices.length > legs) {
      _prices.removeLast().dispose();
    }
  }

  Future<void> _pick(String title, void Function(CpPoint p) set) async {
    final CpPoint? p = await pickCarpoolPlace(title: title, known: _known);
    if (p == null || !mounted) return;
    setState(() {
      set(p);
      _problem = null;
    });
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

  CpRideDraft get _draft => CpRideDraft(
    from: _from ?? const CpPoint(),
    stopOvers: [for (final CpPoint? p in _stops) p ?? const CpPoint()],
    to: _to ?? const CpPoint(),
    legPrices: [for (final TextEditingController c in _prices) cpNum(c.text)],
    departureAt: _departure,
    seats: _seats,
    car: CpCar(brand: _brand.text, model: _model.text, color: _color.text, plate: _plate.text),
    notes: _notes.text,
  );

  Future<void> _publish() async {
    FocusScope.of(context).unfocus();
    final CpRideDraft draft = _draft;
    final ({String regionId, String currency})? where = _from == null ? null : CarpoolService.regionOf(_from!);
    final String? problem = _from != null && where == null
        ? "Spideli does not serve the place where the ride starts yet."
        : CpRules.rideProblem(draft, now: DateTime.now(), currency: where?.currency ?? '');
    if (problem != null) {
      setState(() => _problem = problem.tr);
      ShowToastDialog.showToast(problem.tr);
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      final CpRide ride = await CarpoolService.publishRide(draft: draft, sectionId: _sectionId, regionId: where!.regionId, currency: where.currency);
      ShowToastDialog.showToast("Your ride is published.".tr);
      Get.off(() => CarpoolDriverRideScreen(rideId: ride.id, initial: ride));
    } catch (e) {
      cpShowError(e, refused: "Your ride could not be published. Please try again.");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _approved,
      builder: (context, snap) {
        if (snap.hasError) {
          return DsScaffold(
            title: "Offer a ride".tr,
            body: DsErrorState(
              message: "Could not check your account. Check your connection and try again.".tr,
              onRetry: () => setState(() {
                _approved = CarpoolService.isApprovedDriver();
              }),
            ),
          );
        }
        if (!snap.hasData) return DsScaffold(title: "Offer a ride".tr, body: const DsSkeletonList(itemCount: 4));
        if (snap.data != true) {
          return DsScaffold(
            title: "Offer a ride".tr,
            body: DsEmptyState(
              key: const Key('cp_not_approved'),
              icon: Icons.verified_user_outlined,
              title: "Your account is not approved for Carpool yet".tr,
              message: "Spideli checks every driver before their first ride. Write to Help & Support to have your account approved.".tr,
              actionLabel: "Help & Support".tr,
              onAction: () => Get.to(HelpSupportScreen(isNavigateViaNotification: false)),
            ),
          );
        }
        return _form(context);
      },
    );
  }

  Widget _form(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    _syncPrices();
    final List<CpPoint?> points = _points;
    final String currency = _from == null ? '' : (CarpoolService.regionOf(_from!)?.currency ?? '');
    final bool whole = currency.isEmpty || ReMoney.isWhole(currency);
    final num total = _prices.fold<num>(0, (sum, ctl) => sum + (cpNum(ctl.text) ?? 0));
    String name(CpPoint? p, String fallback) => p == null || p.name.isEmpty ? fallback : p.name;

    return DsScaffold(
      title: "Offer a ride".tr,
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
                  onRemove: () => setState(() => _stops.removeAt(k)),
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
                    onPressed: () => setState(() => _stops.add(null)),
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
            ],
          ),
          DsFormSection(
            title: "Seats and price".tr,
            icon: Icons.event_seat_outlined,
            children: [
              Row(
                children: [
                  Expanded(child: Text("Seats offered".tr, style: t.bodyStrong)),
                  CpSeatsStepper(value: _seats, max: CpRules.maxSeats, onChanged: (n) => setState(() => _seats = n), keyPrefix: 'cp_offer_seats'),
                ],
              ),
              const DsGap(DsSpace.md),
              for (int k = 0; k < _prices.length; k++)
                DsTextField(
                  key: Key('cp_offer_price_$k'),
                  controller: _prices[k],
                  label: _prices.length == 1 ? "Price of a seat".tr : '${name(points[k], '?')} → ${name(points[k + 1], '?')}',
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
                  onChanged: (_) => setState(() {}),
                ),
              if (_prices.length > 1)
                Text('Whole ride: @amount'.trParams({'amount': '${total == total.roundToDouble() ? total.round() : total} $currency'.trim()}), style: t.bodySm.copyWith(color: c.textSecondary)),
              Text("Passengers pay the seats of the legs they travel. You receive the price minus Spideli's commission once you finish the ride.".tr, style: t.caption.copyWith(color: c.textMuted)),
            ],
          ),
          DsFormSection(
            title: "Car".tr,
            icon: Icons.directions_car_outlined,
            children: [
              DsTextField(key: const Key('cp_offer_brand'), controller: _brand, label: "Make".tr, hint: "Toyota", textCapitalization: TextCapitalization.words, maxLength: 40),
              DsTextField(key: const Key('cp_offer_model'), controller: _model, label: "Model".tr, hint: "Corolla", textCapitalization: TextCapitalization.words, maxLength: 40),
              DsTextField(key: const Key('cp_offer_color'), controller: _color, label: "Colour (optional)".tr, textCapitalization: TextCapitalization.words, maxLength: 30),
              DsTextField(key: const Key('cp_offer_plate'), controller: _plate, label: "Plate number".tr, textCapitalization: TextCapitalization.characters, maxLength: 20),
              Text("Passengers see the plate once you accept their booking.".tr, style: t.caption.copyWith(color: c.textMuted)),
            ],
          ),
          DsFormSection(
            title: "Notes (optional)".tr,
            icon: Icons.notes_rounded,
            children: [DsTextField(key: const Key('cp_offer_notes'), controller: _notes, hint: "Meeting point, luggage, breaks...".tr, maxLines: 4, minLines: 2, maxLength: CpRules.maxNotes)],
          ),
          if (_problem != null) ...[const DsGap(DsSpace.sm), DsInlineAlert(key: const Key('cp_offer_problem'), tone: DsTone.danger, message: _problem!)],
        ],
      ),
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
