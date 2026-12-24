import 'package:spideliworker/controller/splash_controller.dart';
import 'package:spideliworker/themes/ds/ds.dart';
import 'package:spideliworker/utils/maintenance_mode.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

/// Launch screen, drawn like the native one it follows (`launch_background.xml`,
/// `LaunchScreen.storyboard`) so that the logo does not jump: the app icon's two
/// colours and its logo on the curve between them ([CurvedSplitPainter]), with
/// a quiet spinner while the controller decides where to route.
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
            body: CustomPaint(
              painter: const CurvedSplitPainter(Color(0xFFFFBC00)),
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

/// The splash screen's two colours, split by the curve of the app icon: white
/// above, [color] below. It is the curve the native launch screen draws over
/// its straight half split (`launch_curve.xml`, the `LaunchCurve` band in
/// `LaunchScreen.storyboard`), so nothing moves when this screen takes over:
/// the curve leaves the edges at half height and sags [sag] in the middle, an
/// arc that is round on a 400-wide screen and stretched to other widths. The
/// sag does not grow with the screen, so the logo's words keep their colours
/// on every phone and tablet: "Spideli" ends above the middle and the app's
/// word starts 32 below it. Made with `.qa/logos_22dec/make_icons.py`.
class CurvedSplitPainter extends CustomPainter {
  const CurvedSplitPainter(this.color);

  final Color color;

  /// How far the curve dips below the middle of the screen.
  static const double sag = 24;

  /// The width on which the curve is a circle's arc, and that circle's radius.
  static const double _span = 400;
  static const double _radius = (_span * _span / 4 + sag * sag) / (2 * sag);

  @override
  void paint(Canvas canvas, Size size) {
    final double middle = size.height / 2;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final Path below = Path()
      ..moveTo(0, middle)
      ..arcToPoint(Offset(size.width, middle), radius: Radius.elliptical(_radius * size.width / _span, _radius), clockwise: false)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(below, Paint()..color = color);
  }

  @override
  bool shouldRepaint(CurvedSplitPainter oldDelegate) => oldDelegate.color != color;
}
