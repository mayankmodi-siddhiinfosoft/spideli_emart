// Spec F28, the maintenance screen. The same file in the customer, driver,
// store, provider and worker apps: keep the five identical.
import 'dart:async';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import 'transaction_guard.dart';

/// Whether the admin closed this app (`settings/maintenance_settings`), and
/// the screen that then covers it whole, whatever is open under it.
abstract final class MaintenanceMode {
  /// How long the server has to answer.
  static const Duration readLimit = Duration(seconds: 15);

  /// The maintenance screen shows ([MaintenanceGate]).
  static final ValueNotifier<bool> on = ValueNotifier<bool>(false);

  static String _field = '';
  static DocumentReference<Map<String, dynamic>> Function() _document = () => FirebaseFirestore.instance.doc('settings/maintenance_settings');
  static VoidCallback? _restart;

  /// In `main()`, before `runApp`: the app's [field] of the setting, and
  /// [restart], which opens the app from its first screen again.
  static void init({required String field, DocumentReference<Map<String, dynamic>> Function()? document, VoidCallback? restart}) {
    _field = field;
    if (document != null) _document = document;
    _restart = restart;
    // Before `runApp`, so before the app's own: the back button closes the
    // app instead of a page under the screen.
    WidgetsBinding.instance.removeObserver(_back);
    WidgetsBinding.instance.addObserver(_back);
  }

  static final WidgetsBindingObserver _back = _MaintenanceBack();

  /// Only a real `true` counts: no document, no field or anything else is not
  /// maintenance.
  static bool isOn(Map<String, dynamic>? data) => data?[_field] == true;

  // ------------------------------------------------------------------ reading

  /// Reads the setting from the server now. Throws without a connection.
  static Future<bool> check({Duration limit = readLimit}) async {
    final bool value;
    try {
      value = isOn((await _document().get(const GetOptions(source: Source.server)).timeout(limit)).data());
    } on FirebaseException catch (e) {
      // Not a connection: the setting cannot be read by anyone.
      if (e.code != 'permission-denied') rethrow;
      return false;
    }
    _apply(value);
    return value;
  }

  static Completer<void>? _start;
  static bool _started = false;

  /// For the first screen: waits until the app may open. Throws when the
  /// setting cannot be read, unless [offlineOk] (the last one known decides).
  static Future<void> passed({bool offlineOk = false, Duration limit = readLimit}) async {
    _started = false;
    bool value;
    try {
      value = await check(limit: limit);
    } catch (e) {
      if (!offlineOk) rethrow;
      log('maintenance setting: $e');
      try {
        value = isOn((await _document().get(const GetOptions(source: Source.cache))).data());
      } catch (_) {
        value = false;
      }
      if (value) _apply(true);
    }
    if (value && on.value) await (_start ??= Completer<void>()).future;
    _started = true;
  }

  static StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _listening;

  static void _listen() {
    if (_field.isEmpty || _listening != null) return;
    try {
      _listening = _document().snapshots(includeMetadataChanges: true).listen((s) {
        // What the phone kept is not what the admin says now.
        if (!s.metadata.isFromCache) _apply(isOn(s.data()));
      }, onError: (Object e) {
        log('maintenance setting: $e');
        _listening = null;
      });
    } catch (e) {
      log('maintenance setting: $e');
    }
  }

  static void _stop() {
    _listening?.cancel();
    _listening = null;
    _waiting?.cancel();
    _waiting = null;
  }

  // ------------------------------------------------------------------ showing

  static int _holds = 0;

  /// A payment page opens: the screen waits until it is closed ([release]).
  static void hold() => _holds++;

  static void release() {
    if (_holds > 0) _holds--;
  }

  static DateTime? _heldUntil;

  /// A payment sheet of a plugin opens (Stripe, Razorpay, PayPal): it tells
  /// nobody when it closes, so the screen waits as long as one may stay open.
  static void holdBriefly() => _heldUntil = TransactionGuard.now().add(const Duration(minutes: 10));

  /// A payment already sent finishes first (spec F27).
  static bool get _busy => _holds > 0 || TransactionGuard.sending || (_heldUntil?.isAfter(TransactionGuard.now()) ?? false);

  static Timer? _waiting;

  static void _apply(bool value) {
    _waiting?.cancel();
    _waiting = null;
    if (value == on.value) return;
    if (!value) {
      on.value = false;
      final start = _start;
      _start = null;
      if (start != null) {
        start.complete();
      } else if (_started && !_busy) {
        _started = false;
        _restart?.call();
      }
    } else if (_busy) {
      _waiting = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!_busy) _apply(true);
      });
    } else {
      FocusManager.instance.primaryFocus?.unfocus();
      on.value = true;
    }
  }

  @visibleForTesting
  static void reset() {
    _stop();
    on.value = false;
    _start = null;
    _started = false;
    _holds = 0;
    _heldUntil = null;
    _restart = null;
  }
}

class _MaintenanceBack extends WidgetsBindingObserver {
  @override
  Future<bool> didPopRoute() async {
    if (!MaintenanceMode.on.value) return false;
    await SystemNavigator.pop();
    return true;
  }
}

/// The whole app, covered by [screen] during maintenance. In the app's
/// `builder`, outside everything that shows over the pages.
class MaintenanceGate extends StatefulWidget {
  final Widget screen;
  final Widget child;

  const MaintenanceGate({super.key, required this.screen, required this.child});

  @override
  State<MaintenanceGate> createState() => _MaintenanceGateState();
}

class _MaintenanceGateState extends State<MaintenanceGate> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    MaintenanceMode._listen();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) MaintenanceMode._listen();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    MaintenanceMode._stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: MaintenanceMode.on,
      child: widget.child,
      builder: (context, on, child) => Stack(
        fit: StackFit.expand,
        children: [
          ExcludeSemantics(excluding: on, child: IgnorePointer(ignoring: on, child: ExcludeFocus(excluding: on, child: child!))),
          if (on) widget.screen,
        ],
      ),
    );
  }
}

/// What the first screen says when the app cannot open; it keeps trying by
/// itself.
class StartOffline extends StatelessWidget {
  /// Now, instead of waiting for the next try. Null while one runs.
  final VoidCallback? onRetry;

  /// Why: no connection, or something else.
  final Object? error;

  const StartOffline({super.key, required this.onRetry, this.error});

  @override
  Widget build(BuildContext context) {
    final bool connection = error == null || TransactionGuard.failureOf(error!) == TransactionFailure.unconfirmed;
    return Material(
      color: Colors.black,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(connection ? Icons.wifi_off : Icons.error_outline, size: 48, color: Colors.white),
                const SizedBox(height: 16),
                if (connection) ...[
                  Text('You are offline.'.tr,
                      textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                ],
                Text((connection ? 'No internet connection. Please check your connection and try again.' : 'Something went wrong. Please try again.').tr,
                    textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 15)),
                const SizedBox(height: 24),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    disabledBackgroundColor: Colors.white24,
                  ),
                  onPressed: onRetry,
                  child: onRetry == null
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Text('Try again'.tr),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
