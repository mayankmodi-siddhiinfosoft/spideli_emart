import 'dart:io';

import 'package:driver/app/real_estate_owner/re_owner_records_widgets.dart';
import 'package:driver/app/real_estate_owner/re_owner_widgets.dart';
import 'package:driver/constant/constant.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/lang/app_en.dart';
import 'package:driver/models/real_estate_records.dart';
import 'package:driver/services/real_estate_owner_records_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/order_history_export.dart';
import 'package:driver/utils/print_language.dart';
import 'package:driver/utils/re_statement_pdf.dart';
import 'package:driver/utils/real_estate_records_rules.dart';
import 'package:driver/utils/real_estate_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:driver/utils/receipt_signature.dart';

/// The note of the statement (RE9 3), word for word.
const String reStatementNote =
    "Through Spideli: your net went into your Spideli wallet at once. Outside Spideli: when your agency collected the rent, it owes you the net (and Spideli its commission); when you collected it, you keep it and owe Spideli the commission.";

/// Spideli Real Estate, RE9 (APP-SPEC-RE9-STATEMENTS section 3): the owner's
/// monthly statement, read only, rebuilt from the records: a month (this
/// one and the 23 before), the rents paid that month by property (how, the
/// rent, Spideli's commission, the agency's fee, the repairs, the net) and
/// their totals per currency, every property's totals, the rents still
/// unpaid, the repairs the owner paid, and the note. "Print or save as PDF"
/// shares the statement as a PDF.
///
/// Archetype **D - dashboard**. [standalone]: its own screen; else the
/// owner mode's page.
class ReOwnerStatementsScreen extends StatefulWidget {
  final bool standalone;

  const ReOwnerStatementsScreen({super.key, this.standalone = false});

  static String _label(String key) => pdfLabel(key, (k) => k.tr, enUS);

  /// An amount for the PDF: the app's way, with the currency's code when the
  /// font cannot draw its symbol.
  static String _pdfMoney(num amount, String currency, String regionId) {
    final String shown = reRecordMoney(amount, regionId: regionId, currency: currency);
    if (isLatin1(shown)) return shown;
    final NumberFormat number = NumberFormat.decimalPattern('en');
    number
      ..minimumFractionDigits = ReMoney.isWhole(currency) ? 0 : 2
      ..maximumFractionDigits = ReMoney.isWhole(currency) ? 0 : 2;
    return '${number.format(amount)} $currency';
  }

  /// The PDF of [s] (RE9 3), made in a language the PDF fonts can print
  /// ([PrintLanguage]): its texts, month, dates and amounts are all written
  /// inside, without waiting. [signature] is read beforehand.
  static List<int> pdf(ReStatement s, {required DateTime generatedAt, ReceiptSignature signature = ReceiptSignature.none}) => PrintLanguage.run(
        () => ReStatementPdf.build(
          statement: s,
          monthLabel: reMonthLabel(s.month),
          ownerName: Constant.userModel?.fullName() ?? '',
          generatedOn: DateFormat('dd MMM yyyy, HH:mm').format(generatedAt),
          money: _pdfMoney,
          dayText: (d) => DateFormat('dd MMM yyyy').format(d),
          signature: signature,
          labels: ReStatementPdfLabels(
            title: _label("Monthly statement"),
            month: _label("Month"),
            owner: _label("Owner"),
            generatedOn: _label("Generated on"),
            period: _label("Month"),
            paidOn: _label("Paid on"),
            how: _label("How"),
            rent: _label("Rent"),
            commission: _label("Spideli's commission"),
            agencyFee: _label("The agency's fee"),
            repairs: _label("Repairs"),
            net: _label("Your net"),
            total: _label("Total"),
            allProperties: _label("All your properties"),
            unpaid: _label("Rents not paid yet"),
            property: _label("Property"),
            state: _label("State"),
            amount: _label("Amount"),
            ownerRepairs: _label("Repairs you paid"),
            day: _label("Day"),
            what: _label("What"),
            cost: _label("Cost"),
            nothing: _label("Nothing this month: no rent paid, no rent unpaid and no repair you paid."),
            note: _label(reStatementNote),
            page: _label("Page"),
            viaLabel: (via) => _label(via == ReRentVia.spideli ? "Through Spideli" : "Outside Spideli"),
            stateLabel: (r) => _label(switch (r.status) {
              ReRentStatus.late => "re_rent_late",
              ReRentStatus.declared => "Waiting for confirmation",
              _ => "To pay",
            }),
          ),
        ),
      );

