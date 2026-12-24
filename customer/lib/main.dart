import 'package:customer/controllers/splash_controller.dart';
import 'package:customer/constant/collection_name.dart';
import 'package:customer/utils/region_service.dart';
import 'package:customer/utils/maintenance_mode.dart';
import 'package:customer/screen_ui/maintenance_mode_screen/maintenance_mode_screen.dart';
import 'package:customer/service/finance_payment_service.dart';
import 'package:customer/utils/transaction_guard.dart';
import 'package:customer/screen_ui/splash_screen/splash_screen.dart';
import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/service/localization_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/easy_loading_config.dart';
import 'package:customer/utils/app_language.dart';
import 'package:customer/utils/notification_service.dart';
import 'package:customer/utils/preferences.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cupertino_ui/cupertino_ui.dart' as cupertino_ui;
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart' as material_ui;
import 'controllers/global_setting_controller.dart';
import 'controllers/theme_controller.dart';
import 'firebase_options.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  FirebaseApp firebaseApp = await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  // Local test environment (QA and client demos): compiled in only with
  // --dart-define=USE_FIREBASE_EMULATOR=true. Every sign-in, read, write and
  // upload then goes to the Firebase emulators on the developer's computer
  // (finance/qa-env), never to the live project. 10.0.2.2 is that computer
  // as seen from an Android emulator; on a real phone pass
  // FIREBASE_EMULATOR_HOST=127.0.0.1 with `adb reverse` on the three ports
  // (the host is used as given: the plugins would turn it into 10.0.2.2).
  if (const bool.fromEnvironment('USE_FIREBASE_EMULATOR')) {
    const String host = String.fromEnvironment('FIREBASE_EMULATOR_HOST', defaultValue: '10.0.2.2');
    await FirebaseAuth.instance.useAuthEmulator(host, 9099, automaticHostMapping: false);
    FirebaseFirestore.instance.useFirestoreEmulator(host, 8080, automaticHostMapping: false);
    await FirebaseStorage.instance.useStorageEmulator(host, 9199, automaticHostMapping: false);
    // Reachable means the computer's Firestore here, so that a test can cut
    // the connection there (spec F27) without touching the phone's.
    NetworkMonitor.probe = () async {
      try {
        await http.head(Uri.parse('http://$host:8080/')).timeout(NetworkMonitor.probeLimit);
        return true;
      } catch (_) {
        return false;
      }
    };
  }
  // App Check: the Spideli Finance functions refuse calls without a valid
  // token (finance/README.md). Debug builds use the debug provider (register
  // its token in the Firebase console); activating it changes nothing for the
  // rest of the app until App Check enforcement is turned on in the console.
  // Not with the local emulators: they never check the token, and a test build
  // can never pass Play Integrity, so each new attempt held every Firestore
  // request for up to 31 s (seen in the Driver on the AVD, 11 Dec 2026).
  if (!const bool.fromEnvironment('USE_FIREBASE_EMULATOR')) {
    try {
      await FirebaseAppCheck.instance.activate(
        providerAndroid: kDebugMode ? const AndroidDebugProvider() : const AndroidPlayIntegrityProvider(),
        providerApple: kDebugMode ? const AppleDebugProvider() : const AppleAppAttestWithDeviceCheckFallbackProvider(),
      );
    } catch (e) {
      debugPrint('App Check not activated: $e');
    }
  }

  // Push: one top-level background handler, registered before runApp, and the
  // Android channel created before any push can arrive.
  FirebaseMessaging.onBackgroundMessage(firebaseMessageBackgroundHandle);
  // Diagnostics only: compiled in only with --dart-define=PUSH_DEBUG=true
  // (end-to-end push tests on an emulator); release builds never log it.
  if (const bool.fromEnvironment('PUSH_DEBUG')) {
    FirebaseMessaging.instance.onTokenRefresh.listen((t) => debugPrint('PUSH_DEBUG token=$t'));
    FirebaseMessaging.instance.getToken().then((t) => debugPrint('PUSH_DEBUG token=$t'), onError: (Object e) => debugPrint('PUSH_DEBUG token error: $e'));
  }
  await NotificationService.createChannels();

  if (currentEnv == FirebaseEnv.defaultDb) {
    FireStoreUtils.instance.init(firebaseApp);
  } else {
    FireStoreUtils.instance.init(firebaseApp, databaseId: 'staging'); // pass databaseId if named DB
  }

  await Preferences.initPref();
  // Before a payment kept on the device is saved (spec F27).
  FinancePaymentService.tellCharged();
  // The language of this start: the user's choice, else the admin's default
  // (spec F26). Read before the first screen.
  await AppLanguage.prepare();
  // Dates in the app's language: "14 déc. 2026", not "14 Dec 2026".
  await initializeDateFormatting();
  LocalizationService.followInIntl(AppLanguage.startLocale);

  Get.put(ThemeController());
  await configEasyLoading();

  // The admin can close the app (spec F28): the setting, and the first screen.
  MaintenanceMode.init(
    field: 'isMaintenanceModeForCustomer',
    document: () => FireStoreUtils.fireStore.collection(CollectionName.settings).doc('maintenance_settings'),
    // Not over a first screen that is still opening the app.
    restart: () {
      if (!Get.isRegistered<SplashController>()) Get.offAll(() => const SplashScreen());
    },
  );
  // Regions and currencies added while the app runs (read again on return
  // after 30 min).
  RegionService.refreshOnResume();
  runApp(MyApp());
}

