import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/fin_people.dart';
import 'package:customer/screen_ui/finance/finance_service_switch.dart';
import 'package:customer/screen_ui/finance/finance_ui.dart';
import 'package:customer/screen_ui/finance/lending_screens.dart' show borrowerTermsLines, runLoanStep;
import 'package:customer/service/finance_account_marks.dart';
import 'package:customer/service/finance_lending_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/account_status.dart';
import 'package:customer/utils/finance_group_rules.dart';
import 'package:customer/utils/finance_lending_rules.dart';
import 'package:customer/utils/finance_region_rules.dart' show FinanceModules;
import 'package:customer/utils/finance_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart' show Bidi;

/// The guarantor's side of a loan request (F15, APP-SPEC-F15-LOAN-GUARANTOR):
/// the loan, the note to read to the end, the full name typed and the
/// signature drawn, then accept or decline. Never the credit score: only the
/// borrower and the admin see it.
class GuarantorRequestScreen extends StatefulWidget {
  final String loanId;

  const GuarantorRequestScreen({super.key, required this.loanId});

  @override
  State<GuarantorRequestScreen> createState() => _GuarantorRequestScreenState();
}

class _GuarantorRequestScreenState extends State<GuarantorRequestScreen> {
  late final Stream<Loan?> _loan = FinanceLendingService.loan(widget.loanId);
  Future<({String borrowerName, String myName, String noteText, String chargeRule})>? _note;
  String? _noteFor;

  /// The borrower's badge after their name (client point 111, F33: green,
  /// grey, black when deleted). The guarantor is shown the borrower's name
  /// by design (the note names them), so the badge reveals nothing more. A
  /// deleted borrower: nothing to sign, only Decline.
  Future<AccountMark>? _borrowerMark;

