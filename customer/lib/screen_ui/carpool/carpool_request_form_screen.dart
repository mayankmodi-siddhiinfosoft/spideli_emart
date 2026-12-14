import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/carpool/carpool_request_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:customer/utils/real_estate_rules.dart' show ReMoney;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

// Spideli Carpool parcels, phase 5 (APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5 3.4.2):
// Post a shipping request. Route (from, to), Dates (from, until), Parcel
// details (contents, item type, quantity in its unit, an optional budget),
// Receiver (name, phone). The region is never chosen: the customer's own
// (their `regionIds`, else their country), shown as a locked badge; none ->
// "Carpool parcels are not offered in your region yet" and no form. The
// receiver's phone starts with that region's country dial code, which cannot
// be changed. Posting writes the request (open, from the app); the service
// checks again against the server's data.
//
// Archetype **D - form**.

class CarpoolRequestFormScreen extends StatefulWidget {
  final SectionModel section;

  const CarpoolRequestFormScreen({super.key, required this.section});

  @override
  State<CarpoolRequestFormScreen> createState() => _CarpoolRequestFormScreenState();
}

class _CarpoolRequestFormScreenState extends State<CarpoolRequestFormScreen> {
  bool _loading = true;
  bool _loadFailed = false;
  CpSettings _settings = const CpSettings();
  Map<String, CpItemType> _types = const {};
  ({String regionId, String currency, String name, String dialCode})? _region;

  CpPoint? _from;
  CpPoint? _to;
  DateTime? _dateFrom;
  DateTime? _dateTo;
  String? _typeId;
  final TextEditingController _qty = TextEditingController();
  final TextEditingController _contents = TextEditingController();
  final TextEditingController _budget = TextEditingController();
  final TextEditingController _receiverName = TextEditingController();
  final TextEditingController _receiverPhone = TextEditingController();

  bool _saving = false;
  String? _problem;

  String get _sectionId => widget.section.id ?? '';

