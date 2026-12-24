import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_security.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/finance_pin_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

/// F86 (24 Dec 2026): the Spideli Finance PIN (FinancePinRules).
///
/// - Opening Finance: with a PIN, it is asked every time, in place of the
///   12-hour identity check of spec F50 (no SMS code).
/// - Money leaving the Finance wallet (a wallet or pocket payment, a
///   withdrawal): the pay sheet asks it after "Confirm", unless the customer
///   signed in again for this payment a moment ago.
/// - "Forgot PIN?": the customer confirms it is them the way they signed in
///   (password, SMS code, Google...), then chooses a new PIN.
abstract final class FinancePin {
  static const String openWhy = 'Enter your Finance PIN to open Spideli Finance.';
  static const String payWhy = 'Enter your Finance PIN to confirm.';
  static const String forgotWhy = 'Confirm it is you to choose a new Finance PIN.';
  static const String currentWhy = 'Enter your current Finance PIN.';
  static const String removeWhy = 'Enter your Finance PIN to remove it.';

  /// Set, changed or removed: the security screen and Finance Home's banner.
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static String? _uid() {
    try {
      return FinanceReauth.currentUser()?.uid;
    } catch (_) {
      // Firebase not started (tests): nobody to ask.
      return null;
    }
  }

  /// The signed-in customer has a PIN on this phone.
  static bool get isOn {
    final String? uid = _uid();
    return uid != null && FinancePinStore.isSet(uid);
  }

  /// The PIN page; true when the PIN was entered or set. Replaced by tests.
  static Future<bool?> Function(FinancePinMode mode, {String? why}) openPage = _openPage;

  static Future<bool?> _openPage(FinancePinMode mode, {String? why}) async =>
      await Get.to<bool>(() => FinancePinScreen(mode: mode, why: why), fullscreenDialog: true, preventDuplicates: false);

  /// True when the PIN was entered, or there is none to ask.
  static Future<bool> ask({String why = payWhy}) async {
    final String? uid = _uid();
    if (uid == null || !FinancePinStore.isSet(uid)) return true;
    return await openPage(FinancePinMode.enter, why: why) == true;
  }

  /// When the customer last signed in again (FinanceReauth): the payment
  /// that asked for it does not ask the PIN as well.
  static DateTime? _reauthAt;
  static DateTime Function() clock = DateTime.now;
  static const Duration justSignedIn = Duration(minutes: 2);

  static void markSignedInAgain() => _reauthAt = clock();

  /// Before money leaves the Finance wallet.
  static Future<bool> forPayment() async {
    final DateTime? at = _reauthAt;
    _reauthAt = null;
    if (at != null && clock().difference(at) < justSignedIn) return true;
    return ask(why: payWhy);
  }

  /// Chooses a PIN (a new one replaces the old one).
  static Future<bool> setUp() async {
    if (_uid() == null) return false;
    final bool ok = await openPage(FinancePinMode.create) == true;
    if (ok) changes.value++;
    return ok;
  }

  /// "Forgot PIN?": the old PIN stays until the new one is saved.
  static Future<bool> forgot() async {
    if (!await FinanceReauth.confirm(force: true, why: forgotWhy)) return false;
    return setUp();
  }

  static Future<bool> change() async {
    if (!await ask(why: currentWhy)) return false;
    return setUp();
  }

  static Future<bool> remove() async {
    final String? uid = _uid();
    if (uid == null) return false;
    if (!await ask(why: removeWhy)) return false;
    await FinancePinStore.remove(uid);
    changes.value++;
    ShowToastDialog.showToast("Your Finance PIN is removed.".tr);
    return true;
  }
}

enum FinancePinMode { enter, create }

/// The PIN page: four dots and a keypad of its own (no phone keyboard).
class FinancePinScreen extends StatefulWidget {
  final FinancePinMode mode;

  /// What it is for (a translation key), when entering it.
  final String? why;

  const FinancePinScreen({super.key, required this.mode, this.why});

  @override
  State<FinancePinScreen> createState() => _FinancePinScreenState();
}

class _FinancePinScreenState extends State<FinancePinScreen> {
  String _entry = '';
  String? _first;
  String? _error;
  bool _busy = false;
  bool _blocked = false;

  String? get _uid => FinancePin._uid();

  @override
  void initState() {
    super.initState();
    final String? uid = _uid;
    if (widget.mode == FinancePinMode.enter && uid != null && FinancePinRules.blocked(FinancePinStore.fails(uid))) {
      _blocked = true;
      _error = "Too many wrong PINs. Tap “Forgot PIN?” to choose a new one.";
    }
  }

  bool get _confirming => widget.mode == FinancePinMode.create && _first != null;

