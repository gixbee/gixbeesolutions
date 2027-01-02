import 'package:flutter/material.dart';

import '../../shared/widgets/business_workspace.dart';

/// Guided creation and one-section edits share navigation and save feedback.
class PhotographyEditorFrame extends StatelessWidget {
  const PhotographyEditorFrame({
    super.key,
    required this.package,
    required this.step,
    required this.steps,
    required this.focused,
    required this.saving,
    required this.saveError,
    required this.body,
    required this.previous,
    required this.next,
    required this.draft,
  });

  final bool package;
  final int step;
  final List<String> steps;
  final bool focused;
  final bool saving;
  final String? saveError;
  final Widget body;
  final VoidCallback previous;
  final VoidCallback next;
  final VoidCallback draft;

  @override
  Widget build(BuildContext context) => BusinessWorkspace(
        builder: (context) {
          final last = step == steps.length - 1;
          final backStep = !focused && step > 0;
          final title = focused
              ? 'Edit ${package ? 'package' : 'service'}'
              : package
                  ? 'Wedding package'
                  : 'Individual service';
          final action = focused
              ? 'Save changes'
              : !last
                  ? 'Next →'
                  : package
                      ? 'Save Package'
                      : 'Save Service';
          return PopScope(
            canPop: !saving && !backStep,
            onPopInvokedWithResult: (popped, _) {
              if (!popped && !saving && backStep) previous();
            },
            child: Scaffold(
              appBar: AppBar(title: Text(title)),
              body: SafeArea(
                child: AbsorbPointer(
                  absorbing: saving,
                  child: Column(
                    children: [
                      if (saving) const LinearProgressIndicator(),
                      Expanded(
                        child: ListView(
                          key: ValueKey(step),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.all(16),
                          children: [
                            if (!focused) ...[
                              Text(
                                'Step ${step + 1} of ${steps.length}',
                                style: Theme.of(context).textTheme.labelLarge,
                              ),
                              const SizedBox(height: 6),
                              LinearProgressIndicator(
                                value: (step + 1) / steps.length,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              const SizedBox(height: 16),
                            ],
                            Text(
                              steps[step],
                              style: Theme.of(context)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 12),
                            Card(
                              margin: EdgeInsets.zero,
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: body,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (saveError != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            saveError!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                        child: Row(
                          children: [
                            if (!focused && last) ...[
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: saving ? null : draft,
                                  child: const Text(
                                    'Save draft',
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                            ] else if (backStep) ...[
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: saving ? null : previous,
                                  child: const Text('Back'),
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              flex: last ? 1 : 2,
                              child: FilledButton(
                                onPressed: saving ? null : next,
                                child:
                                    Text(action, textAlign: TextAlign.center),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
}
