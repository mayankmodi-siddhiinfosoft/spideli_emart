import 'package:driver/app/real_estate_owner/re_owner_records_widgets.dart';
import 'package:driver/app/real_estate_owner/re_owner_widgets.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/models/real_estate_model.dart';
import 'package:driver/models/real_estate_records.dart';
import 'package:driver/services/real_estate_owner_records_service.dart';
import 'package:driver/services/real_estate_owner_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/utils/real_estate_records_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Spideli Real Estate, RE4 (APP-SPEC-RE4-AGENCY-MANAGEMENT section 3.1):
/// the owner's agency management. Their mandates, open ones first: waiting
/// for the agency (withdraw the request), managed since a day (take the
/// property back, after the region's notice), back with the owner on a day,
/// refused (the agency's reason), withdrawn, back with the owner. "Hand a
/// property to an agency" opens [ReHandToAgencyScreen].
///
/// Archetype **A - list**. [standalone]: its own screen (from a property,
/// the company owner's drawer); else the owner mode's page.
class ReOwnerAgenciesScreen extends StatefulWidget {
  final bool standalone;

  const ReOwnerAgenciesScreen({super.key, this.standalone = false});

  @override
  State<ReOwnerAgenciesScreen> createState() => _ReOwnerAgenciesScreenState();
}

class _ReOwnerAgenciesScreenState extends State<ReOwnerAgenciesScreen> {
  late Stream<List<ReMandate>> _mandates = ReOwnerRecordsService.myMandates();
  late Stream<List<ReProperty>> _properties = RealEstateOwnerService.myProperties();

  void _reload() => setState(() {
        _mandates = ReOwnerRecordsService.myMandates();
        _properties = RealEstateOwnerService.myProperties();
      });

  Future<void> _withdraw(ReMandate m) async {
    final bool ok = await DsDialog.confirm(
      title: "Withdraw the request?".tr,
      message: 'The request to @agency for "@property" is withdrawn.'.trParams({'agency': reIso(m.agencyName), 'property': reIso(m.propertyTitle)}),
      confirmLabel: "Withdraw the request".tr,
      cancelLabel: "Keep it".tr,
      destructive: true,
      icon: Icons.undo_rounded,
    );
    if (!ok) return;
    ShowToastDialog.showLoader("Please wait".tr);
    try {
      await ReOwnerRecordsService.withdraw(m);
      ShowToastDialog.closeLoader();
      ShowToastDialog.showToast("Your request was withdrawn.".tr);
    } catch (e) {
      ShowToastDialog.closeLoader();
      debugPrint('real estate: mandate not withdrawn: ${e.runtimeType}');
      ShowToastDialog.showToast(reActionError(e, fallback: "It could not be withdrawn. Please try again."));
    }
  }