  CpItemType? get _type => _typeId == null ? null : _types[_typeId];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final TextEditingController c in [_qty, _contents, _budget, _receiverName, _receiverPhone]) {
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
      final List<Object> got = await Future.wait<Object>([CarpoolService.settings(_sectionId, fresh: true), CarpoolService.itemTypes(fresh: true)]);
      final CpSettings settings = got[0] as CpSettings;
      final region = await CarpoolService.requestRegion(settings);
      if (!mounted) return;
      setState(() {
        _settings = settings;
        _types = got[1] as Map<String, CpItemType>;
        _region = region;
        if (_type?.publish != true) _typeId = null;
        _loading = false;
      });
    } catch (e) {
      debugPrint('carpool: request form not loaded (${e.runtimeType})');
      if (mounted) {
        setState(() {
          _loadFailed = true;
          _loading = false;
        });
      }
    }
  }

  Future<void> _pickPlace({required bool from}) async {
    final CpPoint? p = await pickCarpoolPlace(title: (from ? "Leaving from" : "Going to").tr, known: const []);
    if (p == null || !mounted) return;
    setState(() {
      if (from) {
        _from = p;
      } else {
        _to = p;
      }
    });
  }

  Future<void> _pickDay({required bool first}) async {
    final DateTime today = DateUtils.dateOnly(CarpoolService.clock());
    final DateTime start = first ? today : (_dateFrom ?? today);
    final DateTime? day = await showDatePicker(
      context: context,
      initialDate: (first ? _dateFrom : _dateTo) ?? start,
      firstDate: start,
      lastDate: today.add(CpRules.maxAhead),
      helpText: (first ? "First day" : "Last day").tr,
    );
    if (day == null || !mounted) return;
    setState(() {
      if (first) {
        _dateFrom = day;
        if (_dateTo != null && _dateTo!.isBefore(day)) _dateTo = day;
      } else {
        _dateTo = day;
      }
    });
  }

  CpRequestDraft get _draft => CpRequestDraft(
    from: _from ?? const CpPoint(),
    to: _to ?? const CpPoint(),
    dateFrom: _dateFrom,
    dateTo: _dateTo,
    type: _type,
    quantity: _type == null ? null : CpRules.parseQuantity(_qty.text, _type!.countUnit),
    contents: _contents.text,
    // Empty: no budget; not a number: refused ("more than 0").
    budget: _budget.text.trim().isEmpty ? null : (ReMoney.parse(_budget.text) ?? -1),
    receiverName: _receiverName.text,
    receiverDigits: _receiverPhone.text,
  );

  Future<void> _post() async {
    FocusScope.of(context).unfocus();
    final region = _region;
    if (region == null) return;
    final CpRequestDraft draft = _draft;
    final CpProblem? p = CpRules.requestProblem(draft, now: CarpoolService.clock(), currency: region.currency, regionId: region.regionId);
    if (p != null) {
      final String text = cpProblemText(p);
      setState(() => _problem = text);
      ShowToastDialog.showToast(text);
      return;
    }
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      final CpParcelRequest r = await CarpoolService.postRequest(draft: draft, sectionId: _sectionId);
      ShowToastDialog.showToast("Your shipping request is posted. Travellers can now make offers.".tr);
      Get.off(() => CarpoolRequestScreen(requestId: r.id, initial: r));
    } catch (e) {
      if (e is CpRideException) setState(() => _problem = cpProblemText(e.problem));
      cpShowError(e, refused: "Your shipping request could not be posted. Please try again.");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final String title = "Post a shipping request".tr;
    if (_loadFailed) {
      return DsScaffold(
        title: title,
        body: DsErrorState(message: "Could not check your account. Check your connection and try again.".tr, onRetry: _load),
      );
    }
    if (_loading) return DsScaffold(title: title, body: const DsSkeletonForm());
    if (!_settings.parcel.enabled) {
      return DsScaffold(
        title: title,
        body: DsEmptyState(key: const Key('cp_request_no_parcels'), icon: Icons.inventory_2_outlined, title: "Parcels are not offered in this section.".tr),
      );
    }
    final region = _region;
    if (region == null) {
      return DsScaffold(
        title: title,
        body: DsEmptyState(key: const Key('cp_request_no_region'), icon: Icons.public_off_rounded, title: CpRules.noRegionKey.tr),
      );
    }
    return _form(context, region);
  }

  Widget _form(BuildContext context, ({String regionId, String currency, String name, String dialCode}) region) {
    final c = context.dsColors;
    final t = context.dsText;
    final List<CpItemType> types = CpRules.publishedTypes(_types.values);
    final CpItemType? type = _type;
    final bool whole = ReMoney.isWhole(region.currency);
    // The receiver phone's dial code (see the field): "+237" read left to right.
    final bool rtl = Directionality.of(context) == TextDirection.rtl;
    final Widget dial = Center(
      widthFactor: 1,
      child: Padding(
        padding: const EdgeInsets.only(left: DsSpace.md, right: DsSpace.xs),
        child: Text(region.dialCode, key: const Key('cp_request_dial_code'), textDirection: TextDirection.ltr, style: t.bodyStrong),
      ),
    );
    Widget suffix(String text) => Center(
      widthFactor: 1,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(end: DsSpace.md),
        child: Text(text, style: t.bodySm.copyWith(color: c.textMuted)),
      ),
    );
    return DsScaffold(
      title: "Post a shipping request".tr,
      maxContentWidth: DsLayout.contentMax,
      bottomBar: DsStickyBar(
        avoidKeyboard: true,
        child: DsButton.primary(key: const Key('cp_request_post'), label: "Post the request".tr, icon: Icons.send_rounded, expand: true, loading: _saving, onPressed: _saving ? null : _post),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
        children: [
          Row(
            children: [
              DsBadge(key: const Key('cp_request_region'), label: region.name, tone: DsTone.neutral, icon: Icons.lock_outline_rounded),
              const DsGap(DsSpace.sm),
              Expanded(
                child: Text("Your request is posted in your region.".tr, style: t.caption.copyWith(color: c.textMuted)),
              ),
            ],
          ),
          DsFormSection(
            title: "Route".tr,
            icon: Icons.alt_route_rounded,
            children: [
              _TapField(key: const Key('cp_request_from'), icon: Icons.trip_origin_rounded, label: "Leaving from".tr, value: _from?.name ?? "Choose a place".tr, onTap: () => _pickPlace(from: true)),
              _TapField(key: const Key('cp_request_to'), icon: Icons.place_rounded, label: "Going to".tr, value: _to?.name ?? "Choose a place".tr, onTap: () => _pickPlace(from: false)),
            ],
          ),
          DsFormSection(
            title: "Dates".tr,
            icon: Icons.event_rounded,
            children: [
              _TapField(
                key: const Key('cp_request_date_from'),
                icon: Icons.event_available_rounded,
                label: "First day".tr,
                value: _dateFrom == null ? "Choose a day".tr : cpDay(_dateFrom!),
                onTap: () => _pickDay(first: true),
              ),
              _TapField(
                key: const Key('cp_request_date_to'),
                icon: Icons.event_busy_rounded,
                label: "Last day".tr,
                value: _dateTo == null ? "Choose a day".tr : cpDay(_dateTo!),
                onTap: () => _pickDay(first: false),
              ),
            ],
          ),
          DsFormSection(
            title: "Parcel details".tr,
            icon: Icons.inventory_2_outlined,
            children: [
              DsTextField(
                key: const Key('cp_request_contents'),
                controller: _contents,
                directionFromText: true,
                label: "Contents".tr,
                hint: "What is in the parcel?".tr,
                minLines: 3,
                maxLines: 6,
                maxLength: CpRules.maxContents,
                keyboardType: TextInputType.multiline,
                textCapitalization: TextCapitalization.sentences,
              ),
              if (types.isEmpty)
                DsInlineAlert(tone: DsTone.info, message: "Spideli offers no parcel item types yet.".tr)
              else
                DsDropdown<String>(
                  key: const Key('cp_request_type'),
                  label: "Item type".tr,
                  hint: "Choose the item type".tr,
                  value: type?.id,
                  items: [
                    for (final CpItemType x in types)
                      DropdownMenuItem<String>(
                        value: x.id,
                        child: Row(
                          children: [
                            CpItemIcon(x.icon, size: 24),
                            const DsGap(DsSpace.sm),
                            Flexible(child: Text(x.title, overflow: TextOverflow.ellipsis)),
                          ],
                        ),
                      ),
                  ],
                  onChanged: (id) => setState(() {
                    if (id != _typeId) {
                      _typeId = id;
                      _qty.clear();
                    }
                  }),
                ),
              if (type != null)
                DsTextField(
                  key: const Key('cp_request_quantity'),
                  controller: _qty,
                  label: cpQuantityLabel(type),
                  helper: type.countUnit == CpUnit.kg ? 'At most @max kg, to 0.1 kg'.trParams({'max': CpRules.kgText(type.maxWeightKg ?? CpItemType.defaultMaxWeightKg)}) : "From 1 to 50".tr,
                  suffix: type.countUnit == CpUnit.kg ? suffix("kg".tr) : null,
                  keyboardType: TextInputType.numberWithOptions(decimal: type.countUnit == CpUnit.kg),
                  inputFormatters: [FilteringTextInputFormatter.allow(type.countUnit == CpUnit.kg ? RegExp(r'[0-9.,]') : RegExp(r'[0-9]'))],
                ),
              DsTextField(
                key: const Key('cp_request_budget'),
                controller: _budget,
                label: "Budget (optional)".tr,
                helper: "What you would pay for the whole parcel.".tr,
                suffix: suffix(region.currency),
                keyboardType: TextInputType.numberWithOptions(decimal: !whole),
                inputFormatters: [FilteringTextInputFormatter.allow(whole ? RegExp(r'[0-9]') : RegExp(r'[0-9.,]'))],
              ),
            ],
          ),
          DsFormSection(
            title: "Receiver".tr,
            icon: Icons.person_pin_circle_outlined,
            children: [
              DsTextField(
                key: const Key('cp_request_receiver_name'),
                controller: _receiverName,
                directionFromText: true,
                label: "Receiver's name".tr,
                maxLength: CpRules.maxReceiverName,
                textCapitalization: TextCapitalization.words,
              ),
              DsTextField(
                key: const Key('cp_request_receiver_phone'),
                controller: _receiverPhone,
                label: "Receiver's phone".tr,
                helper: "The receiver gives the traveller the delivery code you get once you accept an offer.".tr,
                // The region's dial code, fixed (phase 5 3.4.2), centred in the
                // field's height, on the left of the digits. A phone number
                // reads left to right on an Arabic page too: the digits are
                // typed left to right and the code is the field's end there
                // (it showed "237+" after the digits; AVD, 10 Dec 2026).
                prefix: rtl ? null : dial,
                suffix: rtl ? dial : null,
                textDirection: TextDirection.ltr,
                keyboardType: TextInputType.phone,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(14)],
              ),
            ],
          ),
          if (_problem != null) ...[const DsGap(DsSpace.sm), DsInlineAlert(key: const Key('cp_request_problem'), tone: DsTone.danger, message: _problem!)],
        ],
      ),
    );
  }
}

/// A field the sender taps to choose its value (a place, a day).
class _TapField extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;

  const _TapField({super.key, required this.icon, required this.label, required this.value, required this.onTap});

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
              ],
            ),
          ),
        ),
      ),
    );
  }
}
