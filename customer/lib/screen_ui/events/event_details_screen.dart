import 'package:customer/constant/constant.dart';
import 'package:customer/models/event_model.dart';
import 'package:customer/screen_ui/events/event_checkout_screen.dart';
import 'package:customer/screen_ui/events/event_widgets.dart';
import 'package:customer/service/event_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/event_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Spideli F5 (APP-SPEC-F5-EVENT-TICKETS section 3.2): an event's page. Its
// poster, date and venue, its status, the ticket types with the quantity
// box (as the website's, 1 Dec), the texts the admin wrote, the organizer,
// the PDF documents and similar events. Buy opens the checkout (holder
// names, payment method, Pay).
//
// Archetype **B - detail**: poster on top, a ticket-office box, then the
// event's own texts.

class EventDetailsScreen extends StatefulWidget {
  final String eventId;

  /// The event as a list read it, shown at once while the page reads it again.
  final EventModel? initial;

  const EventDetailsScreen({super.key, required this.eventId, this.initial});

  @override
  State<EventDetailsScreen> createState() => EventDetailsScreenState();
}

class EventDetailsScreenState extends State<EventDetailsScreen> {
  EventModel? _event;
  bool _loading = true;
  EventOrganizer? _organizer;
  List<EventModel> _similar = const [];

  /// The tickets chosen, by type id (EventRules.withQuantity).
  Map<String, int> _chosen = {};

  /// The choice, for tests.
  @visibleForTesting
  Map<String, int> get chosen => Map.unmodifiable(_chosen);

  @override
  void initState() {
    super.initState();
    _event = widget.initial;
    _load();
  }

  Future<void> _load() async {
    EventModel? e;
    try {
      e = await EventService.event(widget.eventId);
    } catch (err) {
      debugPrint('event: not read: ${err.runtimeType}');
      e = _event;
    }
    if (!mounted) return;
    setState(() {
      _event = e;
      _loading = false;
      // A choice the event no longer allows is cut down to what it allows.
      if (e != null) {
        Map<String, int> kept = {};
        _chosen.forEach((id, q) => kept = EventRules.withQuantity(e!, kept, id, q));
        _chosen = kept;
      }
    });
    final EventModel? read = e;
    if (read == null) return;
    final EventModel ev = read;
    final organizer = EventService.organizer(ev.organizerId).catchError((Object err) {
      debugPrint('event: organizer not read: ${err.runtimeType}');
      return null;
    });
    final similar = EventService.similar(ev).catchError((Object err) {
      debugPrint('event: similar not read: ${err.runtimeType}');
      return <EventModel>[];
    });
    final EventOrganizer? o = await organizer;
    final List<EventModel> s = await similar;
    if (!mounted) return;
    setState(() {
      _organizer = o;
      _similar = s;
    });
  }

  void _set(String typeId, int quantity) {
    final EventModel? e = _event;
    if (e == null) return;
    setState(() => _chosen = EventRules.withQuantity(e, _chosen, typeId, quantity));
  }

