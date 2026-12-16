class VendorCategoryModel {
  List<dynamic>? reviewAttributes;
  String? photo;
  String? description;
  String? id;
  String? title;

  VendorCategoryModel({this.reviewAttributes, this.photo, this.description, this.id, this.title});

  /// Whether [a] and [b] are the same category: by `id`, as two categories
  /// may have the same title; by title only when one has no id, as the store
  /// form always compared them.
  static bool isSame(VendorCategoryModel a, VendorCategoryModel b) {
    final String idA = a.id ?? '';
    final String idB = b.id ?? '';
    return idA.isNotEmpty && idB.isNotEmpty ? idA == idB : a.title == b.title;
  }

  VendorCategoryModel.fromJson(Map<String, dynamic> json) {
    reviewAttributes = json['review_attributes'] ?? [];
    photo = json['photo'] ?? "";
    description = json['description'] ?? '';
    id = json['id'] ?? "";
    title = json['title'] ?? "";
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['review_attributes'] = reviewAttributes;
    data['photo'] = photo;
    data['description'] = description;
    data['id'] = id;
    data['title'] = title;
    return data;
  }
}
