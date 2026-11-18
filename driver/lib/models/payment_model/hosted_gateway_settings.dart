/// `settings/{mycoolpay_settings | mypvit_settings | sebpay_cm_settings |
/// sebpay_gn_settings}`, written by the admin panel like every other
/// gateway's settings: the switch, the region and country, and the keys the
/// app calls the provider with (see .claude/PAYMENT-GATEWAYS-CONTRACT.md).
/// The same as the Customer app's model.
class HostedGatewaySettings {
  bool? enable;
  bool? isSandbox;
  String? name;
  String? image;

  /// Overrides the gateway's own country (ISO 3166 alpha-2), when set.
  String? countryCode;

  /// Every field of the document the app pays with, keys included (MyCoolPay
  /// `publicKey`, `currency`, `paymentMode`, `isWithdrawEnabled`; MyPVIT
  /// `accountCode`, `password`, the `*Code` URL codes; Sebpay `publicKey`,
  /// `secretKey`, `baseUrl`...).
  /// Never [serverOnly]: the app pays without them, so it never keeps them.
  Map<String, dynamic> fields = {};

  /// Fields the admin keeps in the same document for the server only
  /// (MyCoolPay #92: the private key signs callbacks and payouts; the
  /// callback token, and the callback URL that carries it).
  /// PI-SPI's mTLS certificate and key are the production server's only
  /// (the apps call the BCEAO sandbox alone, client's choice of 17 Nov 2026).
  static const Set<String> serverOnly = {'privateKey', 'callbackToken', 'callbackUrl', 'mtlsCert', 'mtlsKey'};

  /// Whether [key] of the document [json] (`settings/{doc}`) is the
  /// server's only. A `callbackUrl` is the server's when it carries a callback
  /// token (MyCoolPay, MyPVIT: the providers have it already). Sebpay's is
  /// sent with each payment (#92: nothing is set in its dashboard; its
  /// webhooks are signed with the secret key), so the app keeps it.
  static bool _serverOnly(String key, Map<String, dynamic> json, String? doc) {
    if (key != 'callbackUrl') return serverOnly.contains(key);
    final bool sebpay = (doc ?? '').startsWith('sebpay_') || (json['gateway']?.toString().toLowerCase() ?? '').startsWith('sebpay');
    if (sebpay) return false;
    return json.containsKey('callbackToken') || const {'mycoolpay', 'mypvit'}.contains(json['gateway']?.toString().toLowerCase());
  }

  HostedGatewaySettings({this.enable, this.isSandbox, this.name, this.image, this.countryCode});

  /// A value the settings cache can keep as JSON.
  static bool _plain(Object? v) => v == null || v is String || v is num || v is bool || (v is List && v.every(_plain)) || (v is Map && v.values.every(_plain));

  static bool? _bool(Object? v) => v is bool ? v : (v is String ? v.toLowerCase() == 'true' : null);

  /// [doc]: the `settings` document's id when read from Firestore (it tells
  /// Sebpay's documents apart); a cached copy is already filtered.
  HostedGatewaySettings.fromJson(Map<String, dynamic> json, {String? doc}) {
    fields = {
      for (final e in json.entries)
        if (e.key != 'regionIds' && !_serverOnly(e.key, json, doc) && _plain(e.value)) e.key: e.value,
    };
    // MyCoolPay's switch is `isEnabled` (#92; the admin also writes `enable`).
    enable = _bool(json['isEnabled'] ?? json['enable']);
    // The apps charge MyCoolPay in XAF: set to another currency (EUR, its
    // payment page only), it is not offered rather than refusing each payment.
    final String currency = (json['currency'] ?? '').toString().trim().toUpperCase();
    if (json['gateway']?.toString().toLowerCase() == 'mycoolpay' && currency.isNotEmpty && currency != 'XAF') enable = false;
    isSandbox = _bool(json['isSandbox']);
    // PI-SPI from the apps: the BCEAO sandbox only (#92, client's choice of
    // 17 Nov 2026). Production needs the BCEAO mTLS certificate, which only a
    // server may hold, so a live PI-SPI is not offered by the apps.
    final bool pispi = doc == 'pispi_settings' || json['gateway']?.toString().toLowerCase() == 'pispi';
    if (pispi && isSandbox != true) enable = false;
    name = json['name']?.toString();
    image = json['image']?.toString();
    final String code = (json['countryCode'] ?? '').toString().trim();
    countryCode = code.isEmpty ? null : code.toUpperCase();
  }

  /// A text field of the document ('' when missing).
  String text(String key) => (fields[key] ?? '').toString().trim();

  /// The cached copy: the switch as decided here in both of its fields, so
  /// a gateway this class turned off (MyCoolPay in another currency, PI-SPI
  /// outside the sandbox) stays off when the copy is read back.
  Map<String, dynamic> toJson() => {...fields, 'isEnabled': enable, 'enable': enable, 'isSandbox': isSandbox, 'name': name, 'image': image, 'countryCode': countryCode};
}