  Future<void> _takeBack(ReMandate m) async {
    final int? days = await DsBottomSheet.show<int>(
      title: "Take the property back".tr,
      subtitle: [reIso(m.propertyTitle), reIso(m.agencyName)].where((x) => x.isNotEmpty).join(' · '),
      child: _TakeBackSheet(mandate: m),
    );
    if (days == null) return;
    ShowToastDialog.showToast(days <= 0
        ? "Notice given: the property comes back to you shortly.".tr
        : 'Notice given: the property comes back to you on @date.'.trParams({'date': reOwnerDay(ReOwnerRecordsService.now().add(Duration(days: days)))}));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final Widget body = StreamBuilder<List<ReProperty>>(
      stream: _properties,
      builder: (context, propertiesSnap) {
        return StreamBuilder<List<ReMandate>>(
          stream: _mandates,
          builder: (context, snap) {
            if (snap.hasError || propertiesSnap.hasError) return DsErrorState(message: "Could not load your agencies. Check your connection and try again.".tr, onRetry: _reload);
            if (!snap.hasData || !propertiesSnap.hasData) return const DsSkeletonList(itemCount: 3);
            final List<ReMandate> mandates = snap.data!;
            final String me = ReOwnerRecordsService.uid;
            final List<ReProperty> free = propertiesSnap.data!.where((p) => ReMandateRules.canHand(p, me, mandates)).toList();
            return ListView(
              padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
              children: [
                DsInlineAlert(
                  tone: DsTone.info,
                  message: "An agency can manage a property for you: it answers the clients' requests and collects the rent, and you still see everything.".tr,
                ),
                const DsGap(DsSpace.md),
                DsButton.primary(
                  key: const Key('re_mandate_hand'),
                  label: "Hand a property to an agency".tr,
                  icon: Icons.handshake_outlined,
                  expand: true,
                  onPressed: free.isEmpty ? null : () => Get.to(() => const ReHandToAgencyScreen()),
                ),
                if (free.isEmpty) ...[
                  const DsGap(DsSpace.xs),
                  Text("None of your properties can be handed now: an agency already manages it or was asked, or it is sold or archived.".tr, style: t.caption.copyWith(color: c.textSecondary)),
                ],
                DsSectionHeader(title: "My agencies".tr, icon: Icons.apartment_rounded),
                if (mandates.isEmpty)
                  DsEmptyState(
                    compact: true,
                    icon: Icons.apartment_rounded,
                    title: "No agency yet".tr,
                    message: "The agencies you ask to manage a property show here.".tr,
                  )
                else
                  for (final ReMandate m in mandates)
                    ReMandateCard(
                      key: ValueKey(m.id),
                      mandate: m,
                      onWithdraw: ReMandateRules.canWithdraw(m, me) ? () => _withdraw(m) : null,
                      onTakeBack: ReMandateRules.canTakeBack(m, me) ? () => _takeBack(m) : null,
                    ),
              ],
            );
          },
        );
      },
    );
    if (widget.standalone) return DsScaffold(title: "Agency management".tr, body: body);
    return body;
  }
}

/// One mandate (RE4 3.1): the property, the agency and its fee, the state,
/// the agency's reason, and the owner's action.
class ReMandateCard extends StatelessWidget {
  final ReMandate mandate;
  final VoidCallback? onWithdraw;
  final VoidCallback? onTakeBack;

  const ReMandateCard({super.key, required this.mandate, this.onWithdraw, this.onTakeBack});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    final ReMandate m = mandate;
    final String fee = reFeeLine(m.feePercent);
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      semanticLabel: m.propertyTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const DsIconWell(icon: Icons.apartment_rounded, size: 40),
            const DsGap(DsSpace.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(m.propertyTitle.isEmpty ? "Untitled property".tr : reIso(m.propertyTitle), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSm),
                Text([reIso(m.agencyName), fee].where((x) => x.isNotEmpty).join(' · '), style: t.bodySm.copyWith(color: c.textSecondary)),
              ]),
            ),
            const DsGap(DsSpace.sm),
            ReStateBadge(reMandateBadge(m.status)),
          ]),
          const DsGap(DsSpace.sm),
          Text(reMandateLine(m), key: Key('re_mandate_line_${m.id}'), style: t.bodyStrong),
          if (m.status == ReMandateStatus.ending && m.noticeBy.isNotEmpty)
            Text(m.noticeBy == 'agency' ? "Notice given by the agency".tr : "Notice given by you".tr, style: t.caption.copyWith(color: c.textSecondary)),
          if (m.status == ReMandateStatus.refused && m.refuseReason.isNotEmpty) ...[
            const DsGap(DsSpace.sm),
            DsInlineAlert(tone: DsTone.danger, title: "The agency's reason".tr, message: reIso(m.refuseReason)),
          ],
          if ((m.status == ReMandateStatus.ending || m.status == ReMandateStatus.ended) && m.endReason.isNotEmpty) ReLabelled("Reason".tr, reIso(m.endReason)),
          if (m.requestedAt != null) ReLabelled("Asked on".tr, reOwnerDay(m.requestedAt!)),
          if (onWithdraw != null || onTakeBack != null) ...[
            const DsGap(DsSpace.sm),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: onWithdraw != null
                  ? DsButton.secondary(key: Key('re_mandate_withdraw_${m.id}'), label: "Withdraw the request".tr, icon: Icons.undo_rounded, size: DsButtonSize.sm, onPressed: onWithdraw)
                  : DsButton.danger(key: Key('re_mandate_take_back_${m.id}'), label: "Take the property back".tr, icon: Icons.keyboard_return_rounded, size: DsButtonSize.sm, onPressed: onTakeBack),
            ),
          ],
        ],
      ),
    );
  }
}

