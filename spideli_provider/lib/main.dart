import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseFirestore;
import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuth;
import 'package:spideliprovider/utils/account_marks.dart';
import 'package:firebase_storage/firebase_storage.dart' show FirebaseStorage;
import 'dart:developer';
import 'package:spideliprovider/controller/splash_controller.dart';
import 'package:spideliprovider/utils/maintenance_mode.dart';
import 'package:spideliprovider/ui/maintenance_mode_screen/maintenance_mode_screen.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/controller/global_setting_conroller.dart';
import 'package:spideliprovider/firebase_options.dart';
import 'package:spideliprovider/model/mail_setting.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/localization_service.dart';
import 'package:spideliprovider/services/notification_service.dart';
import 'package:spideliprovider/services/preferences.dart';
import 'package:spideliprovider/services/send_notification.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/themes/easy_loading_config.dart';
import 'package:spideliprovider/ui/splash_screen.dart';
import 'package:spideliprovider/utils/app_language.dart';
import 'package:spideliprovider/utils/dark_theme_provider.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_easyloading/flutter_easyloading.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Preferences.initPref();
  FirebaseApp firebaseApp = await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  // F33: the badge answers of one account never carry to the next.
  AccountMarks.followSignIn(FirebaseAuth.instance.authStateChanges().map((user) => user?.uid));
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

  if (currentEnv == FirebaseEnv.defaultDb) {
    FireStoreUtils.instance.init(firebaseApp);
  } else {
    FireStoreUtils.instance.init(firebaseApp, databaseId: 'staging'); // pass databaseId if named DB
  }
  await FirebaseAppCheck.instance.activate(
    webProvider: ReCaptchaV3Provider('recaptcha-v3-site-key'),
    androidProvider: AndroidProvider.playIntegrity,
    appleProvider: AppleProvider.appAttest,
  );
  await initializeDateFormatting();
  // The one background handler (top-level, entry-point; it starts Firebase in
  // its own isolate). Registered before runApp, as firebase_messaging requires.
  FirebaseMessaging.onBackgroundMessage(firebaseMessageBackgroundHandle);
  // Diagnostics only: compiled in only with --dart-define=PUSH_DEBUG=true
  // (end-to-end push tests on an emulator); release builds never log it.
  if (const bool.fromEnvironment('PUSH_DEBUG')) {
    FirebaseMessaging.instance.onTokenRefresh.listen((t) => debugPrint('PUSH_DEBUG token=$t'));
    FirebaseMessaging.instance.getToken().then((t) => debugPrint('PUSH_DEBUG token=$t'), onError: (Object e) => debugPrint('PUSH_DEBUG token error: $e'));
  }
  await FirebaseMessaging.instance.setForegroundNotificationPresentationOptions(
    alert: true,
    badge: true,
    sound: true,
  );
  // The Android channel must exist before the first push arrives, or Android
  // posts it on a silent fallback channel. No permission is needed for this.
  await NotificationService.createAndroidChannels();

  // The language of this start: the user's choice, else the admin's default
  // (spec F26). Read before the first screen.
  await AppLanguage.prepare();
  // Dates in the app's language: "14 déc. 2026", not "14 Dec 2026".
  LocalizationService.followInIntl(AppLanguage.startLocale);

  // The notification permission is NOT requested here: awaiting it before
  // runApp left the first screen blank behind the system dialog. It is asked
  // once, after the first frame, by NotificationService.initInfo (see
  // MyAppState.initState).
  // The admin can close the app (spec F28): the setting, and the first screen.
  MaintenanceMode.init(
    field: 'isMaintenanceModeForProvider',
    document: () => FireStoreUtils.firestore.collection(Setting).doc('maintenance_settings'),
    // Not over a first screen that is still opening the app.
    restart: () {
      if (!Get.isRegistered<SplashController>()) Get.offAll(() => const SplashScreen());
    },
  );
  runApp(MyApp());
}

class MyApp extends StatefulWidget {
  @override
  MyAppState createState() => MyAppState();
}

class MyAppState extends State<MyApp> with WidgetsBindingObserver {
  static User? currentUser;
  DarkThemeProvider themeChangeProvider = DarkThemeProvider();
  static GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  NotificationService notificationService = NotificationService();

  Future<void> notificationInit() async {
    try {
      // The single notification-permission request of this launch.
      await notificationService.initInfo();
      // Store the FCM token on the user document at launch and on every
      // refresh, so this app can actually be reached by chat and order pushes.
      await NotificationService.syncTokenToUserDoc();
    } catch (e) {
      log("Notification init failed: $e");
    }
  }