  @override
  State<ReOwnerStatementsScreen> createState() => _ReOwnerStatementsScreenState();
}

class _ReOwnerStatementsScreenState extends State<ReOwnerStatementsScreen> {
  late final List<String> _months = ReStatementRules.months(ReOwnerRecordsService.now());
  late String _month = _months.first;
  late Future<ReStatement> _statement = ReOwnerRecordsService.statement(_month);
  bool _printing = false;

  void _choose(String month) => setState(() {
        _month = month;
        _statement = ReOwnerRecordsService.statement(month);
      });

  void _reload() => setState(() {
        _statement = ReOwnerRecordsService.statement(_month);
      });

  Future<void> _print(ReStatement s) async {
    if (_printing) return;
    setState(() => _printing = true);
    ShowToastDialog.showLoader("Please wait".tr);
    File? file;
    try {
      // Read when the PDF is made: an old one keeps what it had (F65). Read
      // first: the PDF is then written without waiting.
      final ReceiptSignature signature = await ReceiptSignature.fetch();
      final List<int> bytes = ReOwnerStatementsScreen.pdf(s, generatedAt: ReOwnerRecordsService.now(), signature: signature);
      final Directory dir = await getTemporaryDirectory();
      file = File('${dir.path}/${ReStatementPdf.fileName(s.month)}');
      await file.writeAsBytes(bytes, flush: true);
    } catch (e) {
      debugPrint('real estate: statement PDF not made: ${e.runtimeType}');
    }
    ShowToastDialog.closeLoader();
    if (mounted) setState(() => _printing = false);
    if (file == null) {
      ShowToastDialog.showToast("Could not create the PDF. Please try again.".tr);
      return;
    }
    try {
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'application/pdf')], subject: '${"Monthly statement".tr} ${reMonthLabel(s.month)}'));
    } catch (e) {
      debugPrint('real estate: statement not shared: ${e.runtimeType}');
      ShowToastDialog.showToast("Could not create the PDF. Please try again.".tr);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final Widget body = FutureBuilder<ReStatement>(
      future: _statement,
      builder: (context, snap) {
        final ReStatement? s = snap.data;
        return ListView(
          padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
          children: [
            DsDropdown<String>(
              key: const Key('re_statement_month'),
              label: "Month".tr,
              value: _month,
              items: [for (final String m in _months) DropdownMenuItem(value: m, child: Text(reMonthLabel(m)))],
              onChanged: (m) {
                if (m != null && m != _month) _choose(m);
              },
              bottomSpacing: DsSpace.md,
            ),
            if (snap.hasError)
              DsErrorState(compact: true, message: "Could not load the statement. Check your connection and try again.".tr, onRetry: _reload)
            else if (s == null)
              const DsSkeletonList(itemCount: 3)
            else ...[
              DsButton.secondary(
                key: const Key('re_statement_print'),
                label: "Print or save as PDF".tr,
                icon: Icons.picture_as_pdf_outlined,
                expand: true,
                loading: _printing,
                onPressed: _printing ? null : () => _print(s),
              ),
              const DsGap(DsSpace.md),
              if (s.isEmpty)
                DsEmptyState(compact: true, icon: Icons.receipt_long_outlined, title: "Nothing this month".tr, message: "No rent paid, no rent unpaid and no repair you paid.".tr),
              for (final ReStatementProperty p in s.properties) _PropertyBlock(property: p),
              if (s.properties.length > 1) ...[
                DsSectionHeader(title: "All your properties".tr, icon: Icons.summarize_outlined),
                for (final MapEntry<String, ReStatementTotals> e in s.grandTotals.entries)
                  _TotalsCard(key: Key('re_statement_grand_${e.key}'), totals: e.value, currency: e.key, regionId: s.properties.first.lines.first.rent.regionId),
              ],
              if (s.unpaid.isNotEmpty) ...[
                DsSectionHeader(title: "Rents not paid yet".tr, icon: Icons.pending_actions_outlined),
                DsCard.outlined(
                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.xs),
                  child: Column(children: [
                    for (final ReLeaseRent r in s.unpaid)
                      DsListTile(
                        padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
                        title: reIso(r.propertyTitle),
                        subtitle: reMonthLabel(r.period),
                        trailing: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Text(reRecordMoney(r.amount, regionId: r.regionId, currency: r.currency), style: t.bodyStrong.tabular),
                          ReStateBadge(reRentBadge(r)),
                        ]),
                      ),
                  ]),
                ),
              ],
              if (s.ownerRepairs.isNotEmpty) ...[
                DsSectionHeader(title: "Repairs you paid".tr, icon: Icons.handyman_outlined),
                DsCard.outlined(
                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.xs),
                  child: Column(children: [
                    for (final ReRepair r in s.ownerRepairs)
                      DsListTile(
                        padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
                        title: reIso(r.title),
                        subtitle: [reIso(r.propertyTitle), reDayText(r.doneOn)].where((x) => x.isNotEmpty).join(' · '),
                        trailing: Text(reRecordMoney(r.cost, regionId: r.regionId, currency: r.currency), style: t.bodyStrong.tabular),
                      ),
                  ]),
                ),
              ],
              const DsGap(DsSpace.lg),
              DsInlineAlert(key: const Key('re_statement_note'), tone: DsTone.info, message: reStatementNote.tr),
              const DsGap(DsSpace.sm),
              Text("Built from your rents and repairs each time you open it.".tr, style: t.caption.copyWith(color: c.textSecondary)),
              // The admin's signature (F65), as on the PDF.
              const ReceiptSignatureBlock(),
            ],
          ],
        );
      },
    );
    if (widget.standalone) return DsScaffold(title: "Monthly statements".tr, body: body);
    return body;
  }
}

