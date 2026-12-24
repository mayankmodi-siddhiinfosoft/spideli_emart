import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:spideliprovider/constant/constants.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/region_service.dart';
import 'package:spideliprovider/services/task_job_service.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/booking_list/task_detail_screen.dart';
import 'package:spideliprovider/ui/booking_list/task_form_screen.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:spideliprovider/utils/account_marks.dart';
import 'package:spideliprovider/utils/account_status.dart';

/// The tasks of a job over several days, on a booking of a service that uses
/// tasks: how the customer pays, its progress, the list (live) and "Add task"
/// while the job is open. Nothing for any other booking.
class TaskJobSection extends StatelessWidget {
  const TaskJobSection({super.key, required this.order, this.focus = false});

  final OnProviderOrderModel order;

  /// The booking was opened from a push about one of its tasks (client point
  /// 71): the section scrolls into view once.
  final bool focus;

  @override
  Widget build(BuildContext context) {
    if (order.hasTasks || order.provider.tasksEnabled) return _shown(context);
    return StreamBuilder<bool>(
      stream: TaskJobService.serviceUsesTasks(order.provider.id),
      builder: (context, snapshot) => snapshot.data == true ? _shown(context) : const SizedBox.shrink(),
    );
  }

  Widget _shown(BuildContext context) => focus ? ScrollIntoViewOnce(key: ValueKey('tasks-${order.id}'), child: _card(context)) : _card(context);

