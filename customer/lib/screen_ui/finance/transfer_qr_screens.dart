// Client point 63: send money to a Spideli user by their QR code. Every user
// has a code ("My QR code") holding only `SPDPAY:` + their account id
// (TransferQr); the "Spideli user" transfer form scans it and finds the
// account with the same checks as an e-mail or phone. The name the sender
// sees comes from the account, never from the code.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:customer/constant/constant.dart';
import 'package:customer/screen_ui/finance/fin_ds.dart';
import 'package:customer/screen_ui/finance/fin_people.dart';
import 'package:customer/service/finance_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/account_status.dart';
import 'package:customer/utils/finance_transfer_rules.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_code_dart_scan/qr_code_dart_scan.dart' show BarcodeFormat, QRCodeDartScanView, ScanResult, TypeScan;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

// ------------------------------------------------------------------- scan

/// What a scan gave the transfer form: the account id of a Spideli QR code,
/// or the camera was refused (the form then says how to allow it).
typedef TransferQrScan = ({String? uid, bool cameraRefused});

/// Opens the camera to scan a Spideli user's QR code.
abstract final class TransferQrScanner {
  /// Tests and the emulator QA: what the scan gives, instead of the camera.
  @visibleForTesting
  static Future<TransferQrScan?> Function()? debugOpen;

  /// The scan's result; null when the user backs out or there is no camera.
  static Future<TransferQrScan?> open() {
    final Future<TransferQrScan?> Function()? fake = debugOpen;
    if (fake != null) return fake();
    return Get.to<TransferQrScan>(() => const TransferQrScanScreen()) ?? Future<TransferQrScan?>.value();
  }

  /// The camera was refused: `CameraAccessDenied` (Android and iOS),
  /// `CameraAccessDeniedWithoutPrompt` and `CameraAccessRestricted` (iOS).
  static bool cameraRefused(String code) => code.startsWith('CameraAccess');

  /// The phone has no camera to scan with (`camera_not_found (back)`).
  static bool cameraMissing(String code) => code.startsWith('camera_not_found');
}

/// The camera, pointed at a Spideli user's QR code. A Spideli pay code
/// closes it with the account id; anything else (a store's or a parcel's
/// code, a ticket, a link) says "This is not a Spideli QR code." and the
/// camera keeps scanning; nothing read from a code is opened or shown. A
/// refused camera closes it for the form to explain; any other camera
/// error, such as the package's watchdog on a slow phone
/// (`image_stream_timeout`), is not the user's concern and the camera goes on.
class TransferQrScanScreen extends StatefulWidget {
  const TransferQrScanScreen({super.key});

  /// Tests: stands in for the camera. It reports the text it "reads"
  /// through `capture` and camera errors through `cameraError`.
  @visibleForTesting
  static Widget Function(ValueChanged<String> capture, ValueChanged<String> cameraError)? debugCamera;

  @override
  State<TransferQrScanScreen> createState() => _TransferQrScanScreenState();
}

class _TransferQrScanScreenState extends State<TransferQrScanScreen> {
  /// Closed (or closing): the live scanner reports a code on several frames.
  bool _done = false;

  /// The last code read was not a Spideli QR code.
  bool _notOurs = false;

  void _read(String text) {
    if (_done || !mounted) return;
    final String? uid = TransferQr.uidOf(text);
    if (uid == null) {
      if (!_notOurs) setState(() => _notOurs = true);
      return;
    }
    _close((uid: uid, cameraRefused: false));
  }

  void _cameraError(String code) {
    if (_done || !mounted) return;
    if (TransferQrScanner.cameraRefused(code)) {
      _close((uid: null, cameraRefused: true));
    } else if (TransferQrScanner.cameraMissing(code)) {
      _close(null);
      ShowToastDialog.showToast("Could not open the camera".tr);
    }
  }

