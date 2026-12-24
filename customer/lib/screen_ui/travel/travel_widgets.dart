import 'package:customer/models/section_model.dart';
import 'package:customer/models/travel_model.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/finance/finance_topup_screen.dart';
import 'package:customer/screen_ui/real_estate/real_estate_widgets.dart' show reIso, reMoney;
import 'package:customer/screen_ui/travel/my_travel_tickets_screen.dart';
import 'package:customer/screen_ui/travel/travel_ticket_screen.dart';
import 'package:customer/service/travel_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/count_words.dart';
import 'package:customer/utils/finance_rules.dart' show ltr, ltrRef;
import 'package:customer/utils/region_local_time.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/utils/travel_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart' show Bidi, DateFormat;
import 'package:qr_flutter/qr_flutter.dart';

// Spideli Travel (APP-SPEC-TR-TRAVEL section 3; design
// .qa/specs/TRAVEL-DESIGN.md): what the Travel screens share: the website's
// base, money, days and times, the state chip, the departure and ticket
// cards, the QR block, the guest state, and the three website pages of design
// T-D1 (Book and pay, Cancel, Change / Rebook), each opened in the in-app
// browser with the customer's ID token and followed through Firestore.
//
// The openers are plain functions: the screens call them, and tests replace
// `openWebsitePage` and `websiteIdToken` (finance_topup_screen.dart) to read
// the browser each one builds (its page, headers, status and wording).

/// The website the Travel pages are on: `CARPOOL_SITE_URL` in a build on the
/// local emulators (the QA kit's stand-in), else spideli.com.
String trSiteBase() {
  if (!const bool.fromEnvironment('USE_FIREBASE_EMULATOR')) return TrWebsite.siteBase;
  const String local = String.fromEnvironment('CARPOOL_SITE_URL');
  return local.isEmpty ? TrWebsite.siteBase : local;
}

// -----------------------------------------------------------------------------
// Formatting
// -----------------------------------------------------------------------------

/// [amount] in [currency] (its region [regionId]'s format when it is that
/// region's currency; XAF whole numbers).
String trMoney(num amount, {String regionId = '', String currency = ''}) => reMoney(amount, regionId: regionId, currency: currency);

/// [amount] in a ticket's currency, kept left to right.
String trTicketMoney(num amount, TrBooking b) => ltr(trMoney(amount, regionId: b.regionId, currency: b.currency));

/// [amount] in a departure's currency, kept left to right.
String trDepartureMoney(num amount, TrDeparture d) => ltr(trMoney(amount, regionId: d.regionId, currency: d.currency));

/// A day as the app's language writes it ("Wed 23 Dec 2026").
String trDay(DateTime d) => reIso(DateFormat('EEE d MMM yyyy').format(d));

/// A day as a short date ("23 Dec 2026").
String trShortDay(DateTime d) => reIso(DateFormat('d MMM yyyy').format(d));

/// A departure's local day `date` ("2026-12-23") as [trDay] writes it; the
/// text as stored when it is not a date.
String trDayOf(String date) {
  final DateTime? d = TrRules.dayOf(date);
  return d == null ? reIso(date) : trDay(d);
}

/// A local time "07:00", kept left to right.
String trTime(String time) => time.isEmpty ? '' : ltr(time);

/// A departure's local day and time: "Wed 23 Dec 2026 · 07:00".
String trDayTime(String date, String time) => [if (date.isNotEmpty) trDayOf(date), if (time.isNotEmpty) trTime(time)].join(' · ');

/// The day of [when] as a short date ("23 Dec 2026") in the ticket [b]'s
/// country (its region's `countryCode`: Cameroon's time for a Cameroon
/// ticket whatever the phone's zone), the phone's own time when the region
/// or its country is not known.
String trTicketDay(DateTime when, TrBooking b) =>
    trShortDay(RegionLocalTime.wallClock(RegionService.regionById(b.regionId)?.countryCode, when));

/// "Valid until 23 Dec 2026" (the day of `validUntil` in the ticket's
/// country, [trTicketDay]); '' without one.
String trValidUntil(TrBooking b) => b.validUntil == null ? '' : 'tr_valid_until'.trParams({'date': trTicketDay(b.validUntil!, b)});

