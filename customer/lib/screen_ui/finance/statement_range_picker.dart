import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/finance_rules.dart' show FinanceMoney;
import 'package:customer/utils/finance_statement_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// F74 (client point 74, 23 Dec 2026): what the range picker gives back: the
/// period chosen and what the customer may see now (with the months they
/// bought while it was open).
typedef StatementRange = ({DateTimeRange range, StatementAccess access});

/// "Select range" while older history is paid (F22): the free days and the
/// months bought are chosen as in Flutter's picker; every other day is greyed
/// with a lock and can neither start nor end the range, nor lie inside it.
/// Under the calendar, "Older history is locked — unlock a month for 500 XAF":
/// [onUnlock] lists the months to buy and gives back those paid, open at once.
/// Null when the customer closes it.
///
/// A picker of our own: Flutter's showDateRangePicker can refuse such days
/// (selectableDayPredicate) but cannot draw a lock on them.
Future<StatementRange?> showStatementRangePicker(
  BuildContext context, {
  required StatementDays days,
  required DateTime first,
  required DateTime last,
  DateTimeRange? initial,
  required Future<List<StatementMonth>> Function(StatementAccess access) onUnlock,
}) =>
    showDialog<StatementRange>(
      context: context,
      useSafeArea: false,
      builder: (context) => DsAccentScope(
        color: Theme.of(context).brightness == Brightness.dark ? FinColors.navyDark : FinColors.navy,
        child: Dialog.fullscreen(child: StatementRangePicker(days: days, first: first, last: last, initial: initial, onUnlock: onUnlock)),
      ),
    );

/// The locked "Select range" calendar ([showStatementRangePicker]).
class StatementRangePicker extends StatefulWidget {
  final StatementDays days;
  final DateTime first;
  final DateTime last;

  /// The range it opens on, when every day of it is open (else none).
  final DateTimeRange? initial;
  final Future<List<StatementMonth>> Function(StatementAccess access) onUnlock;

  const StatementRangePicker({super.key, required this.days, required this.first, required this.last, this.initial, required this.onUnlock});

  /// The key of [day]'s cell ('statement-day-2026-10-05').
  static Key dayKey(DateTime day) =>
      ValueKey('statement-day-${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}');

  @override
  State<StatementRangePicker> createState() => _StatementRangePickerState();
}

class _StatementRangePickerState extends State<StatementRangePicker> {
  late StatementDays _days = widget.days;
  late final DateTime _first = DateUtils.dateOnly(widget.first);
  late final DateTime _last = DateUtils.dateOnly(widget.last);
  DateTime? _start;
  DateTime? _end;
  bool _unlocking = false;

  /// The height of a day's row (the touch target).
  static const double _row = 48;

  @override
  void initState() {
    super.initState();
    final DateTimeRange? r = widget.initial;
    if (r != null) {
      final DateTime s = DateUtils.dateOnly(r.start);
      final DateTime e = DateUtils.dateOnly(r.end);
      if (_inPicker(s) && _inPicker(e) && !e.isBefore(s) && _days.rangeOpen(s, e)) {
        _start = s;
        _end = e;
      }
    }
  }

  bool _inPicker(DateTime d) => !d.isBefore(_first) && !d.isAfter(_last);

  int get _months => (_last.year - _first.year) * 12 + _last.month - _first.month + 1;

  void _tap(DateTime d) => setState(() {
        if (_start == null || _end != null || d.isBefore(_start!)) {
          _start = d;
          _end = null;
        } else {
          _end = d;
        }
      });

  void _save() {
    final DateTime? s = _start;
    if (s == null) return;
    final DateTime e = _end ?? s;
    // Never otherwise: no locked day can be chosen or crossed.
    if (!_days.rangeOpen(s, e)) return;
    Navigator.of(context).pop<StatementRange>((range: DateTimeRange(start: s, end: e), access: _days.access));
  }

  Future<void> _unlock() async {
    if (_unlocking) return;
    _unlocking = true;
    try {
      final List<StatementMonth> paid = await widget.onUnlock(_days.access);
      if (mounted && paid.isNotEmpty) setState(() => _days = _days.withUnlocked(paid));
    } finally {
      _unlocking = false;
    }
  }

