import 'package:customer/constant/constant.dart';
import 'package:customer/models/banner_model.dart';
import 'package:customer/models/currency_model.dart';
import 'package:customer/models/real_estate_model.dart';
import 'package:customer/models/wallet_transaction_model.dart';
import 'package:customer/screen_ui/auth_screens/login_screen.dart';
import 'package:customer/screen_ui/real_estate/property_details_screen.dart';
import 'package:customer/service/real_estate_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/address_format.dart';
import 'package:customer/utils/real_estate_rules.dart';
import 'package:customer/utils/region_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 4): the pieces
// the Real Estate home, the property page and My property requests share:
// prices in the region's currency, the labels of purposes, kinds and
// statuses, the property card, who lists a property, the section's banners
// and the sign-in a guest is asked for before a request.

/// [amount] in the currency [currency] of [regionId]: the region's currency
/// as the app shows it ("₹25,000") when it is that one, else the number and
/// the code ("25,000 XAF").
String reMoney(num amount, {required String regionId, required String currency}) {
  final CurrencyModel? region = RegionService.currencyForRegion(regionId);
  if (region != null && (currency.isEmpty || region.code.toUpperCase() == currency.toUpperCase())) return Constant.amountShow(amount: amount.toString(), currency: region);
  if (currency.isEmpty && RegionService.globalCurrency != null) return Constant.amountShow(amount: amount.toString(), currency: RegionService.globalCurrency);
  // Whole numbers for XAF, XOF, GNF and RWF, 2 decimals otherwise (spec 2, RE3 2.1).
  final NumberFormat number = NumberFormat.decimalPattern();
  if (currency.isNotEmpty) {
    number
      ..minimumFractionDigits = ReMoney.decimals(currency)
      ..maximumFractionDigits = ReMoney.decimals(currency);
  }
  return '${number.format(amount)} $currency'.trim();
}

/// [amount] in [p]'s currency.
String rePropertyMoney(num amount, ReProperty p) => reMoney(amount, regionId: p.regionId, currency: p.currency);

/// The rent line ("₹25,000 / month"), or '' when [p] is not for rent.
String reRentLine(ReProperty p) {
  final ReRent? rent = p.rent;
  if (!p.forRent || rent == null || rent.amount <= 0) return '';
  return '@amount / month'.trParams({'amount': rePropertyMoney(rent.amount, p)});
}

/// The sale line (the price, or "Price on request"), or '' when [p] is not
/// for sale.
String reSaleLine(ReProperty p) {
  final ReSale? sale = p.sale;
  if (!p.forSale || sale == null) return '';
  if (sale.onRequest || sale.price == null) return "Price on request".tr;
  return rePropertyMoney(sale.price!, p);
}

/// The purpose as shown ("For rent").
String rePurposeLabel(String purpose) => switch (purpose) {
      RePurpose.rent => "For rent".tr,
      RePurpose.sale => "For sale".tr,
      RePurpose.both => "For rent or sale".tr,
      _ => '',
    };

/// A request's kind as shown ("Visit request").
String reKindLabel(String kind) => switch (kind) {
      ReRequestKind.visit => "Visit request".tr,
      ReRequestKind.rent => "Rental request".tr,
      ReRequestKind.buy => "Purchase request".tr,
      ReRequestKind.estimate => "re_kind_estimate".tr,
      _ => kind,
    };

/// A request's status as the client sees it.
String reRequestStatusLabel(String status) => switch (status) {
      ReRequestStatus.newRequest => "Waiting for an answer".tr,
      ReRequestStatus.inProgress => "In progress".tr,
      ReRequestStatus.visitPlanned => "Visit planned".tr,
      ReRequestStatus.done => "re_request_done".tr,
      ReRequestStatus.refused => "Refused".tr,
      ReRequestStatus.cancelled => "re_request_cancelled".tr,
      ReRequestStatus.expired => "No answer in time (refunded)".tr,
      _ => status,
    };

