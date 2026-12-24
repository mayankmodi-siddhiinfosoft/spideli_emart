import 'dart:async';
import 'dart:developer';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:spideliprovider/constant/show_toast_dialog.dart';
import 'package:spideliprovider/model/onprovider_order_model.dart';
import 'package:spideliprovider/model/user.dart';
import 'package:spideliprovider/services/booking_notifier.dart';
import 'package:spideliprovider/services/booking_push.dart';
import 'package:spideliprovider/services/firebase_helper.dart';
import 'package:spideliprovider/services/task_job_service.dart';
import 'package:spideliprovider/themes/ds/ds.dart';
import 'package:spideliprovider/ui/booking_list/task_file_picker.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';
import 'package:spideliprovider/utils/transaction_guard.dart';
import 'package:spideliprovider/widgets/common_ui.dart';

/// Adds a task to a booking, or edits one not yet done or paid: title,
/// description, date, price, its worker and files.
class TaskFormScreen extends StatefulWidget {
  const TaskFormScreen({super.key, required this.order, this.task, this.nextOrder = 0});

  final OnProviderOrderModel order;

  /// The task being edited; null to add one.
  final BookingTask? task;

  /// The position of a new task.
  final int nextOrder;

  @override
  State<TaskFormScreen> createState() => _TaskFormScreenState();
}

