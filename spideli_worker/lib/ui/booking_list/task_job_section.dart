import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:spideliworker/constant/constants.dart';
import 'package:spideliworker/main.dart';
import 'package:spideliworker/model/onprovider_order_model.dart';
import 'package:spideliworker/services/task_job_service.dart';
import 'package:spideliworker/themes/ds/ds.dart';
import 'package:spideliworker/ui/booking_list/task_detail_screen.dart';
import 'package:spideliworker/utils/region_service.dart';
import 'package:spideliworker/utils/task_job_rules.dart';

/// The tasks of a job over several days, on the booking: its progress and the
/// list, live.
class TaskJobSection extends StatelessWidget {
  const TaskJobSection({super.key, required this.order, this.focus = false});

  final OnProviderOrderModel order;

  /// The job was opened from a push about one of its tasks (client point 71):
  /// the section scrolls into view once.
  final bool focus;

  @override
  Widget build(BuildContext context) => focus ? ScrollIntoViewOnce(key: ValueKey('tasks-${order.id}'), child: _section(context)) : _section(context);

  Widget _section(BuildContext context) {
    final t = context.dsText;
    final int done = order.tasksDone;
    final int count = order.tasksCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DsSectionHeader(title: "Tasks".tr, icon: Icons.checklist_rounded, padding: EdgeInsets.zero),
        const DsGap(DsSpace.sm),
        DsCard.outlined(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DsProgressBar(value: count == 0 ? 0 : done / count, tone: DsTone.success),
              const DsGap(DsSpace.sm),
              Text("@done of @count tasks done".trParams({'done': '$done', 'count': '$count'}), style: t.bodySm),
            ],
          ),
        ),
        const DsGap(DsSpace.sm),
        StreamBuilder<List<BookingTask>>(
          stream: TaskJobService.tasksStream(order.id),
          builder: (context, snapshot) {
            if (snapshot.hasError) return DsErrorState(message: "Something went wrong".tr);
            if (!snapshot.hasData) return const DsSkeletonList(itemCount: 2, leading: false, trailing: false);
            return Column(children: [for (final BookingTask task in snapshot.data!) _TaskTile(order: order, task: task)]);
          },
        ),
      ],
    );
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
                  [if (task.date != null) DateFormat('dd MMM yyyy').format(task.date!.toDate()), amountShow(amount: task.price.toString(), currency: RegionService.currencyForRegion(order.regionId))].join(' · '),
                  style: t.bodySm,
                ),
                const DsGap(DsSpace.sm),
                Wrap(
                  spacing: DsSpace.sm,
                  runSpacing: DsSpace.xs,
                  children: [
                    TaskStatusBadge(task: task),
                    DsBadge(label: (task.paid ? "Paid" : "To pay").tr, tone: task.paid ? DsTone.success : DsTone.warning, small: true),
                    if (TaskJob.isWorkersTask(order.stored, task, MyAppState.currentUser?.id ?? '')) DsBadge(label: "Your task".tr, icon: Icons.person_outline_rounded, tone: DsTone.info, small: true),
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
/// have their size: a tapped task push opens the job at its Tasks section.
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
