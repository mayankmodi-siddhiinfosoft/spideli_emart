// Spec F52: the "Attached Document" of an e-commerce or multivendor order,
// for example the prescription of a pharmacy order. The admin sets, per
// section, whether checkout asks for one (`sections/{id}.orderAttachment`).
// The customer app uploads the file to Storage as soon as it is chosen and
// writes it in the order (`vendor_orders/{id}.attachment`); the store app
// shows it before the order is accepted.
//
// The same file in the customer and store apps. Pure Dart, unit tested in
// test/order_attachment_test.dart.

/// Whether a section's checkout asks for an Attached Document.
enum AttachmentMode { off, optional, required }

abstract final class OrderAttachmentRules {
  /// `sections/{id}.orderAttachment`: "off", "optional" or "required".
  static const String sectionField = 'orderAttachment';

  /// `vendor_orders/{id}.attachment`, written with the order.
  static const String orderField = 'attachment';

  /// Storage: `order_attachments/{customerUid}/{milliseconds}_{random}.{ext}`.
  static const String folder = 'order_attachments';

  /// One photo or PDF of 5 MB at most.
  static const int maxBytes = 5 * 1024 * 1024;

  /// The file's name kept on the order, in characters.
  static const int maxNameLength = 120;

  /// What the file picker offers.
  static const List<String> pickerExtensions = ['pdf', 'jpg', 'jpeg', 'png', 'webp'];

  // The texts (keys of lib/lang).
  static const String title = 'Attached Document';
  static const String optional = '(optional)';
  static const String help = 'A photo or a PDF, at most 5 MB (for example a prescription).';
  static const String requiredMessage = 'Please attach the document (for example the prescription).';
  static const String uploading = 'Uploading the document…';
  static const String waitMessage = 'Please wait: the document is still uploading.';
  static const String typeMessage = 'The document must be a photo (JPG, PNG, WEBP) or a PDF.';
  static const String sizeMessage = 'The document must be 5 MB or less.';
  static const String failedMessage = 'The document could not be sent. Please try again.';
  static const String notOpenedMessage = 'The document could not be opened.';

  /// "Remove" and "Open" of the document. Their own keys: the app's "Remove"
  /// and "Open" (a store that is open) say something else in French.
  static const String removeKey = 'attachment_remove';
  static const String openKey = 'attachment_open';

  static const Set<String> _flags = {'delivery-service', 'ecommerce-service'};

  /// The services' English names (`serviceType`), which the admin can
  /// rename: read only for a section saved without a code.
  static const Set<String> _types = {'multivendor delivery service', 'ecommerce service'};

  /// The mode of the section whose document is [section]. A multivendor or
  /// e-commerce section asks for an optional document unless the admin chose
  /// "off" or "required"; every other section never asks.
  static AttachmentMode modeOf(Map<String, dynamic>? section) {
    if (section == null || !takesOne(serviceTypeFlag: section['serviceTypeFlag'], serviceType: section['serviceType'])) return AttachmentMode.off;
    final Object? value = section[sectionField];
    return switch (value is String ? value.trim().toLowerCase() : '') {
      'off' => AttachmentMode.off,
      'required' => AttachmentMode.required,
      _ => AttachmentMode.optional,
    };
  }

  /// A multivendor or e-commerce section (the pharmacy is one of them), known
  /// by its service code (`serviceTypeFlag`, any case): a section of another
  /// code never takes one, whatever its service is called. Only a section
  /// saved without a code is known by its service's name, as before.
  static bool takesOne({Object? serviceTypeFlag, Object? serviceType}) {
    final String flag = serviceTypeFlag is String ? serviceTypeFlag.trim().toLowerCase() : '';
    if (flag.isNotEmpty) return _flags.contains(flag);
    return serviceType is String && _types.contains(serviceType.trim().toLowerCase());
  }

