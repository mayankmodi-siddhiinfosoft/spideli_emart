import 'package:customer/screen_ui/auth_screens/sign_up_screen.dart';
import 'package:customer/screen_ui/auth_screens/widgets/auth_language_button.dart';
import 'package:customer/screen_ui/auth_screens/widgets/auth_shell.dart';
import 'package:customer/screen_ui/location_enable_screens/location_permission_screen.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/social_sign_in.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import '../../controllers/login_controller.dart';
import 'package:get/get.dart';
import 'forgot_password_screen.dart';
import 'mobile_login_screen.dart';

class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return GetX<LoginController>(
      init: LoginController(),
      builder: (controller) {
        final c = context.dsColors;
        final t = context.dsText;
        final passwordHidden = controller.passwordVisible.value;
        // Read here, inside the tracked builder, so the messages under the
        // fields appear and clear as the controller sets them.
        final String? emailError = controller.emailError.value;
        final String? passwordError = controller.passwordError.value;
        // Not dart:io's Platform, which throws on the web.
        final bool showApple = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
        return AuthScaffold(
          eyebrow: "Welcome back".tr,
          title: "Log in to explore your all in one vendor app favourites and shop effortlessly.".tr,
          icon: Icons.lock_open_rounded,
          actions: [const AuthLanguageButton(), AuthSkipButton(onPressed: () => Get.to(() => LocationPermissionScreen()))],
          footer: AuthFooterLink(
            text: "Didn't have an account? ".tr,
            linkText: "Sign up".tr,
            recognizer: TapGestureRecognizer()
              ..onTap = () {
                Get.offAll(() => const SignUpScreen());
              },
          ),
          children: [
            DsCard(
              padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.lg, DsSpace.lg, DsSpace.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DsTextField(
                    label: "Email Address*".tr,
                    hint: "Enter email address".tr,
                    controller: controller.emailController.value,
                    focusNode: controller.emailFocusNode,
                    prefixIcon: Icons.mail_outline_rounded,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.email],
                    errorText: emailError?.tr,
                    onChanged: controller.onEmailChanged,
                  ),
                  AuthPasswordField(
                    label: "Password*".tr,
                    hint: "Enter password".tr,
                    controller: controller.passwordController.value,
                    focusNode: controller.passwordFocusNode,
                    obscured: passwordHidden,
                    errorText: passwordError?.tr,
                    onChanged: controller.onPasswordChanged,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => controller.loginWithEmail(),
                    onToggle: () {
                      controller.passwordVisible.value = !controller.passwordVisible.value;
                    },
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Get.to(() => const ForgotPasswordScreen()),
                      style: TextButton.styleFrom(minimumSize: const Size(0, 44), foregroundColor: c.brandStrong),
                      child: Text("Forgot Password".tr, style: t.label.withColor(c.brandStrong)),
                    ),
                  ),
                ],
              ),
            ),
            const DsGap(DsSpace.xl),
            DsButton.primary(label: "Log in".tr, size: DsButtonSize.lg, expand: true, onPressed: controller.loginWithEmail),
            const DsGap(DsSpace.sm),
            DsDivider(label: "or continue with".tr, spacing: DsSpace.xl),
            AuthAltButton(
              label: "Mobile number".tr,
              icon: Icon(Icons.smartphone_rounded, size: 20, color: c.textPrimary),
              onPressed: () => Get.to(() => const MobileLoginScreen()),
            ),
            const DsGap(DsSpace.md),
            Row(
              children: [
                Expanded(
                  child: AuthAltButton(
                    label: "Continue with Google".tr,
                    icon: SvgPicture.asset("assets/icons/ic_google.svg", width: 20, height: 20),
                    onPressed: () async {
                      controller.loginWithGoogle();
                    },
                  ),
                ),
                showApple ? const DsGap(DsSpace.md) : const SizedBox(),
                showApple
                    ? Expanded(
                      child: AuthAltButton(
                        label: "Continue with Apple".tr,
                        icon: SvgPicture.asset("assets/icons/ic_apple.svg", width: 20, height: 20),
                        onPressed: () async {
                          controller.loginWithApple();
                        },
                      ),
                    )
                    : const SizedBox(),
              ],
            ),
            // Only when the admin turned LinkedIn on (settings/authProviders).
            LinkedInSignInButton(onPressed: controller.loginWithLinkedIn),
          ],
        );
      },
    );
  }
}
