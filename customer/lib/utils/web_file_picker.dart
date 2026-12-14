import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

/// Android's WebView opens no file chooser by itself: a website page's file
/// input (the rent proof of "Already paid another way?", APP-SPEC-RE5 3.3)
/// does nothing unless the app answers it. This opens the phone's files for
/// what the input accepts and gives the page the chosen files. iOS's
/// WKWebView shows its own chooser.
Future<List<String>> pickWebFiles(FileSelectorParams params) async {
  final List<String> extensions = webFileExtensions(params.acceptTypes);
  try {
    final List<PlatformFile> files = params.mode == FileSelectorMode.openMultiple
        ? await FilePicker.pickFiles(type: extensions.isEmpty ? FileType.any : FileType.custom, allowedExtensions: extensions.isEmpty ? null : extensions)
        : [
            ?await FilePicker.pickFile(type: extensions.isEmpty ? FileType.any : FileType.custom, allowedExtensions: extensions.isEmpty ? null : extensions),
          ];
    return [
      for (final PlatformFile f in files)
        if (f.path != null) File(f.path!).uri.toString(),
    ];
  } catch (e) {
    // No file then: the page still shows its input, empty.
    debugPrint('web page: no file chosen (${e.runtimeType})');
    return const [];
  }
}

/// The file extensions an input's `accept` allows ("image/*",
/// "application/pdf", ".jpg", "image/png"...), for the phone's chooser;
/// empty when it names none (any file).
@visibleForTesting
List<String> webFileExtensions(List<String> acceptTypes) {
  final Set<String> out = {};
  for (final String raw in acceptTypes.expand((t) => t.split(','))) {
    final String t = raw.trim().toLowerCase();
    if (t.isEmpty) continue;
    if (t.startsWith('.')) {
      out.add(t.substring(1));
    } else if (t == 'image/*') {
      out.addAll(const ['jpg', 'jpeg', 'png', 'webp']);
    } else if (t == 'image/jpeg' || t == 'image/jpg') {
      out.addAll(const ['jpg', 'jpeg']);
    } else if (t.startsWith('image/')) {
      out.add(t.substring(6));
    } else if (t == 'application/pdf') {
      out.add('pdf');
    } else {
      // Something the chooser cannot narrow to: any file.
      return const [];
    }
  }
  return out.toList();
}