/// One property's paid rents of the month and their totals.
class _PropertyBlock extends StatelessWidget {
  final ReStatementProperty property;

  const _PropertyBlock({required this.property});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReStatementProperty p = property;
    final String regionId = p.lines.isEmpty ? '' : p.lines.first.rent.regionId;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DsSectionHeader(title: p.title.isEmpty ? "Untitled property".tr : reIso(p.title), icon: Icons.home_work_outlined),
      for (final ReStatementLine l in p.lines)
        DsCard.outlined(
          margin: const EdgeInsets.only(bottom: DsSpace.sm),
          padding: const EdgeInsets.all(DsSpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(reMonthLabel(l.rent.period), style: t.bodyStrong)),
              Text(reRecordMoney(l.amount, regionId: l.rent.regionId, currency: l.rent.currency), style: t.bodyStrong.tabular),
            ]),
            // The day in UTC, as the statement's months (RE9 D31): a rent paid on 30 Sep at 23:30 UTC is in
            // September and says so, whatever the phone's time zone.
            Text(
              [reViaLabel(l.rent.paidVia), if (l.rent.paidAt != null) 'Paid on @date'.trParams({'date': reOwnerDay(l.rent.paidAt!.toUtc())})].join(' · '),
              style: t.caption.copyWith(color: c.textSecondary),
            ),
            const DsGap(DsSpace.xs),
            _Parts(commission: l.commission, fee: l.fee, repairs: l.repairs, net: l.net, currency: l.rent.currency, regionId: l.rent.regionId),
          ]),
        ),
      for (final MapEntry<String, ReStatementTotals> e in p.totals.entries) _TotalsCard(key: Key('re_statement_total_${p.propertyId}_${e.key}'), totals: e.value, currency: e.key, regionId: regionId),
    ]);
  }
}

class _TotalsCard extends StatelessWidget {
  final ReStatementTotals totals;
  final String currency;
  final String regionId;

  const _TotalsCard({super.key, required this.totals, required this.currency, required this.regionId});

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return DsCard.tinted(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Total (@currency)'.trParams({'currency': currency}), style: t.bodyStrong)),
          Text(reRecordMoney(totals.amount, regionId: regionId, currency: currency), style: t.bodyStrong.tabular),
        ]),
        const DsGap(DsSpace.xs),
        _Parts(commission: totals.commission, fee: totals.fee, repairs: totals.repairs, net: totals.net, currency: currency, regionId: regionId),
      ]),
    );
  }
}

class _Parts extends StatelessWidget {
  final num commission;
  final num fee;
  final num repairs;
  final num net;
  final String currency;
  final String regionId;

  const _Parts({required this.commission, required this.fee, required this.repairs, required this.net, required this.currency, required this.regionId});

  @override
  Widget build(BuildContext context) {
    String money(num v) => reRecordMoney(v, regionId: regionId, currency: currency);
    return Column(children: [
      DsInfoRow(label: "Spideli's commission".tr, value: money(commission)),
      DsInfoRow(label: "The agency's fee".tr, value: money(fee)),
      DsInfoRow(label: "Repairs".tr, value: money(repairs)),
      DsInfoRow(label: "Your net".tr, value: money(net), emphasize: true, valueTone: DsTone.success),
    ]);
  }
}
