import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/events_repository.dart';
import 'makeup_customer_widgets.dart';

class MakeupReviewSheet extends ConsumerStatefulWidget {
  const MakeupReviewSheet({super.key, required this.quoteId});
  final String quoteId;

  @override
  ConsumerState<MakeupReviewSheet> createState() => _ReviewState();
}

class _ReviewState extends ConsumerState<MakeupReviewSheet> {
  int _stars = 0;
  String _text = '';
  String? _error;
  bool _busy = false;

  Future<void> _send() async {
    if (_stars == 0 || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(eventsRepositoryProvider)
          .reviewMakeup(widget.quoteId, _stars, _text.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = eventError(error);
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !_busy,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
            16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Review this studio',
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                const Text(
                    'Your rating and comments will appear publicly as a verified customer. Leave out private details.'),
                Wrap(alignment: WrapAlignment.center, children: [
                  for (int i = 1; i <= 5; i++)
                    IconButton(
                        tooltip: i == 1 ? '1 star' : '$i stars',
                        onPressed:
                            _busy ? null : () => setState(() => _stars = i),
                        icon: Icon(
                            i <= _stars
                                ? Icons.star_rounded
                                : Icons.star_border_rounded,
                            size: 30,
                            color: makeupAccent(context))),
                ]),
                TextField(
                    maxLength: 500,
                    minLines: 2,
                    maxLines: 4,
                    enabled: !_busy,
                    onChanged: (value) => _text = value,
                    decoration: const InputDecoration(
                        labelText: 'Your review (optional)')),
                if (_error != null)
                  Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                MakeupAction(
                    label: _busy ? 'Submitting…' : 'Submit review',
                    onPressed: _stars == 0 || _busy ? null : _send),
                TextButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    child: const Text('Cancel')),
              ],
            )),
      ));
}
