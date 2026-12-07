import 'package:vendor/utils/maintenance_mode.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:vendor/controller/splash_controller.dart';
import 'package:vendor/themes/ds/ds.dart';

/// Brand splash, drawn like the native launch screen it follows
/// (`launch_background.xml`, `LaunchScreen.storyboard`) so that the logo does
/// not jump: the app icon's two colours and its logo on the line between them.
/// All routing decisions live in [SplashController]; this widget only paints.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return GetBuilder<SplashController>(
      init: SplashController(),
      // The status bar keeps the last style on a screen that sets none, and the
      // dark icons below are for this white only.
      dispose: (_) {
        SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light.copyWith(statusBarColor: const Color(0x40000000)));
        WidgetsBinding.instance.scheduleFrame();
      },
      builder: (controller) {
        if (controller.offline) return StartOffline(onRetry: controller.redirecting ? null : controller.redirectScreen, error: controller.error);
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.dark,
            statusBarBrightness: Brightness.light,
            systemNavigationBarColor: Color(0xFFE51E23),
            systemNavigationBarIconBrightness: Brightness.light,
          ),
          child: Scaffold(
            body: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0.5, 0.5], colors: [Colors.white, Color(0xFFE51E23)]),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Center(
                    child: Semantics(image: true, label: "Welcome to spideli Store".tr, child: Image.asset("assets/images/splash_logo.png", width: 270)),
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