/// What a change of the ticket [b] moved it to: "Yaounde → Douala · Wed 23
/// Dec 2026 · 07:00" in the app's language, from the departure's own
/// local [date] and [time] ("2026-12-23", "07:00"; a change keeps the
/// route). The stored `toLabel` is the website's text in its own language:
/// only used when the departure cannot be read.
String trChangeTarget(TrBooking b, {required String date, required String time}) {
  // The arrow points to the destination: "→" does not mirror, so right to
  // left it is "←" (as TrRouteLine's icon flips).
  final String? lang = Get.locale?.languageCode;
  final String arrow = lang != null && Bidi.isRtlLanguage(lang) ? ' ← ' : ' → ';
  final String route = [b.from.city, b.to.city].where((s) => s.isNotEmpty).map(reIso).join(arrow);
  return [if (route.isNotEmpty) route, trDayTime(date, time)].where((s) => s.isNotEmpty).join(' · ');
}

/// "arrives 11:30", "arrives 02:15 (+1)", "arrives 06:00 (+2)" (the
/// departure's local time plus its duration, and the days after the
/// departure's day); '' when the time is not "HH:MM". Arabic writes the days
/// out: "(اليوم التالي)", "(بعد يومين)", "(بعد 3 أيام)", "(بعد 11 يومًا)".
String trArrival(String time, int durationMin) {
  final (String hhmm, bool _) = TrRules.arrival(time, durationMin);
  if (hhmm.isEmpty) return '';
  final int days = TrRules.arrivalDays(time, durationMin);
  final String key = switch (days) {
    0 => 'arrives @time',
    1 => 'arrives @time (+1)',
    2 => 'arrives @time (+2)',
    _ => CountWords.singular(days) ? 'tr_arrives_plus_days_one' : 'arrives @time (+@days)',
  };
  return key.trParams({'time': ltr(hhmm), 'days': '$days'});
}

/// A duration: "5 h 30" ('' for none).
String trDuration(int minutes) => TrRules.durationLabel(minutes);

/// "12 left", "1 left", or the full class's word. Travel's own keys: the
/// shared "@n left" (event tickets) is "Plus que @n" in French, "only @n
/// more", wrong for a departure whose 40 seats are all free.
String trSeatsLeft(int n) {
  final (String key, Map<String, String> _) = TrRules.seatsLeftLabel(n);
  if (key == 'tr_class_full') return key.tr;
  return n == 1 ? 'tr_seats_left_one'.tr : 'tr_seats_left'.trParams({'n': '$n'});
}

/// "1 passenger", "3 passengers".
String trPassengers(int n) {
  final (String key, Map<String, String> params) = TrRules.passengersLabel(n);
  return params.isEmpty ? key.tr : key.trParams(params);
}

/// "Seat 12".
String trSeat(int n) => 'Seat @n'.trParams({'n': '$n'});

/// A state in the app's language (spec 2.5).
String trStateLabel(TrState s) => TrRules.stateKey(s).tr;

/// A change of a ticket in the app's language (Cancelled, Rebooked,
/// Departure changed).
String trHistoryLabel(TrHistory h) => TrRules.historyKey(h.kind).tr;

/// A place as stored ("Yaounde, Mvan"), isolated for right-to-left text.
String trPlace(TrPlace p) => reIso(p.label);

/// A ticket's code kept on one line, left to right.
String trCode(String code) => ltrRef(code);

// -----------------------------------------------------------------------------
// Navigation, sign-in, errors
// -----------------------------------------------------------------------------

/// Opens the ticket [code] (a card's tap, a push, a notice).
Future<void> trOpenTicket(String code, {String? toast}) async {
  await Get.to(() => TravelTicketScreen(code: code, toast: toast), preventDuplicates: false);
}

/// Opens My bus tickets.
Future<void> trOpenMyTickets({SectionModel? section}) async {
  await Get.to(() => MyTravelTicketsScreen(section: section), preventDuplicates: false);
}

/// A guest is asked to log in (spec 4: Travel is for signed-in customers;
/// design T-D3).
Future<void> trAskToSignIn() async {
  final bool logIn = await DsDialog.confirm(title: "Please log in to book a bus ticket".tr, confirmLabel: "Log In".tr, cancelLabel: "Cancel".tr, icon: Icons.login_rounded);
  if (logIn) Get.offAll(const LoginScreen());
}

