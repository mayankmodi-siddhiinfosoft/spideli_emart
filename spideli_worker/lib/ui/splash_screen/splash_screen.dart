import 'package:spideliworker/controller/splash_controller.dart';
import 'package:spideliworker/themes/ds/ds.dart';
import 'package:spideliworker/utils/maintenance_mode.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

/// Launch screen, drawn like the native one it follows (`launch_background.xml`,
/// `LaunchScreen.storyboard`) so that the logo does not jump: the app icon's two
/// colours and its logo on the line between them, with a quiet spinner while the
/// controller decides where to route.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return GetBuilder<SplashController>(
      init: SplashController(),
      // The status bar keeps the last style on a screen that sets none, and the
      // dark icons below are for this white only.
      dispose: (_) {
        SystemChrome.setSystemUIOverlayStyle(
          const SystemUiOverlayStyle(
            statusBarColor: Color(0x40000000),
            statusBarIconBrightness: Brightness.light,
            systemNavigationBarColor: Color(0xFF000000),
            systemNavigationBarIconBrightness: Brightness.light,
          ),
        );
        WidgetsBinding.instance.scheduleFrame();
      },
      builder: (controller) {
        if (controller.offline) return StartOffline(onRetry: controller.redirecting ? null : controller.redirectScreen, error: controller.error);
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.dark,
            systemNavigationBarColor: Color(0xFFFFBC00),
            systemNavigationBarIconBrightness: Brightness.light,
          ),
          child: Scaffold(
            body: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0.5, 0.5], colors: [Colors.white, Color(0xFFFFBC00)]),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Center(
                    child: Semantics(image: true, label: 'spideli'.tr, child: Image.asset("assets/images/splash_logo.png", width: 270)),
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
            ),
          ),
        );
      },
    );
  }
}
