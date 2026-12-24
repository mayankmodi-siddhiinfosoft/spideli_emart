import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' as auth;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:signature/signature.dart';
import 'package:spideliworker/constant/constants.dart';
import 'package:spideliworker/constant/show_toast_dialog.dart';
import 'package:spideliworker/model/onprovider_order_model.dart';
import 'package:spideliworker/services/firebase_helper.dart';
import 'package:spideliworker/services/push_message.dart';
import 'package:spideliworker/services/send_notification.dart';
import 'package:spideliworker/themes/ds/ds.dart';
import 'package:spideliworker/ui/booking_list/verify_otp_screen.dart';
import 'package:spideliworker/ui/documents/verification_gate.dart';
import 'package:spideliworker/utils/dark_theme_provider.dart';
import 'package:spideliworker/utils/booking_settlement.dart';
import 'package:spideliworker/utils/region_service.dart';
import 'package:spideliworker/utils/task_job_rules.dart';
import 'package:spideliworker/utils/transaction_guard.dart';

/// Job status flow (spec 11), shared by the job list and the job detail:
/// Assigned ("Order Assigned" / "Order Accepted") -> Start -> In progress
/// ("Order Ongoing") -> [Stop Time for hourly jobs] -> Complete (OTP, photos)
/// -> Completed ("Order Completed"). These are the status strings the
/// Provider and Customer apps already use; no new status is introduced.
///
/// Every write is one transaction of the changed fields only, so `regionId` and
/// panel fields survive, through [TransactionGuard] (spec F27) and one at a time
/// per job ([JobBusy] disables its buttons).
class JobActions {
  /// Sends one push ([SendNotification.sendFcmMessage]); tests replace it to
  /// see what each push is given.
  @visibleForTesting
  static Future<bool> Function(String type, String token, Map<String, dynamic>? payload, {PushRecipient recipient, String? customerId, Map<String, String> values}) sendPush =
      SendNotification.sendFcmMessage;

  /// The signed-in worker's id; tests (no Firebase there) replace it.
  @visibleForTesting
  static String? Function() signedInWorkerId = () => auth.FirebaseAuth.instance.currentUser?.uid;

  JobActions._();

  /// The data of a push about [order] after a worker action
  /// (`.claude/ONDEMAND-NOTIFICATIONS.md`): `type` `provider_order`, the
  /// [event], the booking id, its [status] after the action (default: the
  /// order's), the service, the three parties and `senderRole` `worker`.
  /// [currentWorkerId] stands in when the booking has no `workerId`.
  static Map<String, String> pushData(OnProviderOrderModel order, String event, {String? status, String? currentWorkerId}) {
    final String assigned = order.workerId?.trim() ?? '';
    return onDemandPushData(
      event: event,
      orderId: order.id,
      status: status ?? order.status,
      serviceId: order.provider.id,
      serviceName: order.provider.title,
      customerId: order.authorID,
      providerId: order.provider.author,
      workerId: assigned.isNotEmpty ? assigned : currentWorkerId,
    );
  }

  /// The `{placeholders}` of a push about [order] ([onDemandPushValues]):
  /// the booking, its service, customer and provider, and with [taskTitle]
  /// the task's title, with [taskPrice] its price ([priceText]).
  static Map<String, String> pushValues(OnProviderOrderModel order, {String? taskTitle, double? taskPrice}) {
    return onDemandPushValues(
      bookingId: order.id,
      serviceName: order.provider.title,
      customerName: order.author.fullName(),
      providerName: order.provider.authorName,
      taskTitle: taskTitle,
      taskPrice: taskPrice == null ? null : priceText(order, taskPrice),
    );
  }

  /// [price] in the booking's money, as the job screens show it
  /// ([amountShow]); the amount alone while no currency has been read.
  static String priceText(OnProviderOrderModel order, double price) {
    try {
      return amountShow(amount: price.toString(), currency: RegionService.currencyForRegion(order.regionId));
    } catch (_) {
      return price == price.roundToDouble() ? price.toStringAsFixed(0) : price.toStringAsFixed(2);
    }
  }

  /// The job-status push to the customer (contract events 8-11), sent once,
  /// AFTER the action's Firestore write and without holding it up: the
  /// action is done whether the push goes out or not. Every worker action
  /// that changes a booking calls this from here only (the job list, the job
  /// details and the extra-charges dialog share it), so one push per action.
  ///
  /// [event] is also the Firestore `dynamic_notification` template (every
  /// worker event has one). The customer's CURRENT token (`users/{authorID}`)
  /// is read at send time; `author.fcmToken`, the copy taken when the booking
  /// was placed, is only the fallback.
  static void notifyCustomer(OnProviderOrderModel order, String event, {String? status}) {
    unawaited(_notifyCustomer(order, event, status: status));
  }