/// "Take the property back" (RE4 3.1): the region's notice, an optional
/// reason. Pops the notice in days once given.
class _TakeBackSheet extends StatefulWidget {
  final ReMandate mandate;

  const _TakeBackSheet({required this.mandate});

  @override
  State<_TakeBackSheet> createState() => _TakeBackSheetState();
}

class _TakeBackSheetState extends State<_TakeBackSheet> {
  final TextEditingController _reason = TextEditingController();
  late final Future<int> _days = ReOwnerRecordsService.noticeDays(widget.mandate.regionId).catchError((Object _) => ReMandateRules.defaultNoticeDays);
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final int days = await ReOwnerRecordsService.takeBack(widget.mandate, reason: _reason.text);
      Get.back(result: days);
    } catch (e) {
      debugPrint('real estate: notice not given: ${e.runtimeType}');
      if (mounted) setState(() => _error = reActionError(e, fallback: "The notice could not be given. Please try again."));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<int>(
      future: _days,
      builder: (context, snap) {
        final int? days = snap.data;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (days == null)
              const Padding(padding: EdgeInsets.all(DsSpace.lg), child: Center(child: CircularProgressIndicator()))
            else
              DsInlineAlert(
                key: const Key('re_take_back_notice'),
                tone: DsTone.warning,
                message: days <= 0 ? "It comes back to you at once.".tr : 'The agency keeps managing it for @n more day(s).'.trParams({'n': '$days'}),
              ),
            const DsGap(DsSpace.md),
            DsTextField(
              key: const Key('re_take_back_reason'),
              controller: _reason,
              label: "Reason (optional)".tr,
              minLines: 2,
              maxLines: 4,
              maxLength: ReMandateRules.reasonMax,
              textCapitalization: TextCapitalization.sentences,
              directionFromText: true,
            ),
            if (_error != null) ...[
              const DsGap(DsSpace.sm),
              DsInlineAlert(key: const Key('re_take_back_error'), tone: DsTone.danger, message: _error!),
            ],
            const DsGap(DsSpace.md),
            DsButton.danger(
              key: const Key('re_take_back_send'),
              label: "Take it back".tr,
              icon: Icons.keyboard_return_rounded,
              expand: true,
              loading: _sending,
              onPressed: days == null || _sending ? null : _send,
            ),
          ],
        );
      },
    );
  }
}

/// RE4 3.1: hand one of the owner's properties to an agency. The property
/// (theirs, managed by them, not sold or archived, with no open request),
/// the agencies of its section and region that are active, approved and
/// offer management (name, city, fee), and the box accepting the fee. The
/// request goes as `requested` with the fee read now.
///
/// Archetype **C - form**.
class ReHandToAgencyScreen extends StatefulWidget {
  /// The property to choose first (from its page).
  final String propertyId;

  const ReHandToAgencyScreen({super.key, this.propertyId = ''});

  @override
  State<ReHandToAgencyScreen> createState() => _ReHandToAgencyScreenState();
}

