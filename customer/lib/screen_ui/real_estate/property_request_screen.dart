import 'package:customer/models/real_estate_model.dart';
import 'package:customer/screen_ui/real_estate/my_property_requests_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart';
import 'package:customer/service/real_estate_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/real_estate_rules.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 4.3): the form
// of a request on a property, one per kind. One or two preferred dates (from
// today; required for a visit), each with a time or not, a message
// (optional, 1000 characters at most) and, to buy, the offered price
// (optional, in the property's currency). The rules of spec 3 are checked
// again on the server's data when it is sent.
//
// Archetype **C - form**.

class PropertyRequestScreen extends StatefulWidget {
  final ReProperty property;

  /// [ReRequestKind.visit], [ReRequestKind.rent] or [ReRequestKind.buy].
  final String kind;

  const PropertyRequestScreen({super.key, required this.property, required this.kind});

  @override
  State<PropertyRequestScreen> createState() => _PropertyRequestScreenState();
}

class _PropertyRequestScreenState extends State<PropertyRequestScreen> {
  final TextEditingController _message = TextEditingController();
  final TextEditingController _price = TextEditingController();

  /// The preferred dates (one or two).
  final List<ReSlot> _slots = [];
  bool _sending = false;
  String? _error;

  ReProperty get _p => widget.property;
  bool get _buy => widget.kind == ReRequestKind.buy;
  bool get _visit => widget.kind == ReRequestKind.visit;

  @override
  void dispose() {
    _message.dispose();
    _price.dispose();
    super.dispose();
  }

  String get _title => switch (widget.kind) {
        ReRequestKind.visit => "Ask for a visit".tr,
        ReRequestKind.rent => "I want to rent it".tr,
        ReRequestKind.buy => "I want to buy it".tr,
        _ => reKindLabel(widget.kind),
      };

  /// Picks a date from today, then a time (or none) for the slot [index]
  /// (a new one when it is past the list).
  Future<void> _pickSlot(int index) async {
    final DateTime now = RealEstateService.now();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final DateTime? current = index < _slots.length ? _slots[index].at : null;
    final DateTime? day = await showDatePicker(
      context: context,
      initialDate: current != null && !current.isBefore(today) ? current : today,
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
      helpText: "Preferred date".tr,
    );
    if (day == null || !mounted) return;
    final TimeOfDay? time = await showTimePicker(
      context: context,
      initialTime: current != null && index < _slots.length && _slots[index].time.isNotEmpty ? TimeOfDay.fromDateTime(current) : const TimeOfDay(hour: 10, minute: 0),
      helpText: "Preferred time (optional)".tr,
      cancelText: "No time".tr,
    );
    if (!mounted) return;
    final ReSlot slot = ReSlot(date: ReRules.slotDate(day), time: time == null ? '' : ReRules.slotTime(time.hour, time.minute));
    setState(() {
      _error = null;
      if (index < _slots.length) {
        _slots[index] = slot;
      } else {
        _slots.add(slot);
      }
    });
  }

  Future<void> _send() async {
    if (_sending) return;
    FocusScope.of(context).unfocus();
    final String priceText = _price.text.trim();
    final num? price = _buy && priceText.isNotEmpty ? ReMoney.parse(priceText) : null;
    if (_buy && priceText.isNotEmpty && price == null) {
      setState(() => _error = "Enter a valid amount.".tr);
      return;
    }
    // The same rules first on what the screen has (the server's data is
    // checked again when it is sent).
    final ReRequestProblem? local = ReRules.slotsProblem(_slots, kind: widget.kind, now: RealEstateService.now()) ??
        (_message.text.trim().length > ReRules.messageMax ? ReRequestProblem.messageTooLong : null) ??
        _priceProblem(price);
    if (local != null) {
      setState(() => _error = local.message.tr);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await RealEstateService.sendRequest(property: _p, kind: widget.kind, slots: List.of(_slots), message: _message.text, offeredPrice: price);
      if (!mounted) return;
      setState(() => _sending = false);
      await DsDialog.show<void>(DsDialog(
        title: "Request sent".tr,
        message: (_p.answeredByAgency ? "The agency will answer you in My property requests." : "The owner will answer you in My property requests.").tr,
        icon: Icons.check_circle_outline_rounded,
        tone: DsTone.success,
        primaryLabel: "My property requests".tr,
        onPrimary: () {
          Get.back();
          Get.off(() => const MyPropertyRequestsScreen());
        },
        secondaryLabel: "OK".tr,
        onSecondary: () {
          Get.back();
          Get.back();
        },
      ), barrierDismissible: false);
    } on ReRequestException catch (e) {
      if (mounted) setState(() => _error = e.problem.message.tr);
    } catch (e) {
      debugPrint('real estate: request not sent: ${e.runtimeType}');
      final String message = switch (TransactionGuard.failureOf(e)) {
        TransactionFailure.offline => TransactionGuard.offlineMessage,
        TransactionFailure.unconfirmed => 'We could not confirm your request. Check My property requests before sending it again.',
        _ => 'Your request could not be sent. Please try again.',
      };
      if (mounted) setState(() => _error = message.tr);
    } finally {
      if (mounted && _sending) setState(() => _sending = false);
    }
  }

