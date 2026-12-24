import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseFirestore;
import 'package:country_code_picker/country_code_picker.dart' show codes;
import 'package:customer/constant/collection_name.dart';
import 'package:customer/constant/constant.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/finance_security.dart';
import 'package:customer/service/finance_region_service.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/email_verification.dart';
import 'package:customer/utils/finance_rules.dart' show ltr;
import 'package:customer/utils/finance_security_rules.dart';
import 'package:customer/utils/mfa_challenge.dart';
import 'package:customer/utils/region_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:customer/screen_ui/finance/finance_pin_screens.dart';

/// The SMS code sheet of two-step verification in the finance identity.
Future<bool?> _financeSheet(Widget child, String title) => finSheet<bool>(title: title, child: child);

String _day(DateTime d) => ltr(DateFormat('dd MMM yyyy').format(d));

// ------------------------------------------------------------- security

/// Two-step verification of Spideli Finance (spec F50): what the screens
/// show and when Finance Home recommends it. The second factor lives in
/// Firebase Authentication only; nothing about it is written to Firestore.
abstract final class FinanceTwoStep {
  /// The status, in the feminine of "la validation" in French (translation keys).
  static const String onKey = 'two_step_on';
  static const String offKey = 'two_step_off';

  /// Texts of spec F50 section 3.4 (translation keys).
  static const String onWith = 'On: a code is sent to @phone when you sign in';
  static const String banner = 'Protect your Finance account: turn on two-step verification.';
  static const String phoneAccount = 'Your sign-in already uses an SMS code. Spideli Finance asks it again when you open Finance.';
  static const String confirmEmailFirst = 'Confirm your e-mail first, then come back.';
  static const String turnedOn = 'Two-step verification is on. We will send you a code when you sign in.';
  static const String lessProtected = 'Your Finance account will be less protected.';

  /// Bumped when it is turned on or off: the banner and the profile follow.
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  /// Whether Finance Home recommends turning it on. Replaced by tests.
  static Future<bool> Function() recommended = _recommended;

  static Future<bool> _recommended() async {
    try {
      final User? user = FinanceReauth.currentUser();
      if (user == null) return false;
      final List<MultiFactorInfo> factors = await user.multiFactor.getEnrolledFactors();
      return FinanceTwoStepRules.recommend(enrolledFactors: factors.length, eligibility: eligibilityOf(user));
    } catch (_) {
      // Unknown: no banner rather than a wrong one.
      return false;
    }
  }

  static MfaEligibility eligibilityOf(User user) =>
      MfaEligibility.of(providerIds: user.providerData.map((p) => p.providerId), email: user.email, emailVerified: user.emailVerified);

  /// Whether the account signs in with its phone number.
  static bool phoneSignIn(User user) => user.providerData.any((p) => p.providerId == 'phone');

  /// What is shown of a factor's number: its last two digits.
  static String shown(MultiFactorInfo f) => MfaPhone.masked(f is PhoneMultiFactorInfo && f.phoneNumber.isNotEmpty ? f.phoneNumber : (f.displayName ?? ''));
}

/// Finance Home: recommends two-step verification while it is off (spec
/// F50 section 2), and opens Finance > Security.
class FinanceTwoStepBanner extends StatefulWidget {
  const FinanceTwoStepBanner({super.key});

  @override
  State<FinanceTwoStepBanner> createState() => _FinanceTwoStepBannerState();
}

class _FinanceTwoStepBannerState extends State<FinanceTwoStepBanner> {
  late Future<bool> _show = FinanceTwoStep.recommended();

  @override
  void initState() {
    super.initState();
    FinanceTwoStep.changes.addListener(_reload);
  }

  @override
  void dispose() {
    FinanceTwoStep.changes.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _show = FinanceTwoStep.recommended();
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _show,
      builder: (context, snap) {
        if (snap.data != true) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.lg),
          child: DsInlineAlert(
            tone: DsTone.info,
            icon: Icons.shield_outlined,
            message: FinanceTwoStep.banner.tr,
            actionLabel: "Turn on".tr,
            onAction: () async {
              await Get.to(() => const FinanceSecurityScreen());
              _reload();
            },
          ),
        );
      },
    );
  }
}

