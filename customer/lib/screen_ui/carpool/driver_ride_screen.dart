import 'package:customer/models/carpool_model.dart';
import 'package:customer/screen_ui/carpool/carpool_widgets.dart';
import 'package:customer/service/carpool_service.dart';
import 'package:customer/themes/ds/ds.dart';
import 'package:customer/themes/show_toast_dialog.dart';
import 'package:customer/utils/carpool_rules.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

// Spideli Carpool for people (APP-SPEC-CARPOOL-PEOPLE-2 sections 3.2, 3.4):
// the driver's page of one of their rides, live. The route, the seats
// booked, the prices of the legs, the car; the bookings (requested first):
// accept (before departure) or refuse a request; each booking's status,
// where its money is, the refund reason and, once settled, the driver's
// earning. Start the ride (from 2 hours before departure), finish it (the
// job then pays the driver and refunds the unanswered requests), or cancel
// it with a reason (every passenger refunded). Statuses only: the money is
// the server's (spec 2).
//
// Archetype **B - detail**.

class CarpoolDriverRideScreen extends StatefulWidget {
  final String rideId;
  final CpRide? initial;

  const CarpoolDriverRideScreen({super.key, required this.rideId, this.initial});

  @override
  State<CarpoolDriverRideScreen> createState() => _CarpoolDriverRideScreenState();
}

class _CarpoolDriverRideScreenState extends State<CarpoolDriverRideScreen> {
  late Stream<CpRide?> _ride = CarpoolService.watchRide(widget.rideId);
  late Stream<List<CpBooking>> _bookings = CarpoolService.rideBookings(widget.rideId);
  Future<CpSettings>? _settings;

  /// What is being sent: booking ids, or 'ride'.
  final Set<String> _busy = {};

  String get _uid => CarpoolService.uid;

  void _reload() => setState(() {
    _ride = CarpoolService.watchRide(widget.rideId);
    _bookings = CarpoolService.rideBookings(widget.rideId);
  });

