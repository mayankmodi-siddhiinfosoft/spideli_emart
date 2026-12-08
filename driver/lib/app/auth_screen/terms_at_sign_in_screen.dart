import 'package:driver/app/terms_and_condition/terms_and_condition_screen.dart';
import 'package:driver/constant/show_toast_dialog.dart';
import 'package:driver/controllers/dash_board_controller.dart';
import 'package:driver/models/user_model.dart';
import 'package:driver/services/driver_sign_in.dart';
import 'package:driver/services/terms_at_sign_in.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/widget/terms_acceptance.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// F51: the Terms and Conditions and the Privacy Policy, accepted once by a
/// driver whose account has none on record ([TermsAtSignIn]). Shown at
/// sign-in or app start in place of the dashboard, which opens once the box
/// is ticked and the acceptance saved. "Log out" leaves without accepting.
class TermsAtSignInScreen extends StatefulWidget {
  const TermsAtSignInScreen({super.key, required this.user});

  /// The driver who signed in, as their dashboard opens.
  final UserModel user;

  static const String heading = 'Before you continue';
  static const String explanation = 'Please read and accept the Terms and Conditions and the Privacy Policy to keep using the app.';

  /// Opens the driver's dashboard. Replaced in tests.
  @visibleForTesting
  static void Function(UserModel user) openDashboard = DriverSignIn.openDashboard;

  /// Logs out to the login screen. Replaced in tests.
  @visibleForTesting
  static Future<void> Function() logOut = DriverSessions.signOutToLogin;

  @override
  State<TermsAtSignInScreen> createState() => _TermsAtSignInScreenState();
}

class _TermsAtSignInScreenState extends State<TermsAtSignInScreen> {
  bool _accepted = false;
  bool _saving = false;

  void _openTerms() => Get.to(() => DsScaffold(title: TermsAcceptance.terms.tr, body: const TermsAndConditionScreen()));

  void _openPrivacy() => Get.to(() => DsScaffold(title: TermsAcceptance.privacy.tr, body: const TermsAndConditionScreen(type: "privacy")));

  Future<void> _continue() async {
    if (_saving) return;
    if (!_accepted) {
      ShowToastDialog.showToast(TermsAcceptance.required.tr);
      return;
    }
    setState(() => _saving = true);
    final bool saved = await TermsAtSignIn.save(widget.user.id ?? '');
    if (!mounted) return;
    setState(() => _saving = false);
    if (!saved) {
      ShowToastDialog.showToast("Something went wrong. Please try again.".tr);
      return;
    }
    TermsAtSignInScreen.openDashboard(widget.user);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    return DsScaffold(
      title: TermsAcceptance.terms.tr,
      showBack: false,
      body: ListView(
        padding: const EdgeInsets.all(DsSpace.lg),
        children: [
          const Align(alignment: AlignmentDirectional.centerStart, child: DsIconWell(icon: Icons.verified_user_outlined, size: 56)),
          const DsGap(DsSpace.lg),
          Semantics(header: true, child: Text(TermsAtSignInScreen.heading.tr, style: t.headline)),
          const DsGap(DsSpace.sm),
          Text(TermsAtSignInScreen.explanation.tr, style: t.bodySecondary),
          const DsGap(DsSpace.lg),
          DsCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                DsListTile(leadingIcon: Icons.description_outlined, title: TermsAcceptance.terms.tr, showChevron: true, onTap: _openTerms),
                DsListTile(leadingIcon: Icons.privacy_tip_outlined, title: TermsAcceptance.privacy.tr, showChevron: true, onTap: _openPrivacy),
              ],
            ),
          ),
          const DsGap(DsSpace.xl),
          TermsAcceptanceBox(
            accepted: _accepted,
            onChanged: (value) => setState(() => _accepted = value),
            onOpenTerms: _openTerms,
            onOpenPrivacy: _openPrivacy,
          ),
        ],
      ),
      bottomBar: DsStickyBar(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DsButton.primary(label: "Continue".tr, icon: Icons.check_rounded, expand: true, loading: _saving, onPressed: _continue),
            const DsGap(DsSpace.sm),
            DsButton.ghost(label: "Log out".tr, expand: true, onPressed: _saving ? null : () => TermsAtSignInScreen.logOut()),
          ],
        ),
      ),
    );
  }
}
