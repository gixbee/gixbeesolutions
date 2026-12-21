import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

Future<void> openResumeDocument(BuildContext context, Uint8List bytes,
    String name, String extension) async {
  final mime = switch (extension) {
    'pdf' => 'application/pdf',
    'doc' => 'application/msword',
    'docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    _ => throw ArgumentError.value(extension),
  };
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mime));
  final url = web.URL.createObjectURL(blob);
  void save() {
    web.HTMLAnchorElement()
      ..href = url
      ..download = name
      ..click();
  }

  try {
    if (extension != 'pdf') {
      // Browser Word viewers generally require sending the file to a third party.
      save();
      await Future<void>.delayed(const Duration(seconds: 1));
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(name), actions: [
            IconButton(
              tooltip: 'Download',
              icon: const Icon(Icons.download_outlined),
              onPressed: save,
            ),
          ]),
          body: HtmlElementView.fromTagName(
            tagName: 'iframe',
            onElementCreated: (element) {
              (element as web.HTMLIFrameElement)
                ..title = name
                ..src = url;
            },
          ),
        ),
      ),
    );
  } finally {
    web.URL.revokeObjectURL(url);
  }
}