  ReRequestProblem? _priceProblem(num? price) {
    if (!_buy || price == null) return null;
    if (price <= 0) return ReRequestProblem.priceInvalid;
    final int d = ReMoney.decimals(_p.currency);
    if (!ReMoney.fits(price, d)) return d == 0 ? ReRequestProblem.priceWhole : ReRequestProblem.priceDecimals;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReProperty p = _p;
    final bool whole = ReMoney.isWhole(p.currency);
    return DsScaffold(
      title: _title,
      maxContentWidth: DsLayout.contentMax,
      bottomBar: DsStickyBar(
        avoidKeyboard: true,
        child: DsButton.primary(key: const Key('re_send_request'), label: "Send the request".tr, icon: Icons.send_rounded, expand: true, loading: _sending, onPressed: _sending ? null : _send),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
        children: [
          DsCard.outlined(
            padding: const EdgeInsets.all(DsSpace.sm),
            child: Row(children: [
              DsImage(url: p.cover, width: 72, height: 72, radius: DsRadius.md, errorIcon: Icons.home_work_outlined),
              const DsGap(DsSpace.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p.title.isEmpty ? '-' : reIso(p.title), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
                  if (rePlaceLine(p).isNotEmpty) Text(rePlaceLine(p), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySm.copyWith(color: c.textSecondary)),
                  if (widget.kind == ReRequestKind.rent && reRentLine(p).isNotEmpty) Text(reRentLine(p), style: t.bodySm.copyWith(color: c.brandStrong).tabular),
                  if (_buy && reSaleLine(p).isNotEmpty) Text(reSaleLine(p), style: t.bodySm.copyWith(color: c.brandStrong).tabular),
                ]),
              ),
            ]),
          ),
          DsSectionHeader(title: _visit ? "When would you like to visit?".tr : "Preferred dates".tr, icon: Icons.event_rounded),
          Text(
            _visit ? "Choose one or two dates from today. The time is optional.".tr : "Optional: one or two dates that suit you, from today.".tr,
            style: t.bodySm.copyWith(color: c.textSecondary),
          ),
          const DsGap(DsSpace.sm),
          for (int i = 0; i < _slots.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: DsSpace.sm),
              child: DsCard.outlined(
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.xs),
                onTap: () => _pickSlot(i),
                child: Row(children: [
                  Icon(Icons.event_available_rounded, color: c.brand),
                  const DsGap(DsSpace.md),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Date @n'.trParams({'n': '${i + 1}'}), style: t.caption.copyWith(color: c.textMuted)),
                      Text(reSlotLabel(_slots[i]), style: t.body.copyWith(color: c.textPrimary)),
                    ]),
                  ),
                  DsIconButton(
                    key: Key('re_slot_remove_$i'),
                    icon: Icons.close_rounded,
                    semanticLabel: "Remove".tr,
                    onPressed: () => setState(() {
                      _slots.removeAt(i);
                      _error = null;
                    }),
                  ),
                ]),
              ),
            ),
          if (_slots.length < ReRules.maxSlots)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DsButton.tonal(
                key: const Key('re_add_slot'),
                label: _slots.isEmpty ? "Choose a date".tr : "Add a second date".tr,
                icon: Icons.add_rounded,
                size: DsButtonSize.sm,
                onPressed: () => _pickSlot(_slots.length),
              ),
            ),
          if (_buy) ...[
            DsSectionHeader(title: "Your offer".tr, icon: Icons.payments_outlined),
            DsTextField(
              key: const Key('re_offered_price'),
              controller: _price,
              label: 'Offered price (@currency, optional)'.trParams({'currency': p.currency.isEmpty ? '-' : p.currency}),
              hint: whole ? '25000000' : '25000000.00',
              helper: whole ? "Whole numbers only.".tr : "Up to 2 decimals.".tr,
              keyboardType: TextInputType.numberWithOptions(decimal: !whole),
              inputFormatters: [FilteringTextInputFormatter.allow(whole ? RegExp(r'[0-9]') : RegExp(r'[0-9.,]'))],
            ),
            Text("Buying is agreed directly with the seller: Spideli only puts you in touch.".tr, style: t.caption.copyWith(color: c.textMuted)),
          ],
          DsSectionHeader(title: "Message".tr, icon: Icons.chat_bubble_outline_rounded),
          DsTextField(
            key: const Key('re_message'),
            controller: _message,
            hint: "Optional: your questions, when you can move in, ...".tr,
            minLines: 3,
            maxLines: 6,
            maxLength: ReRules.messageMax,
            textCapitalization: TextCapitalization.sentences,
            directionFromText: true,
          ),
          if (_error != null) ...[
            const DsGap(DsSpace.sm),
            DsInlineAlert(key: const Key('re_request_error'), tone: DsTone.danger, message: _error!),
          ],
        ],
      ),
    );
  }
}