DsTone reRequestStatusTone(String status) => switch (status) {
      ReRequestStatus.newRequest => DsTone.info,
      ReRequestStatus.inProgress => DsTone.brand,
      ReRequestStatus.visitPlanned => DsTone.success,
      ReRequestStatus.done => DsTone.success,
      ReRequestStatus.refused => DsTone.danger,
      ReRequestStatus.expired => DsTone.warning,
      _ => DsTone.neutral,
    };

/// Where an estimate's money is (RE3 3.1), '' when the server wrote nothing.
String reEstimateMoneyLabel(String paymentStatus) => switch (paymentStatus) {
      ReEstimatePayment.paid => "Held by Spideli until the answer".tr,
      ReEstimatePayment.refunded => "Refunded to your wallet".tr,
      ReEstimatePayment.settled => "Paid to the agency".tr,
      _ => '',
    };

/// The start of the Storage emulator's links in a local test build
/// (USE_FIREBASE_EMULATOR, see main.dart), so that its estimate photos show
/// there too; null in every other build (RE3b: Firebase Storage links only).
String? get reTestStorageLinkStart {
  if (!const bool.fromEnvironment('USE_FIREBASE_EMULATOR')) return null;
  const String host = String.fromEnvironment('FIREBASE_EMULATOR_HOST', defaultValue: '10.0.2.2');
  return 'http://$host:9199/';
}

/// The wallet lines of a paid estimate (RE3 2.3), `order_id` the request's
/// id (`rer_...`): the client's payment (`{id}_c`, "Real Estate estimate"),
/// its refund (`{id}_r`, "Real Estate estimate refund (...)") and the
/// agency's share (`{id}_a`, "Real Estate estimate payment", to the agency's
/// owner).
abstract final class ReWalletLine {
  static const String paymentKey = 'Real Estate estimate';
  static const String refundKey = 'Real Estate estimate refunded';
  static const String earningKey = 'Real Estate estimate payment';

  static bool isEstimate(WalletTransactionModel line) =>
      (line.orderId ?? '').trim().startsWith('rer_') || (line.note ?? '').trim().toLowerCase().startsWith('real estate estimate');

  /// The agency's share, not the client's money.
  static bool isAgencyShare(WalletTransactionModel line) =>
      (line.transactionUser ?? '').trim().toLowerCase() == 'agency' || (line.id ?? '').trim().endsWith('_a') || (line.note ?? '').trim().toLowerCase() == 'real estate estimate payment';

  /// The language key of the line's title (the notes are the website's
  /// English), null for any other line.
  static String? titleKey(WalletTransactionModel line) {
    if (!isEstimate(line)) return null;
    if (isAgencyShare(line)) return earningKey;
    return line.isTopup == true ? refundKey : paymentKey;
  }

  /// A tap opens My property requests (the client's lines).
  static bool opensRequests(WalletTransactionModel line) => isEstimate(line) && !isAgencyShare(line);
}


/// The district and city ("Bandra, Mumbai").
String rePlaceLine(ReProperty p) => formatAddressLine([p.district, p.city]);

/// The address with the app's address rule (each part once, in order).
String reAddressLine(ReProperty p) => formatAddressLine([...p.address.parts, p.city]);

/// A date as "9 Dec 2026" (English, as the app's other dates).
String reDay(DateTime d) => DateFormat('d MMM yyyy').format(d);

/// A date and time as "9 Dec 2026, 15:30".
String reDayTime(DateTime d) => DateFormat('d MMM yyyy, HH:mm').format(d);

/// [text] from the data (a title, what someone wrote, a date written in
/// English) in its own bidirectional isolate when the app reads right to
/// left, so it keeps its own order inside an Arabic line: a French note's
/// full stop stays at its end (".Water drips…" on the AVD, 11 Dec 2026) and
/// "10 Dec 2026" does not become "Dec 2026 10". Each line on its own (a line
/// break ends an isolate). Unchanged in French and English. As the carpool
/// screens' cpIsolate (Customer app).
String reIso(String text) {
  final String? lang = Get.locale?.languageCode;
  if (text.isEmpty || lang == null || !Bidi.isRtlLanguage(lang)) return text;
  return text.split('\n').map((l) => l.isEmpty ? l : '\u2068$l\u2069').join('\n');
}