  static Future<void> _notifyCustomer(OnProviderOrderModel order, String event, {String? status}) async {
    try {
      final Map<String, String> data = pushData(order, event, status: status, currentWorkerId: signedInWorkerId());
      final Map<String, String> values = pushValues(order);
      final String token = await SendNotification.tokenForUser(order.authorID, fallback: order.author.fcmToken);
      // customerId: also recorded in the customer's Notification Center.
      await sendPush(event, token, data, recipient: PushRecipient.customer, customerId: order.authorID, values: values);
    } catch (e) {
      debugPrint('push "$event" to the customer not sent: $e');
    }
  }

  /// A push about the task [taskTitle] (price [taskPrice]) of the job, after
  /// its write and without holding it up: to the customer and, with
  /// [toProvider], the provider; a comment also to the task's worker
  /// ([taskWorkerId], else the job's) when another worker wrote it. Never to
  /// the worker who acted (client point 71). The template's name is the
  /// event's, its `{placeholders}` are [pushValues]; with no template set up,
  /// nothing is sent.
  static void notifyTask(OnProviderOrderModel order, String event, {bool toProvider = false, String taskTitle = '', double? taskPrice, String taskWorkerId = ''}) {
    unawaited(_notifyTask(order, event, toProvider: toProvider, taskTitle: taskTitle, taskPrice: taskPrice, taskWorkerId: taskWorkerId));
  }

  static Future<void> _notifyTask(OnProviderOrderModel order, String event, {required bool toProvider, required String taskTitle, double? taskPrice, String taskWorkerId = ''}) async {
    final String me = signedInWorkerId()?.trim() ?? '';
    final Map<String, String> data = pushData(order, event, currentWorkerId: me);
    final Map<String, String> values = pushValues(order, taskTitle: taskTitle, taskPrice: taskPrice);
    try {
      final String token = await SendNotification.tokenForUser(order.authorID, fallback: order.author.fcmToken);
      await sendPush(event, token, data, recipient: PushRecipient.customer, customerId: order.authorID, values: values);
    } catch (e) {
      debugPrint('push "$event" to the customer not sent: $e');
    }
    if (toProvider) {
      try {
        final String token = await SendNotification.tokenForUser(order.provider.author);
        await sendPush(event, token, data, recipient: PushRecipient.provider, values: values);
      } catch (e) {
        debugPrint('push "$event" to the provider not sent: $e');
      }
    }
    if (event != OnDemandEvent.taskComment) return;
    final String taskWorker = taskWorkerId.trim().isNotEmpty ? taskWorkerId.trim() : (order.workerId?.trim() ?? '');
    if (taskWorker.isEmpty || taskWorker == me) return;
    try {
      await sendPush(event, await _workerToken(taskWorker), data, recipient: PushRecipient.worker, values: values);
    } catch (e) {
      debugPrint('push "$event" to the task\'s worker not sent: $e');
    }
  }

  /// A worker's current token (`providers_workers/{id}.fcmToken`), '' when
  /// they have none.
  static Future<String> _workerToken(String id) async {
    String? fresh;
    try {
      final snapshot = await FireStoreUtils.firestore.collection(WORKERS).doc(id).get();
      fresh = snapshot.exists ? (snapshot.data()?['fcmToken']?.toString() ?? '') : null;
    } catch (e) {
      debugPrint('push: worker profile not read: $e');
    }
    return pickRecipientToken(fresh: fresh);
  }

  /// The jobs an action is under way on.
  static final ValueNotifier<Set<String>> busy = ValueNotifier(const {});

