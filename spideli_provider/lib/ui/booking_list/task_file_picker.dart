import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:spideliprovider/constant/show_toast_dialog.dart';
import 'package:spideliprovider/utils/task_job_rules.dart';

/// A file picked for a task, not uploaded yet.
class PickedTaskFile {
  const PickedTaskFile(this.file, this.name);

  final File file;
  final String name;
}

/// Camera, gallery or a document. Null when nothing was picked.
Future<PickedTaskFile?> pickTaskFile(BuildContext context) async {
  final String? choice = await showModalBottomSheet<String>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Wrap(
        children: [
          ListTile(leading: const Icon(Icons.photo_camera), title: Text("Take a picture".tr), onTap: () => Navigator.pop(sheetContext, 'camera')),
          ListTile(leading: const Icon(Icons.photo_library), title: Text("Choose Image From Gallery".tr), onTap: () => Navigator.pop(sheetContext, 'gallery')),
          ListTile(leading: const Icon(Icons.description_outlined), title: Text("Choose a document".tr), onTap: () => Navigator.pop(sheetContext, 'document')),
        ],
      ),
    ),
  );
  if (choice == null) return null;
  try {
    if (choice == 'document') {
      final PlatformFile? picked = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: TaskFile.documentExtensions);
      return picked?.path == null ? null : PickedTaskFile(File(picked!.path!), picked.name);
    }
    final XFile? image = await ImagePicker().pickImage(source: choice == 'camera' ? ImageSource.camera : ImageSource.gallery, imageQuality: 70);
    return image == null ? null : PickedTaskFile(File(image.path), image.name);
  } catch (e) {
    ShowToastDialog.showToast("Could not open the camera or gallery. Please check the permission.".tr);
    return null;
  }
}