  String get _title => widget.mode == FinancePinMode.enter
      ? "Finance PIN"
      : _confirming
          ? "Confirm your Finance PIN"
          : "Choose your Finance PIN";

  String get _message => widget.mode == FinancePinMode.enter
      ? (widget.why ?? FinancePin.payWhy)
      : _confirming
          ? "Enter the same 4 digits again."
          : "4 digits to open Spideli Finance and confirm payments, without an SMS code. Avoid 1111 or 1234.";

  void _tap(String digit) {
    if (_busy || _blocked || _entry.length >= FinancePinRules.length) return;
    HapticFeedback.selectionClick();
    setState(() {
      _entry += digit;
      if (_entry.length == 1) _error = null;
    });
    if (_entry.length == FinancePinRules.length) _submit();
  }

  void _erase() {
    if (_busy || _entry.isEmpty) return;
    setState(() => _entry = _entry.substring(0, _entry.length - 1));
  }

  Future<void> _submit() async {
    final String? uid = _uid;
    if (uid == null) {
      Navigator.of(context).pop(false);
      return;
    }
    final String pin = _entry;
    if (widget.mode == FinancePinMode.enter) {
      setState(() => _busy = true);
      final FinancePinCheck check = await FinancePinStore.check(uid, pin);
      if (!mounted) return;
      if (check.ok) {
        Navigator.of(context).pop(true);
        return;
      }
      HapticFeedback.heavyImpact();
      setState(() {
        _busy = false;
        _entry = '';
        _blocked = check.blocked;
        _error = check.blocked ? "Too many wrong PINs. Tap “Forgot PIN?” to choose a new one." : FinancePinTexts.wrong(check.triesLeft);
      });
      return;
    }
    if (_first == null) {
      if (FinancePinRules.tooEasy(pin)) {
        setState(() {
          _entry = '';
          _error = "This PIN is too easy to guess. Choose another one.";
        });
        return;
      }
      setState(() {
        _first = pin;
        _entry = '';
        _error = null;
      });
      return;
    }
    if (pin != _first) {
      HapticFeedback.heavyImpact();
      setState(() {
        _first = null;
        _entry = '';
        _error = "The two PINs are different. Choose your PIN again.";
      });
      return;
    }
    setState(() => _busy = true);
    await FinancePinStore.save(uid, pin);
    if (!mounted) return;
    ShowToastDialog.showToast("Your Finance PIN is set.".tr);
    Navigator.of(context).pop(true);
  }

  Future<void> _forgot() async {
    if (_busy) return;
    final bool ok = await FinancePin.forgot();
    if (ok && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    return FinScaffold(
      title: _title.tr,
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.xl, vertical: DsSpace.lg),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight - 2 * DsSpace.lg),
              child: IntrinsicHeight(
                child: Column(
                  children: [
              const DsGap(DsSpace.lg),
              Icon(Icons.lock_outline_rounded, size: 40, color: c.brand),
              const DsGap(DsSpace.md),
              Text(_message.tr, key: const Key('pin_message'), textAlign: TextAlign.center, style: DsTypography.body.copyWith(color: c.textSecondary)),
              const DsGap(DsSpace.xl),
              _Dots(filled: _entry.length, error: _error != null && _entry.isEmpty),
              const DsGap(DsSpace.md),
              SizedBox(
                height: 40,
                child: _error == null
                    ? null
                    : Text(_error!.tr, key: const Key('pin_error'), textAlign: TextAlign.center, style: DsTypography.bodySm.copyWith(color: c.danger)),
              ),
              if (widget.mode == FinancePinMode.enter)
                TextButton(key: const Key('pin_forgot'), onPressed: _busy ? null : _forgot, child: Text("Forgot PIN?".tr)),
              const Spacer(),
              _Keypad(enabled: !_busy && !_blocked, onDigit: _tap, onErase: _erase),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Texts with a number in them.
abstract final class FinancePinTexts {
  static const String wrongOne = 'Wrong PIN. 1 try left.';
  // Arabic has its own word for two (محاولتان).
  static const String wrongTwo = 'Wrong PIN. 2 tries left.';
  static const String wrongMany = 'Wrong PIN. @count tries left.';

  static String wrong(int triesLeft) => switch (triesLeft) {
        1 => wrongOne,
        2 => wrongTwo,
        _ => wrongMany.trParams({'count': '$triesLeft'}),
      };
}

class _Dots extends StatelessWidget {
  final int filled;
  final bool error;

  const _Dots({required this.filled, required this.error});

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    return Semantics(
      label: '$filled / ${FinancePinRules.length}',
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (int i = 0; i < FinancePinRules.length; i++)
            Container(
              key: Key('pin_dot_$i'),
              margin: const EdgeInsets.symmetric(horizontal: DsSpace.sm),
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i < filled ? c.brand : Colors.transparent,
                border: Border.all(color: error ? c.danger : (i < filled ? c.brand : c.borderStrong), width: 2),
              ),
            ),
        ],
      ),
    );
  }
}

class _Keypad extends StatelessWidget {
  final bool enabled;
  final ValueChanged<String> onDigit;
  final VoidCallback onErase;