/// Tells the customer why an action stopped: a refusal's own sentence, the
/// offline message, or that the website could not be opened. Never the
/// error's text.
void trShowError(Object e) {
  debugPrint('travel: action stopped (${e.runtimeType})');
  if (e is TrException) {
    ShowToastDialog.showToast(e.key.tr);
  } else if (e is OfflineException) {
    TransactionGuard.show(e);
  } else {
    ShowToastDialog.showToast(TrRules.openFailedKey.tr);
  }
}

/// A guest's state (design T-D3): "Log in to book a bus ticket." with Log
/// In.
class TrGuestState extends StatelessWidget {
  final bool compact;

  const TrGuestState({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) => DsEmptyState(
        key: const Key('tr_guest'),
        icon: Icons.directions_bus_outlined,
        title: "Log in to book a bus ticket.".tr,
        actionLabel: "Log In".tr,
        actionIcon: Icons.login_rounded,
        onAction: () => Get.offAll(const LoginScreen()),
        compact: compact,
      );
}

// -----------------------------------------------------------------------------
// The state chip, the company, the route, the cards
// -----------------------------------------------------------------------------

/// A ticket's state (spec 2.5).
class TrStateChip extends StatelessWidget {
  final TrState state;

  const TrStateChip({super.key, required this.state});

  @override
  Widget build(BuildContext context) => DsStatusChip(label: trStateLabel(state), tone: TrRules.stateTone(state));
}

/// The company: its logo (https only) and name; nothing without a name
/// (design T-D4: the departure carries them, `tr_companies` is never read).
class TrCompanyLine extends StatelessWidget {
  final String name;
  final String logo;

  const TrCompanyLine({super.key, required this.name, this.logo = ''});

  @override
  Widget build(BuildContext context) {
    if (name.isEmpty) return const SizedBox.shrink();
    final c = context.dsColors;
    final t = context.dsText;
    return Row(children: [
      if (logo.isNotEmpty)
        DsImage(url: logo, width: 24, height: 24, radius: 6, errorIcon: Icons.directions_bus_outlined, semanticLabel: name)
      else
        Icon(Icons.directions_bus_outlined, size: 18, color: c.iconDefault),
      const DsGap(DsSpace.sm),
      Expanded(child: Text(reIso(name), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySm.copyWith(color: c.textSecondary))),
    ]);
  }
}

/// From → to: the cities, and their places when [places] (the arrow flips
/// in right-to-left languages). Wraps when it does not fit on one line.
class TrRouteLine extends StatelessWidget {
  final TrPlace from;
  final TrPlace to;
  final bool places;
  final TextStyle? style;

  const TrRouteLine({super.key, required this.from, required this.to, this.places = false, this.style});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final TextStyle s = style ?? context.dsText.titleSm;
    String text(TrPlace p) => places ? trPlace(p) : reIso(p.city);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: DsSpace.xs,
      runSpacing: DsSpace.xxs,
      children: [
        Text(text(from).isEmpty ? '-' : text(from), style: s),
        // Icons.arrow_forward points the reading way (it flips in Arabic).
        Icon(Icons.arrow_forward_rounded, size: (s.fontSize ?? 16) + 2, color: c.textMuted, semanticLabel: "Going to".tr),
        Text(text(to).isEmpty ? '-' : text(to), style: s),
      ],
    );
  }
}

/// A class of a departure: its name, price per passenger and seats left; a
/// full class greyed out ("Full").
class TrClassTile extends StatelessWidget {
  final TrDeparture departure;
  final TrClass travelClass;

  const TrClassTile({super.key, required this.departure, required this.travelClass});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final int left = departure.seatsLeft(travelClass.key);
    final bool full = left <= 0;
    final Color fg = full ? c.textDisabled : c.textPrimary;
    return Container(
      key: Key('tr_class:${departure.id}:${travelClass.key}'),
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm, vertical: DsSpace.xs),
      decoration: BoxDecoration(color: full ? c.surfaceAlt : c.brandSoft, borderRadius: DsRadius.brMd),
      child: Wrap(
        spacing: DsSpace.sm,
        runSpacing: DsSpace.xxs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(reIso(travelClass.name), style: t.labelSm.copyWith(color: fg)),
          if (travelClass.price != null) Text(trDepartureMoney(travelClass.price!, departure), style: DsTypography.label.copyWith(color: full ? c.textDisabled : c.brandStrong).tabular),
          Text(trSeatsLeft(left), style: t.caption.copyWith(color: full ? c.textDisabled : c.textSecondary)),
        ],
      ),
    );
  }
}