  @override
  void initState() {
    // After the first frame, so the system permission dialog never sits on
    // top of a blank, not-yet-drawn first screen.
    WidgetsBinding.instance.addPostFrameCallback((_) => notificationInit());
    initializeFlutterFire();
    getCurrentAppTheme();
    WidgetsBinding.instance.addObserver(this);
    super.initState();
  }

  void initializeFlutterFire() async {
    // First and on its own: a missing field in any of the documents below threw
    // and skipped the rest, which left the push settings empty and every push
    // this app sends failing silently.
    await SendNotification.loadNotificationSettings();
    try {
      await FireStoreUtils.firestore.collection(Setting).doc('vendor').get().then((value) {
        isSubscriptionModelApplied = value.data()!['subscription_model'];
      });

      /// Wait for Firebase to initialize and set `_initialized` state to true
      await FireStoreUtils.firestore.collection(Setting).doc("ContactUs").get().then((value) {
        adminEmail = value.data()!['Email'].toString();
      });
      await FireStoreUtils.firestore.collection(Setting).doc("Version").get().then((value) {
        // Client point 81: the app shows the installed version (AppUpdate.installedLabel, set at start), no longer the admin's "app_version".
        providerUrl = value.data()!['providerUrl'].toString();
      });
      await FireStoreUtils.firestore.collection(Setting).doc("googleMapKey").get().then((value) {
        GOOGLE_API_KEY = value.data()!['key'].toString();
      });

      // The brand stays the Providers logo blue (AppColors.logoBrand): the
      // admin's `globalSettings.provider_app_color` is no longer applied, and
      // nothing else here needed that document.

      await FireStoreUtils.firestore.collection(Setting).doc("DriverNearBy").get().then((value) {
        selectedMapType = value.data()!['selectedMapType'].toString();
      });

      await FireStoreUtils.firestore.collection(Setting).doc("emailSetting").get().then((value) {
        if (value.exists) {
          mailSettings = MailSettings.fromJson(value.data()!);
        }
      });
    } catch (e) {
      log("$e==========ERROR");
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    getCurrentAppTheme();
  }

  void getCurrentAppTheme() async {
    themeChangeProvider.darkTheme = await themeChangeProvider.darkThemePreference.getTheme();
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) {
        return themeChangeProvider;
      },
      child: Consumer<DarkThemeProvider>(
        builder: (context, value, child) {
          final isDark = themeChangeProvider.darkTheme == 0
              ? true
              : themeChangeProvider.darkTheme == 1
                  ? false
                  : themeChangeProvider.getSystemThem();
          return GetMaterialApp(
              navigatorKey: navigatorKey,
              title: 'Spideli Provider',
              debugShowCheckedModeBanner: false,
              // Design-system theme (lib/themes/ds). Brightness follows
              // DarkThemeProvider; the brand color is read from
              // AppColors.colorPrimary (the Providers logo blue) and refreshed
              // by DsBrandTheme below.
              theme: DsTheme.build(isDark),
              // App-wide page transition (shared-axis on Android, native swipe on iOS).
              customTransition: DsPageTransition(),
              transitionDuration: DsMotion.page,
              navigatorObservers: [DsBrandTheme.observer, TransactionGuard.observer],
              // Flutter's own words in the app's language (LocalizationService).
              localizationsDelegates: LocalizationService.flutterDelegates,
              // Without the app's languages here, Flutter resolves every language
              // to English for the delegates above.
              supportedLocales: LocalizationService.locales,
              locale: AppLanguage.startLocale,
              // GetX's own observer changes the app's language when the phone's
              // changes: the phone's never decides (spec F26).
              onReady: () => WidgetsBinding.instance.removeObserver(Get.rootController),
              fallbackLocale: LocalizationService.locale,
              translations: LocalizationService(),
              builder: (context, child) {
                configEasyLoading(isDark);
                return DsBrandTheme(
                  child: MaintenanceGate(
                    screen: const MaintenanceModeScreen(),
                    child: OfflineBanner(child: EasyLoading.init()(context, child)),
                  ),
                );
              },
              home: GetBuilder<GlobalSettingController>(
                  init: GlobalSettingController(),
                  builder: (context) {
                    return const SplashScreen();
                  }));
        },
      ),
    );
  }
}