  Future<void> _buy() async {
    final EventModel? e = _event;
    if (e == null || EventRules.problem(e, _chosen, now: EventService.now()) != null) return;
    if (Constant.userModel == null) {
      await askToSignInToBuyTickets();
      return;
    }
    await Get.to<bool>(() => EventCheckoutScreen(event: e, chosen: Map.of(_chosen)));
    // Back from the checkout, however it ended (bought then My tickets
    // replaced it, sold out meanwhile, or left): clear the choice and read
    // the tickets left again, so a stale choice is never bought twice.
    if (mounted) {
      setState(() => _chosen = {});
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final EventModel? e = _event;
    if (e == null) {
      return DsScaffold(
        title: "Event".tr,
        body: _loading
            ? const DsSkeletonDetail()
            : DsEmptyState(icon: Icons.event_busy_rounded, title: "This event is no longer available".tr, actionLabel: "Back".tr, onAction: () => Get.back()),
      );
    }
    final DateTime now = EventService.now();
    final EventStatus status = EventRules.status(e, now: now);
    final EventChoiceProblem? problem = EventRules.problem(e, _chosen, now: now);
    return DsScaffold(
      title: e.title.isEmpty ? "Event".tr : e.title,
      maxContentWidth: DsLayout.contentMax,
      bottomBar: DsStickyBar(child: _buyBar(context, e, status, problem)),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
          children: [
            _header(context, e, status),
            const DsGap(DsSpace.lg),
            _tickets(context, e, status, problem),
            ..._texts(context, e),
            if (_organizer != null) _organizerCard(context, _organizer!),
            if (e.documents.isNotEmpty) _documents(context, e),
            if (_similar.isNotEmpty) ...[
              DsSectionHeader(title: "Similar events".tr, icon: Icons.auto_awesome_rounded),
              for (int i = 0; i < _similar.length; i++) DsFadeSlideIn(index: i, child: EventCard(event: _similar[i], now: now)),
            ],
          ],
        ),
      ),
    );
  }

  /// Poster, title, date and time, venue (and its map), "from" price, status.
  Widget _header(BuildContext context, EventModel e, EventStatus status) {
    final c = context.dsColors;
    final t = context.dsText;
    final String when = EventTime.range(e.startAt, e.endAt, e.timezone);
    final String from = eventFromPrice(e);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (e.image.isNotEmpty) ...[
          AspectRatio(aspectRatio: 16 / 9, child: DsImage(url: e.image, radius: DsRadius.lg, errorIcon: Icons.confirmation_number_outlined)),
          const DsGap(DsSpace.md),
        ],
        Wrap(spacing: DsSpace.sm, runSpacing: DsSpace.xs, children: [
          EventStatusPill(status: status, small: false),
          if (e.categoryName.isNotEmpty) DsBadge(label: e.categoryName, tone: DsTone.brand),
        ]),
        const DsGap(DsSpace.sm),
        Text(e.title.isEmpty ? '-' : e.title, style: t.headline),
        if (when.isNotEmpty) ...[
          const DsGap(DsSpace.sm),
          _infoRow(context, Icons.event_rounded, when),
        ],
        if (e.venueName.isNotEmpty || e.venueAddress.isNotEmpty) ...[
          const DsGap(DsSpace.xs),
          _infoRow(context, Icons.place_outlined, [e.venueName, e.venueAddress].where((x) => x.isNotEmpty).join(', ')),
        ],
        if (e.hasLocation) ...[
          const DsGap(DsSpace.sm),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: DsButton.tonal(
              label: "Open in maps".tr,
              icon: Icons.map_outlined,
              size: DsButtonSize.sm,
              onPressed: () => openEventLink(eventMapsLink(e.latitude!, e.longitude!)),
            ),
          ),
        ],
        if (from.isNotEmpty) ...[
          const DsGap(DsSpace.sm),
          Text(from, style: t.title.copyWith(color: c.brandStrong).tabular),
        ],
        if (status == EventStatus.postponed || status == EventStatus.canceled) ...[
          const DsGap(DsSpace.md),
          DsInlineAlert(
            tone: status == EventStatus.canceled ? DsTone.danger : DsTone.warning,
            title: status.label.tr,
            message: e.statusNote.isNotEmpty
                ? e.statusNote
                : (status == EventStatus.canceled ? "This event is canceled. Paid tickets are refunded to your wallet.".tr : "This event is postponed. Your tickets stay valid.".tr),
          ),
        ],
      ],
    );
  }

  Widget _infoRow(BuildContext context, IconData icon, String text) {
    final c = context.dsColors;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 18, color: c.brand)),
      const DsGap(DsSpace.sm),
      Expanded(child: Text(text, style: context.dsText.body.copyWith(color: c.textPrimary))),
    ]);
  }

  /// The ticket types and the quantity box (spec 3.2): name, price, "n left"
  /// or Sold out, and - / + from 0 to the lower of the tickets left and
  /// `maxPerOrder`; the message while the choice is wrong.
  Widget _tickets(BuildContext context, EventModel e, EventStatus status, EventChoiceProblem? problem) {
    final c = context.dsColors;
    final t = context.dsText;
    final List<EventTicketType> types = EventRules.shownTypes(e);
    final bool buyable = status.canBuy;
    final String? message = EventRules.message(problem);
    return DsCard.outlined(
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Icon(Icons.confirmation_number_outlined, size: 20, color: c.brand),
            const DsGap(DsSpace.sm),
            Expanded(child: Text("Tickets".tr, style: t.titleSm)),
            if (buyable) Text("@max per purchase at most".trParams({'max': '${e.maxPerOrder}'}), style: t.caption),
          ]),
          const DsGap(DsSpace.sm),
          if (types.isEmpty) Text("No tickets on sale.".tr, style: t.bodySecondary),
          for (final EventTicketType type in types) _typeRow(context, e, type, buyable),
          // The message once a ticket is chosen (an empty choice shows Buy greyed only).
          if (buyable && message != null && problem != EventChoiceProblem.empty) ...[
            const DsGap(DsSpace.sm),
            DsInlineAlert(key: const Key('event_choice_message'), tone: DsTone.warning, message: message.trParams({'max': '${e.maxPerOrder}'})),
          ],
        ],
      ),
    );
  }

  Widget _typeRow(BuildContext context, EventModel e, EventTicketType type, bool buyable) {
    final c = context.dsColors;
    final t = context.dsText;
    final bool onSale = EventRules.onSale(type);
    final int q = _chosen[type.id] ?? 0;
    final int max = EventRules.maxOf(e, type);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
      child: Row(
        children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(type.name.isEmpty ? '-' : type.name, style: t.bodyStrong),
              Text(eventMoney(type.price, e), style: DsTypography.label.copyWith(color: c.brandStrong).tabular),
              Text(
                onSale ? "@n left".trParams({'n': '${type.left}'}) : "Sold out".tr,
                style: t.caption.copyWith(color: onSale ? (type.left <= EventRules.almostSoldOutFrom(type.quantity) ? c.warningStrong : c.textMuted) : c.dangerStrong),
              ),
            ]),
          ),
          if (buyable && onSale)
            Container(
              decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: DsRadius.brPill, border: Border.all(color: c.border)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                DsIconButton(key: Key('event_minus_${type.id}'), icon: Icons.remove_rounded, semanticLabel: 'Remove'.tr, size: 32, onPressed: q > 0 ? () => _set(type.id, q - 1) : null),
                SizedBox(
                  width: 28,
                  child: Text('$q', key: Key('event_qty_${type.id}'), textAlign: TextAlign.center, style: t.label.tabular),
                ),
                DsIconButton(key: Key('event_plus_${type.id}'), icon: Icons.add_rounded, semanticLabel: 'Add item'.tr, size: 32, onPressed: q < max ? () => _set(type.id, q + 1) : null),
              ]),
            ),
        ],
      ),
    );
  }

  /// The admin's texts, plain, keeping their line breaks.
  List<Widget> _texts(BuildContext context, EventModel e) {
    Widget block(String title, IconData icon, String text) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DsSectionHeader(title: title, icon: icon),
            Text(text, style: context.dsText.body.copyWith(color: context.dsColors.textPrimary)),
          ],
        );
    return [
      if (e.description.isNotEmpty) block("About the event".tr, Icons.info_outline_rounded, e.description),
      if (e.program.isNotEmpty) block("Program".tr, Icons.schedule_rounded, e.program),
      if (e.accessInfo.isNotEmpty) block("Venue and access".tr, Icons.directions_rounded, e.accessInfo),
      if (e.practicalInfo.isNotEmpty) block("Practical information".tr, Icons.lightbulb_outline_rounded, e.practicalInfo),
      if (e.conditions.isNotEmpty) block("Conditions".tr, Icons.gavel_rounded, e.conditions),
    ];
  }

  Widget _organizerCard(BuildContext context, EventOrganizer o) {
    final t = context.dsText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DsSectionHeader(title: "Organizer".tr, icon: Icons.groups_rounded),
        DsCard.outlined(
          padding: const EdgeInsets.all(DsSpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              DsAvatar(imageUrl: o.logo.isEmpty ? null : o.logo, name: o.name, size: 52, fallbackIcon: Icons.groups_rounded),
              const DsGap(DsSpace.md),
              Expanded(child: Text(o.name.isEmpty ? '-' : o.name, style: t.titleSm)),
            ]),
            if (o.description.isNotEmpty) ...[
              const DsGap(DsSpace.sm),
              Text(o.description, style: t.body),
            ],
            if (o.website.startsWith('http')) ...[
              const DsGap(DsSpace.sm),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: DsButton.ghost(label: "Website".tr, icon: Icons.open_in_new_rounded, size: DsButtonSize.sm, onPressed: () => openEventLink(o.website)),
              ),
            ],
          ]),
        ),
      ],
    );
  }

  Widget _documents(BuildContext context, EventModel e) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DsSectionHeader(title: "Documents".tr, icon: Icons.description_outlined),
          DsTileGroup(children: [
            for (final EventDocument d in e.documents)
              DsListTile(
                leadingIcon: Icons.picture_as_pdf_outlined,
                leadingTone: DsTone.danger,
                title: d.name.isEmpty ? "Document".tr : d.name,
                showChevron: true,
                onTap: () => openEventLink(d.url),
              ),
          ]),
        ],
      );

  /// The tickets chosen and what they cost, and Buy (greyed while the choice
  /// is wrong, or the event cannot be bought: its status says why).
  Widget _buyBar(BuildContext context, EventModel e, EventStatus status, EventChoiceProblem? problem) {
    final t = context.dsText;
    final int n = EventRules.count(_chosen);
    final String summary = !status.canBuy
        ? status.label.tr
        : (n == 0 ? "Choose your tickets".tr : "Tickets: @n · @total".trParams({'n': '$n', 'total': eventMoney(EventRules.total(e, _chosen), e)}));
    return Row(children: [
      Expanded(child: Text(summary, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyStrong.tabular)),
      const DsGap(DsSpace.md),
      DsButton.primary(
        key: const Key('event_buy'),
        label: "Buy".tr,
        icon: Icons.confirmation_number_outlined,
        onPressed: problem == null ? _buy : null,
      ),
    ]);
  }
}