/// Finance > Profile > Security: two-step verification (spec F50 section
/// 3.1): Firebase Auth multi-factor, an SMS code at each sign-in. On (the
/// number that receives the codes, masked) or Off; turning it on confirms
/// the e-mail first when Firebase needs it, then the phone number by SMS;
/// turning it off asks to confirm and sign in again.
///
/// Needs Identity Platform with SMS multi-factor turned on for the Firebase
/// project (it is, since October 2026), and the countries of the regions in
/// its SMS region policy. Firebase does not offer a second factor to
/// accounts that sign in with a phone number: they are told the code is
/// already their sign-in, and asked again when they open Finance.
class FinanceSecurityScreen extends StatefulWidget {
  const FinanceSecurityScreen({super.key});

  /// Sends the e-mail confirmation link (spec F39). Replaced by tests.
  @visibleForTesting
  static Future<bool> Function(User user) sendEmailLink = EmailVerification.sendLink;

  /// "+237", the country of the customer's Finance region, for the number
  /// the form starts with. Replaced by tests.
  @visibleForTesting
  static String Function() regionDial = _regionDial;

  static String _regionDial() {
    try {
      final String iso = (RegionService.regionById(FinanceRegion.currentId)?.countryCode ?? '').trim().toUpperCase();
      if (iso.isEmpty) return '';
      for (final Map<String, String> country in codes) {
        if (country['code'] == iso) return country['dial_code'] ?? '';
      }
    } catch (_) {
      // Regions not loaded: the customer types the code.
    }
    return '';
  }

  @override
  State<FinanceSecurityScreen> createState() => _FinanceSecurityScreenState();
}

/// The signed-in account as the screen shows it.
class _Account {
  final User user;
  final MfaEligibility eligibility;
  final List<MultiFactorInfo> factors;

  const _Account(this.user, this.eligibility, this.factors);

  bool get on => factors.isNotEmpty;
}

class _FinanceSecurityScreenState extends State<FinanceSecurityScreen> {
  late Future<_Account?> _future = _load();

  /// An action is running: its button is disabled.
  bool _busy = false;

  /// What turning it on said about the e-mail (a translation key), shown
  /// until the screen is left.
  String? _emailNote;

  /// Null when nobody is signed in.
  Future<_Account?> _load() async {
    final User? current = FinanceReauth.currentUser();
    if (current == null) return null;
    try {
      // The e-mail may just have been confirmed (link opened in the mail app).
      await current.reload();
    } catch (_) {
      // Offline: the last known state.
    }
    final User user = FinanceReauth.currentUser() ?? current;
    final List<MultiFactorInfo> factors = await user.multiFactor.getEnrolledFactors();
    return _Account(user, FinanceTwoStep.eligibilityOf(user), factors);
  }

  void _refresh() {
    if (mounted) {
      setState(() {
        _future = _load();
      });
    }
  }

  /// Turned on or off: this screen, Finance Home's banner and the profile.
  void _changed() {
    _refresh();
    FinanceTwoStep.changes.value++;
  }

  @override
  Widget build(BuildContext context) {
    return FinScaffold(
      title: "Security".tr,
      body: FutureBuilder<_Account?>(
        future: _future,
        builder: (context, snap) {
          // A refresh keeps the last state on screen instead of a skeleton.
          if (snap.connectionState == ConnectionState.waiting && !snap.hasData) return FinBody(children: [FinState.loading()]);
          if (snap.hasError && !snap.hasData) {
            return FinBody(children: [FinState.error("Could not load your security settings. Check your connection and try again.".tr, onRetry: _refresh)]);
          }
          final _Account? account = snap.data;
          if (account == null) return FinBody(children: [FinState.empty(Icons.lock_outline_rounded, "Sign in to manage the security of your account.".tr)]);
          return _content(context, account);
        },
      ),
    );
  }