  final _name = TextEditingController();
  final _noteScroll = ScrollController();
  final _pad = SignaturePadController();
  bool _readToEnd = false;
  bool _agreed = false;
  bool _drawing = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _noteScroll.addListener(_checkRead);
    _pad.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    _noteScroll.dispose();
    _pad.dispose();
    super.dispose();
  }

  /// Read to the end: scrolled to the bottom, or the note fits as it is.
  void _checkRead() {
    if (_readToEnd || !_noteScroll.hasClients) return;
    final p = _noteScroll.position;
    if (p.pixels >= p.maxScrollExtent - 8) setState(() => _readToEnd = true);
  }

  Future<void> _accept(Loan loan, String noteText) async {
    // One answer at a time: a second tap while it is sent does nothing.
    if (_sending) return;
    setState(() => _sending = true);
    try {
      final Uint8List? png = await _pad.toPng();
      if (png == null) return ShowToastDialog.showToast("Draw your signature first.".tr);
      final ok = await runLoanStep(
        () => FinanceLendingService.acceptGuarantor(loan.id, noteText: noteText, signatureName: _name.text, signaturePng: png),
        success: "You are now the guarantor of this loan.",
        limit: FinanceUi.uploadLimit,
      );
      if (ok) Get.back();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _decline(Loan loan) async {
    final reason = TextEditingController();
    final bool? yes = await finSheet<bool>(
      title: "Decline this request?".tr,
      child: Builder(
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text("The borrower is told, and can ask someone else.".tr, style: DsTypography.body.copyWith(color: DsColors.of(context).textSecondary)),
            const DsGap(DsSpace.md),
            DsTextField(controller: reason, label: "Reason (optional)".tr, maxLines: 3, maxLength: 500),
            DsButton.danger(label: "Decline".tr, expand: true, onPressed: () => Get.back(result: true)),
            const DsGap(DsSpace.sm),
            DsButton.ghost(label: "Cancel".tr, expand: true, onPressed: () => Get.back(result: false)),
          ],
        ),
      ),
    );
    final String text = reason.text;
    reason.dispose();
    if (yes != true) return;
    final ok = await runLoanStep(() => FinanceLendingService.declineGuarantor(loan.id, reason: text), success: "Guarantor request declined");
    if (ok) Get.back();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Loan?>(
      stream: _loan,
      builder: (context, snap) {
        final loan = snap.data;
        Widget only(Widget child) => FinScaffold(title: "Guarantor request".tr, body: FinBody(children: [child]));
        if (snap.hasError) return only(FinState.error("Could not load this request.".tr));
        if (loan == null) return only(snap.connectionState == ConnectionState.waiting ? FinState.loading(rows: 4) : FinState.empty(Icons.search_off_rounded, "This request is not available.".tr));
        final bool waiting = loan.guarantorUserId == FinanceService.uid && loan.status == 'guarantor_pending' && loan.isGuarantorPending;
        if (!waiting) {
          return only(FinState.empty(Icons.verified_user_outlined, "This request is no longer waiting for your answer.".tr));
        }
        if (_noteFor != loan.id) {
          _noteFor = loan.id;
          _note = FinanceLendingService.guarantorNote(loan);
          _borrowerMark = FinanceMarks.of(loan.borrowerId);
        }
        return FutureBuilder<AccountMark>(
          future: _borrowerMark,
          builder: (context, borrower) => FutureBuilder<({String borrowerName, String myName, String noteText, String chargeRule})>(
            future: _note,
            builder: (context, n) {
              // F33: the borrower's account was deleted: nobody to guarantee.
              if (borrower.data == AccountMark.deleted) {
                return only(FinState.empty(
                  Icons.cancel_outlined,
                  'This account was deleted'.tr,
                  actionLabel: "Decline".tr,
                  onAction: _sending ? null : () => _decline(loan),
                ));
              }
              if (n.hasError) {
                return only(FinState.error("Could not load the note.".tr, onRetry: () => setState(() {
                      _note = FinanceLendingService.guarantorNote(loan);
                      _borrowerMark = FinanceMarks.of(loan.borrowerId);
                    })));
              }
              if (!n.hasData) return only(FinState.loading(rows: 4));
              final note = n.data!;
              // A note short enough to fit is read as soon as it is shown.
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _noteScroll.hasClients && _noteScroll.position.maxScrollExtent <= 0 && !_readToEnd) setState(() => _readToEnd = true);
              });
              final bool nameOk = GuarantorNote.nameMatches(_name.text, note.myName);
              // Said only once what is typed can no longer become the name.
              final String typed = GuarantorNote.normalized(_name.text);
              final bool nameWrong = typed.isNotEmpty && !nameOk && !GuarantorNote.normalized(note.myName).startsWith(typed);
              final bool canAccept = _readToEnd && nameOk && _pad.isNotEmpty && _agreed && !_sending;
              final c = DsColors.of(context);
              return FinScaffold(
                title: "Guarantor request".tr,
                bottomBar: DsStickyBar(
                  child: Row(
                    children: [
                      Expanded(child: DsButton.secondary(label: "Decline".tr, size: DsButtonSize.lg, expand: true, onPressed: _sending ? null : () => _decline(loan))),
                      const DsGap(DsSpace.md),
                      Expanded(child: DsButton.primary(label: "Accept".tr, size: DsButtonSize.lg, expand: true, onPressed: canAccept ? () => _accept(loan, note.noteText) : null)),
                    ],
                  ),
                ),
                body: ListView(
                  padding: FinSpace.pagePadding,
                  // The page holds still while the signature is drawn.
                  physics: _drawing ? const NeverScrollableScrollPhysics() : null,
                  children: [
                    // F36: lending switched off in the loan's region: said before signing.
                    FinanceServiceNotice(FinanceModules.lending, regionId: loan.regionId),
                    FinSection(
                      title: "The loan".tr,
                      top: 0,
                      divided: true,
                      children: [
                        FinRow(
                          "Borrower".tr,
                          note.borrowerName.isEmpty ? '-' : note.borrowerName,
                          trailing: note.borrowerName.isEmpty ? null : financeBadge(borrower.data ?? AccountMark.none),
                        ),
                        FinRow("Amount".tr, FinanceMoney.format(loan.amount, loan.currency), strong: true),
                        FinRow("Currency".tr, loan.currency),
                        // F38: a loan with the borrower's terms has their rate,
                        // its installments and the day of the last one, no period.
                        if (loan.termsChosenByBorrower) ...[
                          for (final (label, value) in borrowerTermsLines(loan)) FinRow(label, value),
                          FinRow("Terms".tr, "Proposed by the borrower".tr),
                        ] else ...[
                          FinRow("Duration".tr, FinanceUi.count(loan.durationMonths, "month", "months")),
                          FinRow("Repayment frequency".tr, Frequency.label(loan.frequency).tr),
                        ],
                        FinRow("Purpose".tr, GroupLabels.purpose(loan.purpose).tr),
                      ],
                    ),
                    // F35: what the guarantor agrees to, said plainly before the note
                    // (which carries the same words: they sign what they read).
                    GuarantorChargeRuleBox(rule: note.chargeRule),
                    FinSection(
                      title: "The note".tr,
                      children: [
                        Text(
                          (_readToEnd ? "You have read the note." : "Read the note to the end before signing.").tr,
                          style: DsTypography.caption.copyWith(color: _readToEnd ? c.successStrong : c.textSecondary),
                        ),
                        const DsGap(DsSpace.sm),
                        Container(
                          height: 220,
                          decoration: BoxDecoration(border: Border.all(color: c.border), borderRadius: DsRadius.brMd),
                          child: Scrollbar(
                            controller: _noteScroll,
                            thumbVisibility: true,
                            child: SingleChildScrollView(
                              controller: _noteScroll,
                              padding: const EdgeInsets.all(DsSpace.md),
                              // In the note's own direction: a French or English
                              // note reads left to right in the Arabic app too.
                              child: Text(
                                note.noteText,
                                textDirection: Bidi.detectRtlDirectionality(note.noteText) ? TextDirection.rtl : TextDirection.ltr,
                                style: DsTypography.body.copyWith(color: c.textPrimary),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    FinSection(
                      title: "Sign".tr,
                      children: [
                        DsTextField(
                          controller: _name,
                          label: "Your full name".tr,
                          hint: note.myName,
                          textCapitalization: TextCapitalization.words,
                          errorText: nameWrong ? "Type your full name exactly as it is on your account.".tr : null,
                          onChanged: (_) => setState(() {}),
                        ),
                        Row(
                          children: [
                            Expanded(child: Text("Your signature".tr, style: DsTypography.bodyStrong.copyWith(color: c.textPrimary))),
                            if (_pad.isNotEmpty) DsButton.ghost(label: "Clear".tr, size: DsButtonSize.sm, onPressed: _pad.clear),
                          ],
                        ),
                        const DsGap(DsSpace.sm),
                        SignaturePad(controller: _pad, onDrawing: (d) => setState(() => _drawing = d)),
                        const DsGap(DsSpace.md),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: _agreed,
                          onChanged: _readToEnd ? (v) => setState(() => _agreed = v ?? false) : null,
                          title: Text("I have read the note and I agree to be the guarantor".tr, style: DsTypography.body.copyWith(color: c.textPrimary)),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

/// The region's charge rule shown before the guarantor signs (F35): when
/// Spideli takes a late instalment, with its late penalty, from their
/// Finance wallet. Nothing without one.
class GuarantorChargeRuleBox extends StatelessWidget {
  final String rule;

  const GuarantorChargeRuleBox({super.key, required this.rule});

  @override
  Widget build(BuildContext context) {
    if (rule.trim().isEmpty) return const SizedBox.shrink();
    return FinNotice(rule, title: "If the borrower does not pay".tr, tone: DsTone.warning);
  }
}

/// The strokes of a drawn signature, and the PNG made from them.
class SignaturePadController extends ChangeNotifier {
  final List<List<Offset>> _strokes = [];
  Size _size = Size.zero;

  /// The one finger that draws: a second finger or a palm is ignored.
  int? _pointer;

  /// The pad's width changed (the phone turned): strokes drawn at the old
  /// size would be cut from the PNG, so the guarantor signs again.
  void _resize(Size size) {
    if (_size != Size.zero && size.width != _size.width && _strokes.isNotEmpty) {
      _strokes.clear();
      _pointer = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => notifyListeners());
    }
    _size = size;
  }

  List<List<Offset>> get strokes => _strokes;
  bool get isNotEmpty => _strokes.any((s) => s.isNotEmpty);

  void _start(Offset p) {
    _strokes.add([p]);
    notifyListeners();
  }

  void _add(Offset p) {
    if (_strokes.isEmpty) return;
    _strokes.last.add(p);
    notifyListeners();
  }

  void clear() {
    _strokes.clear();
    notifyListeners();
  }

  /// The signature as a PNG (black on white, twice the pad's size), or null
  /// when nothing is drawn.
  Future<Uint8List?> toPng() async {
    if (!isNotEmpty || _size.isEmpty) return null;
    const double scale = 2;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(scale);
    canvas.drawRect(Offset.zero & _size, Paint()..color = Colors.white);
    _SignaturePainter.paintStrokes(canvas, _strokes, Colors.black);
    final image = await recorder.endRecording().toImage((_size.width * scale).ceil(), (_size.height * scale).ceil());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    return bytes?.buffer.asUint8List();
  }
}

/// A pad to draw a signature with a finger. Raw pointer events, so the page
/// does not take the strokes as scrolling ([onDrawing] lets it hold still).
class SignaturePad extends StatelessWidget {
  final SignaturePadController controller;
  final ValueChanged<bool>? onDrawing;
  final double height;

  const SignaturePad({super.key, required this.controller, this.onDrawing, this.height = 180});

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    return Semantics(
      label: "Your signature".tr,
      child: SizedBox(
        height: height,
        child: LayoutBuilder(
          builder: (context, box) {
            controller._resize(Size(box.maxWidth, height));
            void end(PointerEvent e) {
              if (controller._pointer != e.pointer) return;
              controller._pointer = null;
              onDrawing?.call(false);
            }

            return Listener(
              onPointerDown: (e) {
                if (controller._pointer != null) return;
                controller._pointer = e.pointer;
                onDrawing?.call(true);
                controller._start(e.localPosition);
              },
              onPointerMove: (e) {
                if (controller._pointer == e.pointer) controller._add(e.localPosition);
              },
              onPointerUp: end,
              onPointerCancel: end,
              child: DecoratedBox(
                // White like the saved PNG, in light and dark mode alike.
                decoration: BoxDecoration(color: Colors.white, border: Border.all(color: c.border), borderRadius: DsRadius.brMd),
                child: ClipRRect(
                  borderRadius: DsRadius.brMd,
                  child: AnimatedBuilder(
                    animation: controller,
                    builder: (context, _) => CustomPaint(
                      size: Size(box.maxWidth, height),
                      painter: _SignaturePainter(controller.strokes),
                      child: controller.isNotEmpty
                          ? null
                          : Center(child: Text("Sign here with your finger".tr, style: DsTypography.caption.copyWith(color: Colors.black45))),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SignaturePainter extends CustomPainter {
  final List<List<Offset>> strokes;

  _SignaturePainter(this.strokes);

  static void paintStrokes(Canvas canvas, List<List<Offset>> strokes, Color color) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final s in strokes) {
      if (s.length == 1) {
        canvas.drawCircle(s.first, 1.4, paint..style = PaintingStyle.fill);
        paint.style = PaintingStyle.stroke;
        continue;
      }
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (final p in s.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  void paint(Canvas canvas, Size size) => paintStrokes(canvas, strokes, Colors.black);

  @override
  bool shouldRepaint(covariant _SignaturePainter old) => true;
}
