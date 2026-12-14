import 'package:driver/constant/constant.dart';
import 'package:driver/models/currency_model.dart';
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/address_format.dart';
import 'package:driver/utils/real_estate_rules.dart';
import 'package:driver/utils/region_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 5): the pieces
// the owner mode's screens share: amounts in the region's currency, the
// labels of statuses, purposes and kinds, dates, and the property card.

/// [amount] in [currency] of [regionId]: the region's currency as the app
/// shows it when it is that one, else the number and the code.
String reOwnerMoney(num amount, {required String regionId, required String currency}) {
  final CurrencyModel? region = RegionService.currencyForRegion(regionId);
  if (region != null && (currency.isEmpty || (region.code ?? '').toUpperCase() == currency.toUpperCase())) {
    return Constant.amountShow(amount: amount.toString(), currency: region);
  }
  // Whole numbers for XAF, XOF, GNF and RWF, 2 decimals otherwise (spec 2).
  final NumberFormat number = NumberFormat.decimalPattern();
  if (currency.isNotEmpty) {
    number
      ..minimumFractionDigits = ReMoney.decimals(currency)
      ..maximumFractionDigits = ReMoney.decimals(currency);
  }
  return '${number.format(amount)} $currency'.trim();
}

/// A property's status as the owner reads it (spec 2.7).
String rePropertyStatusLabel(String status) => switch (status) {
      ReStatus.draft => "Draft".tr,
      ReStatus.pending => "Waiting for review".tr,
      ReStatus.published => "Published".tr,
      ReStatus.refused => "Refused".tr,
      ReStatus.rented => "Rented".tr,
      ReStatus.sold => "Sold".tr,
      ReStatus.archived => "Archived".tr,
      _ => status,
    };

DsTone rePropertyStatusTone(String status) => switch (status) {
      ReStatus.draft => DsTone.neutral,
      ReStatus.pending => DsTone.info,
      ReStatus.published => DsTone.success,
      ReStatus.refused => DsTone.danger,
      _ => DsTone.warning,
    };

String reOwnerPurposeLabel(String purpose) => switch (purpose) {
      RePurpose.rent => "For rent".tr,
      RePurpose.sale => "For sale".tr,
      RePurpose.both => "For rent or sale".tr,
      _ => '',
    };

String reOwnerKindLabel(String kind) => switch (kind) {
      ReRequestKind.visit => "Visit request".tr,
      ReRequestKind.rent => "Rental request".tr,
      ReRequestKind.buy => "Purchase request".tr,
      _ => kind,
    };

/// A request's status as the one answering reads it.
String reOwnerRequestStatusLabel(String status) => switch (status) {
      ReRequestStatus.newRequest => "re_status_new".tr,
      ReRequestStatus.inProgress => "In progress".tr,
      ReRequestStatus.visitPlanned => "Visit planned".tr,
      ReRequestStatus.done => "Done".tr,
      // A request ("demande") is feminine in French: not the property's "Refused".
      ReRequestStatus.refused => "re_request_refused".tr,
      ReRequestStatus.cancelled => "Cancelled by the client".tr,
      _ => status,
    };

DsTone reOwnerRequestStatusTone(String status) => switch (status) {
      ReRequestStatus.newRequest => DsTone.warning,
      ReRequestStatus.inProgress => DsTone.info,
      ReRequestStatus.visitPlanned => DsTone.success,
      ReRequestStatus.done => DsTone.success,
      ReRequestStatus.refused => DsTone.danger,
      _ => DsTone.neutral,
    };

/// "9 Dec 2026" (in its own isolate in Arabic: [reIso]).
String reOwnerDay(DateTime d) => reIso(DateFormat('d MMM yyyy').format(d));

/// "9 Dec 2026, 15:30" (in its own isolate in Arabic: [reIso]).
String reOwnerDayTime(DateTime d) => reIso(DateFormat('d MMM yyyy, HH:mm').format(d));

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

/// A preferred slot as shown.
String reOwnerSlot(ReSlot s) {
  final DateTime? at = s.at;
  if (at == null) return [s.date, s.time].where((x) => x.isNotEmpty).join(' ');
  return s.time.isEmpty ? reOwnerDay(at) : reOwnerDayTime(at);
}

/// The district and city.
String reOwnerPlace(ReProperty p) => AddressFormat.join([p.district, p.city]);

/// The rent line, or ''.
String reOwnerRentLine(ReProperty p) {
  final ReRent? rent = p.rent;
  if (!p.forRent || rent == null || rent.amount <= 0) return '';
  return '@amount / month'.trParams({'amount': reOwnerMoney(rent.amount, regionId: p.regionId, currency: p.currency)});
}

/// The sale line, or ''.
String reOwnerSaleLine(ReProperty p) {
  final ReSale? sale = p.sale;
  if (!p.forSale || sale == null) return '';
  if (sale.onRequest || sale.price == null) return "Price on request".tr;
  return reOwnerMoney(sale.price!, regionId: p.regionId, currency: p.currency);
}

/// A property in the owner's list (spec 5.4): cover, title, place, price,
/// its status, the refusal reason and the agency mark.
class ReOwnerPropertyCard extends StatelessWidget {
  final ReProperty property;
  final String typeName;
  final VoidCallback onTap;

  /// Who manages it for the owner and until when (RE4 3.2), or ''.
  final String managedLine;

  const ReOwnerPropertyCard({super.key, required this.property, this.typeName = '', required this.onTap, this.managedLine = ''});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReProperty p = property;
    final String price = [reOwnerRentLine(p), reOwnerSaleLine(p)].where((x) => x.isNotEmpty).join(' · ');
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: onTap,
      semanticLabel: p.title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            DsImage(url: p.cover, width: 76, height: 76, radius: DsRadius.md, errorIcon: Icons.home_work_outlined),
            const DsGap(DsSpace.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: DsSpace.xs, runSpacing: DsSpace.xxs, children: [
                  DsBadge(label: rePropertyStatusLabel(p.status), tone: rePropertyStatusTone(p.status), small: true),
                  if (p.managedByAgency) DsBadge(label: "Managed by an agency".tr, tone: DsTone.brand, icon: Icons.lock_outline_rounded, small: true),
                  if (p.featured) DsBadge(label: "Featured".tr, tone: DsTone.warning, icon: Icons.star_rounded, small: true),
                ]),
                const DsGap(DsSpace.xxs),
                Text(p.title.isEmpty ? "Untitled property".tr : reIso(p.title), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
                if (typeName.isNotEmpty || reOwnerPlace(p).isNotEmpty)
                  Text([typeName, reOwnerPlace(p)].where((x) => x.isNotEmpty).join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySm.copyWith(color: c.textSecondary)),
                if (price.isNotEmpty) Text(price, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySm.copyWith(color: c.brandStrong, fontWeight: FontWeight.w600).tabular),
                if (managedLine.isNotEmpty) Text(managedLine, key: Key('re_owner_managed_${p.id}'), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.caption.copyWith(color: c.textSecondary)),
              ]),
            ),
          ]),
          if (p.status == ReStatus.refused && p.refusedReason.isNotEmpty) ...[
            const DsGap(DsSpace.sm),
            DsInlineAlert(tone: DsTone.danger, title: "Refused by the admin".tr, message: p.refusedReason),
          ],
        ],
      ),
    );
  }
}
