import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/events_repository.dart';
import '../../shared/widgets/gx_snackbar.dart';

final savedHallsProvider = FutureProvider.autoDispose((ref) {
  return ref.watch(eventsRepositoryProvider).savedHalls();
});

class HallBookmarkButton extends ConsumerStatefulWidget {
  const HallBookmarkButton({super.key, required this.hallId});

  final String hallId;

  @override
  ConsumerState<HallBookmarkButton> createState() => _HallBookmarkButtonState();
}

class _HallBookmarkButtonState extends ConsumerState<HallBookmarkButton> {
  bool _busy = false;

  Future<void> _toggle(bool saved) async {
    setState(() => _busy = true);
    try {
      await ref
          .read(eventsRepositoryProvider)
          .setHallSaved(widget.hallId, saved: !saved);
      if (mounted) ref.invalidate(savedHallsProvider);
    } catch (error) {
      if (mounted) {
        showGxSnack(context, eventError(error), type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(savedHallsProvider);
    final saved =
        list.asData?.value.any((hall) => hall['hallId'] == widget.hallId) ??
            false;
    final tooltip = list.hasError
        ? 'Reload saved halls'
        : saved
            ? 'Remove from saved halls'
            : 'Save hall';
    return IconButton(
      tooltip: tooltip,
      icon: Icon(saved ? Icons.favorite : Icons.favorite_border),
      onPressed: _busy || list.isLoading
          ? null
          : list.hasError
              ? () => ref.invalidate(savedHallsProvider)
              : () => _toggle(saved),
    );
  }
}
