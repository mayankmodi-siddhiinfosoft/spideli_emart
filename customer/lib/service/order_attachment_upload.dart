import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:customer/service/fire_store_utils.dart';
import 'package:customer/utils/order_attachment.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';

/// Where the customer takes the Attached Document from (spec F52).
enum AttachmentSource { camera, gallery, files }

/// A file the customer picked, before it is sent.
class PickedDocument {
  const PickedDocument({required this.name, required this.size, required this.contentType, this.path, this.bytes});

  final String name;

  /// In bytes.
  final int size;

  /// Read from the file's first bytes ([OrderAttachmentRules.contentTypeOf]):
  /// null when it is neither a photo nor a PDF.
  final String? contentType;

  /// The file on the phone, else its [bytes].
  final String? path;
  final Uint8List? bytes;
}

/// Picks and uploads the Attached Document of an order (spec F52 2.3).
abstract final class OrderAttachmentUpload {
  /// A photo is sent at most this wide or high: a prescription stays
  /// readable and the photo far under 5 MB.
  static const double photoMaxSide = 2400;

  /// How long an upload may take on a slow connection.
  static const Duration limit = Duration(minutes: 2);

  /// The file the customer picks: a photo taken now, one from the gallery,
  /// or a file (a PDF or a photo). Null when they cancelled.
  static Future<PickedDocument?> pick(AttachmentSource source) async {
    if (source == AttachmentSource.files) {
      final PlatformFile? file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: OrderAttachmentRules.pickerExtensions);
      if (file == null) return null;
      final String? path = file.path;
      return PickedDocument(
        name: file.name,
        size: file.lengthSync() ?? await file.length() ?? 0,
        contentType: OrderAttachmentRules.contentTypeOf(await _head(file.xFile), name: file.name),
        path: path,
        bytes: path == null ? await file.readAsBytes() : null,
      );
    }
    final XFile? photo = await ImagePicker().pickImage(
      source: source == AttachmentSource.camera ? ImageSource.camera : ImageSource.gallery,
      maxWidth: photoMaxSide,
      maxHeight: photoMaxSide,
      imageQuality: 85,
    );
    if (photo == null) return null;
    return PickedDocument(
      name: photo.name,
      size: await photo.length(),
      contentType: OrderAttachmentRules.contentTypeOf(await _head(photo), name: photo.name),
      path: photo.path,
    );
  }

  /// The file's first bytes, which tell its type.
  static Future<List<int>> _head(XFile file) async {
    final List<int> head = [];
    try {
      await for (final List<int> chunk in file.openRead(0, 1024)) {
        head.addAll(chunk);
      }
    } catch (_) {
      // Judged by its name instead.
    }
    return head;
  }

  /// Uploads [file] for the signed-in customer, with its content type, and
  /// returns what the order keeps of it.
  static Future<OrderAttachment> send(PickedDocument file) async {
    final String uid = FireStoreUtils.getCurrentUid();
    final String? type = file.contentType;
    if (uid.isEmpty || type == null || (file.path == null && file.bytes == null)) throw StateError('The document cannot be sent');
    // Milliseconds only, as the website writes it: 2026-12-07T13:28:12.082Z.
    final DateTime now = DateTime.fromMillisecondsSinceEpoch(DateTime.now().millisecondsSinceEpoch, isUtc: true);
    final Reference ref = FirebaseStorage.instance.ref(OrderAttachmentRules.storagePath(uid: uid, contentType: type, millis: now.millisecondsSinceEpoch, random: _random()));
    final SettableMetadata meta = SettableMetadata(contentType: type);
    final UploadTask task = file.path != null ? ref.putFile(File(file.path!), meta) : ref.putData(file.bytes!, meta);
    try {
      await task.timeout(limit);
    } on TimeoutException {
      await task.cancel().catchError((Object _) => false);
      rethrow;
    }
    final String url = await ref.getDownloadURL().timeout(const Duration(seconds: 30));
    return OrderAttachment(url: url, name: OrderAttachmentRules.shortName(file.name, type), type: type, size: file.size, uploadedAt: now.toIso8601String());
  }

  static String _random() {
    const String chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final Random random = Random.secure();
    return List<String>.generate(8, (_) => chars[random.nextInt(chars.length)]).join();
  }
}