/// A preferred slot as shown ("12 Dec 2026, 10:00", or the day alone).
String reSlotLabel(ReSlot s) {
  final DateTime? at = s.at;
  if (at == null) return [s.date, s.time].where((x) => x.isNotEmpty).join(' ');
  return s.time.isEmpty ? reDay(at) : reDayTime(at);
}

/// A guest sees the properties but signs in to send a request (spec 4.3).
Future<void> askToSignInForRequest() async {
  final bool logIn = await DsDialog.confirm(title: "Please log in to send a request".tr, confirmLabel: "Log In".tr, cancelLabel: "Cancel".tr, icon: Icons.login_rounded);
  if (logIn) Get.offAll(const LoginScreen());
}

/// Opens [url] (the video, the maps app, a banner's link) outside the app.
Future<void> openReLink(String url) async {
  final Uri? uri = Uri.tryParse(url.trim());
  bool opened = false;
  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http' || uri.scheme == 'geo')) {
    opened = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((Object _) => false);
  }
  if (!opened) ShowToastDialog.showToast("Could not launch".tr);
}

/// The maps link of [location] (any maps app).
String reMapsLink(ReLocation location) => 'https://www.google.com/maps/search/?api=1&query=${location.latitude},${location.longitude}';

/// What a tap on a section banner opens: `redirect_type: "property"` opens
/// that property; an outside link opens by itself; "" links nowhere.
Future<void> openReBanner(BannerModel banner) async {
  final String id = (banner.redirect_id ?? '').trim();
  final String type = (banner.redirect_type ?? '').trim();
  if (id.isEmpty) return;
  if (type == 'property') {
    await Get.to(() => PropertyDetailsScreen(propertyId: id), preventDuplicates: false);
  } else if (type == 'external_link') {
    await openReLink(id);
  }
}

/// The section's banners at one position, as a swipeable rail.
class ReBannerRail extends StatelessWidget {
  final List<BannerModel> banners;
  final double height;

  const ReBannerRail({super.key, required this.banners, this.height = 160});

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
                onTap: () => openReBanner(b),
                child: DsImage(url: b.photo ?? '', radius: DsRadius.lg, fit: BoxFit.cover, semanticLabel: b.title),
              ),
            );
          },
        ),
      );
    });
  }
}

/// A property in a list (spec 4.1): cover photo, title, type, district and
/// city, price(s) and the Featured mark.
class PropertyCard extends StatelessWidget {
  final ReProperty property;

  /// The type's name in the app's language ('' when unknown).
  final String typeName;

  /// The purpose searched: its price first.
  final String? purpose;
  final VoidCallback? onTap;

  const PropertyCard({super.key, required this.property, this.typeName = '', this.purpose, this.onTap});

