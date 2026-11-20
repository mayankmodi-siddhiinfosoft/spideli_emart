class DriverDocumentModel {
  List<Documents>? documents;
  String? id;
  String? type;

  DriverDocumentModel({this.documents, this.id});

  DriverDocumentModel.fromJson(Map<String, dynamic> json) {
    if (json['documents'] != null) {
      documents = <Documents>[];
      json['documents'].forEach((v) {
        documents!.add(Documents.fromJson(v));
      });
    }
    id = json['id'];
    type = json['type'];
  }

  /// A record's stored `documents` list with [entry] in place of the entry
  /// for the same documentId (or added at the end). Every other entry is kept
  /// exactly as stored (not re-serialised), so the admin's review keys and an
  /// approved entry survive the store's next upload unchanged.
  static List<dynamic> withEntry(Object? storedDocuments, Documents entry) {
    final List<dynamic> list = storedDocuments is List ? List<dynamic>.of(storedDocuments) : <dynamic>[];
    final int index = list.indexWhere((e) => e is Map && e['documentId'] == entry.documentId);
    if (index < 0) {
      list.add(entry.toJson());
    } else {
      list[index] = entry.toJson();
    }
    return list;
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    if (documents != null) {
      data['documents'] = documents!.map((v) => v.toJson()).toList();
    }
    data['id'] = id;
    data['type'] = type;
    return data;
  }
}

class Documents {
  String? frontImage;
  String? status;
  String? documentId;
  String? backImage;

  /// Every other key of the stored entry (the admin's review: rejectReason,
  /// reviewedAt, number, expireAt, ...), written back as read, so saving the
  /// list after one upload keeps them on the other entries and an approved
  /// entry stays identical (the documents_verify rule refuses an approved
  /// entry the holder changed; client point 111).
  Map<String, dynamic> extra = {};

  static const Set<String> _ownKeys = {'frontImage', 'status', 'documentId', 'backImage'};

  /// The own keys the stored entry held, so a null one that was absent stays
  /// absent and the entry comes back identical.
  Set<String> _storedKeys = <String>{};

  /// The previous review's outcome and who made it / when.
  static const Set<String> _reviewKeys = {
    'rejectReason',
    'rejectionReason',
    'reason',
    'reviewedAt',
    'reviewedBy',
    'approvedAt',
    'approvedBy',
    'rejectedAt',
    'rejectedBy',
  };

  Documents({this.frontImage, this.status, this.documentId, this.backImage});

  Documents.fromJson(Map<String, dynamic> json) {
    extra = Map<String, dynamic>.from(json)..removeWhere((key, _) => _ownKeys.contains(key));
    _storedKeys = _ownKeys.where(json.containsKey).toSet();
    frontImage = json['frontImage'];
    status = json['status'];
    documentId = json['documentId'];
    backImage = json['backImage'];
  }

  /// A new upload by the store owner starts a new review: the previous
  /// rejection reason and reviewer go (as in the Driver app); every other key
  /// stays.
  void clearReview() => extra.removeWhere((key, _) => _reviewKeys.contains(key));

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{...extra};
    void put(String key, String? value) {
      if (value != null || _storedKeys.contains(key)) data[key] = value;
    }

    put('frontImage', frontImage);
    put('status', status);
    put('documentId', documentId);
    put('backImage', backImage);
    return data;
  }
}
