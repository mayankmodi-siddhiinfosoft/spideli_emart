import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:spideliworker/constant/constants.dart';
import 'package:spideliworker/constant/show_toast_dialog.dart';
import 'package:spideliworker/main.dart';
import 'package:spideliworker/model/onprovider_order_model.dart';
import 'package:spideliworker/services/push_message.dart';
import 'package:spideliworker/services/task_job_service.dart';
import 'package:spideliworker/themes/ds/ds.dart';
import 'package:spideliworker/ui/booking_list/job_actions.dart';
import 'package:spideliworker/ui/booking_list/task_job_section.dart';
import 'package:spideliworker/ui/chat_screen/full_screen_image_viewer.dart';
import 'package:spideliworker/utils/region_service.dart';
import 'package:spideliworker/utils/task_job_rules.dart';
import 'package:spideliworker/utils/transaction_guard.dart';
import 'package:url_launcher/url_launcher.dart';

/// One task of a job, live: what it is, its files and comments. The worker marks
/// their own in progress or done while the job is open and adds files to it; they
/// can comment on any.
class TaskDetailScreen extends StatefulWidget {
  const TaskDetailScreen({super.key, required this.order, required this.taskId});

  final OnProviderOrderModel order;
  final String taskId;

  @override
  State<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends State<TaskDetailScreen> {
  final TextEditingController _comment = TextEditingController();

  /// The task's title and worker as last shown, for the comment push.
  String _taskTitle = '';
  String _taskWorkerId = '';
  final ImagePicker _picker = ImagePicker();
  bool _busy = false;

  OnProviderOrderModel get _order => widget.order;

  String get _uid => MyAppState.currentUser?.id ?? '';

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  /// Runs [action] once at a time; a failure is said, never a half state.
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      TransactionGuard.show(e, refused: "Something went wrong, please try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// In progress, then (client point 71) the customer and the provider are
  /// told: the worker who started it is not.
  Future<void> _start(BookingTask task) => _run(() async {
        void started() => JobActions.notifyTask(_order, OnDemandEvent.taskStarted, toProvider: true, taskTitle: task.title, taskPrice: task.price);

        await TaskJobService.setStatus(bookingId: _order.id, taskId: widget.taskId, status: BookingTask.inProgress, by: _uid, onLate: started);
        started();
      });

  Future<void> _finish(BookingTask task) async {
    final bool? sure = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => DsDialog(
        title: "Mark this task as done?".tr,
        message: "The customer sees it straight away, and it cannot be undone.".tr,
        icon: Icons.task_alt_rounded,
        primaryLabel: "Mark as done".tr,
        onPrimary: () => Navigator.pop(dialogContext, true),
        secondaryLabel: "Cancel".tr,
        onSecondary: () => Navigator.pop(dialogContext, false),
      ),
    );
    if (sure != true) return;
    await _run(() async {
      void done() {
        JobActions.notifyTask(_order, OnDemandEvent.taskDone, toProvider: true, taskTitle: task.title, taskPrice: task.price);
        if (TaskJob.isPerTask(_order.stored) && !task.paid) JobActions.notifyTask(_order, OnDemandEvent.taskPaymentDue, taskTitle: task.title, taskPrice: task.price);
      }

      await TaskJobService.setStatus(bookingId: _order.id, taskId: widget.taskId, status: BookingTask.done, by: _uid, onLate: done);
      done();
    });
  }

  Future<void> _sendComment() async {
    final String text = _comment.text.trim();
    if (text.isEmpty) return;
    await _run(() async {
      await TaskJobService.addComment(bookingId: _order.id, taskId: widget.taskId, userId: _uid, text: text);
      _comment.clear();
      JobActions.notifyTask(_order, OnDemandEvent.taskComment, toProvider: true, taskTitle: _taskTitle, taskWorkerId: _taskWorkerId);
    });
  }

  Future<void> _upload(File file, String name) async {
    await _run(() async {
      final TaskFile uploaded = await TaskJobService.uploadFile(bookingId: _order.id, taskId: widget.taskId, file: file, name: name);
      await TaskJobService.addFiles(bookingId: _order.id, taskId: widget.taskId, files: [uploaded]);
    });
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final XFile? image = await _picker.pickImage(source: source, imageQuality: 70);
      if (image != null) await _upload(File(image.path), image.name);
    } catch (e) {
      ShowToastDialog.showToast("Could not open the camera or gallery. Please check the permission.".tr);
    }
  }

