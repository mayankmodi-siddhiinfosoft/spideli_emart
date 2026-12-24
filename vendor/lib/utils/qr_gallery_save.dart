import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:image_gallery_saver_plus/image_gallery_saver_plus.dart';
import 'package:permission_handler/permission_handler.dart';

/// What saving an image to the phone's gallery came to.
enum GallerySave { saved, denied, failed }

/// Saves [bytes] (a PNG) to the phone's gallery as [name].
///
/// Android 10 and later write to Pictures through MediaStore with no
/// permission at all, so the image is saved first; only when that fails
/// (Android 9 and older) is the storage permission asked, which the manifest
/// declares up to API 28 only, then the save tried again. Storage, photos and
/// "all files access" are no longer declared for newer Android, so asking for
/// them first would always be refused. iOS asks for Photos first, as before.
Future<GallerySave> saveToGallery(
  Uint8List bytes, {
  required String name,
  bool? android,
  Future<Object?> Function(Uint8List bytes, String name)? save,
  Future<bool> Function()? askStorage,
  Future<bool> Function()? askPhotos,
}) async {
  final bool isAndroid = android ?? Platform.isAndroid;
  final Future<Object?> Function(Uint8List, String) write = save ?? _write;
  Future<bool> tryWrite() async {
    try {
      final Object? result = await write(bytes, name);
      return result is Map && result['isSuccess'] == true;
    } catch (_) {
      return false;
    }
  }

  if (isAndroid) {
    if (await tryWrite()) return GallerySave.saved;
    if (!await (askStorage ?? _askStorage)()) return GallerySave.denied;
    return await tryWrite() ? GallerySave.saved : GallerySave.failed;
  }
  if (!await (askPhotos ?? _askPhotos)()) return GallerySave.denied;
  return await tryWrite() ? GallerySave.saved : GallerySave.failed;
}

Future<Object?> _write(Uint8List bytes, String name) async =>
    await ImageGallerySaverPlus.saveImage(bytes, quality: 100, name: name, isReturnImagePathOfIOS: true);

Future<bool> _askStorage() async => (await Permission.storage.request()).isGranted;

Future<bool> _askPhotos() async {
  final PermissionStatus photos = await Permission.photos.request();
  if (photos.isGranted || photos.isLimited) return true;
  return (await Permission.storage.request()).isGranted;
}
