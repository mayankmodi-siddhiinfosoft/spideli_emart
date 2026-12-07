import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/constant/show_toast_dialog.dart';
import 'package:spideliprovider/main.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/services/booking_notifier.dart';
import 'package:spideliprovider/services/booking_push.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/provider_verification_gate.dart';
import 'package:spideliprovider/ui/booking_list/verify_otp_screen.dart';
import 'package:spideliprovider/utils/booking_response.dart';
import 'package:spideliprovider/utils/booking_settlement.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:spideliprovider/widgets/cancel_reason_sheet.dart';

/// What the provider does to a booking, shared by the booking list and the
/// booking details. Each writes one transaction through [TransactionGuard]
/// (spec F27), one at a time per booking ([BookingBusy] disables its buttons),
/// and pushes after it.
class BookingActions {
  BookingActions._();

  /// The bookings an action is under way on.
  static final ValueNotifier<Set<String>> busy = ValueNotifier(const {});

  /// [closed]: what is said of a booking that does not take the action any more.
  static Future<void> _once(String orderId, Future<void> Function() action, {String Function(Object? status) closed = bookingClosedMessage}) async {
    if (busy.value.contains(orderId)) return;
    busy.value = {...busy.value, orderId};
    Object? failure;
    try {
      await action();
    } catch (e) {
      failure = e;
    } finally {
      busy.value = {...busy.value}..remove(orderId);
    }
    if (failure is BookingClosedException) {
      ShowToastDialog.showToast(closed(failure.status));
    } else if (failure is BookingNotReadyException) {
      ShowToastDialog.showToast(failure.message);
    } else if (failure != null) {
      TransactionGuard.show(failure, refused: "Something went wrong. Please try again.");
    }
  }

  /// [send] under the spinner, which always ends.
  static Future<T> _sending<T>(Future<T> Function() send) async {
    ShowToastDialog.showLoader('Please wait...');
    try {
      return await send();
    } finally {
      ShowToastDialog.closeLoader();
    }
  }

  static Future<void> accept(OnProviderOrderModel order, DateTime at) => _once(order.id, () async {
        final Timestamp newScheduleDateTime = Timestamp.fromDate(at);
        void done() {
          order.status = ORDER_STATUS_ACCEPTED;
          order.newScheduleDateTime = newScheduleDateTime;
          unawaited(BookingNotifier.notify(ProviderBookingAction.accept, order));
        }

        await _sending(() => FireStoreUtils.acceptBooking(
              order,
              newScheduleDateTime: newScheduleDateTime,
              countOnPlan: (isSubscriptionModelApplied == true || selectedSectionModel?.adminCommision?.enable == true) && MyAppState.currentUser?.subscriptionPlan != null,
              onLate: done,
            ));
        done();
      }, closed: bookingNoLongerPendingMessage);

  /// [total]: what the customer paid, given back for a fixed-price booking that
  /// is not cash.
  static Future<void> decline(OnProviderOrderModel order, {required double total}) => _once(order.id, () async {
        // A reason is mandatory; backing out changes nothing (no status, refund
        // or notification).
        final reason = await CancelReasonSheet.show(title: "Why are you declining this booking?".tr);
        if (reason == null) return;
        void done() {
          order.status = ORDER_STATUS_REJECTED;
          unawaited(BookingNotifier.notify(ProviderBookingAction.reject, order));
        }

        await _sending(() => FireStoreUtils.declineBooking(
              order,
              fields: reason.toFields(action: 'rejected', byName: MyAppState.currentUser?.fullName()),
              refund: order.provider.priceUnit == "Fixed" && order.payment_method.toLowerCase() != 'cod' ? total : 0,
              onLate: done,
            ));
        done();
      }, closed: bookingNoLongerPendingMessage);

  static Future<void> assignSelf(OnProviderOrderModel order) => _once(order.id, () async {
        if (await ProviderVerificationGate.blocks()) return;
        void done() {
          order.status = ORDER_STATUS_ASSIGNED;
          unawaited(BookingNotifier.notify(ProviderBookingAction.assignSelf, order));
        }

        await _sending(() => FireStoreUtils.changeBooking(
              order.id,
              {'status': ORDER_STATUS_ASSIGNED},
              scope: 'assign:${order.id}',
              done: (stored) => const [ORDER_STATUS_ASSIGNED, ORDER_STATUS_ONGOING].contains(stored['status']),
              check: GuardCheck('$PROVIDER_ORDER/${order.id}', field: 'status', values: const [ORDER_STATUS_ASSIGNED, ORDER_STATUS_ONGOING]),
              onLate: done,
            ));
        done();
      });

