import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/utils/maintenance_mode.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Covers the whole app while the admin closed it ([MaintenanceGate], spec
/// F28). It needs nothing that is loaded (user, region, section, remote
/// images) and no `Provider`: whatever is missing, it shows.
class MaintenanceModeScreen extends StatefulWidget {
  const MaintenanceModeScreen({super.key});

  @override
  State<MaintenanceModeScreen> createState() => _MaintenanceModeScreenState();
}

class _MaintenanceModeScreenState extends State<MaintenanceModeScreen> {
  bool _checking = false;
  bool _offline = false;

  /// Reads the setting again: off, the app opens.
  Future<void> _tryAgain() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _offline = false;
    });
    bool offline = false;
    try {
      await MaintenanceMode.check();
    } catch (_) {
      offline = true;
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _offline = offline;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return Scaffold(
      backgroundColor: c.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.xl, vertical: DsSpace.xxl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Image.asset('assets/images/app_logo.png', width: 76, height: 76, cacheWidth: 228, semanticLabel: 'spideli'),
                  ),
                  const SizedBox(height: DsSpace.xl),
                  Image.asset('assets/images/maintenance.png', height: 180, cacheHeight: 540, excludeFromSemantics: true),
                  const SizedBox(height: DsSpace.xl),
                  Semantics(
                    header: true,
                    child: Text('We are improving Spideli'.tr, textAlign: TextAlign.center, style: t.headline.copyWith(color: c.textPrimary)),
                  ),
                  const SizedBox(height: DsSpace.md),
                  Text(
                    'The app is under maintenance. Please come back in a little while.'.tr,
                    textAlign: TextAlign.center,
                    style: t.bodyLg.copyWith(color: c.textSecondary),
                  ),
                  const SizedBox(height: DsSpace.xl),
                  DsButton(label: 'Try again'.tr, onPressed: _tryAgain, loading: _checking),
                  if (_offline) ...[
                    const SizedBox(height: DsSpace.md),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        'No internet connection. Please check your connection and try again.'.tr,
                        textAlign: TextAlign.center,
                        style: t.body.copyWith(color: c.danger),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