  static Future<void> _once(String orderId, Future<void> Function() action) async {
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
      ShowToastDialog.showToast("This booking is no longer available.".tr);
    } else if (failure is BookingNotReadyException) {
      ShowToastDialog.showToast(failure.message);
    } else if (failure != null) {
      TransactionGuard.show(failure, refused: "Something went wrong, please try again.");
    }
  }

  /// [send] under the spinner, which always ends.
  static Future<void> _sending(Future<void> Function() send) async {
    ShowToastDialog.showLoader('Please wait...'.tr);
    try {
      await send();
    } finally {
      ShowToastDialog.closeLoader();
    }
  }

  /// Starting a job needs approved documents (spec 3.6), checked from the
  /// list, the details and a details screen opened from a push alike.
  static Future<void> start(OnProviderOrderModel order) => _once(order.id, () async {
        if (!await VerificationGate.allows(message: "Your documents must be approved before you can work on jobs.")) return;
        final Timestamp schedule = order.newScheduleDateTime ?? order.scheduleDateTime ?? Timestamp.now();
        if (!schedule.toDate().isBefore(DateTime.now())) {
          Get.showSnackbar(GetSnackBar(message: '${"You can start booking on".tr} ${DateFormat("EEE dd MMMM , hh:mm a").format(schedule.toDate())}.', duration: 5.seconds));
          return;
        }
        final Timestamp? startTime = order.provider.priceUnit == "Hourly" ? Timestamp.now() : null;
        void done() => notifyCustomer(order, OnDemandEvent.serviceInTransit, status: ORDER_STATUS_ONGOING);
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

  /// Hourly jobs: stop the clock; the customer then pays the final amount. Once
  /// stopped, a later attempt does not move it.
  static Future<void> stopTime(OnProviderOrderModel order) => _once(order.id, () async {
        final Timestamp end = Timestamp.now();
        final DateTime start = (order.startTime ?? end).toDate();
        final int minutes = end.toDate().difference(start).inMinutes;
        final double quantity = minutes > 60 ? double.parse(durationToString(minutes)) : double.parse(durationToString(60));
        // The status stays "Order Ongoing" until the job is completed.
        void done() => notifyCustomer(order, OnDemandEvent.stopTime);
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

  static Future<void> complete(OnProviderOrderModel order) => _once(order.id, () async {
        final String? taskProblem = TaskJob.completionProblem(order.stored);
        if (taskProblem != null) {
          ShowToastDialog.showToast(taskProblem.tr);
          return;
        }
        if (order.extraPaymentStatus == false || (order.paymentStatus == false && order.payment_method != "cod")) {
          ShowToastDialog.showToast('Payment is pending.'.tr);
          return;
        }
        final isComplete = await Navigator.of(Get.context!).push(MaterialPageRoute(builder: (context) => VerifyOtpScreen(otp: order.otp)));
        if (isComplete != true) return;

        // Completion proof (spec 11 "Complete (photos, signature)"): photos and
        // the customer's signature, both optional.
        final CompleteJobResult? proof = await Navigator.of(Get.context!).push<CompleteJobResult>(MaterialPageRoute(builder: (context) => const CompleteJobScreen()));
        if (proof == null) return;

        // First of all, whatever the referral below becomes.
        void done() {
          order.status = ORDER_STATUS_COMPLETED;
          notifyCustomer(order, OnDemandEvent.serviceCompleted, status: ORDER_STATUS_COMPLETED);
        }

        // Its own transaction, once per booking: the referral bonus never holds
        // or repeats the completion.
        Future<void> referral() async {
          if (await FireStoreUtils.getFirestOrderOrNOt(order)) await FireStoreUtils.updateReferralAmount(order);
        }

        await _sending(() async {
          final List<String> urls = [];
          String? signatureUrl;
          if (proof.photos.isNotEmpty || proof.signaturePng != null) {
            await TransactionGuard.requireOnline();
            for (final File file in proof.photos) {
              urls.add(await FireStoreUtils.uploadCompletionPhoto(file, order.id));
            }
            if (proof.signaturePng != null) signatureUrl = await FireStoreUtils.uploadCompletionSignature(proof.signaturePng!, order.id);
          }
          final bool first = await FireStoreUtils.completeBooking(
            order,
            proof: {
              if (urls.isNotEmpty) 'completionPhotos': FieldValue.arrayUnion(urls),
              'completionSignature': ?signatureUrl,
            },
            onLate: () async {
              done();
              await referral();
            },
          );
          done();
          if (first) await TransactionGuard.after(referral);
        });
      });
}

/// [child], the buttons of job [orderId], while no action on it is under way: the
/// spinner of this app lets touches through.
class JobBusy extends StatelessWidget {
  const JobBusy({super.key, required this.orderId, required this.child});

  final String orderId;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Set<String>>(
        valueListenable: JobActions.busy,
        builder: (context, busy, child) {
          final bool mine = busy.contains(orderId);
          return AbsorbPointer(absorbing: mine, child: Opacity(opacity: mine ? 0.5 : 1, child: child));
        },
        child: child,
      );
}

/// What the worker attached on "Complete".
class CompleteJobResult {
  final List<File> photos;
  final Uint8List? signaturePng;

  const CompleteJobResult(this.photos, this.signaturePng);
}

/// Last step of "Complete": optional photos of the finished work and an
/// optional customer signature. Pops with a [CompleteJobResult], or null when
/// the worker goes back.
///
/// Design: archetype L ("proof of completion"). A two-step [DsStepper] heads
/// two sections — an adaptive photo grid with a dashed "Add photo" tile and a
/// framed signature pad (deliberately white, because the exported PNG has a
/// white background) — and "Complete" sits in a [DsStickyBar].
class CompleteJobScreen extends StatefulWidget {
  const CompleteJobScreen({super.key});

  @override
  State<CompleteJobScreen> createState() => _CompleteJobScreenState();
}

class _CompleteJobScreenState extends State<CompleteJobScreen> {
  static const int maxPhotos = 6;
  final ImagePicker _picker = ImagePicker();
  final List<File> _photos = [];
  final SignatureController _signature = SignatureController(penStrokeWidth: 3, penColor: Colors.black, exportBackgroundColor: Colors.white);

  @override
  void dispose() {
    _signature.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    Uint8List? png;
    if (_signature.isNotEmpty) png = await _signature.toPngBytes();
    if (!mounted) return;
    Navigator.pop(context, CompleteJobResult(List<File>.from(_photos), png));
  }

  Future<void> _add(ImageSource source) async {
    try {
      final XFile? image = await _picker.pickImage(source: source, imageQuality: 70);
      if (image != null) setState(() => _photos.add(File(image.path)));
    } catch (e) {
      ShowToastDialog.showToast("Could not open the camera or gallery. Please check the permission.".tr);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Subscribes the screen to theme changes.
    Provider.of<DarkThemeProvider>(context);
    final c = context.dsColors;
    final t = context.dsText;
    final l = context.dsLayout;
    return DsScaffold(
      title: "Complete job".tr,
      maxContentWidth: DsLayout.contentMax,
      body: ListView(
        padding: EdgeInsets.fromLTRB(l.gutter, DsSpace.lg, l.gutter, DsSpace.xxxl),
        children: DsFadeSlideIn.stagger([
          DsStepper(steps: ['Photos'.tr, 'Signature'.tr], current: _photos.isEmpty ? 0 : 1),
          const DsGap(DsSpace.xl),
          DsFormSection(
            title: "Completion photos".tr,
            icon: Icons.photo_camera_outlined,
            children: [
              Text("Add photos of the completed work (optional).".tr, style: t.bodySecondary),
              const DsGap(DsSpace.lg),
              GridView.count(
                crossAxisCount: l.value(phone: 3, tablet: 4, desktop: 5),
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: DsSpace.md,
                crossAxisSpacing: DsSpace.md,
                children: [
                  ..._photos.asMap().entries.map((entry) => Stack(
                        fit: StackFit.expand,
                        children: [
                          ClipRRect(borderRadius: DsRadius.brMd, child: Image.file(entry.value, fit: BoxFit.cover)),
                          PositionedDirectional(
                            end: 0,
                            top: 0,
                            child: DsIconButton(
                              icon: Icons.close_rounded,
                              semanticLabel: "Remove".tr,
                              size: 32,
                              variant: DsIconButtonVariant.filled,
                              onPressed: () => setState(() => _photos.removeAt(entry.key)),
                            ),
                          ),
                        ],
                      )),
                  if (_photos.length < maxPhotos)
                      Semantics(
                        button: true,
                        label: "Add photo".tr,
                        child: InkWell(
                          borderRadius: DsRadius.brMd,
                          onTap: () => showModalBottomSheet(
                            context: context,
                            builder: (sheetContext) => SafeArea(
                              child: Wrap(children: [
                                ListTile(
                                    leading: const Icon(Icons.photo_camera),
                                    title: Text("Take a picture".tr),
                                    onTap: () {
                                      Navigator.pop(sheetContext);
                                      _add(ImageSource.camera);
                                    }),
                                ListTile(
                                    leading: const Icon(Icons.photo_library),
                                    title: Text("Choose Image From Gallery".tr),
                                    onTap: () {
                                      Navigator.pop(sheetContext);
                                      _add(ImageSource.gallery);
                                    }),
                              ]),
                            ),
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: c.brandSoft,
                              borderRadius: DsRadius.brMd,
                              border: Border.all(color: c.brandMuted),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.add_a_photo_outlined, color: c.brandStrong),
                                const DsGap(DsSpace.xs),
                                Text("Add photo".tr, textAlign: TextAlign.center, style: t.labelSm.withColor(c.brandStrong)),
                              ],
                            ),
                          ),
                        ),
                      ),
                ],
              ),
            ],
          ),
          const DsGap(DsSpace.lg),
          DsFormSection(
            title: "Customer signature (optional)".tr,
            icon: Icons.draw_outlined,
            trailing: DsButton.ghost(label: "Clear".tr, size: DsButtonSize.sm, onPressed: () => _signature.clear()),
            children: [
              DsCard.outlined(
                padding: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                // The pad stays white on purpose: the exported PNG has a white
                // background.
                child: Signature(controller: _signature, height: 180, backgroundColor: Colors.white),
              ),
            ],
          ),
        ]),
      ),
      bottomBar: DsStickyBar(
        child: DsButton.primary(
          label: "Complete".tr,
          icon: Icons.check_circle_outline_rounded,
          size: DsButtonSize.lg,
          expand: true,
          color: c.success,
          onPressed: _finish,
        ),
      ),
    );
  }
}