/// A departure in the search's results (spec 3.1; design T-D5): the time,
/// the arrival (+1 the next day), the company, from → to with the places,
/// the duration, each class with its price and seats left (a full one
/// greyed), and Choose.
class TrDepartureCard extends StatelessWidget {
  final TrDeparture departure;
  final VoidCallback? onChoose;

  const TrDepartureCard({super.key, required this.departure, this.onChoose});

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    final TrDeparture d = departure;
    final String arrives = trArrival(d.time, d.durationMin);
    final String duration = trDuration(d.durationMin);
    return DsCard.outlined(
      key: Key('tr_departure:${d.id}'),
      padding: const EdgeInsets.all(DsSpace.md),
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      onTap: onChoose,
      semanticLabel: [d.time, d.from.city, d.to.city].where((s) => s.isNotEmpty).join(' '),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(
          spacing: DsSpace.sm,
          runSpacing: DsSpace.xxs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(trTime(d.time), style: t.title.tabular),
            if (arrives.isNotEmpty) Text(arrives, style: t.bodySm),
            if (duration.isNotEmpty) DsBadge(label: duration, icon: Icons.schedule_rounded, small: true),
          ],
        ),
        if (d.companyName.isNotEmpty) ...[
          const DsGap(DsSpace.xs),
          TrCompanyLine(name: d.companyName, logo: d.companyLogo),
        ],
        const DsGap(DsSpace.xs),
        TrRouteLine(from: d.from, to: d.to, places: true, style: t.bodyStrong),
        if (d.classes.isNotEmpty) ...[
          const DsGap(DsSpace.sm),
          Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xs, children: [for (final TrClass k in d.classes) TrClassTile(departure: d, travelClass: k)]),
        ],
        if (onChoose != null) ...[
          const DsGap(DsSpace.sm),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: DsButton.primary(key: Key('tr_choose:${d.id}'), label: "Choose".tr, size: DsButtonSize.sm, trailingIcon: Icons.chevron_right_rounded, onPressed: d.hasSeats ? onChoose : null),
          ),
        ],
      ]),
    );
  }
}

/// A ticket in My bus tickets (spec 3.3; design T-D7): from → to, the day and
/// time, the company, the code, the state, the passengers and what was paid.
class TrTicketCard extends StatelessWidget {
  final TrBooking ticket;
  final VoidCallback? onTap;

  /// The time the state is shown at (tests give their own).
  final DateTime? now;

  const TrTicketCard({super.key, required this.ticket, this.onTap, this.now});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final TrBooking b = ticket;
    final TrState state = TrRules.displayState(b, now ?? TrService.clock());
    final String when = trDayTime(b.departureDate, b.departureTime);
    return DsCard.outlined(
      key: Key('tr_ticket:${b.code}'),
      padding: const EdgeInsets.all(DsSpace.md),
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      onTap: onTap ?? () => trOpenTicket(b.code),
      semanticLabel: b.code,
      // In the spec's order (3.3): from → to, the day and time, the company,
      // the code and the state, the passengers and what was paid.
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TrRouteLine(key: const Key('tr_ticket_card_route'), from: b.from, to: b.to),
        if (when.isNotEmpty) ...[
          const DsGap(DsSpace.xxs),
          Row(children: [
            Icon(Icons.event_outlined, size: 14, color: c.textMuted),
            const DsGap(DsSpace.xs),
            Expanded(child: Text(when, style: t.bodySm)),
          ]),
        ],
        if (b.companyName.isNotEmpty) ...[
          const DsGap(DsSpace.xxs),
          TrCompanyLine(name: b.companyName),
        ],
        const DsGap(DsSpace.xs),
        Wrap(
          key: const Key('tr_ticket_card_state'),
          spacing: DsSpace.sm,
          runSpacing: DsSpace.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(trCode(b.code), style: t.labelSm.copyWith(fontFamily: 'monospace', fontFamilyFallback: const ['Courier', 'RobotoMono'])),
            TrStateChip(state: state),
          ],
        ),
        const DsGap(DsSpace.xs),
        Wrap(
          spacing: DsSpace.md,
          runSpacing: DsSpace.xxs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(trPassengers(b.passengers.length), style: t.caption),
            if (b.paidTotal != null) Text(trTicketMoney(b.paidTotal!, b), style: DsTypography.label.copyWith(color: c.brandStrong).tabular),
          ],
        ),
      ]),
    );
  }
}

