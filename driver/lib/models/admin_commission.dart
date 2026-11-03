class AdminCommission {
  String? amount;
  bool? isEnabled;
  String? commissionType;

  AdminCommission({this.amount, this.isEnabled, this.commissionType});

  /// The panel and the other apps store `{commission, enable, type}`. The older
  /// names are still read: only they were before, so a section's commission
  /// always read as off here, and a store this app credited kept it.
  AdminCommission.fromJson(Map<String, dynamic> json) {
    amount = (json['commission'] ?? json['fix_commission'])?.toString();
    isEnabled = json['enable'] ?? json['isEnabled'];
    commissionType = json['type'] ?? json['commissionType'];
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['commission'] = amount;
    data['enable'] = isEnabled;
    data['type'] = commissionType;
    return data;
  }
}
