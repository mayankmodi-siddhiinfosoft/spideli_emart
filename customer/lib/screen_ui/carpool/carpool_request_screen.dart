import 'package:customer/constant/constant.dart';
import 'package:customer/models/carpool_model.dart';
import 'package:customer/models/section_model.dart';
import 'package:customer/screen_ui/carpool/carpool_profile_screen.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/screen_ui/carpool/my_carpool_trips_screen.dart';
import 'package:customer/screen_ui/carpool/offer_ride_screen.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:customer/utils/real_estate_rules.dart' show ReMoney;
import 'package:customer/utils/transaction_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

// Spideli Carpool parcels, phase 5 (APP-SPEC-CARPOOL-PARCELS-QUISHIBA-5
// 3.4.3 - 3.4.6): a shipping request's page, live. Its sender, route,
// contents, item type and quantity, budget and window. The sender sees the
// offers (traveller, ride, price, note, status); "Accept and pay" opens the
// website's request page in the app's browser, where they pay (the server
// then accepts the offer, writes the parcel with its delivery code and
// declines the others; the app never writes accepted / declined), then My
// trips; "Close my request" while it is open. Another customer makes an
// offer with one of their published rides not departed in the section (the
// total price within the item type's limits, a note), sees their offers and
// withdraws a pending one; making a new offer withdraws their older pending
// one.
//
// Archetype **B - detail**.

class CarpoolRequestScreen extends StatefulWidget {
  final String requestId;
  final CpParcelRequest? initial;

  const CarpoolRequestScreen({super.key, required this.requestId, this.initial});

  @override
  State<CarpoolRequestScreen> createState() => _CarpoolRequestScreenState();
}

class _CarpoolRequestScreenState extends State<CarpoolRequestScreen> {
  late Stream<CpParcelRequest?> _request = CarpoolService.watchRequest(widget.requestId);

  /// The offers this customer may read (all for the sender, else their own),
  /// once it is known whose request it is.
  Stream<List<CpParcelOffer>>? _offers;
  bool? _sender;

  /// A traveller's rides and profile (an offer needs a ride, and approved
  /// documents when the section asks for them).
  Stream<List<CpRide>>? _myRides;
  Stream<CpProfile>? _me;
  Future<CpSettings>? _settings;
  late final Future<Map<String, CpItemType>> _types = CarpoolService.itemTypes();

  /// The rides of the offers, by id (null: not readable any more).
  final Map<String, Future<CpRide?>> _rides = {};

  String? _rideId;
  final TextEditingController _price = TextEditingController();
  final TextEditingController _note = TextEditingController();
  final Set<String> _busy = {};
  String? _problem;

  String get _uid => CarpoolService.uid;

  @override
  void dispose() {
    _price.dispose();
    _note.dispose();
    super.dispose();
  }

  void _reload() => setState(() {
    _request = CarpoolService.watchRequest(widget.requestId);
    _offers = null;
    _sender = null;
    _myRides = null;
    _me = null;
    _rides.clear();
  });

  Future<CpRide?> _ride(String id) => _rides.putIfAbsent(id, () async {
    try {
      return await CarpoolService.ride(id);
    } catch (e) {
      debugPrint('carpool: ride not read (${e.runtimeType})');
      Future<void>.delayed(Duration.zero, () => _rides.remove(id));
      return null;
    }
  });

  /// One listener per stream for the page's life (Firestore's streams do
  /// not replay their last snapshot to a second listener).
  void _streamsFor(CpParcelRequest r) {
    final bool sender = r.senderId == _uid;
    if (_sender == sender && _offers != null) return;
    _sender = sender;
    _offers = CarpoolService.watchOffers(r.id, sender: sender);
    _settings ??= CarpoolService.settings(r.sectionId);
    if (!sender) {
      _myRides = CarpoolService.myRides();
      _me = CarpoolService.watchMyProfile();
    }
  }