/// Localization delegates the app adds on top of the ones `MaterialApp`
/// installs by itself.
///
/// Packages built on the standalone `material_ui` / `cupertino_ui` copies of
/// the Material and Cupertino libraries (bottom_picker 5, pin_code_fields 10+,
/// ...) look their localizations up by **their own** `MaterialLocalizations` /
/// `CupertinoLocalizations` types, which a `package:flutter/material.dart`
/// `MaterialApp` never registers. Without these, `showModalBottomSheet` threw
/// "No MaterialLocalizations found" and the schedule-time picker never
/// appeared anywhere in the app.
///
/// The Global ones give both kinds their words in French and Arabic too (with
/// [LocalizationService.supportedLocales]): the date picker said "Select
/// date" and "Cancel" in a French app. No GlobalWidgetsLocalizations: the
/// text direction stays as it was.
const List<LocalizationsDelegate<Object>> appLocalizationsDelegates = [
  GlobalMaterialLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
  material_ui.GlobalMaterialLocalizations.delegate,
  cupertino_ui.GlobalCupertinoLocalizations.delegate,
  material_ui.DefaultMaterialLocalizations.delegate,
  cupertino_ui.DefaultCupertinoLocalizations.delegate,
];

class MyApp extends StatelessWidget {
  MyApp({super.key});

  final themeController = Get.find<ThemeController>();

  @override
  Widget build(BuildContext context) {
    Get.put(ThemeController());
    return Obx(
      () => GetMaterialApp(
        debugShowCheckedModeBanner: false,
        builder: (context, child) {
          return DsBrandTheme(
            child: MaintenanceGate(
              screen: const MaintenanceModeScreen(),
              child: SafeArea(bottom: true, top: false, child: OfflineBanner(child: EasyLoading.init()(context, child))),
            ),
          );
        },
        translations: LocalizationService(),
        locale: AppLanguage.startLocale,
        // GetX's own observer changes the app's language when the phone's
        // changes: the phone's never decides (spec F26).
        onReady: () => WidgetsBinding.instance.removeObserver(Get.rootController),
        fallbackLocale: LocalizationService.locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: LocalizationService.supportedLocales,
        themeMode: themeController.themeMode,
        // Design-system themes (lib/themes/ds). The brand color is read from
        // AppThemeData.primary300 (the logo black, near-white in dark mode, then
        // the active service section's color) and refreshed by DsBrandTheme on
        // navigation.
        theme: DsTheme.light(),
        darkTheme: DsTheme.dark(),
        // App-wide page transition (shared-axis on Android, native swipe on iOS).
        customTransition: DsPageTransition(),
        transitionDuration: DsMotion.page,
        navigatorObservers: [DsBrandTheme.observer, TransactionGuard.observer],
        home: GetBuilder<GlobalSettingController>(
          init: GlobalSettingController(),
          builder: (context) {
            return const SplashScreen();
          },
        ),
      ),
    );
  }
}