/// The ticket's QR code (spec 2.5: it holds exactly the code): black on
/// white with a quiet zone whatever the theme, error correction M, the code
/// under it in a selectable monospace line, and "Show this code at
/// boarding" only when the ticket can board ([boarding]: a Booked one; a
/// cancelled, missed, used, expired or refunded ticket boards nobody).
class TrQrBlock extends StatelessWidget {
  final String code;
  final bool boarding;
  static const double minSize = 160;
  static const double maxSize = 260;

  const TrQrBlock({super.key, required this.code, this.boarding = true});

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return LayoutBuilder(builder: (context, box) {
      final double room = box.maxWidth.isFinite ? box.maxWidth : maxSize;
      final double side = (room - 2 * DsSpace.sm - 2).clamp(minSize, maxSize).toDouble();
      return Column(children: [
        if (code.isNotEmpty)
          Center(
            child: Container(
              decoration: BoxDecoration(color: Colors.white, borderRadius: DsRadius.brLg, border: Border.all(color: const Color(0xFFE3E5E8))),
              padding: const EdgeInsets.all(DsSpace.sm),
              child: QrImageView(
                key: ValueKey('tr-qr:$code'),
                data: code,
                size: side,
                padding: const EdgeInsets.all(DsSpace.lg),
                backgroundColor: Colors.white,
                errorCorrectionLevel: QrErrorCorrectLevel.M,
                eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
                dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
                semanticsLabel: "Ticket QR code".tr,
              ),
            ),
          ),
        const DsGap(DsSpace.md),
        Text("Ticket code".tr, style: t.labelSm, textAlign: TextAlign.center),
        const DsGap(DsSpace.xxs),
        Directionality(
          textDirection: TextDirection.ltr,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SelectableText(
              code,
              key: const ValueKey('tr-ticket-code'),
              textAlign: TextAlign.center,
              style: t.display.copyWith(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: 3, fontFamily: 'monospace', fontFamilyFallback: const ['Courier', 'RobotoMono']),
            ),
          ),
        ),
        if (boarding) ...[
          const DsGap(DsSpace.xs),
          Text("Show this code at boarding".tr, key: const ValueKey('tr-boarding-hint'), style: t.caption, textAlign: TextAlign.center),
        ],
      ]);
    });
  }
}

// -----------------------------------------------------------------------------
// The website's pages (spec 3.5; design T-D1)
// -----------------------------------------------------------------------------

/// The in-app browser on a Travel page of the website: [status] is what the
/// app reads of the result in Firestore, [isFinal] closes it, [readNow] is
/// read when the customer leaves first. Cancel uses the words of a page that
/// is not a payment; Book and Change keep the payment's.
FinanceTopupScreen trBrowser({
  required String id,
  required String title,
  required Uri page,
  required String leaveMessage,
  required Stream<Map<String, dynamic>?> status,
  required Future<Map<String, dynamic>?> Function() readNow,
  required bool Function(Map<String, dynamic>? data) isFinal,
  Map<String, String>? headers,
  bool payment = false,
}) =>
    FinanceTopupScreen(
      topupId: id,
      title: title,
      barTitle: title,
      page: page,
      leaveMessage: leaveMessage,
      status: status,
      readNow: readNow,
      headers: headers,
      isFinal: isFinal,
      leaveTitle: payment ? null : "Leave this page?".tr,
      failedText: payment ? null : "Could not open this page.".tr,
      notFoundText: payment ? null : "This page is not available right now. Nothing was changed.".tr,
      serverErrorText: payment ? null : "The website did not answer. Please try again in a moment.".tr,
    );

/// Booking and paying on the departure [dep]'s page: closes once a ticket of
/// the customer's that was not in [before] exists (`{code, status}`).
FinanceTopupScreen trBookBrowser(TrDeparture dep, {required Set<String> before, Map<String, String>? headers}) => trBrowser(
      id: dep.id,
      title: "Book and pay".tr,
      page: TrWebsite.departurePage(dep.id, base: trSiteBase()),
      leaveMessage: "If you already paid, your ticket shows in My bus tickets, even if you leave.".tr,
      status: TrService.watchNewTicket(before),
      readNow: () => TrService.readNewTicket(before),
      isFinal: (d) => (d?['code'] ?? '').toString().isNotEmpty,
      headers: headers,
      payment: true,
    );

