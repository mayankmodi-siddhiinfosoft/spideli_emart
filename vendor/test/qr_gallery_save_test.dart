import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vendor/utils/qr_gallery_save.dart';

/// Saving the store's QR code to the gallery once storage, photos and "all
/// files access" are no longer declared for newer Android (the manifest
/// removes MANAGE_EXTERNAL_STORAGE, READ_MEDIA_IMAGES and READ_MEDIA_VIDEO and
/// keeps READ/WRITE_EXTERNAL_STORAGE up to API 28): Android 10+ saves with no
/// question; Android 9 and older ask for storage only after a failed save;
/// iOS asks for Photos first.
void main() {
  final Uint8List png = Uint8List.fromList([1, 2, 3]);

  test('Android 10+: saved at once, no permission asked', () async {
    int writes = 0, asks = 0;
    final GallerySave r = await saveToGallery(png,
        name: 'qr',
        android: true,
        save: (b, n) async {
          writes++;
          return {'isSuccess': true, 'filePath': 'content://media/1'};
        },
        askStorage: () async {
          asks++;
          return false;
        });
    expect(r, GallerySave.saved);
    expect(writes, 1);
    expect(asks, 0, reason: 'the storage permission is not declared on Android 10+: asking would be refused');
  });

  test('Android 9 and older: a failed save asks for storage, then saves again', () async {
    bool granted = false;
    int writes = 0, asks = 0;
    final GallerySave r = await saveToGallery(png,
        name: 'qr',
        android: true,
        save: (b, n) async {
          writes++;
          if (!granted) throw Exception('SecurityException: WRITE_EXTERNAL_STORAGE');
          return {'isSuccess': true};
        },
        askStorage: () async {
          asks++;
          granted = true;
          return true;
        });
    expect(r, GallerySave.saved);
    expect(writes, 2);
    expect(asks, 1);
  });

  test('Android 9 and older, storage refused: "Permission denied", no second save', () async {
    int writes = 0;
    final GallerySave r = await saveToGallery(png,
        name: 'qr',
        android: true,
        save: (b, n) async {
          writes++;
          return {'isSuccess': false};
        },
        askStorage: () async => false);
    expect(r, GallerySave.denied);
    expect(writes, 1);
  });

  test('Android: granted but the save still fails is "failed", not "saved"', () async {
    final GallerySave r = await saveToGallery(png, name: 'qr', android: true, save: (b, n) async => {'isSuccess': false}, askStorage: () async => true);
    expect(r, GallerySave.failed);
  });

  test('iOS: Photos asked first; refused is "Permission denied" and nothing is written', () async {
    int writes = 0;
    expect(
        await saveToGallery(png,
            name: 'qr',
            android: false,
            save: (b, n) async {
              writes++;
              return {'isSuccess': true};
            },
            askPhotos: () async => false),
        GallerySave.denied);
    expect(writes, 0);
    expect(await saveToGallery(png, name: 'qr', android: false, save: (b, n) async => {'isSuccess': true}, askPhotos: () async => true), GallerySave.saved);
  });
}
