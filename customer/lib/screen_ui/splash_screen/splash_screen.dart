import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../constant/assets.dart';
import '../../controllers/splash_controller.dart';
import '../../utils/maintenance_mode.dart';
import '../../themes/ds/ds.dart';

/// Launch screen, drawn like the native one it follows (`launch_background.xml`,
/// `LaunchScreen.storyboard`) so that the logo does not jump: the logo on black,
/// as on the app icon.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return GetBuilder<SplashController>(
      init: SplashController(),
      builder: (controller) {
        if (controller.offline) return StartOffline(onRetry: controller.redirecting ? null : controller.redirectScreen, error: controller.error);
        return Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: Semantics(image: true, label: "spideli".tr, child: Image.asset(AppAssets.icAppLogo, width: 270)),
              ),
              const SafeArea(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: DsSpace.huge),
                    child: DsSpinner(size: 22, color: Colors.white),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
