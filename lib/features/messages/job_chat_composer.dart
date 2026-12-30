import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';

const jobMessageLimit = 4000;

/// The file stays on the device. Its plain text goes into the same editable
/// draft as typed text, including the normal phone-sharing check on Send.
Future<String> _plainText(PlatformFile file) async {
  const byteLimit = jobMessageLimit * 4 + 3; // UTF-8 plus a possible BOM.
  if (file.extension?.toLowerCase() != 'txt' || file.size > byteLimit) {
    throw const FormatException();
  }
  final bytes = <int>[];
  final stream = file.readStream;
  if (stream != null) {
    await for (final chunk in stream) {
      if (bytes.length + chunk.length > byteLimit) {
        throw const FormatException();
      }
      bytes.addAll(chunk);
    }
  } else if (file.bytes != null && file.bytes!.length <= byteLimit) {
    bytes.addAll(file.bytes!);
  }
  final contents = utf8.decode(bytes).replaceAll('\r\n', '\n').trim();
  if (contents.isEmpty ||
      RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]').hasMatch(contents)) {
    throw const FormatException();
  }
  return contents;
}

class JobChatComposer extends StatefulWidget {
  const JobChatComposer({
    super.key,
    required this.input,
    required this.compact,
    required this.sending,
    required this.onSend,
  });
  final TextEditingController input;
  final bool compact;
  final bool sending;
  final VoidCallback? onSend;

  @override
  State<JobChatComposer> createState() => _JobChatComposerState();
}

class _JobChatComposerState extends State<JobChatComposer> {
  final _focus = FocusNode();
  bool _picking = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _insert(String text) {
    final draft = widget.input.value;
    final selection = draft.selection;
    final start = selection.isValid ? selection.start : draft.text.length;
    final end = selection.isValid ? selection.end : start;
    final next = draft.text.replaceRange(start, end, text);
    if (next.runes.length > jobMessageLimit) {
      showGxSnack(context, 'Keep your message to 4,000 characters or fewer.');
      return;
    }
    widget.input.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    _focus.requestFocus();
  }

  Future<void> _attach() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: 'Insert text from a .txt file',
        type: FileType.custom,
        allowedExtensions: const ['txt'],
        withReadStream: true,
        withData: false,
      );
      if (!mounted || result == null || result.files.isEmpty) return;
      final text = await _plainText(result.files.single);
      if (mounted) _insert(text);
    } on FormatException {
      if (mounted) {
        showGxSnack(context,
            'Choose a plain UTF-8 .txt file with up to 4,000 characters.');
      }
    } catch (_) {
      if (mounted) showGxSnack(context, 'Could not open this text file.');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _emoji() async {
    const choices = [
      '🙂',
      '😊',
      '😀',
      '😄',
      '😉',
      '🤝',
      '👍',
      '🙏',
      '👏',
      '👌',
      '🙌',
      '✅',
      '⭐',
      '🎉',
      '💚',
      '📍',
      '📅',
      '⏰',
      '👋',
      '🤔',
      '😅',
      '🙁',
      '❓',
      '💼',
    ];
    final emoji = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (context) => SafeArea(
          child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        child: Wrap(alignment: WrapAlignment.center, children: [
          for (final symbol in choices)
            IconButton(
              onPressed: () => Navigator.pop(context, symbol),
              icon: Text(symbol, style: const TextStyle(fontSize: 24)),
            ),
        ]),
      )),
    );
    if (mounted && emoji != null) _insert(emoji);
  }

  @override
  Widget build(BuildContext context) {
    final send = _picking ? null : widget.onSend;
    final shape = OutlineInputBorder(
      borderRadius: BorderRadius.circular(26),
      borderSide: BorderSide(color: context.gx.border),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      child: Row(children: [
        IconButton.outlined(
          tooltip: 'Attach text from a .txt file',
          onPressed: send == null ? null : _attach,
          icon: const Icon(Icons.attach_file_rounded),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: TextField(
            focusNode: _focus,
            controller: widget.input,
            minLines: 1,
            maxLines: widget.compact ? 1 : 4,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => send?.call(),
            onEditingComplete: () {},
            decoration: InputDecoration(
              hintText: 'Message…',
              filled: true,
              isDense: true,
              fillColor: Theme.of(context).colorScheme.surfaceContainerLow,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              border: shape,
              enabledBorder: shape,
              suffixIcon: IconButton(
                tooltip: 'Insert emoji',
                icon: const Icon(Icons.sentiment_satisfied_alt_rounded),
                onPressed: send == null ? null : _emoji,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filled(
          tooltip: 'Send message',
          onPressed: send,
          style: IconButton.styleFrom(
            backgroundColor: GixbeeTheme.greenAction,
            foregroundColor: Colors.white,
            minimumSize: const Size.square(48),
          ),
          icon: widget.sending
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.send_rounded),
        ),
      ]),
    );
  }
}
