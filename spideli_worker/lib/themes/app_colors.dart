import 'package:flutter/material.dart';

class AppColors {
  static const Color colorAccent = Color(0xFF8fd468);

  /// The brand: the yellow of the Workers logo (Dec 2026 logos). The client
  /// wants the app to match its logo, so the admin's colour setting
  /// (`globalSettings.worker_app_color`) is no longer applied. The yellow is
  /// light: text on it is dark (`c.onBrand`), and yellow words on a surface
  /// use `c.brandStrong`.
  static const Color logoBrand = Color(0xFFFFBC00);

  /// The brand every screen reads (`context.dsColors.brand`).
  static Color colorPrimary = logoBrand;
  static const Color colorDark = Color(0xFF191A1C);
  static const Color colorWhite = Color(0xFFFFFFFF);
  static const Color facebookButtonColor = Color(0xFF415893);
  static const Color darkContainerBorderColor = Color(0xff515151);
  static const Color colorLightGrey = Color(0xFFF5F5F5);
  static const Color colorGrey = Color(0xFFC2BEBE);
  static const Color colorDeepOrange = Color(0xFFE64A19);
  static const Color colorLightDeepOrange = Color(0xFFF3CCC0);
  static const Color colorGrey500 = Color(0xFF626E78);
  static const Color colorDivider = Color(0xFFF4F5F7);
  static const Color assetColorLightGrey1000 = Color(0xFF6E6E6E);
  static const Color assetColorLightGrey600 = Color(0xFFF5F5F5);
  static const Color assetColorGrey1000 = Color(0xFF1A1C1F);
  static const Color assetColorLightGrey400 = Color(0xFFF9F9F9);
  static const Color assetColorGrey600 = Color(0xFF393E46);
  static const Color assetColorGrey100 = Color(0xFFEBECED);
  static const Color DARK_BG_COLOR = Color(0xff121212);
  static const Color assetColorGrey300 = Color(0xFFAAACAF);

  static const String regular = 'Metropolis-Regular';
  static const String medium = 'Metropolis-Medium';
  static const String bold = 'Metropolis-Bold';
  static const String semiBold = 'Metropolis-SemiBold';
  static const String extraBold = 'Metropolis-ExtraBold';
}
