import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/utils/app_update.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

/// Covers the whole app while a newer version is in the store and this one
/// was not updated (client point 81, [AppUpdate]). It needs nothing that is
/// loaded (user, region, section, remote images). Back leaves the app.
class UpdateRequiredScreen extends StatefulWidget {
  const UpdateRequiredScreen({super.key});

  static const String logoAsset = 'assets/images/app_logo.png';

  @override
  State<UpdateRequiredScreen> createState() => _UpdateRequiredScreenState();
}

class _UpdateRequiredScreenState extends State<UpdateRequiredScreen> {
  bool _opening = false;
  bool _failed = false;
  String _version = '';

  @override
  void initState() {
    super.initState();
    AppUpdate.screenShown();
    AppUpdate.installedLabel().then((v) {
      if (mounted) setState(() => _version = v);
    });
  }

  @override
  void dispose() {
    AppUpdate.screenGone();
    super.dispose();
  }

  Future<void> _update() async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _failed = false;
    });
    final bool opened = await AppUpdate.update();
    if (!mounted) return;
    setState(() {
      _opening = false;
      _failed = !opened;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dsColors;
    final t = context.dsText;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) SystemNavigator.pop();
      },
      child: Scaffold(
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
                      child: Image.asset(UpdateRequiredScreen.logoAsset, width: 76, height: 76, cacheWidth: 228, semanticLabel: 'Spideli'),
                    ),
                    const SizedBox(height: DsSpace.xl),
                    Icon(Icons.system_update_rounded, size: 72, color: c.brandStrong, semanticLabel: null),
                    const SizedBox(height: DsSpace.xl),
                    Semantics(
                      header: true,
                      child: Text('Update required'.tr, textAlign: TextAlign.center, style: t.headline.copyWith(color: c.textPrimary)),
                    ),
                    const SizedBox(height: DsSpace.md),
                    Text(
                      'A new version of the app is available. Update it to keep using the app.'.tr,
                      textAlign: TextAlign.center,
                      style: t.bodyLg.copyWith(color: c.textSecondary),
                    ),
                    if (_version.isNotEmpty) ...[
                      const SizedBox(height: DsSpace.sm),
                      Text('Your version: @version'.trParams({'version': _version}), key: const Key('update_version'), textAlign: TextAlign.center, style: t.caption.copyWith(color: c.textMuted)),
                    ],
                    const SizedBox(height: DsSpace.xl),
                    DsButton(key: const Key('update_now'), label: 'Update now'.tr, onPressed: _update, loading: _opening),
                    if (_failed) ...[
                      const SizedBox(height: DsSpace.md),
                      Semantics(
                        liveRegion: true,
                        child: Text('Could not open the store. Try again.'.tr, key: const Key('update_failed'), textAlign: TextAlign.center, style: t.body.copyWith(color: c.danger)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
