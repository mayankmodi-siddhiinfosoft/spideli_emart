import 'package:driver/app/company_routes/company_route_widgets.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/company_route_model.dart';
import 'package:driver/services/company_route_rules.dart';
import 'package:driver/services/company_route_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/real_estate_rules.dart';
import 'package:driver/utils/region_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

// Routes between delivery companies (APP-SPEC-CARPOOL-COMPANY-ROUTES-4 3.1),
// company B: publish a route. From, to and up to 5 stop-overs (Google's
// place search, the map, or a place already used), the departure, the room
// in kg and the price per kg in the region's currency, notes. Only in the
// owner's region, when routes between companies are on there; the server
// keeps `bookedKg`.
//
// Archetype **C - form**.

class CrRouteFormScreen extends StatefulWidget {
  const CrRouteFormScreen({super.key});

  @override
  State<CrRouteFormScreen> createState() => _CrRouteFormScreenState();
}

class _CrRouteFormScreenState extends State<CrRouteFormScreen> {
  // One id per form: a retry after a lost answer never publishes twice.
  late final String _id = CrRules.newRouteId(CompanyRouteService.now(), CompanyRouteService.random);
  // The owner's region: its routes are published there. Read again by
  // Try again when it could not be read (offline).
  late Future<String> _region;
  String _regionId = '';
  late Future<CrRegionSetting> _setting;
  late final Future<List<CrPoint>> _known = _knownPlaces();
  final TextEditingController _capacity = TextEditingController();
  final TextEditingController _price = TextEditingController();
  final TextEditingController _notes = TextEditingController();
  CrPoint? _from;
  CrPoint? _to;
  final List<CrPoint> _stops = [];
  DateTime? _day;
  TimeOfDay? _time;
  bool _saving = false;
  String? _error;

  String get _currency => RegionService.currencyForRegion(_regionId)?.code ?? '';

  @override
  void initState() {
    super.initState();
    _loadRegion();
  }

  void _loadRegion() {
    _region = CompanyRouteService.myRegionId();
    _setting = _region.then((id) {
      if (mounted) setState(() => _regionId = id);
      return CompanyRouteService.regionSetting(id);
    });
  }

