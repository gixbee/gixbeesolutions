import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

const _channel = MethodChannel('gixbee/resume');

Future<void> openResumeDocument(BuildContext context, Uint8List bytes,
    String name, String extension) async {
  if (defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS) {
    final opened = await _channel.invokeMethod<bool>(
        'preview', {'bytes': bytes, 'extension': extension});
    if (opened == true || !context.mounted) return;
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('No compatible viewer found'),
        content: const Text('Save a copy of your resume to open later?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Save')),
        ],
      ),
    );
    if (save == true) {
      await FilePicker.platform.saveFile(fileName: name, bytes: bytes);
    }
    return;
  }

  // Desktop viewers need a file URI. Never use an upload name as a local path.
  final directory = await Directory.systemTemp.createTemp('gixbee-resume-');
  final file = File('${directory.path}/resume.$extension');
  try {
    await file.writeAsBytes(bytes);
    if (!await launchUrl(file.uri)) {
      throw StateError('No compatible document viewer');
    }
  } finally {
    // Give the external viewer time to read the file.
    Timer(const Duration(minutes: 2), () async {
      try {
        await file.delete();
        await directory.delete();
      } on FileSystemException {
        // A desktop viewer may still have the temporary file open.
      }
    });
  }
}
