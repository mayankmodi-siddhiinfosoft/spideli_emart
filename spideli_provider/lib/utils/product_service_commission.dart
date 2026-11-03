import 'dart:math' as math;

/// The Admin Product & Service Commission (client point 87) - the same rule in
/// the Customer, Store, Driver, Provider and Worker apps (this file is mirrored
/// in each of them; keep the copies identical).
///
/// A second admin commission, paid by the store or the provider out of their
/// earnings. The customer's price never changes, and `adminCommission` keeps
/// meaning the current commission.
///
/// * Set on `sections/{id}`, `vendors/{id}` and `users/{providerId}`, in the
///   field [configField]: `{ enable, type: percentage | fixed, commission }`.
/// * `settings/AdminProductServiceCommission { isEnabled }` is its own master
///   switch: off when the document is missing.
/// * The store's / provider's own rate wins over the section's.
/// * Placing an order records the RULE ([orderFields]), so a later change of
///   rate does not touch it. An order that records none is never charged.
/// * Crediting the earnings works out the AMOUNT on what it credits, and takes
///   it once, in the same transaction: [amountField] on the order, the wallet
///   row and the balance. Above 0 there, it was taken already, by a panel too.
class ProductServiceCommission {
  const ProductServiceCommission(this.type, this.value);

  /// [percentage] or [fixed].
  final String type;

  /// The rate, or the fixed amount for each product or service ordered.
  final double value;

  static const String percentage = 'percentage';
  static const String fixed = 'fixed';

  /// The setting on a section, a store or a provider, and the amount taken on an order.
  static const String configField = 'productServiceCommission';
  static const String amountField = 'productServiceCommission';
  static const String typeField = 'productServiceCommissionType';
  static const String valueField = 'productServiceCommissionValue';

  /// The master switch: `settings/{settingsDoc}`.
  static const String settingsDoc = 'AdminProductServiceCommission';

  static const String deductedNote = 'Admin Product & Service Commission Deducted';
  static const String refundNote = 'Admin Product & Service Commission refund';

  static double _number(Object? value) => double.tryParse('${value ?? ''}') ?? 0;

  /// The rate one level sets; null when it is missing, off or empty.
  static ProductServiceCommission? fromConfig(Object? raw) {
    if (raw is! Map || raw['enable'] != true) return null;
    final double value = _number(raw['commission']);
    if (value <= 0) return null;
    return ProductServiceCommission(_normalType(raw['type']), value);
  }

  /// The rate that applies to a new order: none unless the master switch is on,
  /// else [own] (the store's / provider's) when it is on, else [section]'s.
  static ProductServiceCommission? resolve({Object? master, Object? own, Object? section}) {
    if (master is! Map || master['isEnabled'] != true) return null;
    return fromConfig(own) ?? fromConfig(section);
  }

  /// Anything but a percentage is a fixed amount, as for the current commission.
  static String _normalType(Object? raw) {
    final String type = '${raw ?? ''}'.trim().toLowerCase();
    return type == percentage || type == 'percent' ? percentage : fixed;
  }

  /// What is charged on [base]: a percentage of it, or the fixed amount for
  /// each of [items] ordered; rounded to cents, never more than [base].
  double amountOn(double base, {num items = 1}) {
    final double positive = math.max(base, 0);
    final double amount = type == percentage ? positive * value / 100 : value * items;
    return _round(math.min(amount, positive));
  }

  static double _round(double amount) => (amount * 100).roundToDouble() / 100;

  /// The base on a store order: the products after discounts, without tax,
  /// delivery, tip or packaging, and without the current commission, which item
  /// prices already include. The same item figure the store is credited
  /// (`vendorOrderCredit`); [adminCommission] is 0 when the section has the
  /// current commission off.
  static double storeBase({required double subTotal, required double discount, double adminCommission = 0}) =>
      (adminCommission > 0 ? subTotal / (1 + (adminCommission / 100)) : subTotal) - discount;

  /// The rule the placing side writes on the order. With no [rate] it records
  /// that none applied.
  static Map<String, dynamic> orderFields(ProductServiceCommission? rate) => {typeField: rate?.type, valueField: rate?.value ?? 0.0};

  /// The amount taken on [order]; 0 until it is.
  static double amountOf(Map<dynamic, dynamic>? order) => _number(order?[amountField]);

  /// The rule [order] records; null when none applied, or it records none.
  static ProductServiceCommission? rateOf(Map<dynamic, dynamic>? order) {
    final double value = _number(order?[valueField]);
    if (value <= 0) return null;
    return ProductServiceCommission(_normalType(order?[typeField]), value);
  }

  /// Each product ordered on a store order: the sum of `products[].quantity`.
  static num storeItems(Map<dynamic, dynamic>? order) {
    final Object? products = order?['products'];
    if (products is! List) return 0;
    return products.fold<num>(0, (total, product) => total + (product is Map ? _number(product['quantity']) : 0));
  }

  /// Each service ordered on a booking: its `quantity`, 1 for an hourly booking,
  /// whose quantity is its hours.
  static num bookingItems(Map<dynamic, dynamic>? booking) {
    final Object? service = booking?['provider'];
    return service is Map && service['priceUnit'] == 'Fixed' ? _number(booking?['quantity']) : 1;
  }

  /// What crediting [order] takes now: nothing when it was taken already or the
  /// order records no rule.
  static double dueOn(Map<dynamic, dynamic>? order, {required double base, required num items}) {
    if (amountOf(order) > 0) return 0;
    return rateOf(order)?.amountOn(base, items: items) ?? 0;
  }

  /// What a task job's tasks add when they are credited: a percentage of their
  /// [tasksPrice]. A fixed amount is for each service ordered: tasks add none.
  static double dueOnTasks(Map<dynamic, dynamic>? booking, {required double tasksPrice}) {
    final ProductServiceCommission? rate = rateOf(booking);
    return rate == null || rate.type != percentage ? 0 : rate.amountOn(tasksPrice);
  }

  /// `wallet/{id}` of the deduction: one per order, so a retry cannot take it
  /// twice. A task job's part has its own [suffix].
  static String walletRowId(String orderId, {String suffix = ''}) => 'pscommission_${suffix.isEmpty ? '' : '${suffix}_'}$orderId';

  /// The row that moves it: [amount] taken from [userId] when positive, given
  /// back when negative (a credit taken back). [transactionUser] is `vendor` or
  /// `provider`, the values the apps and panels read the ledger by.
  static Map<String, dynamic> walletRow({
    required String orderId,
    required String userId,
    required double amount,
    required String transactionUser,
    required Object date,
    String? serviceType,
    String suffix = '',
  }) => {
    'id': walletRowId(orderId, suffix: suffix),
    'amount': amount.abs(),
    'isTopUp': amount < 0,
    'order_id': orderId,
    'user_id': userId,
    'transactionUser': transactionUser,
    'payment_method': 'Wallet',
    'payment_status': 'success',
    'date': date,
    'serviceType': ?serviceType,
    'note': amount < 0 ? refundNote : deductedNote,
  };
}