class _ReHandToAgencyScreenState extends State<ReHandToAgencyScreen> {
  late final Stream<List<ReProperty>> _properties = RealEstateOwnerService.myProperties();
  late final Stream<List<ReMandate>> _mandates = ReOwnerRecordsService.myMandates();
  String _propertyId = '';
  ReProperty? _property;
  Future<List<ReAgency>>? _agencies;
  Future<int>? _notice;
  ReAgency? _agency;
  bool _feeAccepted = false;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _propertyId = widget.propertyId;
  }

  void _choose(ReProperty p) {
    setState(() {
      _propertyId = p.id;
      _property = p;
      _agency = null;
      _feeAccepted = false;
      _error = null;
      _agencies = ReOwnerRecordsService.agenciesFor(p);
      _notice = ReOwnerRecordsService.noticeDays(p.regionId).catchError((Object _) => ReMandateRules.defaultNoticeDays);
    });
  }

  Future<void> _send(List<ReMandate> mandates) async {
    if (_sending) return;
    final ReMandateProblem? problem = ReMandateRules.handProblem(property: _property, agency: _agency, uid: ReOwnerRecordsService.uid, mandates: mandates, feeAccepted: _feeAccepted);
    if (problem != null) {
      setState(() => _error = problem.message.tr);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ReOwnerRecordsService.handToAgency(property: _property!, agency: _agency!, feeAccepted: _feeAccepted, feeShown: _agency!.managementFee);
      Get.back();
      ShowToastDialog.showToast("Your request was sent to the agency.".tr);
    } catch (e) {
      debugPrint('real estate: mandate not asked: ${e.runtimeType}');
      if (mounted) {
        setState(() {
          _error = reActionError(e, fallback: "Your request could not be sent. Please try again.");
          // The fee changed: the owner accepts it again.
          if (e is ReOwnerException && e.message == ReMandateProblem.feeChanged.message) {
            _feeAccepted = false;
            _agency = null;
            _agencies = ReOwnerRecordsService.agenciesFor(_property!);
          }
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return StreamBuilder<List<ReMandate>>(
      stream: _mandates,
      builder: (context, mandatesSnap) {
        return StreamBuilder<List<ReProperty>>(
          stream: _properties,
          builder: (context, snap) {
            final List<ReMandate> mandates = mandatesSnap.data ?? const [];
            Widget body;
            if (snap.hasError || mandatesSnap.hasError) {
              body = DsErrorState(message: "Could not load your properties. Check your connection and try again.".tr);
            } else if (!snap.hasData || !mandatesSnap.hasData) {
              body = const DsSkeletonList(itemCount: 3);
            } else {
              final String me = ReOwnerRecordsService.uid;
              final List<ReProperty> free = snap.data!.where((p) => ReMandateRules.canHand(p, me, mandates)).toList();
              // The property chosen first (from its page), once.
              if (_property == null && _propertyId.isNotEmpty) {
                final ReProperty? first = free.firstWhereOrNull((p) => p.id == _propertyId);
                if (first != null) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && _property == null) _choose(first);
                  });
                }
              }
              body = ListView(
                padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
                children: [
                  if (_notice == null)
                    DsInlineAlert(tone: DsTone.info, message: "The agency manages the property for you: it answers the clients' requests and collects the rent; you still see everything.".tr)
                  else
                    FutureBuilder<int>(
                      future: _notice,
                      builder: (context, n) => DsInlineAlert(
                        key: const Key('re_hand_explain'),
                        tone: DsTone.info,
                        message: 'The agency manages the property for you: it answers the clients\' requests and collects the rent; you still see everything. You can take it back at any time; it comes back to you after @n day(s).'
                            .trParams({'n': '${n.data ?? ReMandateRules.defaultNoticeDays}'}),
                      ),
                    ),
                  const DsGap(DsSpace.md),
                  DsFormSection(
                    title: "Property".tr,
                    icon: Icons.home_work_outlined,
                    children: [
                      if (free.isEmpty)
                        Text("None of your properties can be handed now: an agency already manages it or was asked, or it is sold or archived.".tr, style: t.bodySm.copyWith(color: c.textSecondary))
                      else
                        for (final ReProperty p in free)
                          _Choice(
                            key: Key('re_hand_property_${p.id}'),
                            selected: _propertyId == p.id && _property != null,
                            title: p.title.isEmpty ? "Untitled property".tr : reIso(p.title),
                            subtitle: reOwnerPlace(p),
                            onTap: () => _choose(p),
                          ),
                    ],
                  ),
                  if (_property != null)
                    DsFormSection(
                      title: "Agency".tr,
                      icon: Icons.apartment_rounded,
                      children: [
                        FutureBuilder<List<ReAgency>>(
                          future: _agencies,
                          builder: (context, a) {
                            if (a.hasError) return DsErrorState(compact: true, message: "Could not load the agencies. Check your connection and try again.".tr, onRetry: () => _choose(_property!));
                            if (!a.hasData) return const Padding(padding: EdgeInsets.all(DsSpace.md), child: Center(child: CircularProgressIndicator()));
                            final List<ReAgency> agencies = a.data!;
                            if (agencies.isEmpty) return Text("No agency manages properties in this region yet.".tr, key: const Key('re_hand_no_agency'), style: t.bodySm.copyWith(color: c.textSecondary));
                            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              for (final ReAgency x in agencies)
                                _Choice(
                                  key: Key('re_hand_agency_${x.id}'),
                                  selected: _agency?.id == x.id,
                                  title: reIso(x.name),
                                  subtitle: [x.city, reFeeLine(x.managementFee)].where((s) => s.isNotEmpty).join(' · '),
                                  verified: x.isDocumentVerify,
                                  onTap: () => setState(() {
                                    // Another agency: its fee is accepted again.
                                    if (_agency?.id != x.id) _feeAccepted = false;
                                    _agency = x;
                                    _error = null;
                                  }),
                                ),
                            ]);
                          },
                        ),
                      ],
                    ),
                  if (_agency != null)
                    CheckboxListTile(
                      key: const Key('re_hand_fee'),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _feeAccepted,
                      onChanged: (v) => setState(() {
                        _feeAccepted = v ?? false;
                        _error = null;
                      }),
                      title: Text("I accept this agency's management fee of @fee of each rent".trParams({'fee': ReMandateRules.feeText(_agency!.managementFee ?? 0)}), style: t.body),
                    ),
                  if (_error != null) ...[
                    const DsGap(DsSpace.sm),
                    DsInlineAlert(key: const Key('re_hand_error'), tone: DsTone.danger, message: _error!),
                  ],
                ],
              );
            }
            return DsScaffold(
              title: "Hand a property to an agency".tr,
              body: body,
              bottomBar: DsStickyBar(
                child: DsButton.primary(
                  key: const Key('re_hand_send'),
                  label: "Send the request".tr,
                  icon: Icons.send_rounded,
                  expand: true,
                  loading: _sending,
                  onPressed: _sending || _agency == null ? null : () => _send(mandates),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// A choice in a list (a property, an agency), ticked when [selected].
class _Choice extends StatelessWidget {
  final bool selected;
  final String title;
  final String subtitle;
  final bool verified;
  final VoidCallback onTap;

  const _Choice({super.key, required this.selected, required this.title, this.subtitle = '', this.verified = false, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.sm),
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.md, vertical: DsSpace.sm),
      borderColor: selected ? c.brand : null,
      onTap: onTap,
      semanticLabel: title,
      child: Row(children: [
        Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: selected ? c.brandStrong : c.textMuted),
        const DsGap(DsSpace.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyStrong)),
              if (verified) ...[const DsGap(DsSpace.xxs), Icon(Icons.verified_rounded, size: 16, color: c.success)],
            ]),
            if (subtitle.isNotEmpty) Text(subtitle, style: t.bodySm.copyWith(color: c.textSecondary)),
          ]),
        ),
      ]),
    );
  }
}