class _TaskFormScreenState extends State<TaskFormScreen> {
  late final TextEditingController _title = TextEditingController(text: widget.task?.title ?? '');
  late final TextEditingController _description = TextEditingController(text: widget.task?.description ?? '');
  late final TextEditingController _price = TextEditingController(text: widget.task == null ? '' : widget.task!.price.toString());
  late DateTime _date = widget.task?.date?.toDate() ?? widget.order.scheduleDateTime?.toDate() ?? DateTime.now();
  late List<TaskFile> _files = [...?widget.task?.files];
  final List<PickedTaskFile> _picked = [];
  late String _workerId = widget.task?.workerId ?? '';
  List<User> _workers = const [];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadWorkers();
  }

  /// All the provider's workers, whether or not they are online today.
  Future<void> _loadWorkers() async {
    try {
      final List<User> workers = await FireStoreUtils.getAllWorkers();
      if (mounted) setState(() => _workers = workers);
    } catch (e) {
      log('Task form: workers not read: $e');
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _chooseDate() async {
    final DateTime? picked = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(_date.year - 1), lastDate: DateTime(_date.year + 5));
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _addFile() async {
    final PickedTaskFile? picked = await pickTaskFile(context);
    if (picked != null && mounted) setState(() => _picked.add(picked));
  }

  Future<void> _save() async {
    if (_saving) return;
    final String title = _title.text.trim();
    final double? price = double.tryParse(_price.text.trim());
    if (title.isEmpty) {
      ShowToastDialog.showToast("Please enter a title for the task.".tr);
      return;
    }
    if (price == null || price < 0) {
      ShowToastDialog.showToast("Please enter a price for the task.".tr);
      return;
    }
    setState(() => _saving = true);
    final int mark = TransactionGuard.mark();
    ShowToastDialog.showLoader("Please wait".tr);
    Object? failure;
    try {
      final OnProviderOrderModel order = widget.order;
      final BookingTask content = BookingTask(id: '', title: title, description: _description.text.trim(), date: Timestamp.fromDate(_date), price: price, workerId: _workerId);
      final String key = TaskJobService.contentKey(content, files: [for (final f in _files) f.url, for (final f in _picked) f.file.path]);
      final String taskId = widget.task?.id ?? TaskJobService.idOfNew(order.id, key);
      final ModalRoute<dynamic>? form = mounted ? ModalRoute.of(context) : null;
      // Known only later: the form must not save it a second time.
      void close() => CommonUI.closeIfOpen(form);
      final List<TaskFile> files = [
        ..._files,
        for (final PickedTaskFile picked in _picked) await TaskJobService.uploadFile(bookingId: order.id, taskId: taskId, file: picked.file, name: picked.name),
      ];
      final Timestamp now = Timestamp.now();
      if (widget.task == null) {
        void added() => unawaited(BookingNotifier.notifyTask(BookingEvent.taskAdded, order, taskWorkerId: _workerId, taskTitle: title, taskPrice: price));
        await TaskJobService.addTask(
          order.id,
          BookingTask(
            id: taskId,
            title: title,
            description: _description.text.trim(),
            date: Timestamp.fromDate(_date),
            price: price,
            files: files,
            order: widget.nextOrder,
            workerId: _workerId.isEmpty ? null : _workerId,
            createdBy: FireStoreUtils.getCurrentUid(),
            createdAt: now,
            updatedAt: now,
          ),
          content: key,
          onLate: () {
            added();
            close();
          },
        );
        added();
      } else {
        await TaskJobService.updateTask(order.id, widget.task!.copyWith(title: title, description: _description.text.trim(), date: Timestamp.fromDate(_date), price: price, files: files, workerId: _workerId), content: key, onLate: close);
      }
    } catch (e) {
      failure = e;
    } finally {
      ShowToastDialog.closeLoader();
      if (mounted) setState(() => _saving = false);
    }
    if (failure != null) {
      TransactionGuard.show(failure, refused: "Something went wrong. Please try again.");
    } else if (mounted && !TransactionGuard.leftSince(mark)) {
      Get.back();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.dsLayout;
    return DsScaffold(
      title: (widget.task == null ? "Add task" : "Edit task").tr,
      maxContentWidth: DsLayout.contentMax,
      body: ListView(
        padding: EdgeInsets.fromLTRB(l.gutter, DsSpace.lg, l.gutter, DsSpace.xxxl),
        children: [
          DsFormSection(
            title: "Task".tr,
            icon: Icons.checklist_rounded,
            children: [
              DsTextField(label: "Title".tr, controller: _title, requiredMark: true, textCapitalization: TextCapitalization.sentences),
              const DsGap(DsSpace.md),
              DsTextField(label: "Description".tr, controller: _description, minLines: 2, maxLines: 5, textCapitalization: TextCapitalization.sentences),
              const DsGap(DsSpace.md),
              DsTextField(
                label: "Price".tr,
                controller: _price,
                requiredMark: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              ),
              const DsGap(DsSpace.md),
              DsListTile(title: "Date".tr, subtitle: DateFormat('dd MMM yyyy').format(_date), leadingIcon: Icons.event_outlined, showChevron: true, padding: EdgeInsets.zero, onTap: _chooseDate),
              const DsGap(DsSpace.md),
              DsDropdown<String>(
                label: "Worker".tr,
                prefixIcon: Icons.person_outline_rounded,
                value: _workerId,
                onChanged: (value) => setState(() => _workerId = value ?? ''),
                items: [
                  DropdownMenuItem(value: '', child: Text("No worker yet".tr)),
                  for (final User worker in _workers) DropdownMenuItem(value: worker.id, child: Text(worker.fullName())),
                  // The task's worker, also before the list is read or if they have left.
                  if (_workerId.isNotEmpty && !_workers.any((worker) => worker.id == _workerId)) DropdownMenuItem(value: _workerId, child: Text("Worker".tr)),
                ],
                bottomSpacing: DsSpace.sm,
              ),
            ],
          ),
          const DsGap(DsSpace.lg),
          DsFormSection(
            title: "Files".tr,
            icon: Icons.attach_file_rounded,
            children: [
              Wrap(
                spacing: DsSpace.sm,
                runSpacing: DsSpace.sm,
                children: [
                  for (final TaskFile file in _files) InputChip(label: Text(file.name.isEmpty ? "Document".tr : file.name), onDeleted: () => setState(() => _files = [..._files]..remove(file))),
                  for (final PickedTaskFile file in _picked) InputChip(label: Text(file.name), onDeleted: () => setState(() => _picked.remove(file))),
                  if (_files.length + _picked.length < TaskJob.maxFilesPerTask) DsButton.tonal(label: "Add file".tr, icon: Icons.add_rounded, size: DsButtonSize.sm, onPressed: _addFile),
                ],
              ),
            ],
          ),
        ],
      ),
      bottomBar: DsStickyBar(child: DsButton.primary(label: "Save".tr, size: DsButtonSize.lg, expand: true, onPressed: _saving ? null : _save)),
    );
  }
}