  String _date(MaterialLocalizations l, DateTime d) => d.year == _last.year ? l.formatShortMonthDay(d) : l.formatShortDate(d);

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    final l = MaterialLocalizations.of(context);
    final String header = _start == null
        ? '${l.dateRangeStartLabel} – ${l.dateRangeEndLabel}'
        : '${_date(l, _start!)} – ${_end == null ? l.dateRangeEndLabel : _date(l, _end!)}';
    return Scaffold(
      backgroundColor: c.surface,
      appBar: AppBar(
        backgroundColor: c.surface,
        foregroundColor: c.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        leading: DsIconButton(icon: Icons.close_rounded, semanticLabel: l.closeButtonTooltip, onPressed: () => Navigator.of(context).pop()),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: DsSpace.sm),
            child: DsButton.ghost(label: l.saveButtonLabel, size: DsButtonSize.sm, onPressed: _start == null ? null : _save),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(FinSpace.page, 0, FinSpace.page, DsSpace.md),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.dateRangePickerHelpText, style: DsTypography.label.copyWith(color: c.textSecondary)),
                const DsGap(DsSpace.xs),
                Text(header, style: DsTypography.headline.copyWith(color: c.textPrimary)),
              ]),
            ),
            _weekdays(c, l),
            Divider(height: 1, color: c.divider),
            Expanded(
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.3,
                // The current month at the bottom, the older ones above (as
                // Flutter's picker).
                child: ListView.builder(reverse: true, itemCount: _months, itemBuilder: (context, i) => _month(context, DateTime(_last.year, _last.month - i))),
              ),
            ),
            if (_days.locks) ...[
              Divider(height: 1, color: c.divider),
              Padding(
                padding: const EdgeInsets.fromLTRB(FinSpace.page, DsSpace.md, FinSpace.page, DsSpace.md),
                child: StatementLockBanner(price: _days.price, currency: _days.currency!, onTap: _unlock),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _weekdays(DsColors c, MaterialLocalizations l) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: FinSpace.page, vertical: DsSpace.sm),
        child: ExcludeSemantics(
          child: Row(children: [
            for (int i = 0; i < 7; i++)
              Expanded(
                child: Center(child: Text(l.narrowWeekdays[(l.firstDayOfWeekIndex + i) % 7], style: DsTypography.caption.copyWith(color: c.textMuted))),
              ),
          ]),
        ),
      );

  Widget _month(BuildContext context, DateTime month) {
    final c = DsColors.of(context);
    final l = MaterialLocalizations.of(context);
    final int offset = DateUtils.firstDayOffset(month.year, month.month, l);
    final int count = DateUtils.getDaysInMonth(month.year, month.month);
    final List<Widget> cells = [
      for (int i = 0; i < offset; i++) const Expanded(child: SizedBox(height: _row)),
      for (int d = 1; d <= count; d++) Expanded(child: _day(context, DateTime(month.year, month.month, d))),
    ];
    while (cells.length % 7 != 0) {
      cells.add(const Expanded(child: SizedBox(height: _row)));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: FinSpace.page),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: DsSpace.lg, bottom: DsSpace.sm),
          child: Text(l.formatMonthYear(month), style: DsTypography.titleSm.copyWith(color: c.textPrimary)),
        ),
        for (int w = 0; w < cells.length; w += 7) Row(children: cells.sublist(w, w + 7)),
      ]),
    );
  }

  Widget _day(BuildContext context, DateTime d) {
    final c = DsColors.of(context);
    final l = MaterialLocalizations.of(context);
    final bool inPicker = _inPicker(d);
    final bool locked = inPicker && !_days.open(d);
    final bool can = inPicker && _days.selectable(d, _start, _end);
    final bool isStart = _start != null && DateUtils.isSameDay(d, _start);
    final bool isEnd = _end != null && DateUtils.isSameDay(d, _end);
    final bool chosen = isStart || isEnd;
    final bool between = _start != null && _end != null && d.isAfter(_start!) && d.isBefore(_end!);
    final bool today = DateUtils.isSameDay(d, _last);
    final Color accent = c.brand;
    final Color text = chosen ? c.onBrand : (can ? c.textPrimary : c.textDisabled);
    final Widget number = Text(
      l.formatDecimal(d.day),
      style: DsTypography.body.copyWith(color: text, fontWeight: chosen ? FontWeight.w600 : FontWeight.w400, height: 1.1),
    );
    // The band of the range, from the start's centre to the end's.
    Widget? band;
    if (between) {
      band = ColoredBox(color: c.brandSoft);
    } else if (_start != null && _end != null && !DateUtils.isSameDay(_start, _end) && chosen) {
      band = FractionallySizedBox(
        alignment: isStart ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
        widthFactor: 0.5,
        child: ColoredBox(color: c.brandSoft),
      );
    }
    return SizedBox(
      key: StatementRangePicker.dayKey(d),
      height: _row,
      child: Semantics(
        button: can,
        enabled: can,
        selected: chosen,
        label: locked ? '${l.formatFullDate(d)}, ${"Locked".tr}' : l.formatFullDate(d),
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: can ? () => _tap(d) : null,
          child: Stack(alignment: Alignment.center, children: [
            if (band != null) Positioned.fill(top: 4, bottom: 4, child: band),
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: chosen
                  ? BoxDecoration(shape: BoxShape.circle, color: accent)
                  : (today && can ? BoxDecoration(shape: BoxShape.circle, border: Border.all(color: accent)) : null),
              child: locked
                  ? Column(mainAxisSize: MainAxisSize.min, children: [number, Icon(Icons.lock_rounded, size: 10, color: c.textDisabled)])
                  : number,
            ),
          ]),
        ),
      ),
    );
  }
}

/// F74: "Older history is locked — unlock a month for 500 XAF" and "500 XAF
/// per month", under the range picker and in the history when older
/// postings are hidden. [onTap] lists the months to unlock.
class StatementLockBanner extends StatelessWidget {
  /// The price of one month, in [currency] (the wallet's).
  final int price;
  final String currency;
  final VoidCallback onTap;

  const StatementLockBanner({super.key, required this.price, required this.currency, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final String p = FinanceMoney.format(price, currency);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: DsInlineAlert(
        tone: DsTone.info,
        icon: Icons.lock_outline_rounded,
        title: "Older history is locked — unlock a month for @price".trParams({'price': p}),
        message: "@price per month, from your Finance wallet. A month you unlock stays open.".trParams({'price': p}),
        actionLabel: "Choose months".tr,
        onAction: onTap,
      ),
    );
  }
}