  /// Back to the form, once, and only from this page (a camera error can
  /// come after the user left it).
  void _close(TransferQrScan? result) {
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    if (_done || route == null || !route.isCurrent) return;
    _done = true;
    Navigator.of(context).pop<TransferQrScan>(result);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    final Widget camera = TransferQrScanScreen.debugCamera?.call(_read, _cameraError) ??
        QRCodeDartScanView(
          typeScan: TypeScan.live,
          formats: const [BarcodeFormat.qrCode],
          onCapture: (ScanResult result) => _read(result.text),
          onCameraError: _cameraError,
        );
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: DsAppBar(title: "Scan a QR code".tr, transparent: true),
      body: Stack(
        fit: StackFit.expand,
        children: [
          camera,
          // The viewfinder: the frame dimmed around a white square.
          IgnorePointer(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final double side = (constraints.maxWidth * 0.68).clamp(200.0, 320.0);
                return Stack(
                  children: [
                    ColorFiltered(
                      colorFilter: ColorFilter.mode(Colors.black.withValues(alpha: 0.55), BlendMode.srcOut),
                      child: Stack(
                        children: [
                          Container(decoration: const BoxDecoration(color: Colors.black, backgroundBlendMode: BlendMode.dstOut)),
                          Center(child: Container(width: side, height: side, decoration: BoxDecoration(color: Colors.black, borderRadius: DsRadius.brXl))),
                        ],
                      ),
                    ),
                    Center(
                      child: Container(
                        width: side,
                        height: side,
                        decoration: BoxDecoration(borderRadius: DsRadius.brXl, border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 3)),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(DsSpace.xxl),
                child: DsCard.glass(
                  child: Row(
                    children: [
                      DsIconWell(icon: _notOurs ? Icons.error_outline_rounded : Icons.qr_code_scanner_rounded, size: 40, circle: true),
                      const DsGap(DsSpace.md),
                      Expanded(
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            (_notOurs ? "This is not a Spideli QR code." : "Point at the QR code in the person's Spideli app").tr,
                            style: t.bodyStrong.withColor(Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The camera was refused: how to allow it, as for the identity documents
/// (kyc_screen.dart).
Future<void> showTransferCameraRefused() => finSheet<void>(
      title: "Allow the camera".tr,
      child: Builder(builder: (context) {
        final c = DsColors.of(context);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              "Spideli needs the camera to scan a QR code. Allow it in your phone's settings for Spideli, then try again.".tr,
              style: DsTypography.body.copyWith(color: c.textSecondary),
            ),
            const DsGap(DsSpace.lg),
            DsButton.primary(
              label: "Open settings".tr,
              icon: Icons.settings_outlined,
              expand: true,
              onPressed: () async {
                Get.back();
                await Geolocator.openAppSettings();
              },
            ),
            DsButton.ghost(label: "Not now".tr, expand: true, onPressed: () => Get.back()),
          ],
        );
      }),
    );

// ------------------------------------------------------------ my QR code

/// The user's own QR code as a picture to share: black on white with a
/// quiet zone, whatever the theme, as on the screen.
abstract final class TransferQrImage {
  /// A PNG of [payload]'s code, [size] pixels plus the white margin.
  static Future<Uint8List> png(String payload, {double size = 720}) async {
    final double margin = (size / 10).roundToDouble();
    final double total = size + 2 * margin;
    final QrPainter painter = QrPainter(
      data: payload,
      version: QrVersions.auto,
      errorCorrectionLevel: QrErrorCorrectLevel.M,
      gapless: true,
      eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
      dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
    );
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(recorder)..drawRect(Rect.fromLTWH(0, 0, total, total), Paint()..color = Colors.white);
    canvas.translate(margin, margin);
    painter.paint(canvas, Size(size, size));
    final ui.Picture picture = recorder.endRecording();
    final ui.Image image = await picture.toImage(total.round(), total.round());
    try {
      final ByteData? data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('The QR code could not be drawn.');
      return data.buffer.asUint8List();
    } finally {
      image.dispose();
      picture.dispose();
    }
  }
}

/// "My QR code": the code a Spideli user scans to send this user money. It
/// holds the account id only ([TransferQr]); the sender sees the account's
/// name, and its badge, before confirming. "Share my QR code" sends it as a
/// picture (WhatsApp...), to be paid from afar.
class MyTransferQrScreen extends StatefulWidget {
  const MyTransferQrScreen({super.key});

  static const double minQrSize = 160;
  static const double maxQrSize = 280;

  @override
  State<MyTransferQrScreen> createState() => _MyTransferQrScreenState();
}

class _MyTransferQrScreenState extends State<MyTransferQrScreen> {
  bool _sharing = false;

  Future<void> _share(String payload, Rect? origin) async {
    setState(() => _sharing = true);
    try {
      final Uint8List bytes = await TransferQrImage.png(payload);
      final Directory dir = await getTemporaryDirectory();
      final File file = File('${dir.path}/spideli-my-qr-code.png');
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path, mimeType: 'image/png')],
        text: "Scan this code in Spideli Finance to send me money".tr,
        sharePositionOrigin: origin,
      ));
    } catch (_) {
      ShowToastDialog.showToast("Could not share the QR code. Please try again.".tr);
    }
    if (mounted) setState(() => _sharing = false);
  }

  @override
  Widget build(BuildContext context) {
    final String uid = FinanceService.uid;
    return FinScaffold(
      title: "My QR code".tr,
      body: FinBody(
        children: uid.isEmpty ? [FinState.empty(Icons.qr_code_2_rounded, "Please login to continue".tr)] : _content(context, TransferQr.payload(uid)),
      ),
    );
  }

  List<Widget> _content(BuildContext context, String payload) {
    final c = DsColors.of(context);
    final String name = (Constant.userModel?.fullName() ?? '').trim();
    return [
      FinSection(
        top: 0,
        padding: const EdgeInsets.all(DsSpace.lg),
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final double room = constraints.maxWidth.isFinite ? constraints.maxWidth : MyTransferQrScreen.maxQrSize;
              // Less the white frame around it (padding and border).
              final double side = (room - 2 * DsSpace.sm - 2).clamp(MyTransferQrScreen.minQrSize, MyTransferQrScreen.maxQrSize).toDouble();
              return Center(
                child: Container(
                  decoration: BoxDecoration(color: Colors.white, borderRadius: DsRadius.brLg, border: Border.all(color: const Color(0xFFE3E5E8))),
                  padding: const EdgeInsets.all(DsSpace.sm),
                  child: QrImageView(
                    key: ValueKey('transfer-qr:$payload'),
                    data: payload,
                    size: side,
                    // The quiet zone: white all round the modules.
                    padding: const EdgeInsets.all(DsSpace.lg),
                    backgroundColor: Colors.white,
                    errorCorrectionLevel: QrErrorCorrectLevel.M,
                    eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
                    dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
                    semanticsLabel: "My QR code".tr,
                  ),
                ),
              );
            },
          ),
          if (name.isNotEmpty) ...[
            const DsGap(DsSpace.md),
            // The user's own badge, as the sender will see it after the name.
            Center(
              child: Obx(
                () => AccountName(
                  mark: financeSelfMark(),
                  size: 18,
                  child: Text(name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: DsTypography.titleSm.copyWith(color: c.textPrimary)),
                ),
              ),
            ),
          ],
        ],
      ),
      FinNotice("Show this code to a Spideli user who wants to send you money. They see your name before they confirm.".tr),
      const DsGap(DsSpace.lg),
      Builder(
        builder: (context) => DsButton.secondary(
          label: "Share my QR code".tr,
          icon: Icons.ios_share_rounded,
          expand: true,
          loading: _sharing,
          onPressed: _sharing
              ? null
              : () {
                  // Where the share menu points from on an iPad.
                  final RenderObject? box = context.findRenderObject();
                  final Rect? origin = box is RenderBox && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
                  _share(payload, origin);
                },
        ),
      ),
    ];
  }
}