/// The ticket's data Cancel follows.
Map<String, dynamic>? trCancelData(TrBooking? b) => b == null ? null : {'status': b.status, 'validUntil': b.validUntil?.millisecondsSinceEpoch};

/// Cancelling [b] on its page: closes once it is no longer `booked`.
FinanceTopupScreen trCancelBrowser(TrBooking b, {Map<String, String>? headers}) => trBrowser(
      id: b.code,
      title: "Cancel the ticket".tr,
      page: TrWebsite.ticketPage(b.code, base: trSiteBase()),
      leaveMessage: "If you already cancelled the ticket, it shows as cancelled, even if you leave.".tr,
      status: TrService.watchTicket(b.code, confirmed: true).map(trCancelData),
      readNow: () async => trCancelData(await TrService.readTicket(b.code)),
      isFinal: (d) => d != null && d['status'] != TrBookingStatus.booked,
      headers: headers,
    );

/// Changing the departure of [b], or rebooking it ([rebook]), as the server
/// had it ([before], TrRules.changeData): closes once its departure changed,
/// `open` went `booked`, or its history grew. A payment page.
FinanceTopupScreen trChangeBrowser(TrBooking b, {required Map<String, dynamic> before, bool rebook = false, Map<String, String>? headers}) => trBrowser(
      id: b.code,
      title: rebook ? "Rebook".tr : "Change the departure".tr,
      page: TrWebsite.changePage(b.code, base: trSiteBase()),
      leaveMessage: "If you already changed the ticket, it shows the new departure, even if you leave.".tr,
      status: TrService.watchTicket(b.code, confirmed: true).map(TrRules.changeData),
      readNow: () async => TrRules.changeData(await TrService.readTicket(b.code)),
      isFinal: (d) => TrRules.changed(before, d),
      headers: headers,
      payment: true,
    );

/// The customer's ID token for the website (signed-in pages only): refused
/// when none can be read.
Future<Map<String, String>> _trHeaders() async {
  await TransactionGuard.requireOnline();
  final Map<String, String>? headers = await websiteAuthHeaders();
  if (headers == null) throw StateError('no_id_token');
  return headers;
}

/// A website page is being prepared ([_trOpen]).
bool _trPreparing = false;

/// Runs [prepare] (the checks and reads before a page opens) under the
/// loader, then opens the browser it returns: the browser's last data, or
/// null when it did not open (refused, a guest, offline, Get.to refusing a
/// second browser) or nothing was read.
Future<Map<String, dynamic>?> _trOpen(Future<FinanceTopupScreen> Function(String uid) prepare) async {
  final String uid = TrService.uid;
  if (uid.isEmpty) {
    await trAskToSignIn();
    return null;
  }
  // A second tap while a page is being prepared opens nothing: the first
  // one goes on. Once the browser is open, Get.to refuses a second one.
  if (_trPreparing) return null;
  final FinanceTopupScreen browser;
  _trPreparing = true;
  ShowToastDialog.showLoader("Please wait...".tr);
  try {
    browser = await prepare(uid);
  } catch (e) {
    ShowToastDialog.closeLoader();
    trShowError(e);
    return null;
  } finally {
    _trPreparing = false;
  }
  ShowToastDialog.closeLoader();
  try {
    return await openWebsitePage(browser);
  } catch (e) {
    // The website may have done it: the ticket shows the result. Never "try
    // again" (it could be done twice).
    debugPrint('travel: after the page (${e.runtimeType})');
    return null;
  }
}