  Future<void> _run(String key, Future<void> Function() action, {required String done, required String refused}) async {
    setState(() => _busy.add(key));
    try {
      await action();
      ShowToastDialog.showToast(done.tr);
    } catch (e) {
      cpShowError(e, refused: refused);
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _accept(CpBooking b) =>
      _run(b.id, () => CarpoolService.answer(b.id, accept: true), done: "Booking accepted. The passenger now sees your car's plate.", refused: "This booking can no longer be accepted.");

  Future<void> _refuse(CpBooking b) async {
    final bool sure = await DsDialog.confirm(
      title: "Refuse this booking?".tr,
      message: "The passenger is refunded in full to their Spideli wallet.".tr,
      confirmLabel: "Refuse".tr,
      cancelLabel: "Back".tr,
      destructive: true,
    );
    if (!sure || !mounted) return;
    await _run(b.id, () => CarpoolService.answer(b.id, accept: false), done: "Booking refused. The passenger is refunded.", refused: "This booking can no longer be refused.");
  }

  Future<void> _start(CpRide r) async {
    final bool sure = await DsDialog.confirm(
      title: "Start the ride?".tr,
      message: "Your passengers see that you are on the way. Requests not answered by departure are refused and refunded.".tr,
      confirmLabel: "Start".tr,
      cancelLabel: "Back".tr,
    );
    if (!sure || !mounted) return;
    await _run('ride', () => CarpoolService.startRide(r.id), done: "The ride has started.", refused: "This ride can no longer be started.");
  }

  Future<void> _finish(CpRide r) async {
    final bool sure = await DsDialog.confirm(
      title: "Finish the ride?".tr,
      message: "Within minutes you are paid for the accepted bookings, minus Spideli's commission. Requests you did not answer are refunded.".tr,
      confirmLabel: "Finish".tr,
      cancelLabel: "Back".tr,
    );
    if (!sure || !mounted) return;
    await _run('ride', () => CarpoolService.finishRide(r.id), done: "The ride is finished.", refused: "This ride can no longer be finished.");
  }

  Future<void> _cancel(CpRide r) async {
    // DsDialog.show's look, with a dialog that owns its field.
    final String? reason = await Get.dialog<String>(const _CancelRideDialog(), barrierColor: DsColors.resolve(Get.isDarkMode).scrim, transitionDuration: DsMotion.base);
    if (reason == null || !mounted) return;
    await _run('ride', () => CarpoolService.cancelRide(r.id, reason), done: "The ride is cancelled. Every passenger is refunded.", refused: "This ride can no longer be cancelled.");
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<CpRide?>(
      stream: _ride,
      initialData: widget.initial,
      builder: (context, snap) {
        if (snap.hasError && widget.initial == null) {
          return DsScaffold(
            title: "My ride".tr,
            body: DsErrorState(message: "Could not load this ride. Check your connection and try again.".tr, onRetry: _reload),
          );
        }
        final CpRide? ride = snap.data;
        if (ride == null) {
          return DsScaffold(
            title: "My ride".tr,
            body: snap.connectionState == ConnectionState.waiting
                ? const DsSkeletonList(itemCount: 3)
                : DsEmptyState(icon: Icons.directions_car_outlined, title: "This ride is no longer available".tr),
          );
        }
        _settings ??= CarpoolService.settings(ride.sectionId);
        return StreamBuilder<List<CpBooking>>(stream: _bookings, builder: (context, b) => _body(context, ride, b.data, b.hasError));
      },
    );
  }

  Widget _body(BuildContext context, CpRide ride, List<CpBooking>? bookings, bool bookingsFailed) {
    final c = context.dsColors;
    final t = context.dsText;
    final DateTime now = CarpoolService.clock();
    final List<CpPoint> points = ride.points;
    final bool busy = _busy.contains('ride');
    final bool canStart = CpRules.canStart(ride, uid: _uid, now: now);
    final bool canFinish = CpRules.canFinish(ride, uid: _uid);
    final bool canCancel = CpRules.canCancelRide(ride, uid: _uid);
    String money(num v) => cpMoney(v, regionId: ride.regionId, currency: ride.currency);

    return DsScaffold(
      title: "My ride".tr,
      maxContentWidth: DsLayout.contentMax,
      bottomBar: canStart || canFinish
          ? DsStickyBar(
              child: canFinish
                  ? DsButton.primary(key: const Key('cp_finish'), label: "Finish the ride".tr, icon: Icons.flag_rounded, expand: true, loading: busy, onPressed: busy ? null : () => _finish(ride))
                  : DsButton.primary(key: const Key('cp_start'), label: "Start the ride".tr, icon: Icons.play_arrow_rounded, expand: true, loading: busy, onPressed: busy ? null : () => _start(ride)),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(DsSpace.lg, DsSpace.md, DsSpace.lg, DsSpace.xxxl),
        children: [
          Wrap(
            spacing: DsSpace.xs,
            runSpacing: DsSpace.xs,
            children: [
              DsBadge(
                key: const Key('cp_ride_status'),
                label: cpRideStatusLabel(ride.status, departed: CpRules.departed(ride.departureAt, now)),
                tone: cpRideStatusTone(ride.status, departed: CpRules.departed(ride.departureAt, now)),
                small: true,
              ),
              DsBadge(
                label: '@booked of @seats seats booked'.trParams({'booked': '${ride.bookedSeats}', 'seats': '${ride.seats}'}),
                tone: DsTone.neutral,
                icon: Icons.event_seat_outlined,
                small: true,
              ),
            ],
          ),
          if (ride.status == CpRideStatus.published && !canStart) ...[
            const DsGap(DsSpace.xs),
            Text("You can start the ride from 2 hours before departure.".tr, style: t.caption.copyWith(color: c.textMuted)),
          ],
          if (ride.status == CpRideStatus.cancelled && ride.cancelReason.isNotEmpty) ...[
            const DsGap(DsSpace.xs),
            Text('Cancelled: @reason'.trParams({'reason': ride.cancelReason}), style: t.bodySm.copyWith(color: c.dangerStrong)),
          ],
          if (ride.status == CpRideStatus.completed && ride.completedBy == 'admin') ...[
            const DsGap(DsSpace.xs),
            Text("Marked as completed by Spideli.".tr, style: t.bodySm.copyWith(color: c.textSecondary)),
          ],
          const DsGap(DsSpace.md),
          CpRouteView(points: points, departureAt: ride.departureAt),
          DsFormSection(
            title: "Price of a seat".tr,
            icon: Icons.payments_outlined,
            children: [
              if (points.length > 2 && ride.legPrices.length == points.length - 1)
                for (int k = 0; k < points.length - 1; k++) _row(context, '${points[k].name} → ${points[k + 1].name}', money(ride.legPrices[k])),
              _row(context, "Whole ride".tr, money(ride.pricePerSeat), strong: true),
            ],
          ),
          DsFormSection(
            title: "Car".tr,
            icon: Icons.directions_car_outlined,
            children: [
              if (ride.car.label.isNotEmpty) _row(context, "Car".tr, ride.car.label),
              if (ride.car.plate.isNotEmpty) _row(context, "Plate".tr, ride.car.plate),
              if (ride.notes.isNotEmpty) Text(ride.notes, style: t.body.copyWith(color: c.textSecondary)),
            ],
          ),
          DsSectionHeader(
            title: "Bookings".tr,
            icon: Icons.confirmation_number_outlined,
            trailing: bookings == null ? null : Text('${bookings.length}', style: t.caption.copyWith(color: c.textMuted)),
          ),
          if (bookingsFailed && bookings == null)
            DsErrorState(compact: true, message: "Could not load the bookings. Check your connection and try again.".tr, onRetry: _reload)
          else if (bookings == null)
            const DsSkeletonList(itemCount: 2)
          else if (bookings.isEmpty)
            Text("No booking yet. Passengers book and pay on Spideli; their requests show here.".tr, style: t.bodySm.copyWith(color: c.textMuted))
          else
            for (final CpBooking b in bookings) _bookingCard(context, ride, b, now),
          const DsGap(DsSpace.md),
          DsInlineAlert(
            tone: DsTone.info,
            icon: Icons.info_outline_rounded,
            title: "How you are paid".tr,
            message: "Passengers pay when they book and Spideli keeps the money. Answer each request before departure: unanswered ones are refused and refunded. Once you finish the ride, you receive the accepted bookings' price minus Spideli's commission in your Spideli wallet."
                .tr,
          ),
          if (canCancel) ...[
            const DsGap(DsSpace.lg),
            DsButton.dangerTonal(key: const Key('cp_cancel_ride'), label: "Cancel the ride".tr, icon: Icons.cancel_outlined, expand: true, loading: busy, onPressed: busy ? null : () => _cancel(ride)),
          ],
        ],
      ),
    );
  }

  Widget _bookingCard(BuildContext context, CpRide ride, CpBooking b, DateTime now) {
    final c = context.dsColors;
    final t = context.dsText;
    final bool busy = _busy.contains(b.id);
    final bool canAccept = CpRules.canAccept(b, ride: ride, uid: _uid, now: now);
    final bool canRefuse = CpRules.canRefuse(b, uid: _uid);
    String money(num v) => cpMoney(v, regionId: b.regionId.isEmpty ? ride.regionId : b.regionId, currency: b.currency.isEmpty ? ride.currency : b.currency);
    return DsCard.outlined(
      key: Key('cp_booking_${b.id}'),
      margin: const EdgeInsets.only(bottom: DsSpace.md),
      padding: const EdgeInsets.all(DsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CpPersonLine(uid: b.passengerId, role: '${cpSeats(b.seats)} · ${b.pickup.name} → ${b.dropoff.name}', size: 36),
          const DsGap(DsSpace.sm),
          Wrap(
            spacing: DsSpace.xs,
            runSpacing: DsSpace.xs,
            children: [
              DsBadge(key: Key('cp_booking_status_${b.id}'), label: cpBookingStatusLabel(b, forDriver: true), tone: cpBookingStatusTone(b.status), small: true),
              if (b.paymentStatus.isNotEmpty) DsBadge(label: cpPaymentLabel(b.paymentStatus, forDriver: true), tone: cpPaymentTone(b.paymentStatus), icon: cpPaymentIcon(b.paymentStatus), small: true),
            ],
          ),
          const DsGap(DsSpace.xs),
          _row(context, "Paid by the passenger".tr, money(b.total)),
          if (b.paymentStatus == CpPayment.settled && b.driverEarning != null) _row(context, "Your earning".tr, money(b.driverEarning!), strong: true, key: Key('cp_earning_${b.id}')),
          FutureBuilder<CpSettings>(
            future: _settings,
            builder: (context, s) {
              final String? sentence = cpRefundSentence(b, forDriver: true, freeCancelHours: s.data?.freeCancelHours);
              if (sentence == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: DsSpace.xs),
                child: Text(sentence, style: t.bodySm.copyWith(color: c.textSecondary)),
              );
            },
          ),
          if (canAccept || canRefuse) ...[
            const DsGap(DsSpace.sm),
            Row(
              children: [
                if (canRefuse)
                  Expanded(
                    child: DsButton.dangerTonal(key: Key('cp_refuse_${b.id}'), label: "Refuse".tr, size: DsButtonSize.sm, expand: true, onPressed: busy ? null : () => _refuse(b)),
                  ),
                if (canRefuse && canAccept) const DsGap(DsSpace.sm),
                if (canAccept)
                  Expanded(
                    child: DsButton.primary(key: Key('cp_accept_${b.id}'), label: "Accept".tr, size: DsButtonSize.sm, expand: true, loading: busy, onPressed: busy ? null : () => _accept(b)),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(BuildContext context, String label, String value, {bool strong = false, Key? key}) {
    final c = context.dsColors;
    final t = context.dsText;
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: DsSpace.xxs),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: t.body.copyWith(color: c.textSecondary)),
          ),
          Text(value, style: strong ? t.title : t.bodyStrong),
        ],
      ),
    );
  }
}

/// Asks the driver why they cancel the ride; returns the reason, or null
/// when they keep it. The dialog owns the reason's controller: disposing it
/// as soon as the dialog answered (while it was still closing, its field
/// still on screen) turned the page into Flutter's red error screen (found
/// on the emulator, 10 Dec 2026).
class _CancelRideDialog extends StatefulWidget {
  const _CancelRideDialog();

  @override
  State<_CancelRideDialog> createState() => _CancelRideDialogState();
}

class _CancelRideDialogState extends State<_CancelRideDialog> {
  final TextEditingController _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DsDialog(
      title: "Cancel the ride?".tr,
      message: "Every passenger is refunded in full to their Spideli wallet.".tr,
      icon: Icons.cancel_outlined,
      tone: DsTone.danger,
      destructive: true,
      content: DsTextField(key: const Key('cp_cancel_reason'), controller: _reason, label: "Why do you cancel?".tr, maxLines: 3, minLines: 2, maxLength: CpRules.maxCancelReason, bottomSpacing: 0),
      primaryLabel: "Cancel the ride".tr,
      onPrimary: () {
        final String text = _reason.text.trim();
        if (text.isEmpty) {
          ShowToastDialog.showToast("Say why you cancel the ride.".tr);
          return;
        }
        Get.back(result: text);
      },
      secondaryLabel: "Keep the ride".tr,
      onSecondary: () => Get.back(),
    );
  }
}