  Widget _content(BuildContext context, _Account a) {
    final c = DsColors.of(context);
    final bool on = a.on;
    // Phone-number accounts cannot add a second factor (spec F50 section 3.1.2).
    final bool cannot = !on && a.eligibility == MfaEligibility.unsupportedSignIn;
    return FinBody(children: [
      // F86: the Finance PIN, first: it is what opens Finance day to day.
      const FinancePinSection(),
      const DsGap(DsSpace.lg),
      FinHeader(
        icon: on ? Icons.verified_user_outlined : Icons.shield_outlined,
        overline: "Sign-in security".tr,
        title: "Two-step verification".tr,
        subtitle: on
            ? FinanceTwoStep.onWith.trParams({'phone': ltr(FinanceTwoStep.shown(a.factors.first))})
            : cannot
                ? null
                : FinanceTwoStep.banner.tr,
        status: on ? 'active' : 'off',
        statusLabel: (on ? FinanceTwoStep.onKey : FinanceTwoStep.offKey).tr,
      ),
      if (cannot)
        FinNotice(
          FinanceTwoStep.phoneSignIn(a.user) ? FinanceTwoStep.phoneAccount.tr : MfaErrors.messageKey('unsupported-first-factor').tr,
        ),
      if (!on && _emailNote != null) FinNotice(_emailNote!.tr, title: EmailVerification.title.tr, tone: DsTone.warning),
      if (on)
        FinSection(
          title: "Phone numbers for codes".tr,
          divided: true,
          footnote: "Keep a number you can always receive SMS on. If you lose access to it, contact support.".tr,
          children: [for (final f in a.factors) _factorTile(f)],
        ),
      if (!cannot) ...[
        const DsGap(DsSpace.lg),
        if (on)
          DsButton.dangerTonal(
            label: "Turn off two-step verification".tr,
            icon: Icons.lock_open_rounded,
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : () => _turnOff(a),
          )
        else
          DsButton.primary(
            label: "Turn on two-step verification".tr,
            icon: Icons.lock_outline_rounded,
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : () => _turnOn(a),
          ),
      ],
      FinSection(
        title: "Good to know".tr,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: DsSpace.sm),
            child: Text(
              "The code is asked when you sign in and when you confirm a sensitive action. Spideli never asks for it by phone, SMS or email: never share it.".tr,
              style: DsTypography.bodySm.copyWith(color: c.textSecondary),
            ),
          ),
        ],
      ),
    ]);
  }

  /// A number that receives the codes: shown masked, read only.
  Widget _factorTile(MultiFactorInfo f) {
    final DateTime? added = MfaPhone.enrolledAt(f.enrollmentTimestamp);
    return FinListTile(
      icon: Icons.sms_outlined,
      iconTone: DsTone.success,
      title: ltr(FinanceTwoStep.shown(f)),
      subtitle: added == null ? null : '${"Added on".tr} ${_day(added)}',
    );
  }

  // ── Turn on ───────────────────────────────────────────────────────────

  Future<void> _turnOn(_Account a) async {
    setState(() => _busy = true);
    try {
      // Firebase adds a second factor only to a confirmed e-mail (spec F50
      // section 3.1.1): the link is sent, and the customer comes back.
      if (a.eligibility == MfaEligibility.emailUnverified && !await _emailConfirmedNow(a.user)) {
        final bool sent = await FinanceSecurityScreen.sendEmailLink(a.user);
        if (mounted) setState(() => _emailNote = sent ? FinanceTwoStep.confirmEmailFirst : EmailVerification.resendFailed);
        return;
      }
      if (mounted) setState(() => _emailNote = null);
      final String? phone = await finSheet<String>(
        title: "Add a phone number".tr,
        child: _PhoneForm(
          initial: MfaPhone.prefill(countryCode: Constant.userModel?.countryCode, number: Constant.userModel?.phoneNumber, regionDial: FinanceSecurityScreen.regionDial()),
        ),
      );
      if (phone == null || !mounted) return;
      await _enrollPhone(phone, retried: false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    _changed();
  }

  /// Whether Firebase says the e-mail is confirmed now; offline, the last known answer.
  Future<bool> _emailConfirmedNow(User user) async {
    try {
      await user.reload();
    } catch (_) {
      // Offline.
    }
    return (FinanceReauth.currentUser() ?? user).emailVerified;
  }

  Future<void> _enrollPhone(String phone, {required bool retried}) async {
    // Firebase adds a second factor only after a recent sign-in.
    if (!await FinanceReauth.confirm(force: retried)) return;
    final User? user = FinanceReauth.currentUser();
    if (user == null) return;
    try {
      final MultiFactorSession session = await user.multiFactor.getSession();
      final bool done = await MfaChallenge.verifyBySms(
        session: session,
        phoneNumber: phone,
        title: "Confirm your phone number".tr,
        sheet: _financeSheet,
        complete: (credential) async {
          try {
            await user.multiFactor.enroll(PhoneMultiFactorGenerator.getAssertion(credential), displayName: MfaPhone.displayName);
            return null;
          } on FirebaseAuthException catch (e) {
            return MfaErrors.messageKey(e.code);
          }
        },
      );
      if (done) ShowToastDialog.showToast(FinanceTwoStep.turnedOn.tr);
    } on FirebaseAuthException catch (e) {
      // The sign-in was not recent enough after all: confirm it is the user, once.
      if (MfaErrors.normalize(e.code) == 'requires-recent-login' && !retried) return _enrollPhone(phone, retried: true);
      // Which Firebase setting is missing, for whoever reads the device log.
      debugPrint("Two-step verification not started: ${e.code}: ${e.message}");
      ShowToastDialog.showToast(MfaErrors.messageKey(e.code, message: e.message).tr);
    } catch (_) {
      ShowToastDialog.showToast(MfaErrors.fallback.tr);
    }
  }

  // ── Turn off ──────────────────────────────────────────────────────────

  Future<void> _turnOff(_Account a) async {
    final bool ok = await finConfirm(
      title: "Turn off two-step verification?".tr,
      message: FinanceTwoStep.lessProtected.tr,
      confirmLabel: "Turn off".tr,
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await _unenroll([...a.factors], retried: false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    _changed();
  }

  /// Removes every number that receives codes (one, unless added before
  /// spec F50), after confirming it is the customer.
  Future<void> _unenroll(List<MultiFactorInfo> left, {required bool retried}) async {
    // Firebase removes a second factor only after a recent sign-in.
    if (!await FinanceReauth.confirm(force: retried)) return;
    final User? user = FinanceReauth.currentUser();
    if (user == null) return;
    String message;
    ShowToastDialog.showLoader("Please wait...".tr);
    try {
      while (left.isNotEmpty) {
        await user.multiFactor.unenroll(factorUid: left.first.uid);
        left.removeAt(0);
      }
      message = "Two-step verification is off.";
    } on FirebaseAuthException catch (e) {
      final String code = MfaErrors.normalize(e.code);
      if (code == 'requires-recent-login' && !retried) {
        ShowToastDialog.closeLoader();
        return _unenroll(left, retried: true);
      }
      // Firebase ends the sessions that used a removed factor: this phone
      // has to sign in again.
      message = code != 'user-token-expired'
          ? MfaErrors.messageKey(e.code)
          : left.length <= 1
              ? "Two-step verification is off. Sign in again to continue."
              : "Sign in again to continue.";
    } catch (_) {
      message = MfaErrors.fallback;
    }
    ShowToastDialog.closeLoader();
    ShowToastDialog.showToast(message.tr);
  }
}

/// The number that receives the codes: international format, prefilled
/// from the profile (the country of the region when it has none).
class _PhoneForm extends StatefulWidget {
  final String initial;

  const _PhoneForm({required this.initial});

  @override
  State<_PhoneForm> createState() => _PhoneFormState();
}

class _PhoneFormState extends State<_PhoneForm> {
  late final TextEditingController _phone = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  void _submit() {
    final String? phone = MfaPhone.normalize(_phone.text);
    if (phone == null) {
      setState(() => _error = "Enter a valid phone number with its country code.");
      return;
    }
    Navigator.of(context).pop(phone);
  }

  @override
  Widget build(BuildContext context) {
    final c = DsColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text("We send a code to this number now, then at each sign-in.".tr, style: DsTypography.body.copyWith(color: c.textSecondary)),
        const DsGap(DsSpace.md),
        DsTextField(
          label: "Phone number".tr,
          hint: "+237 6 12 34 56 78",
          helper: "With the country code, for example +237.".tr,
          controller: _phone,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.done,
          prefixIcon: Icons.smartphone_rounded,
          autofocus: true,
          autofillHints: const [AutofillHints.telephoneNumber],
          errorText: _error?.tr,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _submit(),
        ),
        DsButton.primary(label: "Send the code".tr, icon: Icons.send_rounded, expand: true, onPressed: _submit),
      ],
    );
  }
}

// -------------------------------------------------------- notifications

/// Finance > Profile > Notifications: what Spideli Finance sends by push,
/// SMS and email, per category, saved to `users/{uid}.financeNotificationPrefs`
/// (the user's own document, that field only). Security notices are always
/// sent and are not a choice.
class FinanceNotificationsScreen extends StatefulWidget {
  const FinanceNotificationsScreen({super.key});

  @override
  State<FinanceNotificationsScreen> createState() => _FinanceNotificationsScreenState();
}

class _FinanceNotificationsScreenState extends State<FinanceNotificationsScreen> {
  Stream<Map<String, dynamic>>? _profile;

  /// The choices being saved, shown until the save is done.
  Map<String, Map<String, bool>>? _saving;

  @override
  void initState() {
    super.initState();
    if (FinanceService.uid.isNotEmpty) _profile = FinanceService.myProfile();
  }

  @override
  Widget build(BuildContext context) {
    final stream = _profile;
    return FinScaffold(
      title: "Notifications".tr,
      body: stream == null
          ? FinBody(children: [FinState.empty(Icons.notifications_off_outlined, "Sign in to choose your notifications.".tr)])
          : StreamBuilder<Map<String, dynamic>>(
              stream: stream,
              builder: (context, snap) {
                final Map<String, Map<String, bool>>? saving = _saving;
                if (saving == null && snap.hasError) {
                  return FinBody(children: [
                    FinState.error("Could not load your preferences. Check your connection and try again.".tr, onRetry: () {
                      FinanceService.retry();
                      setState(() {});
                    }),
                  ]);
                }
                if (saving == null && !snap.hasData) return FinBody(children: [FinState.loading()]);
                final prefs = saving ?? FinanceNotificationPrefs.resolve(snap.data?[FinanceNotificationPrefs.field]);
                return FinBody(children: [
                  DsInlineAlert(
                    tone: DsTone.info,
                    icon: Icons.lock_outline_rounded,
                    title: "Security notices are always sent".tr,
                    message: "New sign-ins, password and two-step verification changes: you always receive them, whatever you choose here.".tr,
                  ),
                  for (final channel in FinanceNotificationPrefs.channels)
                    FinSection(
                      title: _channelTitle(channel).tr,
                      footnote: _channelNote(channel).tr,
                      divided: true,
                      children: [for (final category in FinanceNotificationPrefs.categories) _toggle(context, prefs, channel, category)],
                    ),
                ]);
              },
            ),
    );
  }

  Widget _toggle(BuildContext context, Map<String, Map<String, bool>> prefs, String channel, String category) {
    final c = DsColors.of(context);
    final (String title, String about) = _category(channel, category);
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      value: prefs[channel]?[category] ?? false,
      title: Text(title.tr, style: DsTypography.bodyStrong.copyWith(color: c.textPrimary)),
      subtitle: Text(about.tr, style: DsTypography.caption.copyWith(color: c.textSecondary)),
      onChanged: (on) => _save(prefs, channel, category, on),
    );
  }

  /// Saves the whole preferences (that field only) at once, so the admin's
  /// senders always read a complete map.
  Future<void> _save(Map<String, Map<String, bool>> current, String channel, String category, bool on) async {
    final next = FinanceNotificationPrefs.withChoice(current, channel, category, on);
    setState(() => _saving = next);
    try {
      await FirebaseFirestore.instance.collection(CollectionName.users).doc(FinanceService.uid).update({FinanceNotificationPrefs.field: next});
    } catch (_) {
      if (!mounted) return;
      ShowToastDialog.showToast("Could not save your choice. Check your connection and try again.".tr);
      // Back to what is saved (unless a newer choice is on its way).
      if (identical(_saving, next)) setState(() => _saving = null);
      return;
    }
    if (mounted && identical(_saving, next)) setState(() => _saving = null);
  }

  static String _channelTitle(String channel) => switch (channel) {
        FinanceNotificationPrefs.push => "Push notifications",
        FinanceNotificationPrefs.sms => "SMS",
        _ => "Email",
      };

  static String _channelNote(String channel) => switch (channel) {
        FinanceNotificationPrefs.push => "On this phone, when notifications are allowed for Spideli.",
        FinanceNotificationPrefs.sms => "Sent to the phone number of your profile.",
        _ => "Sent to the email address of your profile.",
      };

  /// A category's name and what it covers (translation keys); by email,
  /// payments are the receipts.
  static (String, String) _category(String channel, String category) => switch (category) {
        FinanceNotificationPrefs.payments => (
            "Payments and transfers",
            channel == FinanceNotificationPrefs.email ? "Receipts of your payments, transfers and bills" : "Money received and sent, bills, deposits and withdrawals",
          ),
        FinanceNotificationPrefs.groups => ("Savings and tontines", "Contributions due, payouts and invitations"),
        FinanceNotificationPrefs.loans => ("Loans", "Votes, funding and repayments due"),
        FinanceNotificationPrefs.investments => ("Investments", "Orders, redemptions and reports"),
        FinanceNotificationPrefs.insurance => ("Insurance", "Quotes, premiums due and claims"),
        _ => ("News and markets", "Market updates and Spideli Finance news"),
      };
}