/// Book and pay (spec 3.2; design T-D1) on [dep]'s website page: signed in,
/// the departure on sale with a class that has seats (read from the
/// server). Once the ticket exists, the departure's page is replaced by the
/// ticket's ([replace]; else it opens on top) with "Your ticket is booked.".
/// Returns `{code, status}` of the new ticket, else null (nothing happened:
/// the gateway's "the seats went, the amount is back in your wallet" is the
/// website's own message).
Future<Map<String, dynamic>?> openTrBook(TrDeparture dep, {bool replace = true}) async {
  final Map<String, dynamic>? result = await _trOpen((uid) async {
    final TrDeparture? fresh = await TrService.readDeparture(dep.id);
    final DateTime now = TrService.clock();
    if (fresh == null) throw const TrException(TrRules.departureMissingKey);
    if (!TrRules.onSale(fresh, now)) throw const TrException(TrRules.notOnSaleKey);
    if (!fresh.hasSeats) throw const TrException(TrRules.fullKey);
    // Before the page opens: a ticket already there never closes it.
    final Set<String> before = await TrService.myTicketCodes();
    return trBookBrowser(fresh, before: before, headers: await _trHeaders());
  });
  final String code = (result?['code'] ?? '').toString().trim();
  if (code.isEmpty) return null;
  final String toast = "Your ticket is booked. Show its QR code at boarding.".tr;
  if (replace) {
    // Not awaited: the caller gets the new ticket at once.
    Get.off(() => TravelTicketScreen(code: code, toast: toast), preventDuplicates: false);
  } else {
    trOpenTicket(code, toast: toast);
  }
  return result;
}

/// Cancel the ticket (spec 3.4; design T-D1): asks first ([ask]: "It is not
/// refunded…"), then the customer's own ticket, booked, its departure to
/// come, valid (read from the server). The page closes once it is no longer
/// booked; returns its data when it was cancelled (`open`), else null; shows
/// "Your ticket is cancelled. You can rebook it until …".
Future<Map<String, dynamic>?> openTrCancel(TrBooking b, {bool ask = true}) async {
  if (ask && TrService.uid.isNotEmpty) {
    final bool ok = await DsDialog.confirm(
      title: "Cancel this ticket?".tr,
      message: "It is not refunded: you can rebook it (with the company's fee) until the end of its validity.".tr,
      confirmLabel: "Cancel the ticket".tr,
      cancelLabel: "Keep the ticket".tr,
      icon: Icons.event_busy_outlined,
      destructive: true,
    );
    if (!ok) return null;
  }
  final Map<String, dynamic>? result = await _trOpen((uid) async {
    final TrBooking? fresh = await TrService.readTicket(b.code);
    if (fresh == null) throw const TrException(TrRules.ticketMissingKey);
    if (!TrRules.canCancel(fresh, TrService.clock())) throw const TrException(TrRules.cannotCancelKey);
    return trCancelBrowser(fresh, headers: await _trHeaders());
  });
  // Only `open` is a cancel: the company cancelling the departure meanwhile
  // (`refunded`) or a boarding is no "you can rebook it" (the ticket page
  // shows its state).
  if (result == null || result['status'] != TrBookingStatus.open) return null;
  final Object? until = result['validUntil'];
  ShowToastDialog.showToast(until is int
      ? 'Your ticket is cancelled. You can rebook it until @date.'.trParams({'date': trTicketDay(DateTime.fromMillisecondsSinceEpoch(until), b)})
      : "Your ticket is cancelled. You can rebook it until the end of its validity.".tr);
  return result;
}

/// Change the departure (a booked ticket, departure to come) or Rebook (a
/// cancelled or missed one), while valid (spec 3.4, 2.6; design T-D1), as
/// the server has the ticket. Returns its new data once changed, else null;
/// shows "Your ticket was changed: …".
Future<Map<String, dynamic>?> openTrChange(TrBooking b) async {
  Map<String, dynamic> before = const {};
  final Map<String, dynamic>? result = await _trOpen((uid) async {
    final TrBooking? fresh = await TrService.readTicket(b.code);
    final DateTime now = TrService.clock();
    if (fresh == null) throw const TrException(TrRules.ticketMissingKey);
    final bool change = TrRules.canChange(fresh, now);
    final bool rebook = TrRules.canRebook(fresh, now);
    if (!change && !rebook) {
      throw TrException(fresh.status == TrBookingStatus.booked && TrRules.departureToCome(fresh, now) ? TrRules.cannotChangeKey : TrRules.cannotRebookKey);
    }
    before = TrRules.changeData(fresh)!;
    return trChangeBrowser(fresh, before: before, rebook: rebook, headers: await _trHeaders());
  });
  if (!TrRules.changed(before, result)) return null;
  ShowToastDialog.showToast("Your ticket was changed: your passengers have new seat numbers.".tr);
  return result;
}
