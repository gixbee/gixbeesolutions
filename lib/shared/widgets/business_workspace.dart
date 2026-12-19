import 'package:flutter/material.dart';

import '../../theme.dart';

const businessActionGreen = Color(0xFF08713B);
const businessActionGradient = [businessActionGreen, Color(0xFF05532B)];

Color businessAccent(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF91E6AE)
        : const Color(0xFF075D32);

/// Green owner workspace chrome, scoped to business screens.
class BusinessWorkspace extends StatelessWidget {
  const BusinessWorkspace(
      {super.key, required this.builder, this.enabled = true});

  final WidgetBuilder builder;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled || context.gx.actionInk != null) return builder(context);
    final base = Theme.of(context);
    final light = base.brightness == Brightness.light;
    final green = businessAccent(context);
    const white = Colors.white;
    final canvas = light ? const Color(0xFFF0F8F2) : const Color(0xFF101A15);
    final surface = light ? white : const Color(0xFF17251D);
    final tint = light ? const Color(0xFFE2F2E6) : const Color(0xFF20372A);
    final outline = light ? const Color(0xFFC6DDCD) : const Color(0xFF36523F);
    final colors = base.colorScheme.copyWith(
      primary: green,
      onPrimary: light ? white : const Color(0xFF0B2416),
      primaryContainer: tint,
      onPrimaryContainer: green,
      secondary: green,
      onSecondary: light ? white : const Color(0xFF0B2416),
      secondaryContainer: tint,
      onSecondaryContainer: green,
      surface: surface,
      surfaceTint: Colors.transparent,
      surfaceContainerHighest: tint,
      outlineVariant: outline,
    );
    final palette = context.gx.copyWith(
      bg: canvas,
      card: surface,
      card2: tint,
      border: outline,
      accent: businessActionGreen,
      accentSoft: green,
      accentGradient: businessActionGradient,
      actionInk: green,
    );
    final corners =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
    final field = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: outline),
    );
    final theme = base.copyWith(
      colorScheme: colors,
      extensions: [
        ...base.extensions.values.where((extension) => extension is! GxColors),
        palette
      ],
      scaffoldBackgroundColor: canvas,
      canvasColor: surface,
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: surface,
        foregroundColor: colors.onSurface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          color: colors.onSurface,
          fontWeight: FontWeight.w800,
        ),
      ),
      cardTheme: base.cardTheme.copyWith(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: outline),
        ),
      ),
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        filled: true,
        fillColor: surface,
        border: field,
        enabledBorder: field,
        focusedBorder:
            field.copyWith(borderSide: BorderSide(color: green, width: 2)),
      ),
      filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
        backgroundColor: businessActionGreen,
        foregroundColor: white,
        minimumSize: const Size(48, 48),
        shape: corners,
      )),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
        foregroundColor: green,
        minimumSize: const Size(48, 48),
        side: BorderSide(color: outline),
        shape: corners,
      )),
      textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(foregroundColor: green)),
      floatingActionButtonTheme: base.floatingActionButtonTheme.copyWith(
        backgroundColor: businessActionGreen,
        foregroundColor: white,
      ),
    );
    return Theme(data: theme, child: Builder(builder: builder));
  }
}

class BusinessSectionHeading extends StatelessWidget {
  const BusinessSectionHeading({
    super.key,
    required this.icon,
    required this.title,
    this.titlePrefix,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? titlePrefix;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: context.gx.card2,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: context.gx.border),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(icon, color: businessAccent(context), size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                        TextSpan(children: [
                          if (titlePrefix != null)
                            TextSpan(
                              text: titlePrefix,
                              style: TextStyle(
                                  color:
                                      Theme.of(context).colorScheme.onSurface),
                            ),
                          TextSpan(text: title),
                        ]),
                        style:
                            Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: businessAccent(context),
                                )),
                    if (subtitle != null) ...[
                      const SizedBox(height: 4),
                      Text(subtitle!,
                          style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}