  const _Keypad({required this.enabled, required this.onDigit, required this.onErase});

  @override
  Widget build(BuildContext context) {
    Widget row(List<Widget> keys) => Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: keys);
    Widget digit(String d) => _Key(key: Key('pin_key_$d'), label: d, enabled: enabled, onTap: () => onDigit(d));
    return Directionality(
      // Digits keep the phone keypad's order in Arabic too.
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          row([digit('1'), digit('2'), digit('3')]),
          row([digit('4'), digit('5'), digit('6')]),
          row([digit('7'), digit('8'), digit('9')]),
          row([
            const SizedBox(width: _Key.size, height: _Key.size),
            digit('0'),
            _Key(key: const Key('pin_key_erase'), icon: Icons.backspace_outlined, semanticLabel: "Delete".tr, enabled: enabled, onTap: onErase),
          ]),
        ],
      ),
    );
  }
}

class _Key extends StatelessWidget {
  static const double size = 72;

  final String? label;
  final IconData? icon;
  final String? semanticLabel;
  final bool enabled;
  final VoidCallback onTap;

  const _Key({super.key, this.label, this.icon, this.semanticLabel, required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    final Color fg = enabled ? c.textPrimary : c.textSecondary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
      child: Semantics(
        button: true,
        label: semanticLabel ?? label,
        child: Material(
          color: label == null ? Colors.transparent : c.surfaceRaised,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: enabled ? onTap : null,
            child: SizedBox(
              width: size,
              height: size,
              child: Center(
                child: label != null
                    ? Text(label!, style: DsTypography.headline.copyWith(color: fg))
                    : Icon(icon, color: fg),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Finance > Profile > Security: the PIN's own section.
class FinancePinSection extends StatefulWidget {
  const FinancePinSection({super.key});

  @override
  State<FinancePinSection> createState() => _FinancePinSectionState();
}

class _FinancePinSectionState extends State<FinancePinSection> {
  @override
  void initState() {
    super.initState();
    FinancePin.changes.addListener(_changed);
  }

  @override
  void dispose() {
    FinancePin.changes.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final bool on = FinancePin.isOn;
    return FinSection(
      title: "Finance PIN".tr,
      divided: true,
      footnote: "The PIN stays on this phone. Spideli never asks for it by phone, SMS or email: never share it.".tr,
      children: on
          ? [
              FinListTile(
                key: const Key('pin_change'),
                icon: Icons.password_rounded,
                iconTone: DsTone.success,
                title: "Change PIN".tr,
                subtitle: "Asked when you open Spideli Finance and confirm a payment.".tr,
                onTap: FinancePin.change,
              ),
              FinListTile(
                key: const Key('pin_remove'),
                icon: Icons.lock_open_rounded,
                iconTone: DsTone.danger,
                title: "Remove PIN".tr,
                onTap: FinancePin.remove,
              ),
            ]
          : [
              FinListTile(
                key: const Key('pin_set_up'),
                icon: Icons.pin_outlined,
                iconTone: DsTone.info,
                title: "Set up a PIN".tr,
                subtitle: "Open Spideli Finance and confirm payments with 4 digits, without an SMS code.".tr,
                onTap: FinancePin.setUp,
              ),
            ],
    );
  }
}

/// Finance Home: recommends a PIN while there is none.
class FinancePinBanner extends StatefulWidget {
  const FinancePinBanner({super.key});

  @override
  State<FinancePinBanner> createState() => _FinancePinBannerState();
}

class _FinancePinBannerState extends State<FinancePinBanner> {
  @override
  void initState() {
    super.initState();
    FinancePin.changes.addListener(_changed);
  }

  @override
  void dispose() {
    FinancePin.changes.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (FinancePin._uid() == null || FinancePin.isOn) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpace.lg),
      child: DsInlineAlert(
        key: const Key('pin_banner'),
        tone: DsTone.info,
        icon: Icons.pin_outlined,
        message: "Set a Finance PIN to open Spideli Finance and confirm payments without an SMS code.".tr,
        actionLabel: "Set up".tr,
        onAction: FinancePin.setUp,
      ),
    );
  }
}
