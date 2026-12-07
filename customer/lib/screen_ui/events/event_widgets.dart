import 'package:customer/constant/constant.dart';
import 'package:customer/models/banner_model.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/event_model.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/events/event_details_screen.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/event_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

// Spideli F5 (APP-SPEC-F5-EVENT-TICKETS section 3): the pieces the Events
// home and the event page share: prices in the event's currency, the status
// pill, the event card, the section's banners, and the sign-in a guest is
// asked for before buying.

/// [amount] in [event]'s currency: its region's currency as the app shows it
/// ("5000 FCFA") when it is the event's, else the number and the event's
/// code ("5,000 XAF").
String eventMoney(num amount, EventModel event) {
  final CurrencyModel? region = RegionService.currencyForRegion(event.regionId);
  if (region != null && (event.currency.isEmpty || region.code.toUpperCase() == event.currency)) return Constant.amountShow(amount: amount.toString(), currency: region);
  if (event.currency.isEmpty && RegionService.globalCurrency != null) return Constant.amountShow(amount: amount.toString(), currency: RegionService.globalCurrency);
  return '${NumberFormat.decimalPattern().format(amount)} ${event.currency}'.trim();
}

/// "From 5000 FCFA", or '' when nothing is on sale.
String eventFromPrice(EventModel event) {
  final num? from = EventRules.fromPrice(event);
  return from == null ? '' : 'From @price'.trParams({'price': eventMoney(from, event)});
}

/// The tone of a status pill.
DsTone eventStatusTone(EventStatus status) => switch (status) {
      EventStatus.available => DsTone.success,
      EventStatus.almostSoldOut || EventStatus.postponed => DsTone.warning,
      EventStatus.soldOut || EventStatus.canceled => DsTone.danger,
      EventStatus.ended => DsTone.neutral,
    };

/// The status the customer sees (EventRules.status), as a pill.
class EventStatusPill extends StatelessWidget {
  final EventStatus status;
  final bool small;

  const EventStatusPill({super.key, required this.status, this.small = true});

  @override
  Widget build(BuildContext context) => DsBadge(label: status.label.tr, tone: eventStatusTone(status), small: small);
}

/// A guest sees every event but signs in to buy (decision of 1 Dec 2026):
/// Log In opens the sign-in, as #114's Subscribe does for a guest.
Future<void> askToSignInToBuyTickets() async {
  final bool logIn = await DsDialog.confirm(title: "Please log in to buy tickets".tr, confirmLabel: "Log In".tr, cancelLabel: "Cancel".tr, icon: Icons.login_rounded);
  if (logIn) Get.offAll(const LoginScreen());
}

/// Opens [url] (a PDF, the organizer's site, the maps app) outside the app.
Future<void> openEventLink(String url) async {
  final Uri? uri = Uri.tryParse(url.trim());
  bool opened = false;
  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http' || uri.scheme == 'geo' || uri.scheme == 'mailto' || uri.scheme == 'tel')) {
    opened = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((Object _) => false);
  }
  if (!opened) ShowToastDialog.showToast("Could not launch".tr);
}

/// The maps link of a venue at [latitude], [longitude] (any maps app).
String eventMapsLink(double latitude, double longitude) => 'https://www.google.com/maps/search/?api=1&query=$latitude,$longitude';

/// An event card: image, title, date (the event's time zone), venue, "from"
/// price and status. [wide]: the featured rail's tall card; else a row.
class EventCard extends StatelessWidget {
  final EventModel event;
  final DateTime now;
  final bool wide;
  final VoidCallback? onTap;

  const EventCard({super.key, required this.event, required this.now, this.wide = false, this.onTap});

  void _open() {
    if (onTap != null) {
      onTap!();
    } else {
      Get.to(() => EventDetailsScreen(eventId: event.id, initial: event), preventDuplicates: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final EventStatus status = EventRules.status(event, now: now);
    final String date = EventTime.dateTime(event.startAt, event.timezone);
    final String from = eventFromPrice(event);
    final List<Widget> lines = [
      Text(event.title.isEmpty ? '-' : event.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
      if (date.isNotEmpty) ...[
        const DsGap(DsSpace.xxs),
        _line(context, Icons.event_rounded, date),
      ],
      if (event.venueName.isNotEmpty) ...[
        const DsGap(DsSpace.xxs),
        _line(context, Icons.place_outlined, event.venueName),
      ],
      const DsGap(DsSpace.xs),
      Wrap(
        spacing: DsSpace.sm,
        runSpacing: DsSpace.xxs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (from.isNotEmpty) Text(from, style: DsTypography.label.copyWith(color: c.brandStrong).tabular),
          EventStatusPill(status: status),
        ],
      ),
    ];
    if (wide) {
      return DsCard.outlined(
        padding: EdgeInsets.zero,
        onTap: _open,
        semanticLabel: event.title,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(aspectRatio: 16 / 9, child: DsImage(url: event.image, radius: 0, errorIcon: Icons.confirmation_number_outlined)),
            Padding(padding: const EdgeInsets.all(DsSpace.md), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: lines)),
          ],
        ),
      );
    }
    return DsCard.outlined(
      padding: const EdgeInsets.all(DsSpace.sm),
      margin: const EdgeInsets.only(bottom: DsSpace.sm),
      onTap: _open,
      semanticLabel: event.title,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DsImage(url: event.image, width: 96, height: 96, radius: DsRadius.md, errorIcon: Icons.confirmation_number_outlined),
          const DsGap(DsSpace.md),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: lines)),
        ],
      ),
    );
  }

  static Widget _line(BuildContext context, IconData icon, String text) {
    final c = context.dsColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 14, color: c.textMuted)),
        const DsGap(DsSpace.xs),
        Expanded(child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: context.dsText.bodySm.copyWith(color: c.textSecondary))),
      ],
    );
  }
}

/// What a tap on a section banner opens (spec 2.4): `redirect_type: "event"`
/// opens that event; an outside link opens by itself; "" links nowhere.
Future<void> openEventBanner(BannerModel banner) async {
  final String id = (banner.redirect_id ?? '').trim();
  final String type = (banner.redirect_type ?? '').trim();
  if (id.isEmpty) return;
  if (type == 'event') {
    await Get.to(() => EventDetailsScreen(eventId: id), preventDuplicates: false);
  } else if (type == 'external_link') {
    await openEventLink(id);
  }
}

/// The section's banners at one position, as a swipeable rail (as the other
/// sections' homes show theirs).
class EventBannerRail extends StatelessWidget {
  final List<BannerModel> banners;
  final double height;

  const EventBannerRail({super.key, required this.banners, this.height = 160});

  @override
  Widget build(BuildContext context) {
    if (banners.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, box) {
      final double width = banners.length == 1 ? box.maxWidth : box.maxWidth * 0.86;
      return SizedBox(
        height: height,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: banners.length,
          separatorBuilder: (context, index) => const DsGap(DsSpace.md),
          itemBuilder: (context, index) {
            final BannerModel b = banners[index];
            return SizedBox(
              width: width,
              child: DsPressable(
                onTap: () => openEventBanner(b),
                child: DsImage(url: b.photo ?? '', radius: DsRadius.lg, fit: BoxFit.cover, semanticLabel: b.title),
              ),
            );
          },
        ),
      );
    });
  }
}
