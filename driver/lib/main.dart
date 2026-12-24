import 'package:intl/date_symbol_data_local.dart';
import 'package:country_code_picker/country_code_picker.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Constant;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:driver/controllers/splash_controller.dart';
import 'package:driver/constant/collection_name.dart';
import 'package:driver/utils/maintenance_mode.dart';
import 'package:driver/app/maintenance_mode_screen/maintenance_mode_screen.dart';
import 'package:driver/utils/transaction_guard.dart';
import 'package:driver/app/splash_screen.dart';
import 'package:driver/controllers/global_setting_controller.dart';
import 'package:driver/firebase_options.dart';
import 'package:driver/services/audio_player_service.dart';
import 'package:driver/services/incoming_offer_service.dart';
import 'package:driver/services/localization_service.dart';
import 'package:driver/themes/ds/ds.dart';
import 'package:driver/themes/easy_loading_config.dart';
import 'package:driver/themes/theme_controller.dart';
import 'package:driver/utils/app_language.dart';
import 'package:driver/utils/fire_store_utils.dart';
import 'package:driver/utils/notification_service.dart';
import 'package:driver/utils/preferences.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:get/get.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FirebaseApp firebaseApp = await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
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

  // Background / terminated pushes: registered once, before runApp. It was
  // never registered, so data-only pushes were dropped with the app closed.
  FirebaseMessaging.onBackgroundMessage(firebaseMessageBackgroundHandle);
  // Diagnostics only: compiled in only with --dart-define=PUSH_DEBUG=true
  // (end-to-end push tests on an emulator); release builds never log it.
  if (const bool.fromEnvironment('PUSH_DEBUG')) {
    FirebaseMessaging.instance.onTokenRefresh.listen((t) => debugPrint('PUSH_DEBUG token=$t'));
    FirebaseMessaging.instance.getToken().then((t) => debugPrint('PUSH_DEBUG token=$t'), onError: (Object e) => debugPrint('PUSH_DEBUG token error: $e'));
  }
  // Every Android channel (general, jobs, and the dispatch Cloud Functions'
  // `spideli`, spec §5A) exists before any push can arrive: one that arrives
  // first is posted on a silent fallback channel the SDK makes (report #19).
  await NotificationService.createChannels();

  if (currentEnv == FirebaseEnv.defaultDb) {
    FireStoreUtils.instance.init(firebaseApp);
  } else {
    FireStoreUtils.instance.init(firebaseApp, databaseId: 'staging');
  }
  // Not with the local emulators: they never check an App Check token, and a
  // test build can never pass Play Integrity, so each new attempt (once the
  // SDK's back-off ran out) held every Firestore request for up to 31 s on the
  // AVD, past the app's 30 s limit (11 Dec 2026). Release builds are unchanged.
  if (!const bool.fromEnvironment('USE_FIREBASE_EMULATOR')) {
    await FirebaseAppCheck.instance.activate(
      webProvider: ReCaptchaV3Provider('recaptcha-v3-site-key'),
      androidProvider: AndroidProvider.playIntegrity,
      appleProvider: AppleProvider.appAttest,
    );
  }
  await Preferences.initPref();
  // intl's date names in every language, so dates can follow the app's.
  await initializeDateFormatting();
  // The language of this start: the user's choice, else the admin's default
  // (spec F26). Read before the first screen.
  await AppLanguage.prepare();
  LocalizationService.followInIntl(AppLanguage.startLocale);
  Get.put(ThemeController());
  await configEasyLoading();
  // The admin can close the app (spec F28): the setting, and the first screen.
  MaintenanceMode.init(
    field: 'isMaintenanceModeForDriver',
    document: () => FireStoreUtils.fireStore.collection(CollectionName.settings).doc('maintenance_settings'),
    // Not over a first screen that is still opening the app.
    restart: () {
      if (!Get.isRegistered<SplashController>()) Get.offAll(() => const SplashScreen());
    },
  );
  MaintenanceMode.on.addListener(() {
    if (MaintenanceMode.on.value) AudioPlayerService.silence();
  });
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  final themeController = Get.find<ThemeController>();

  @override
  void initState() {
    WidgetsBinding.instance.addObserver(this);
    super.initState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.paused) {
      AudioPlayerService.initAudio();
    }
    // Dispatch offers recorded by the background push isolate meanwhile
    // (their countdown starts at the push), and offers whose window ran out
    // while the app was away (rejected automatically, D3).
    if (state == AppLifecycleState.resumed) {
      IncomingOfferService.onAppResumed();
    }
  }

  @override
  Widget build(BuildContext context) {
    Get.put(ThemeController());
    return Obx(() => GetMaterialApp(
          title: 'Driver'.tr,
          debugShowCheckedModeBanner: false,
          themeMode: themeController.themeMode,
          // Design-system themes (lib/themes/ds). Brand color is read from
          // AppThemeData.primary300 (the Drivers logo green, AppThemeData.logoBrand)
          // and refreshed by DsBrandTheme below.
          theme: DsTheme.light(),
          darkTheme: DsTheme.dark(),
          highContrastTheme: DsTheme.lightHighContrast(),
          highContrastDarkTheme: DsTheme.darkHighContrast(),
          // App-wide page transition (shared-axis on Android, native swipe on iOS).
          customTransition: DsPageTransition(),
          transitionDuration: DsMotion.page,
          navigatorObservers: [DsBrandTheme.observer, TransactionGuard.observer],
          localizationsDelegates: const [
            CountryLocalizations.delegate,
            // Flutter's own words (the date and time pickers' Cancel / OK and
            // months, dialogs, tooltips, field counters) in the app's language:
            // they were English in French and Arabic. No
            // GlobalWidgetsLocalizations: the text direction stays GetX's.
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          // Without the app's languages here, Flutter resolved every language to
          // English for the delegates above (and the country picker's names).
          supportedLocales: LocalizationService.locales,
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
                child: SafeArea(
                  bottom: true,
                  top: false,
                  child: OfflineBanner(child: EasyLoading.init()(context, child)),
                ),
              ),
            );
          },
          home: GetBuilder<GlobalSettingController>(
            init: GlobalSettingController(),
            builder: (context) {
              return const SplashScreen();
            },
          ),
        ));
  }
}
