import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseFirestore;
import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuth;
import 'package:firebase_storage/firebase_storage.dart' show FirebaseStorage;
import 'package:country_code_picker/country_code_picker.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:vendor/controller/splash_controller.dart';
import 'package:vendor/constant/collection_name.dart';
import 'package:vendor/utils/maintenance_mode.dart';
import 'package:vendor/app/maintenance_mode_screen/maintenance_mode_screen.dart';
import 'package:vendor/utils/transaction_guard.dart';
import 'package:vendor/app/splash_screen.dart';
import 'package:vendor/controller/global_setting_controller.dart';
import 'package:vendor/firebase_options.dart';
import 'package:vendor/service/audio_player_service.dart';
import 'package:vendor/service/localization_service.dart';
import 'package:vendor/themes/ds/ds.dart';
import 'package:vendor/themes/easy_loading_config.dart';
import 'package:vendor/themes/theme_controller.dart';
import 'package:vendor/utils/account_marks.dart';
import 'package:vendor/utils/app_language.dart';
import 'package:vendor/utils/fire_store_utils.dart';
import 'package:vendor/utils/notification_service.dart';
import 'package:vendor/utils/preferences.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FirebaseApp firebaseApp = await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  // Local test environment (QA and client demos): compiled in only with
  // --dart-define=USE_FIREBASE_EMULATOR=true. Every sign-in, read, write and
  // upload then goes to the Firebase emulators on the developer's computer
  // (finance/qa-env), never to the live project. On a real phone pass
  // FIREBASE_EMULATOR_HOST=127.0.0.1 with `adb reverse` on the three ports.
  if (const bool.fromEnvironment('USE_FIREBASE_EMULATOR')) {
    const String host = String.fromEnvironment('FIREBASE_EMULATOR_HOST', defaultValue: '10.0.2.2');
    await FirebaseAuth.instance.useAuthEmulator(host, 9099, automaticHostMapping: false);
    FirebaseFirestore.instance.useFirestoreEmulator(host, 8080, automaticHostMapping: false);
    await FirebaseStorage.instance.useStorageEmulator(host, 9199, automaticHostMapping: false);
  }
  // F33: every badge is read again when the signed-in account changes,
  // whichever of the sign-in or sign-out paths did it.
  AccountMarks.followSignIn(FirebaseAuth.instance.authStateChanges().map((user) => user?.uid));

  if (currentEnv == FirebaseEnv.defaultDb) {
    FireStoreUtils.instance.init(firebaseApp);
  } else {
    FireStoreUtils.instance.init(firebaseApp, databaseId: 'staging'); // pass databaseId if named DB
  }
  // Registered here, before any UI, so a push that arrives with the app closed
  // or in the background always reaches a handler (report #11).
  FirebaseMessaging.onBackgroundMessage(firebaseMessageBackgroundHandle);
  // Diagnostics only: compiled in only with --dart-define=PUSH_DEBUG=true
  // (end-to-end push tests on an emulator); release builds never log it.
  if (const bool.fromEnvironment('PUSH_DEBUG')) {
    FirebaseMessaging.instance.onTokenRefresh.listen((t) => debugPrint('PUSH_DEBUG token=$t'));
    FirebaseMessaging.instance.getToken().then((t) => debugPrint('PUSH_DEBUG token=$t'), onError: (Object e) => debugPrint('PUSH_DEBUG token error: $e'));
  }
  // The Android channels exist before anything else runs, so a push that
  // arrives during start-up still rings on the loud order channel.
  await NotificationService.createChannels();
  await FirebaseAppCheck.instance.activate(webProvider: ReCaptchaV3Provider('recaptcha-v3-site-key'), androidProvider: AndroidProvider.playIntegrity, appleProvider: AppleProvider.appAttest);
  await Preferences.initPref();
  // The language of this start: the user's choice, else the admin's default
  // (spec F26). Read before the first screen.
  await AppLanguage.prepare();
  // Dates in the app's language: "07 déc. 2026", not "Dec 07, 2026".
  await initializeDateFormatting();
  LocalizationService.followInIntl(AppLanguage.startLocale);
  Get.put(ThemeController());
  await configEasyLoading();
  // The admin can close the app (spec F28): the setting, and the first screen.
  MaintenanceMode.init(
    field: 'isMaintenanceModeForVendor',
    document: () => FireStoreUtils.fireStore.collection(CollectionName.settings).doc('maintenance_settings'),
    // Not over a first screen that is still opening the app.
    restart: () {
      if (!Get.isRegistered<SplashController>()) Get.offAll(() => const SplashScreen());
    },
  );
  MaintenanceMode.on.addListener(() {
    if (MaintenanceMode.on.value) AudioPlayerService.playSound(false);
  });
  runApp(const MyApp());
}

/// Flutter's own widgets (the date picker, dialogs) in the app's language too,
/// with [LocalizationService.supportedLocales]: the date picker said "Select
/// date" and "Cancel" in a French app. No GlobalWidgetsLocalizations: the
/// text direction stays as it was.
const List<LocalizationsDelegate<Object>> appLocalizationsDelegates = [
  CountryLocalizations.delegate,
  GlobalMaterialLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
];

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  final themeController = Get.find<ThemeController>();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.paused) {
      AudioPlayerService.initAudio();
    }
  }

  @override
  Widget build(BuildContext context) {
    Get.put(ThemeController());
    return Obx(
      () => GetMaterialApp(
        title: 'spideli Store'.tr,
        debugShowCheckedModeBanner: false,
        themeMode: themeController.themeMode,
        // Design-system themes (lib/themes/ds). Brand color is read from
        // AppThemeData.primary300 (the Vendors logo red, AppThemeData.logoBrand)
        // and refreshed by DsBrandTheme below.
        theme: DsTheme.light(),
        darkTheme: DsTheme.dark(),
        // App-wide page transition (shared-axis on Android, native swipe on iOS).
        customTransition: DsPageTransition(),
        transitionDuration: DsMotion.page,
        navigatorObservers: [DsBrandTheme.observer, TransactionGuard.observer],
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: LocalizationService.supportedLocales,
        locale: AppLanguage.startLocale,
        // GetX's own observer changes the app's language when the phone's
        // changes: the phone's never decides (spec F26).
        onReady: () => WidgetsBinding.instance.removeObserver(Get.rootController),
        fallbackLocale: LocalizationService.locale,
        translations: LocalizationService(),
        builder: (context, child) {
          return DsBrandTheme(
            child: MaintenanceGate(
              screen: const MaintenanceModeScreen(),
              child: SafeArea(bottom: true, top: false, child: OfflineBanner(child: EasyLoading.init()(context, child))),
            ),
          );
        },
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