  /// The file's type from its first bytes, whatever its name says: a JPEG,
  /// PNG or WEBP photo, or a PDF; null for anything else. A file whose bytes
  /// could not be read is judged by its name's extension.
  static String? contentTypeOf(List<int> head, {String name = ''}) {
    if (head.isEmpty) return _byExtension(name);
    bool at(int offset, List<int> signature) {
      if (head.length < offset + signature.length) return false;
      for (int i = 0; i < signature.length; i++) {
        if (head[offset + i] != signature[i]) return false;
      }
      return true;
    }

    if (at(0, const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
    if (at(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) return 'image/png';
    if (at(0, const [0x52, 0x49, 0x46, 0x46]) && at(8, const [0x57, 0x45, 0x42, 0x50])) return 'image/webp';
    // "%PDF-", which a PDF may have a few bytes after its start.
    for (int i = 0; i < head.length && i < 1024; i++) {
      if (at(i, const [0x25, 0x50, 0x44, 0x46, 0x2D])) return 'application/pdf';
    }
    return null;
  }

  static String? _byExtension(String name) {
    final int dot = name.lastIndexOf('.');
    return switch (dot < 0 ? '' : name.substring(dot + 1).toLowerCase()) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      'pdf' => 'application/pdf',
      _ => null,
    };
  }

  /// The extension of the stored file.
  static String extensionOf(String contentType) => switch (contentType) {
    'image/jpeg' => 'jpg',
    'image/png' => 'png',
    'image/webp' => 'webp',
    _ => 'pdf',
  };

  /// Why the file cannot be sent (a text key), or null. An empty file is
  /// neither a photo nor a PDF.
  static String? fileProblem({required String? contentType, required int size}) {
    if (contentType == null || size <= 0) return typeMessage;
    if (size > maxBytes) return sizeMessage;
    return null;
  }

  /// Why the order cannot be placed yet (a text key), or null.
  static String? placeOrderProblem({required AttachmentMode mode, required bool uploading, required bool attached}) {
    if (uploading) return waitMessage;
    if (mode == AttachmentMode.required && !attached) return requiredMessage;
    return null;
  }

  /// Where the customer [uid]'s file is stored.
  static String storagePath({required String uid, required String contentType, required int millis, required String random}) =>
      '$folder/$uid/${millis}_$random.${extensionOf(contentType)}';

  /// The file's name as the order keeps it: 120 characters at most, with its
  /// extension; a file without a name is "document.pdf" or the like.
  static String shortName(String name, String contentType) {
    final String clean = name.split(RegExp(r'[\\/]')).last.trim();
    if (clean.isEmpty) return 'document.${extensionOf(contentType)}';
    if (clean.length <= maxNameLength) return clean;
    final int dot = clean.lastIndexOf('.');
    final String extension = dot > 0 && clean.length - dot <= 6 ? clean.substring(dot) : '';
    final String stem = extension.isEmpty ? clean : clean.substring(0, dot);
    // Whole characters only: an emoji is never cut in two.
    final StringBuffer kept = StringBuffer();
    for (final int rune in stem.runes) {
      final String char = String.fromCharCode(rune);
      if (kept.length + char.length + extension.length > maxNameLength) break;
      kept.write(char);
    }
    return '$kept$extension';
  }
}

/// The document of an order (`vendor_orders/{id}.attachment`).
class OrderAttachment {
  const OrderAttachment({required this.url, required this.name, required this.type, required this.size, required this.uploadedAt});

  /// The download URL.
  final String url;

  /// The file's name, 120 characters at most.
  final String name;

  /// image/jpeg, image/png, image/webp or application/pdf.
  final String type;

  /// In bytes.
  final int size;

  /// When it was uploaded, as ISO text.
  final String uploadedAt;

  /// A photo, shown with a small preview.
  bool get isImage => type.startsWith('image/');

  Map<String, dynamic> toJson() => {'url': url, 'name': name, 'type': type, 'size': size, 'uploadedAt': uploadedAt};

  /// The order's document; null when it has none (missing, null, no URL).
  static OrderAttachment? fromJson(Object? json) {
    if (json is! Map) return null;
    final Object? url = json['url'];
    if (url is! String || url.trim().isEmpty) return null;
    String text(Object? value) => value is String ? value.trim() : '';
    final Object? size = json['size'];
    final String name = text(json['name']);
    final String type = text(json['type']);
    return OrderAttachment(
      url: url.trim(),
      name: name.isEmpty ? 'document' : name,
      // Without a type, the stored file's extension tells.
      type: type.isNotEmpty ? type : OrderAttachmentRules._byExtension(Uri.tryParse(url.trim())?.path ?? '') ?? 'application/octet-stream',
      size: size is num ? size.toInt() : int.tryParse(text(size)) ?? 0,
      uploadedAt: text(json['uploadedAt']),
    );
  }
}
