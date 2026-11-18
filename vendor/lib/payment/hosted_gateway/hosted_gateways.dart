/// The four hosted payment gateways (MyCoolPay, MyPVIT, Sebpay Cameroon,
/// Sebpay Guinee): one country and one currency each, their keys in their
/// settings document like the other gateways', the app calling the provider
/// (DirectHostedPaymentBackend).
///
/// Each has its settings in `settings/{settingsDoc}` (enable, isSandbox,
/// name, image, regionIds, countryCode and its keys), written by the admin
/// panel. The plan checkout offers one only when the store's region is known
/// and lies in the gateway's country ([RegionService.gatewaySettings]): a
/// store whose region is unknown sees none of them. See
/// .claude/PAYMENT-GATEWAYS-CONTRACT.md.
library;

class HostedGateway {
  /// The `PaymentGateway` name (stored as the subscription's payment type).
  final String method;

  /// The key of Spideli Finance's gateway table and `payment_receipts`.
  final String financeKey;

  /// `settings/{settingsDoc}`.
  final String settingsDoc;

  /// Where `FireStoreUtils.getPaymentSettingsData` keeps its settings.
  final String prefsKey;

  /// ISO 3166 alpha-2 of the one country it serves (the settings' own
  /// `countryCode` overrides it).
  final String country;

  /// Every country it serves when it serves several (PI-SPI: the UEMOA);
  /// empty: [country] alone.
  final Set<String> countries;

  /// The one currency it charges.
  final String currency;

  /// The brand name shown to the store (not translated).
  final String label;

  final String logo;

  const HostedGateway({
    required this.method,
    required this.financeKey,
    required this.settingsDoc,
    required this.prefsKey,
    required this.country,
    required this.currency,
    required this.label,
    required this.logo,
    this.countries = const {},
  });

  /// The countries it serves.
  Set<String> get servedCountries => countries.isEmpty ? {country} : countries;
}

abstract final class HostedGateways {
  static const String myCoolPay = 'myCoolPay';
  static const String myPvit = 'myPvit';
  static const String sebpayCm = 'sebpayCm';
  static const String sebpayGn = 'sebpayGn';

  /// PI-SPI (#92), the BCEAO's instant payments in the UEMOA, in XOF: a
  /// payment request to the customer's alias, accepted in their bank app.
  static const String pispi = 'pispi';

  /// The UEMOA: Bénin, Burkina Faso, Côte d'Ivoire, Guinée-Bissau, Mali,
  /// Niger, Sénégal, Togo.
  static const Set<String> uemoa = {'BJ', 'BF', 'CI', 'GW', 'ML', 'NE', 'SN', 'TG'};

  static const List<HostedGateway> all = [
    HostedGateway(
      method: myCoolPay,
      financeKey: 'mycoolpay',
      settingsDoc: 'mycoolpay_settings',
      prefsKey: 'myCoolPaySettings',
      country: 'CM',
      currency: 'XAF',
      label: 'MyCoolPay',
      logo: 'assets/images/mycoolpay.png',
    ),
    HostedGateway(
      method: myPvit,
      financeKey: 'mypvit',
      settingsDoc: 'mypvit_settings',
      prefsKey: 'myPvitSettings',
      country: 'GA',
      currency: 'XAF',
      label: 'MyPVIT',
      logo: 'assets/images/mypvit.png',
    ),
    HostedGateway(
      method: sebpayCm,
      financeKey: 'sebpay_cm',
      settingsDoc: 'sebpay_cm_settings',
      prefsKey: 'sebpayCmSettings',
      country: 'CM',
      currency: 'XAF',
      label: 'Sebpay',
      logo: 'assets/images/sebpay.png',
    ),
    HostedGateway(
      method: sebpayGn,
      financeKey: 'sebpay_gn',
      settingsDoc: 'sebpay_gn_settings',
      prefsKey: 'sebpayGnSettings',
      country: 'GN',
      currency: 'GNF',
      label: 'Sebpay',
      logo: 'assets/images/sebpay.png',
    ),
    HostedGateway(
      method: pispi,
      financeKey: 'pispi',
      settingsDoc: 'pispi_settings',
      prefsKey: 'pispiSettings',
      country: 'SN',
      countries: uemoa,
      currency: 'XOF',
      label: 'PI-SPI',
      logo: 'assets/images/pispi.png',
    ),
  ];

  static HostedGateway? of(String? method) => all.where((g) => g.method == method).firstOrNull;

  static HostedGateway? ofPrefsKey(String prefsKey) => all.where((g) => g.prefsKey == prefsKey).firstOrNull;

  static HostedGateway? ofFinanceKey(String key) => all.where((g) => g.financeKey == key).firstOrNull;

  /// Whether [method] (a `PaymentGateway` name) is one of the four.
  static bool isHosted(String? method) => of(method) != null;
}

/// The name a payment method is shown with: the brand of a hosted gateway
/// ("MyPVIT", "Sebpay"), else the method's name as the app always showed it
/// (`capitalizeString()` of constant.dart: "payStack" -> "Paystack").
abstract final class PaymentMethodLabel {
  static String of(String method) {
    final HostedGateway? g = HostedGateways.of(method);
    if (g != null) return g.label;
    return method.isEmpty ? method : '${method[0].toUpperCase()}${method.substring(1).toLowerCase()}';
  }
}
