import 'package:flutter/material.dart';

import '../../shared/widgets/business_workspace.dart';

/// A single, bounded form column with room for scaled headings and actions.
class BusinessListingPage extends StatelessWidget {
  const BusinessListingPage({
    super.key,
    required this.title,
    required this.content,
    this.step,
    this.actionLabel,
    this.onContinue,
    this.busy = false,
    this.useSurfaceBackground = false,
    this.physics,
  });

  final String title;
  final Widget content;
  final String? step;
  final String? actionLabel;
  final VoidCallback? onContinue;
  final bool busy;
  final bool useSurfaceBackground;
  final ScrollPhysics? physics;

  @override
  Widget build(BuildContext context) => BusinessWorkspace(
        builder: (context) {
          final theme = Theme.of(context);
          final cs = theme.colorScheme;
          final background =
              useSurfaceBackground ? cs.surface : theme.scaffoldBackgroundColor;
          final padding = EdgeInsets.symmetric(
            horizontal: MediaQuery.sizeOf(context).width < 360 ? 12 : 16,
            vertical: 12,
          );

          Widget bounded(Widget child) => Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: child,
                ),
              );

          final header = ColoredBox(
            color: background,
            child: bounded(
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 8, 16, 8),
                child: Row(
                  children: [
                    const BackButton(),
                    Expanded(
                        child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                            header: true,
                            child: Text(
                              title,
                              style: theme.textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            )),
                        if (step != null)
                          Text(step!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: cs.onSurfaceVariant,
                              )),
                      ],
                    )),
                  ],
                ),
              ),
            ),
          );

          return Scaffold(
            backgroundColor: background,
            body: SafeArea(
              bottom: actionLabel == null,
              child: LayoutBuilder(
                builder: (context, constraints) => CustomScrollView(
                  physics: physics,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    // Leave room to edit the form when the keyboard opens.
                    if (constraints.maxHeight >= 440)
                      PinnedHeaderSliver(child: header)
                    else
                      SliverToBoxAdapter(child: header),
                    SliverToBoxAdapter(
                      child: bounded(Padding(padding: padding, child: content)),
                    ),
                  ],
                ),
              ),
            ),
            bottomNavigationBar: actionLabel == null
                ? null
                : DecoratedBox(
                    decoration: BoxDecoration(
                      color: cs.surface,
                      border: Border(top: BorderSide(color: cs.outlineVariant)),
                    ),
                    child: SafeArea(
                      top: false,
                      child: bounded(Padding(
                        padding: padding,
                        child: SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: busy ? null : onContinue,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 52),
                              padding: const EdgeInsets.symmetric(
                                  vertical: 14, horizontal: 16),
                              textStyle: theme.textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            child: busy
                                ? const SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator.adaptive(
                                        strokeWidth: 2.5),
                                  )
                                : Text(actionLabel!,
                                    textAlign: TextAlign.center),
                          ),
                        ),
                      )),
                    ),
                  ),
          );
        },
      );
}

/// Single-select choice shared by the business type and hiring paths.
class BusinessChoiceCard extends StatelessWidget {
  const BusinessChoiceCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.isSelected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final accent = businessAccent(context);
    final large = MediaQuery.textScalerOf(context).scale(16) > 20;
    final iconBox = DecoratedBox(
      decoration: BoxDecoration(
        color: isSelected ? cs.surface : cs.primaryContainer,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Icon(icon, color: accent),
      ),
    );
    final check = Icon(
      isSelected
          ? Icons.check_circle_rounded
          : Icons.radio_button_unchecked_rounded,
      color: isSelected ? accent : cs.outline,
    );
    final labels = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: isSelected ? accent : cs.onSurface,
            )),
        const SizedBox(height: 4),
        Text(subtitle,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: cs.onSurfaceVariant)),
      ],
    );
    return Semantics(
      checked: isSelected,
      inMutuallyExclusiveGroup: true,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        color: isSelected ? cs.primaryContainer : cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
              color: isSelected ? accent : cs.outlineVariant,
              width: isSelected ? 2 : 1),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: large
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [
                      Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [iconBox, check]),
                      labels,
                    ],
                  )
                : Row(spacing: 12, children: [
                    iconBox,
                    Expanded(child: labels),
                    check,
                  ]),
          ),
        ),
      ),
    );
  }
}