  Future<void> _pickDocument() async {
    final PlatformFile? picked = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: TaskFile.documentExtensions);
    if (picked?.path != null) await _upload(File(picked!.path!), picked.name);
  }

  void _addFile() {
    showModalBottomSheet(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: Text("Take a picture".tr),
              onTap: () {
                Navigator.pop(sheetContext);
                _pickImage(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: Text("Choose Image From Gallery".tr),
              onTap: () {
                Navigator.pop(sheetContext);
                _pickImage(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text("Choose a document".tr),
              onTap: () {
                Navigator.pop(sheetContext);
                _pickDocument();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.dsLayout;
    return DsScaffold(
      title: "Task".tr,
      maxContentWidth: DsLayout.contentMax,
      body: StreamBuilder<BookingTask?>(
        stream: TaskJobService.taskStream(_order.id, widget.taskId),
        builder: (context, snapshot) {
          if (snapshot.hasError) return DsErrorState(message: "Something went wrong".tr);
          if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) return const DsSkeletonDetail();
          final BookingTask? task = snapshot.data;
          if (task == null) return DsEmptyState(icon: Icons.event_busy_outlined, title: "This task is no longer available.".tr);
          _taskTitle = task.title;
          _taskWorkerId = task.workerId ?? '';
          return Column(
            children: [
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(l.gutter, DsSpace.lg, l.gutter, DsSpace.xl),
                  children: [
                    _summary(context, task),
                    ..._actions(context, task),
                    const DsGap(DsSpace.lg),
                    DsSectionHeader(title: "Files".tr, icon: Icons.attach_file_rounded, padding: EdgeInsets.zero),
                    const DsGap(DsSpace.sm),
                    _files(context, task),
                    const DsGap(DsSpace.lg),
                    DsSectionHeader(title: "Comments".tr, icon: Icons.chat_bubble_outline_rounded, padding: EdgeInsets.zero),
                    const DsGap(DsSpace.sm),
                    _comments(context),
                  ],
                ),
              ),
              DsStickyBar(
                child: Row(
                  children: [
                    Expanded(child: DsTextField(controller: _comment, hint: "Add a comment".tr, minLines: 1, maxLines: 4, textCapitalization: TextCapitalization.sentences)),
                    const DsGap(DsSpace.sm),
                    DsIconButton(icon: Icons.send_rounded, semanticLabel: "Send".tr, variant: DsIconButtonVariant.filled, onPressed: _busy ? null : _sendComment),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _summary(BuildContext context, BookingTask task) {
    final t = context.dsText;
    return DsCard.outlined(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(task.title, style: t.titleSm)),
              const DsGap(DsSpace.sm),
              TaskStatusBadge(task: task),
            ],
          ),
          if (task.description.isNotEmpty) ...[const DsGap(DsSpace.sm), Text(task.description, style: t.body)],
          const DsGap(DsSpace.md),
          Wrap(
            spacing: DsSpace.sm,
            runSpacing: DsSpace.xs,
            children: [
              if (task.date != null) DsBadge(label: DateFormat('dd MMM yyyy').format(task.date!.toDate()), icon: Icons.event_outlined, small: true),
              DsBadge(label: amountShow(amount: task.price.toString(), currency: RegionService.currencyForRegion(_order.regionId)), icon: Icons.payments_outlined, small: true),
            ],
          ),
        ],
      ),
    );
  }

  /// In progress and done: on their own task, while the job is open.
  List<Widget> _actions(BuildContext context, BookingTask task) {
    if (task.isDone || !TaskJob.canChangeTasks(_order.stored) || !TaskJob.isWorkersTask(_order.stored, task, _uid)) return const [];
    return [
      const DsGap(DsSpace.md),
      Row(
        children: [
          if (!task.isInProgress) ...[
            Expanded(child: DsButton.secondary(label: "Start task".tr, icon: Icons.play_arrow_rounded, expand: true, onPressed: _busy ? null : () => _start(task))),
            const DsGap(DsSpace.md),
          ],
          Expanded(child: DsButton.primary(label: "Mark as done".tr, icon: Icons.task_alt_rounded, expand: true, onPressed: _busy ? null : () => _finish(task))),
        ],
      ),
    ];
  }

  Widget _files(BuildContext context, BookingTask task) {
    return Wrap(
      spacing: DsSpace.sm,
      runSpacing: DsSpace.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final TaskFile file in task.files)
          file.isImage
              ? Semantics(
                  button: true,
                  label: file.name,
                  child: InkWell(
                    borderRadius: DsRadius.brMd,
                    onTap: () => Get.to(() => FullScreenImageViewer(imageUrl: file.url)),
                    child: DsImage(url: file.url, height: 88, width: 88, radius: DsRadius.md),
                  ),
                )
              : DsButton.secondary(
                  label: file.name.isEmpty ? "Document".tr : file.name,
                  icon: Icons.description_outlined,
                  size: DsButtonSize.sm,
                  onPressed: () => launchUrl(Uri.parse(file.url), mode: LaunchMode.externalApplication),
                ),
        if (TaskJob.canChangeTasks(_order.stored) && TaskJob.isWorkersTask(_order.stored, task, _uid) && task.files.length < TaskJob.maxFilesPerTask) DsButton.tonal(label: "Add file".tr, icon: Icons.add_rounded, size: DsButtonSize.sm, onPressed: _busy ? null : _addFile),
      ],
    );
  }

  Widget _comments(BuildContext context) {
    final t = context.dsText;
    return StreamBuilder<List<TaskComment>>(
      stream: TaskJobService.commentsStream(_order.id, widget.taskId),
      builder: (context, snapshot) {
        if (snapshot.hasError) return DsErrorState(message: "Something went wrong".tr);
        if (!snapshot.hasData) return const DsSkeletonList(itemCount: 2, leading: false, trailing: false);
        if (snapshot.data!.isEmpty) return DsEmptyState(icon: Icons.chat_bubble_outline_rounded, title: "No comments yet".tr, compact: true);
        return Column(
          children: [
            for (final TaskComment comment in snapshot.data!)
              DsCard.outlined(
                margin: const EdgeInsets.only(bottom: DsSpace.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(comment.roleLabel.tr, style: t.labelSm)),
                        if (comment.createdAt != null) Text(DateFormat('dd MMM, hh:mm a').format(comment.createdAt!.toDate()), style: t.caption),
                      ],
                    ),
                    const DsGap(DsSpace.xs),
                    Text(comment.text, style: t.body),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