  Widget _card(BuildContext context) {
    final bool canChange = TaskJob.canChangeTasks(order.stored);
    final t = context.dsText;
    final int done = order.tasksDone;
    final int count = order.tasksCount;
    final bool perTask = TaskJob.isPerTask(order.stored);
    final String currencyAmountTotal = amountShow(amount: order.tasksTotal.toString(), currency: RegionService.currencyForBooking(order.regionId));
    final String currencyAmountPaid = amountShow(amount: order.tasksPaid.toString(), currency: RegionService.currencyForBooking(order.regionId));
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpace.lg),
      child: StreamBuilder<List<BookingTask>>(
        stream: TaskJobService.tasksStream(order.id),
        builder: (context, snapshot) {
          final List<BookingTask> tasks = snapshot.data ?? const [];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DsSectionHeader(
                title: "Tasks".tr,
                icon: Icons.checklist_rounded,
                actionLabel: canChange ? "Add task".tr : null,
                onAction: canChange ? () => Get.to(() => TaskFormScreen(order: order, nextOrder: TaskJob.nextOrder(tasks))) : null,
              ),
              DsCard.outlined(
                padding: const EdgeInsets.all(DsSpace.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DsProgressBar(value: count == 0 ? 0 : done / count, tone: DsTone.success),
                    const DsGap(DsSpace.sm),
                    Text("@done of @count tasks done".trParams({'done': '$done', 'count': '$count'}), style: t.bodySm),
                    const DsGap(DsSpace.xs),
                    Text("Tasks total: @total · paid: @paid".trParams({'total': currencyAmountTotal, 'paid': currencyAmountPaid}), style: t.bodySm),
                    const DsGap(DsSpace.sm),
                    if (TaskJob.canChoosePayment(order.stored))
                      Wrap(
                        spacing: DsSpace.sm,
                        children: [
                          ChoiceChip(label: Text("Pay at the end".tr), selected: !perTask, onSelected: (_) => _choose(TaskJob.payAtEnd)),
                          ChoiceChip(label: Text("Pay task by task".tr), selected: perTask, onSelected: (_) => _choose(TaskJob.payPerTask)),
                        ],
                      )
                    else
                      Text((perTask ? "The customer pays task by task" : "The customer pays at the end").tr, style: t.caption),
                  ],
                ),
              ),
              const DsGap(DsSpace.sm),
              if (snapshot.hasError) DsErrorState(message: "Something went wrong".tr),
              if (!snapshot.hasData && !snapshot.hasError) const DsSkeletonList(itemCount: 2, leading: false, trailing: false),
              for (final BookingTask task in tasks) _TaskTile(order: order, task: task),
            ],
          );
        },
      ),
    );
  }

  Future<void> _choose(String payment) async {
    try {
      await TaskJobService.setPayment(order.id, payment);
    } catch (e) {
      TransactionGuard.show(e, refused: "Something went wrong. Please try again.");
    }
  }
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({required this.order, required this.task});

  final OnProviderOrderModel order;
  final BookingTask task;

  @override
  Widget build(BuildContext context) {
    final t = context.dsText;
    final c = context.dsColors;
    return DsCard.outlined(
      margin: const EdgeInsets.only(bottom: DsSpace.sm),
      padding: const EdgeInsets.all(DsSpace.md),
      onTap: () => Get.to(() => TaskDetailScreen(order: order, taskId: task.id)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(task.title, style: t.titleSm),
                const DsGap(DsSpace.xs),
                Text(
                  [if (task.date != null) DateFormat('dd MMM yyyy').format(task.date!.toDate()), amountShow(amount: task.price.toString(), currency: RegionService.currencyForBooking(order.regionId))].join(' · '),
                  style: t.bodySm,
                ),
                const DsGap(DsSpace.sm),
                Wrap(
                  spacing: DsSpace.sm,
                  runSpacing: DsSpace.xs,
                  children: [
                    TaskStatusBadge(task: task),
                    DsBadge(label: (task.paid ? "Paid" : "To pay").tr, tone: task.paid ? DsTone.success : DsTone.warning, small: true),
                    if ((task.workerId ?? '').isNotEmpty)
                      FutureBuilder<User?>(
                        future: TaskJobService.worker(task.workerId!),
                        builder: (context, snapshot) {
                          final String name = snapshot.data?.fullName() ?? '';
                          if (name.isEmpty) {
                            // No record (read, or not readable): black with
                            // "Deleted account" once the server says it is gone.
                            if (snapshot.connectionState != ConnectionState.done) return const SizedBox.shrink();
                            return FutureBuilder<AccountMark>(
                              future: AccountMarks.worker(task.workerId),
                              builder: (context, gone) => gone.data != AccountMark.deleted
                                  ? const SizedBox.shrink()
                                  : AccountName(
                                      mark: AccountMark.deleted,
                                      size: 14,
                                      child: DsBadge(label: 'Deleted account'.tr, icon: Icons.person_outline_rounded, small: true),
                                    ),
                            );
                          }
                          // Client point 111 / F33: green after a verified
                          // worker's chip, grey otherwise.
                          return AccountName(
                            mark: AccountMarks.workerRule(known: true, flag: snapshot.data!.isDocumentVerify),
                            size: 14,
                            child: DsBadge(label: name, icon: Icons.person_outline_rounded, small: true),
                          );
                        },
                      ),
                    if (task.files.isNotEmpty) DsBadge(label: "${task.files.length}", icon: Icons.attach_file_rounded, small: true),
                  ],
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: c.textMuted),
        ],
      ),
    );
  }
}

/// A task's status, in one word.
class TaskStatusBadge extends StatelessWidget {
  const TaskStatusBadge({super.key, required this.task});

  final BookingTask task;

  @override
  Widget build(BuildContext context) {
    if (task.isDone) return DsBadge(label: "Done".tr, tone: DsTone.success, icon: Icons.check_rounded, small: true);
    if (task.isInProgress) return DsBadge(label: "In progress".tr, tone: DsTone.info, small: true);
    return DsBadge(label: "Pending".tr, small: true);
  }
}

/// Scrolls [child] to the top of the screen once, after the cards above it
/// have their size: a tapped task push opens the booking at its Tasks section.
class ScrollIntoViewOnce extends StatefulWidget {
  const ScrollIntoViewOnce({super.key, required this.child});

  final Widget child;

  /// How long the screen is given to settle (entrance animation, cards).
  static const Duration settle = Duration(milliseconds: 400);

  @override
  State<ScrollIntoViewOnce> createState() => _ScrollIntoViewOnceState();
}

class _ScrollIntoViewOnceState extends State<ScrollIntoViewOnce> {
  @override
  void initState() {
    super.initState();
    Future<void>.delayed(ScrollIntoViewOnce.settle, () {
      if (mounted) Scrollable.ensureVisible(context, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
