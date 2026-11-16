import 'package:customer/themes/ds/ds.dart';
import 'package:customer/utils/gateway_charge.dart';
import 'package:flutter/material.dart';

/// A checkout's payment row for [method] (a `PaymentGateway` name), drawn by
/// [child]. A gateway the admin switched on that cannot charge [currency] (the
/// checkout's own: PayPal in XAF) stays listed but greyed out and not
/// selectable, with the reason under it in the words and colours of Spideli
/// Finance's pay sheet (client point 98). Any other row is [child] unchanged.
class GatewayAvailability extends StatelessWidget {
  const GatewayAvailability({super.key, required this.method, required this.currency, required this.child, this.indent = 66});

  final String method;
  final String? currency;
  final Widget child;

  /// Where the reason starts: under the row's name, past its logo.
  final double indent;

  @override
  Widget build(BuildContext context) {
    final String? reason = GatewayCharge.unavailableReason(method, currency);
    if (reason == null) return child;
    final c = DsColors.of(context);
    return Semantics(
      enabled: false,
      label: reason,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          IgnorePointer(child: Opacity(opacity: 0.55, child: child)),
          Padding(
            padding: EdgeInsetsDirectional.only(start: indent, end: DsSpace.sm, bottom: DsSpace.xs),
            child: Text(reason, style: DsTypography.caption.copyWith(color: c.danger)),
          ),
        ],
      ),
    );
  }
}