  void _open() {
    if (onTap != null) {
      onTap!();
    } else {
      Get.to(() => PropertyDetailsScreen(propertyId: property.id, initial: property), preventDuplicates: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReProperty p = property;
    final String rent = reRentLine(p);
    final String sale = reSaleLine(p);
    final List<String> prices = purpose == RePurpose.sale ? [sale, rent] : [rent, sale];
    final String place = rePlaceLine(p);
    return DsCard.outlined(
      padding: EdgeInsets.zero,
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      onTap: _open,
      semanticLabel: p.title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              AspectRatio(aspectRatio: 16 / 9, child: DsImage(url: p.cover, radius: 0, errorIcon: Icons.home_work_outlined)),
              if (p.featured)
                PositionedDirectional(
                  top: DsSpace.sm,
                  start: DsSpace.sm,
                  child: DsBadge(label: "Featured".tr, tone: DsTone.warning, style: DsBadgeStyle.solid, icon: Icons.star_rounded, small: true),
                ),
              if (p.photos.length > 1)
                PositionedDirectional(
                  bottom: DsSpace.sm,
                  end: DsSpace.sm,
                  child: DsBadge(label: '${p.photos.length}', tone: DsTone.neutral, style: DsBadgeStyle.solid, icon: Icons.photo_library_outlined, small: true),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.all(DsSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xxs, children: [
                  if (typeName.isNotEmpty) DsBadge(label: typeName, tone: DsTone.brand, small: true),
                  DsBadge(label: rePurposeLabel(p.purpose), tone: DsTone.neutral, small: true),
                ]),
                const DsGap(DsSpace.xs),
                Text(p.title.isEmpty ? '-' : reIso(p.title), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
                if (place.isNotEmpty) ...[
                  const DsGap(DsSpace.xxs),
                  Row(children: [
                    Icon(Icons.place_outlined, size: 14, color: c.textMuted),
                    const DsGap(DsSpace.xs),
                    Expanded(child: Text(place, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySm.copyWith(color: c.textSecondary))),
                  ]),
                ],
                const DsGap(DsSpace.xs),
                for (final String line in prices.where((x) => x.isNotEmpty)) Text(line, style: DsTypography.label.copyWith(color: c.brandStrong).tabular),
                if (_facts(p).isNotEmpty) ...[
                  const DsGap(DsSpace.xs),
                  Text(_facts(p), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.caption.copyWith(color: c.textMuted)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// "3 bedrooms · 120 m²".
  static String _facts(ReProperty p) => [
        if (p.features.bedrooms != null) '@count bedrooms'.trParams({'count': '${p.features.bedrooms}'}),
        if (p.features.area != null) reIso('${reArea(p.features.area!)} m²'),
      ].join(' · ');
}

/// An area in m² (no needless decimals).
String reArea(num value) => value == value.roundToDouble() ? value.round().toString() : value.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');

/// Who lists a property (spec 3): an agency with its logo, name, city and the
/// verified badge, or an owner by their first name only.
class ReListerCard extends StatelessWidget {
  final ReProperty property;
  final ReAgency? agency;
  final ReOwnerPublic? owner;

  const ReListerCard({super.key, required this.property, this.agency, this.owner});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final bool byAgency = property.managedByAgency && agency != null;
    final String name = byAgency ? agency!.name : ((owner?.firstName ?? '').isNotEmpty ? owner!.firstName : "Owner".tr);
    final bool verified = byAgency ? agency!.isDocumentVerify : (owner?.verified ?? false);
    final String subtitle = byAgency ? [("Real estate agency".tr), agency!.city].where((x) => x.isNotEmpty).join(' · ') : "Property owner".tr;
    return DsCard.outlined(
      padding: const EdgeInsets.all(DsSpace.md),
      child: Row(
        children: [
          DsAvatar(imageUrl: byAgency ? agency!.logo : '', name: name, size: 48),
          const DsGap(DsSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("Listed by".tr, style: t.caption.copyWith(color: c.textMuted)),
                Row(children: [
                  Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSm)),
                  if (verified) ...[
                    const DsGap(DsSpace.xs),
                    Icon(Icons.verified_rounded, size: 18, color: c.success, semanticLabel: "Verified".tr),
                  ],
                ]),
                Text(subtitle, style: t.bodySm.copyWith(color: c.textSecondary)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A request's status as a pill.
class ReRequestStatusPill extends StatelessWidget {
  final String status;

  const ReRequestStatusPill({super.key, required this.status});

  @override
  Widget build(BuildContext context) => DsBadge(label: reRequestStatusLabel(status), tone: reRequestStatusTone(status), small: true);
}

/// The message of a rule that stops a request.
String reRequestProblemText(ReRequestProblem problem) => problem.message.tr;
