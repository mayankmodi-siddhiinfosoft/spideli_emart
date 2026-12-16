class AttributesModel {
  String? id;
  String? title;

  AttributesModel({this.id, this.title});

  /// Whether [a] and [b] are the same attribute: by `id` (its
  /// `vendor_attributes` document), as two attributes may have the same title
  /// ("Size" for clothes and for shoes); by title only when one has no id, as
  /// the product form always compared them.
  static bool isSame(AttributesModel a, AttributesModel b) {
    final String idA = a.id ?? '';
    final String idB = b.id ?? '';
    return idA.isNotEmpty && idB.isNotEmpty ? idA == idB : a.title == b.title;
  }

  AttributesModel.fromJson(Map<String, dynamic> json) {
    id = json['id'];
    title = json['title'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['id'] = id;
    data['title'] = title;
    return data;
  }
}