  @override
  void dispose() {
    _capacity.dispose();
    _price.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<List<CrPoint>> _knownPlaces() async {
    try {
      final List<CrRoute> mine = await CompanyRouteService.myRoutes().first;
      final List<CrRoute> region = await CompanyRouteService.regionRoutes(await _region);
      return crKnownPlaces([...mine, ...region]);
    } catch (_) {
      return const [];
    }
  }

  Future<CrPoint?> _pick(String title) async => pickCrPlace(title: title, known: await _known);

  Future<void> _pickDay() async {
    final DateTime today = DateUtils.dateOnly(DateTime.now());
    final DateTime? d = await showDatePicker(context: context, initialDate: _day ?? today, firstDate: today, lastDate: today.add(const Duration(days: 180)), helpText: "Day of the departure".tr);
    if (d != null && mounted) setState(() => _day = d);
  }

  Future<void> _pickTime() async {
    final TimeOfDay? t = await showTimePicker(context: context, initialTime: _time ?? const TimeOfDay(hour: 8, minute: 0), helpText: "Departure time".tr);
    if (t != null && mounted) setState(() => _time = t);
  }

  DateTime? get _departure => _day == null || _time == null ? null : DateTime(_day!.year, _day!.month, _day!.day, _time!.hour, _time!.minute);

  Future<void> _publish() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // The region as the form read it (a failed read throws here and is
      // shown below, never left unhandled).
      final CrRegionSetting setting = await _setting;
      final String regionId = await _region;
      if (!mounted) return;
      final String currency = RegionService.currencyForRegion(regionId)?.code ?? '';
      final num? capacity = ReMoney.parse(_capacity.text);
      final num? price = ReMoney.parse(_price.text);
      final CrRouteDraft d = CrRouteDraft(from: _from, to: _to, stopOvers: List.of(_stops), departureAt: _departure, capacityKg: capacity ?? 0, pricePerKg: price ?? -1, notes: _notes.text);
      final String? problem = regionId.isEmpty
          ? 'Your account has no region: ask Spideli to set it.'
          // A route carries its region's currency (spec 2.2): never empty.
          : currency.isEmpty
          ? 'Could not load your region. Check your connection and try again.'
          : CrRules.routeProblem(d, now: CompanyRouteService.now(), setting: setting, decimals: crDecimals(currency));
      if (problem != null) {
        setState(() => _error = problem.tr);
        return;
      }
      await CompanyRouteService.publishRoute(d, id: _id, regionId: regionId, currency: currency, decimals: crDecimals(currency));
      ShowToastDialog.showToast("Your route is published.".tr);
      Get.back(result: true);
    } catch (e) {
      if (e is CrException) {
        if (mounted) setState(() => _error = e.message.tr);
      } else {
        crShowError(e);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _place({required Key key, required String label, required CrPoint? value, required VoidCallback onTap, VoidCallback? onRemove}) {
    final c = context.dsColors;
    final t = context.dsText;
    return InkWell(
      key: key,
      borderRadius: BorderRadius.circular(DsRadius.md),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
        child: Row(
          children: [
            Icon(Icons.place_outlined, color: c.brandStrong),
            const DsGap(DsSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: t.caption.copyWith(color: c.textMuted)),
                  Text(value?.name ?? "Choose a place".tr, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
                ],
              ),
            ),
            if (onRemove != null) DsIconButton(icon: Icons.close_rounded, semanticLabel: "Remove".tr, size: 32, onPressed: onRemove),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return DsScaffold(
      title: "Publish a route".tr,
      bottomBar: DsStickyBar(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Above the button: the end of the form is below the fold on a
            // phone, where a tap on Publish showed nothing (AVD, 10 Dec 2026).
            if (_error != null) ...[DsInlineAlert(key: const Key('cr_form_error'), tone: DsTone.danger, message: _error!), const DsGap(DsSpace.sm)],
            DsButton.primary(key: const Key('cr_publish'), label: "Publish the route".tr, icon: Icons.check_rounded, expand: true, loading: _saving, onPressed: _saving ? null : _publish),
          ],
        ),
      ),
      body: FutureBuilder<CrRegionSetting>(
        future: _setting,
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done) return const DsSkeletonList(itemCount: 4);
          if (s.hasError) {
            return DsErrorState(message: "Could not load your region. Check your connection and try again.".tr, onRetry: () => setState(_loadRegion));
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
            children: [
              if (s.data?.enabled != true)
                Padding(
                  padding: const EdgeInsets.only(bottom: DsSpace.md),
                  child: DsInlineAlert(tone: DsTone.warning, message: "Routes between companies are not offered in your region.".tr),
                ),
              DsFormSection(
                title: "Route".tr,
                icon: Icons.alt_route_rounded,
                children: [
                  _place(
                    key: const Key('cr_from'),
                    label: "Leaving from".tr,
                    value: _from,
                    onTap: () async {
                      final CrPoint? p = await _pick("Leaving from".tr);
                      if (p != null && mounted) setState(() => _from = p);
                    },
                  ),
                  for (int i = 0; i < _stops.length; i++)
                    _place(
                      key: Key('cr_stop_$i'),
                      label: 'Stop-over @n'.trParams({'n': '${i + 1}'}),
                      value: _stops[i],
                      onTap: () async {
                        final CrPoint? p = await _pick('Stop-over @n'.trParams({'n': '${i + 1}'}));
                        if (p != null && mounted) setState(() => _stops[i] = p);
                      },
                      onRemove: () => setState(() => _stops.removeAt(i)),
                    ),
                  _place(
                    key: const Key('cr_to'),
                    label: "Going to".tr,
                    value: _to,
                    onTap: () async {
                      final CrPoint? p = await _pick("Going to".tr);
                      if (p != null && mounted) setState(() => _to = p);
                    },
                  ),
                  if (_stops.length < CrRules.maxStopOvers)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: DsButton.ghost(
                        key: const Key('cr_add_stop'),
                        label: "Add a stop-over".tr,
                        icon: Icons.add_rounded,
                        size: DsButtonSize.sm,
                        onPressed: () async {
                          final CrPoint? p = await _pick('Stop-over @n'.trParams({'n': '${_stops.length + 1}'}));
                          if (p != null && mounted) setState(() => _stops.add(p));
                        },
                      ),
                    ),
                  const DsGap(DsSpace.sm),
                ],
              ),
              DsFormSection(
                title: "Departure".tr,
                icon: Icons.event_rounded,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: DsButton.secondary(
                          key: const Key('cr_day'),
                          label: _day == null ? "Choose the day".tr : MaterialLocalizations.of(context).formatMediumDate(_day!),
                          icon: Icons.event_rounded,
                          onPressed: _pickDay,
                        ),
                      ),
                      const DsGap(DsSpace.sm),
                      Expanded(
                        child: DsButton.secondary(key: const Key('cr_time'), label: _time == null ? "Choose the time".tr : _time!.format(context), icon: Icons.schedule_rounded, onPressed: _pickTime),
                      ),
                    ],
                  ),
                  const DsGap(DsSpace.md),
                ],
              ),
              DsFormSection(
                title: "Room and price".tr,
                icon: Icons.scale_outlined,
                children: [
                  DsTextField(
                    key: const Key('cr_capacity'),
                    controller: _capacity,
                    label: "Room for parcels (kg)".tr,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                    textInputAction: TextInputAction.next,
                  ),
                  DsTextField(
                    key: const Key('cr_price'),
                    controller: _price,
                    label: _currency.isEmpty ? "Price per kg".tr : 'Price per kg (@currency)'.trParams({'currency': _currency}),
                    helper: "Your price: the sending company pays it per kg of its parcel. Spideli keeps a commission.".tr,
                    // Whole currencies (XAF) take digits only: "1,000" would
                    // otherwise read as 1.
                    keyboardType: TextInputType.numberWithOptions(decimal: crDecimals(_currency) > 0),
                    inputFormatters: [FilteringTextInputFormatter.allow(crDecimals(_currency) > 0 ? RegExp(r'[0-9.,]') : RegExp(r'[0-9]'))],
                    textInputAction: TextInputAction.next,
                  ),
                  DsTextField(key: const Key('cr_notes'), controller: _notes, label: "Notes (optional)".tr, maxLines: 3, maxLength: CrRules.maxNotes),
                ],
              ),
              const DsGap(DsSpace.md),
              Text("Other companies of your region see your published route and hand you their parcels for it. You accept or refuse each one.".tr, style: t.caption),
            ],
          );
        },
      ),
    );
  }
}