  static Future<void> start(OnProviderOrderModel order) => _once(order.id, () async {
        if (!order.newScheduleDateTime!.toDate().isBefore(Timestamp.now().toDate())) {
          Get.showSnackbar(
            GetSnackBar(
                message: ('${"You can start booking on".tr} ${DateFormat("EEE dd MMMM , hh:mm a").format(order.newScheduleDateTime!.toDate())}.'),
                duration: 5.seconds),
          );
          return;
        }
        if (await ProviderVerificationGate.blocks()) return;
        final Timestamp? startTime = order.provider.priceUnit == "Hourly" ? Timestamp.now() : null;
        void done() {
          order.status = ORDER_STATUS_ONGOING;
          if (startTime != null) order.startTime = startTime;
          unawaited(BookingNotifier.notify(ProviderBookingAction.start, order));
        }

        await _sending(() => FireStoreUtils.changeBooking(
              order.id,
              {'status': ORDER_STATUS_ONGOING, 'startTime': ?startTime},
              scope: 'start:${order.id}',
              done: (stored) => stored['status'] == ORDER_STATUS_ONGOING,
              check: GuardCheck('$PROVIDER_ORDER/${order.id}', field: 'status', values: const [ORDER_STATUS_ONGOING, ORDER_STATUS_COMPLETED]),
              onLate: done,
            ));
        done();
      });

  /// Hourly jobs: stops the clock, which sets the final price; the customer then
  /// pays it. Once stopped, a later attempt does not move it.
  static Future<void> stopTime(OnProviderOrderModel order) => _once(order.id, () async {
        final Timestamp end = Timestamp.now();
        final int minutes = end.toDate().difference((order.startTime ?? end).toDate()).inMinutes;
        final double quantity = double.parse(durationToString(minutes > 60 ? minutes : 60));
        void done() {
          order.endTime = end;
          order.paymentStatus = false;
          order.quantity = quantity;
          unawaited(BookingNotifier.notify(ProviderBookingAction.stopTime, order));
        }

        await _sending(() => FireStoreUtils.changeBooking(
              order.id,
              {'endTime': end, 'paymentStatus': false, 'quantity': quantity},
              scope: 'stop:${order.id}',
              done: (stored) => stored['endTime'] != null,
              check: GuardCheck('$PROVIDER_ORDER/${order.id}', field: 'endTime', values: ['$end']),
              onLate: done,
            ));
        done();
      });

  /// [payReferral]: the booking details pay the customer's referrer, the booking
  /// list never did.
  static Future<void> complete(BuildContext context, OnProviderOrderModel order, {required bool payReferral}) => _once(order.id, () async {
        final String? taskProblem = TaskJob.completionProblem(order.stored);
        if (taskProblem != null) {
          ShowToastDialog.showToast(taskProblem.tr);
          return;
        }
        if (order.extraPaymentStatus == false || (order.paymentStatus == false && order.payment_method != "cod")) {
          ShowToastDialog.showToast('Payment is pending.'.tr);
          return;
        }
        final isComplete = await Navigator.of(context).push(MaterialPageRoute(builder: (context) => VerifyOtpScreen(otp: order.otp)));
        if (isComplete != true) return;

        void done() {
          order.status = ORDER_STATUS_COMPLETED;
          unawaited(BookingNotifier.notify(ProviderBookingAction.complete, order));
        }

        Future<void> referral() async {
          if (payReferral && await FireStoreUtils.getFirestOrderOrNOt(order)) await FireStoreUtils.updateReferralAmount(order);
        }

        await _sending(() async {
          final bool first = await FireStoreUtils.completeBooking(order, onLate: () async {
            done();
            await referral();
          });
          done();
          // Its own transaction, once per booking: it never holds the completion.
          if (first) await TransactionGuard.after(referral);
        });
      });
}

/// [child], the buttons of booking [orderId], while no action on it is under
/// way: the spinner of this app lets touches through.
class BookingBusy extends StatelessWidget {
  const BookingBusy({super.key, required this.orderId, required this.child});

  final String orderId;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Set<String>>(
        valueListenable: BookingActions.busy,
        builder: (context, busy, child) {
          final bool mine = busy.contains(orderId);
          return AbsorbPointer(absorbing: mine, child: Opacity(opacity: mine ? 0.5 : 1, child: child));
        },
        child: child,
      );
}
