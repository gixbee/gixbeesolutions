import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/matching_repository.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import 'resume_document_io.dart'
    if (dart.library.js_interop) 'resume_document_web.dart';

typedef _Resume = ({String id, String name, String extension});

class JobProfileResume extends ConsumerStatefulWidget {
  const JobProfileResume({super.key, required this.profile});

  final Map<String, dynamic> profile;

  static bool hasResume(Map<String, dynamic> profile) =>
      _resume(profile) != null;

  static _Resume? _resume(Map<String, dynamic> profile) {
    final details = profile['seekerDetails'];
    if (details is! Map) return null;
    final id = details['resumeId'];
    final filename = details['resumeName'];
    if (id is! String || id.trim().isEmpty || filename is! String) return null;
    // A null size from the owner lookup indicates a stale attachment.
    if (profile.containsKey('resumeSizeBytes') &&
        profile['resumeSizeBytes'] == null) {
      return null;
    }
    final name = filename.split(RegExp(r'[/\\]')).last.trim();
    final extension = name.split('.').last.toLowerCase();
    if (!name.contains('.') ||
        !const {'pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png', 'webp'}
            .contains(extension)) {
      return null;
    }
    return (id: id.trim(), name: name, extension: extension);
  }

  @override
  ConsumerState<JobProfileResume> createState() => _JobProfileResumeState();
}

class _JobProfileResumeState extends ConsumerState<JobProfileResume> {
  bool _opening = false;

  String _fileSize(num bytes) {
    if (bytes < 1024) return '${bytes.toInt()} B';
    final mb = bytes >= 1024 * 1024;
    final size = bytes / (mb ? 1024 * 1024 : 1024);
    final value = size.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
    return '$value ${mb ? 'MB' : 'KB'}';
  }

  Future<void> _view(_Resume file) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final bytes = await ref
          .read(matchingRepositoryProvider)
          .downloadSeekerResume(file.id);
      if (!mounted || JobProfileResume._resume(widget.profile) != file) return;
      if (const {'pdf', 'doc', 'docx'}.contains(file.extension)) {
        await openResumeDocument(context, bytes, file.name, file.extension);
      } else {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (context) => Scaffold(
              appBar: AppBar(title: Text(file.name)),
              body: Center(
                child: InteractiveViewer(
                  maxScale: 5,
                  child: Image.memory(
                    bytes,
                    errorBuilder: (_, error, stackTrace) =>
                        const Text('Could not display this image.'),
                  ),
                ),
              ),
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        showGxSnack(context, 'Could not open your resume. Please try again.',
            type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = JobProfileResume._resume(widget.profile);
    if (file == null) return const SizedBox.shrink();
    final size = widget.profile['resumeSizeBytes'];
    final icon = switch (file.extension) {
      'pdf' => Icons.picture_as_pdf_rounded,
      'doc' || 'docx' => Icons.description_rounded,
      _ => Icons.image_rounded,
    };
    return Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        decoration: BoxDecoration(
          border: Border.all(color: context.gx.border),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          Icon(icon,
              size: 32,
              color: file.extension == 'pdf'
                  ? Theme.of(context).colorScheme.error
                  : context.gxInfoInk),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(file.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: context.gx.ink, fontWeight: FontWeight.w600)),
              if (size is num && size > 0)
                Text(_fileSize(size),
                    style: TextStyle(fontSize: 12, color: context.gxMutedInk)),
            ]),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: _opening ? null : () => _view(file),
            style: TextButton.styleFrom(foregroundColor: context.gxSuccessInk),
            icon: _opening
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, semanticsLabel: 'Opening resume'))
                : const Icon(Icons.visibility_outlined, size: 19),
            label: const Text('View'),
          ),
        ]));
  }
}