  Future<bool> _run(String key, Future<void> Function() action, {required String done, required String refused}) async {
    setState(() => _busy.add(key));
    try {
      await action();
      ShowToastDialog.showToast(done.tr);
      return true;
    } catch (e) {
      if (e is CpRideException && mounted) setState(() => _problem = cpProblemText(e.problem));
      cpShowError(e, refused: refused);
      return false;
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _close(CpParcelRequest r) async {
    final bool sure = await DsDialog.confirm(
      title: "Close this request?".tr,
      message: "Travellers can no longer make offers, and the pending offers are not accepted.".tr,
      confirmLabel: "Close my request".tr,
      cancelLabel: "Keep it open".tr,
      destructive: true,
    );
    if (!sure || !mounted) return;
    await _run('close', () => CarpoolService.closeRequest(r.id), done: "Your request is closed.", refused: "This request can no longer be closed.");
  }

  Future<void> _withdraw(CpParcelOffer o) async {
    final bool sure = await DsDialog.confirm(title: "Withdraw your offer?".tr, confirmLabel: "Withdraw".tr, cancelLabel: "Keep my offer".tr, destructive: true);
    if (!sure || !mounted) return;
    await _run(o.id, () => CarpoolService.withdrawOffer(o.id), done: "Your offer is withdrawn.", refused: "This offer can no longer be withdrawn.");
  }

  Future<void> _makeOffer(CpParcelRequest r, List<CpRide> rides, Map<String, CpItemType> types, CpSettings settings, CpProfile? me) async {
    FocusScope.of(context).unfocus();
    final CpRide? ride = rides.where((x) => x.id == _rideId).firstOrNull ?? (rides.length == 1 ? rides.first : null);
    final num? price = ReMoney.parse(_price.text);
    final CpProblem? p = CpRules.offerProblem(
      r,
      uid: _uid,
      now: CarpoolService.clock(),
      ride: ride,
      price: price,
      note: _note.text,
      type: types[r.categoryId],
      settings: settings,
      // Not known yet: the service checks.
      approved: me?.approved ?? true,
    );
    if (p != null) {
      final String text = cpProblemText(p);
      setState(() => _problem = text);
      ShowToastDialog.showToast(text);
      return;
    }
    setState(() => _problem = null);
    final bool sent = await _run(
      'offer',
      () => CarpoolService.makeOffer(r.id, ride: ride!, price: price, note: _note.text),
      done: "Your offer is sent. The sender accepts it by paying it.",
      refused: "Your offer could not be sent. Please try again.",
    );
    if (sent && mounted) {
      setState(() {
        _price.clear();
        _note.clear();
      });
    }
  }

  /// The sender accepts [o] by paying it on the website (phase 5 3.4.4).
  Future<void> _acceptAndPay(CpParcelRequest r, CpParcelOffer o) async {
    if (Constant.userModel == null || _uid.isEmpty) {
      await cpAskToSignIn();
      return;
    }
    setState(() => _busy.add('pay'));
    final Map<String, String>? headers;
    try {
      await TransactionGuard.requireOnline();
      // The website identifies the sender by it (else they sign in there).
      headers = await websiteAuthHeaders();
    } catch (e) {
      debugPrint('carpool: request page not opened (${e.runtimeType})');
      TransactionGuard.show(e);
      if (mounted) setState(() => _busy.remove('pay'));
      return;
    }
    if (!mounted) return;
    setState(() => _busy.remove('pay'));
    final Map<String, dynamic>? result = await openWebsitePage(
      FinanceTopupScreen(
        topupId: r.id,
        title: "Accept and pay".tr,
        barTitle: "Accept and pay".tr,
        page: CpRules.requestPage(r.id, base: cpSiteBase()),
        leaveMessage: "If you already paid, your parcel shows in My trips with its delivery code once the payment is confirmed, even if you leave.".tr,
        status: CarpoolService.watchRequestOutcome(r.id),
        readNow: () => CarpoolService.readRequestOutcome(r.id),
        headers: headers,
        isFinal: (d) => d != null,
      ),
    );
    if (!mounted) return;
    if (result?['status'] == CpRequestStatus.accepted) {
      ShowToastDialog.showToast("The offer is accepted and paid. Your delivery code is in My trips.".tr);
      Get.off(() => const MyCarpoolTripsScreen());
    } else if (result?['status'] == CpRequestStatus.cancelled) {
      ShowToastDialog.showToast("This request is closed.".tr);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<CpParcelRequest?>(
      stream: _request,
      initialData: widget.initial,
      builder: (context, snap) {
        if (snap.hasError && snap.data == null) {
          return DsScaffold(
            title: "Shipping request".tr,
            body: DsErrorState(message: "Could not load this request. Check your connection and try again.".tr, onRetry: _reload),
          );
        }
        final CpParcelRequest? r = snap.data;
        if (r == null) {
          return DsScaffold(
            title: "Shipping request".tr,
            body: snap.connectionState == ConnectionState.waiting
                ? const DsSkeletonList(itemCount: 3)
                : DsEmptyState(icon: Icons.inventory_2_outlined, title: "This request is no longer available".tr),
          );
        }
        _streamsFor(r);
        return FutureBuilder<Map<String, CpItemType>>(
          future: _types,
          builder: (context, types) => StreamBuilder<List<CpParcelOffer>>(stream: _offers, builder: (context, offers) => _body(context, r, types.data ?? const {}, offers)),
        );
      },
    );
  }

  Widget _body(BuildContext context, CpParcelRequest r, Map<String, CpItemType> types, AsyncSnapshot<List<CpParcelOffer>> offers) {
    final c = context.dsColors;
    final t = context.dsText;
    final bool sender = r.senderId == _uid;
    final DateTime now = CarpoolService.clock();
    final (String, DsTone) state = cpRequestState(r);
    String money(num v) => cpMoney(v, regionId: r.regionId, currency: r.currency);
    return DsScaffold(
      title: "Shipping request".tr,
      maxContentWidth: DsLayout.contentMax,
      bottomBar: sender && CpRules.canCloseRequest(r, uid: _uid, now: now)
          ? DsStickyBar(
              child: DsButton.dangerTonal(
                key: const Key('cp_request_close'),
                label: "Close my request".tr,
                icon: Icons.block_rounded,
                expand: true,
                loading: _busy.contains('close'),
                onPressed: _busy.contains('close') ? null : () => _close(r),
              ),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
        children: [
          Row(
            children: [
              Expanded(
                child: CpPersonLine(uid: r.senderId, role: sender ? "Your request".tr : "Sender".tr, size: 40, showRating: false),
              ),
              DsBadge(key: const Key('cp_request_state'), label: state.$1, tone: state.$2, small: true),
            ],
          ),
          const DsGap(DsSpace.md),
          Text('${r.from.name} → ${r.to.name}', key: const Key('cp_request_route'), style: t.title),
          const DsGap(DsSpace.sm),
          CpItemTypeLabel(
            key: const Key('cp_request_item'),
            icon: r.categoryIcon,
            title: r.categoryTitle,
            detail: cpQuantity(r.countUnit, r.quantity, bagKg: r.bagKg),
          ),
          DsFormSection(
            title: "Parcel details".tr,
            icon: Icons.inventory_2_outlined,
            children: [
              Text(cpIsolate(context, r.contents), key: const Key('cp_request_contents'), style: t.body),
              const DsGap(DsSpace.sm),
              _row(context, "Needed".tr, cpWindow(r.dateFrom, r.dateTo), key: const Key('cp_request_window')),
              if (r.budget != null) _row(context, "Budget".tr, money(r.budget!), key: const Key('cp_request_budget')),
              _row(context, "Posted".tr, cpPosted(r.createdAt)),
              // The receiver is the sender's to know.
              if (sender)
                _row(context, "Receiver".tr, [r.receiverName, r.receiverPhone].where((x) => x.isNotEmpty).map((x) => cpIsolate(context, x)).join(' · '), key: const Key('cp_request_receiver')),
              if (r.status == CpRequestStatus.cancelled && r.cancelReason.isNotEmpty) _row(context, "Spideli's reason".tr, r.cancelReason),
            ],
          ),
          if (sender) ..._senderPart(context, r, types, offers) else ..._travellerPart(context, r, types, offers),
          if (_problem != null) ...[const DsGap(DsSpace.sm), DsInlineAlert(key: const Key('cp_request_problem'), tone: DsTone.danger, message: _problem!)],
          const DsGap(DsSpace.md),
          Text("Spideli keeps the payment until the receiver's delivery code is confirmed; the traveller is then paid, minus Spideli's commission.".tr, style: t.caption.copyWith(color: c.textMuted)),
        ],
      ),
    );
  }

  /// The sender: the offers, "Accept and pay" (phase 5 3.4.4).
  List<Widget> _senderPart(BuildContext context, CpParcelRequest r, Map<String, CpItemType> types, AsyncSnapshot<List<CpParcelOffer>> offers) {
    final c = context.dsColors;
    final t = context.dsText;
    final bool open = r.openAt(CarpoolService.clock());
    final List<CpParcelOffer>? list = offers.data?.where((o) => o.status != CpOfferStatus.withdrawn).toList();
    return [
      DsSectionHeader(
        key: const Key('cp_request_offers'),
        title: "Offers".tr,
        icon: Icons.local_offer_outlined,
        trailing: list == null ? null : Text('${list.length}', style: t.caption.copyWith(color: c.textMuted)),
      ),
      if (r.status == CpRequestStatus.accepted)
        Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.sm),
          child: DsInlineAlert(
            key: const Key('cp_request_accepted'),
            tone: DsTone.success,
            message: "You accepted an offer: your parcel is in My trips with its delivery code.".tr,
            actionLabel: "My trips".tr,
            onAction: () => Get.to(() => const MyCarpoolTripsScreen()),
          ),
        ),
      if (offers.hasError && list == null)
        DsErrorState(compact: true, message: "Could not load the offers. Check your connection and try again.".tr, onRetry: _reload)
      else if (list == null)
        const DsSkeletonList(itemCount: 2)
      else if (list.isEmpty)
        Text(
          (open ? "No offer yet. Travellers going your way make their offers here." : "No offer.").tr,
          key: const Key('cp_request_no_offer'),
          style: t.bodySm.copyWith(color: c.textMuted),
        )
      else
        for (final CpParcelOffer o in list)
          _offerCard(
            context,
            r,
            o,
            sender: true,
            action: open && o.isPending
                ? DsButton.primary(
                    key: Key('cp_offer_accept_${o.id}'),
                    label: "Accept and pay".tr,
                    icon: Icons.lock_outline_rounded,
                    size: DsButtonSize.sm,
                    expand: true,
                    loading: _busy.contains('pay'),
                    onPressed: _busy.contains('pay') ? null : () => _acceptAndPay(r, o),
                  )
                : null,
          ),
      if (open && (list?.any((o) => o.isPending) ?? false))
        Padding(
          padding: const EdgeInsets.only(top: DsSpace.xs),
          child: Text("You choose the offer you pay on Spideli's page; the other offers are then not chosen.".tr, style: t.caption.copyWith(color: c.textMuted)),
        ),
    ];
  }

  /// Another customer: their offers, and a new one (phase 5 3.4.3).
  List<Widget> _travellerPart(BuildContext context, CpParcelRequest r, Map<String, CpItemType> types, AsyncSnapshot<List<CpParcelOffer>> offers) {
    final c = context.dsColors;
    final t = context.dsText;
    final bool open = r.openAt(CarpoolService.clock());
    final List<CpParcelOffer> mine = offers.data ?? const [];
    return [
      if (mine.isNotEmpty) ...[
        DsSectionHeader(title: "Your offers".tr, icon: Icons.local_offer_outlined),
        for (final CpParcelOffer o in mine)
          _offerCard(
            context,
            r,
            o,
            sender: false,
            action: CpRules.canWithdrawOffer(o, uid: _uid)
                ? DsButton.dangerTonal(
                    key: Key('cp_offer_withdraw_${o.id}'),
                    label: "Withdraw".tr,
                    size: DsButtonSize.sm,
                    loading: _busy.contains(o.id),
                    onPressed: _busy.contains(o.id) ? null : () => _withdraw(o),
                  )
                : null,
          ),
      ],
      if (!open)
        Padding(
          padding: const EdgeInsets.only(top: DsSpace.md),
          child: Text(
            "This request no longer takes offers.".tr,
            key: const Key('cp_request_closed'),
            style: t.body.copyWith(color: c.textSecondary),
          ),
        )
      else
        FutureBuilder<CpSettings>(
          future: _settings,
          // The section's settings first: before them, parcels look off.
          builder: (context, s) => !s.hasData
              ? const DsSkeletonList(itemCount: 1)
              : StreamBuilder<CpProfile>(
                  stream: _me,
                  builder: (context, me) => StreamBuilder<List<CpRide>>(stream: _myRides, builder: (context, rides) => _offerForm(context, r, types, s.data!, me.data, rides)),
                ),
        ),
    ];
  }

  Widget _offerForm(BuildContext context, CpParcelRequest r, Map<String, CpItemType> types, CpSettings settings, CpProfile? me, AsyncSnapshot<List<CpRide>> rides) {
    final c = context.dsColors;
    final t = context.dsText;
    final DateTime now = CarpoolService.clock();
    String money(num v) => cpMoney(v, regionId: r.regionId, currency: r.currency);
    final bool whole = ReMoney.isWhole(r.currency);
    final List<CpRide> usable = CpRules.offerRides(rides.data ?? const [], r, uid: _uid, now: now);
    final String? rideId = usable.any((x) => x.id == _rideId) ? _rideId : (usable.isEmpty ? null : usable.first.id);
    final ({num? min, num? max}) range = CpRules.offerRange(r, types[r.categoryId]);
    final String? allowed = range.min != null && range.max != null
        ? 'Between @min and @max for this parcel'.trParams({'min': money(range.min!), 'max': money(range.max!)})
        : range.min != null
        ? 'At least @min for this parcel'.trParams({'min': money(range.min!)})
        : range.max != null
        ? 'At most @max for this parcel'.trParams({'max': money(range.max!)})
        : null;
    final bool needsDocs = me != null && settings.publishNeedsVerification && !me.approved;
    return DsFormSection(
      key: const Key('cp_offer_form'),
      title: "Make an offer".tr,
      icon: Icons.local_offer_outlined,
      children: [
        if (!settings.parcel.enabled)
          Text("Parcels are not offered in this section.".tr, style: t.body.copyWith(color: c.textSecondary))
        else if (needsDocs) ...[
          DsInlineAlert(tone: DsTone.warning, message: "Spideli must approve your carpool documents before you make an offer.".tr),
          const DsGap(DsSpace.sm),
          DsButton.secondary(
            key: const Key('cp_offer_profile'),
            label: "My carpool profile".tr,
            icon: Icons.badge_outlined,
            expand: true,
            onPressed: () => Get.to(() => CarpoolProfileScreen(sectionId: r.sectionId)),
          ),
        ] else if (!rides.hasData)
          const DsSkeletonList(itemCount: 1)
        else if (usable.isEmpty) ...[
          Text(
            "Your offer is tied to one of your published rides that has not left. Publish a ride going this way first.".tr,
            key: const Key('cp_offer_no_ride'),
            style: t.body.copyWith(color: c.textSecondary),
          ),
          const DsGap(DsSpace.sm),
          DsButton.secondary(
            key: const Key('cp_offer_publish'),
            label: "Publish a ride".tr,
            icon: Icons.add_road_rounded,
            expand: true,
            onPressed: () => Get.to(() => OfferRideScreen(section: SectionModel(id: r.sectionId))),
          ),
        ] else ...[
          DsDropdown<String>(
            key: const Key('cp_offer_ride'),
            label: "Your ride".tr,
            value: rideId,
            items: [
              for (final CpRide x in usable)
                DropdownMenuItem<String>(
                  value: x.id,
                  child: Text('${x.departureAt == null ? '-' : cpWhen(x.departureAt!)} · ${x.from.name} → ${x.to.name}', overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (id) => setState(() => _rideId = id),
          ),
          DsTextField(
            key: const Key('cp_offer_price'),
            controller: _price,
            label: 'Your price for @quantity'.trParams({'quantity': cpQuantity(r.countUnit, r.quantity, bagKg: r.bagKg)}),
            helper: allowed,
            suffix: Center(
              widthFactor: 1,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: DsSpace.md),
                child: Text(r.currency, style: t.bodySm.copyWith(color: c.textMuted)),
              ),
            ),
            keyboardType: TextInputType.numberWithOptions(decimal: !whole),
            inputFormatters: [FilteringTextInputFormatter.allow(whole ? RegExp(r'[0-9]') : RegExp(r'[0-9.,]'))],
            onChanged: (_) => setState(() {}),
          ),
          DsTextField(
            key: const Key('cp_offer_note'),
            controller: _note,
            directionFromText: true,
            label: "Note (optional)".tr,
            hint: "Where and when you can meet the sender...".tr,
            minLines: 2,
            maxLines: 4,
            maxLength: CpRules.maxOfferNote,
          ),
          DsButton.primary(
            key: const Key('cp_offer_send'),
            label: "Send my offer".tr,
            icon: Icons.send_rounded,
            expand: true,
            loading: _busy.contains('offer'),
            onPressed: _busy.contains('offer') ? null : () => _makeOffer(r, usable.where((x) => x.id == rideId).toList(), types, settings, me),
          ),
          const DsGap(DsSpace.xs),
          Text("A new offer replaces your pending one on this request.".tr, style: t.caption.copyWith(color: c.textMuted)),
        ],
      ],
    );
  }

  /// An offer: the traveller, their ride, the price, the note, the status.
  Widget _offerCard(BuildContext context, CpParcelRequest r, CpParcelOffer o, {required bool sender, Widget? action}) {
    final c = context.dsColors;
    final t = context.dsText;
    final (String, DsTone) state = cpOfferState(o, sender: sender);
    String money(num v) => cpMoney(v, regionId: r.regionId, currency: o.currency.isEmpty ? r.currency : o.currency);
    return DsCard.outlined(
      key: Key('cp_offer_${o.id}'),
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: sender ? CpPersonLine(uid: o.travellerId, role: "Traveller".tr, size: 36) : Text(cpPosted(o.createdAt), style: t.caption.copyWith(color: c.textMuted)),
              ),
              const DsGap(DsSpace.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    money(o.price),
                    key: Key('cp_offer_price_${o.id}'),
                    style: t.title.copyWith(color: c.brand),
                  ),
                  const DsGap(DsSpace.xxs),
                  DsBadge(key: Key('cp_offer_state_${o.id}'), label: state.$1, tone: state.$2, small: true),
                ],
              ),
            ],
          ),
          const DsGap(DsSpace.sm),
          FutureBuilder<CpRide?>(
            future: _ride(o.rideId),
            builder: (context, ride) {
              final CpRide? x = ride.data;
              return Text(
                x == null
                    ? (ride.connectionState == ConnectionState.done ? "Ride no longer available".tr : '...')
                    : '${x.departureAt == null ? '-' : cpWhen(x.departureAt!)} · ${x.from.name} → ${x.to.name}',
                key: Key('cp_offer_ride_${o.id}'),
                style: t.bodySm.copyWith(color: c.textSecondary),
              );
            },
          ),
          if (o.note.isNotEmpty) ...[const DsGap(DsSpace.xs), Text(cpIsolate(context, o.note), style: t.body)],
          if (action != null) ...[const DsGap(DsSpace.sm), Align(alignment: AlignmentDirectional.centerEnd, child: action)],
        ],
      ),
    );
  }

  Widget _row(BuildContext context, String label, String value, {Key? key}) {
    final c = context.dsColors;
    final t = context.dsText;
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: DsSpace.xxs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: Text(label, style: t.body.copyWith(color: c.textSecondary)),
          ),
          const DsGap(DsSpace.sm),
          Flexible(
            flex: 4,
            child: Text(value, textAlign: TextAlign.start, style: t.bodyStrong),
          ),
        ],
      ),
    );
  }
}
