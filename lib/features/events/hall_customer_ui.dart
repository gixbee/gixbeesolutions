import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../shared/media/profile_photo.dart';
import '../../theme.dart';
import 'hall_bookings_screen.dart';

const hallGreen = Color(0xFF006B38);
const hallTint = Color(0xFFE7F5EB);
const hallInk = Color(0xFF163C28);
const hallMuted = Color(0xFF5C7164);
const hallBorder = Color(0xFFDCE6DF);

/// Scope the event palette to this customer journey, including its forms and
/// controls. Other service and venue management routes keep their own themes.
class HallPage extends StatelessWidget {
  const HallPage({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
    this.footer,
    this.onBack,
  });

  final String title;
  final Widget body;
  final List<Widget> actions;
  final Widget? footer;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base =
        theme.brightness == Brightness.light ? theme : ThemeData.light();
    const canvas = Color(0xFFF5F8F5);
    final field = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFFC9D9CE)),
    );
    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    final scheme = ColorScheme.fromSeed(seedColor: hallGreen).copyWith(
      primary: hallGreen,
      onPrimary: Colors.white,
      surface: Colors.white,
      onSurface: hallInk,
      surfaceTint: Colors.transparent,
      outlineVariant: hallBorder,
      primaryContainer: hallTint,
    );
    final text =
        base.textTheme.apply(bodyColor: hallInk, displayColor: hallInk);
    return Theme(
      data: base.copyWith(
        extensions: [
          ...base.extensions.values.where((e) => e is! GxColors),
          GxColors.light.copyWith(
              bg: canvas,
              ink: hallInk,
              card2: hallTint,
              border: hallBorder,
              accent: hallGreen,
              accentSoft: hallGreen,
              actionInk: hallGreen),
        ],
        colorScheme: scheme,
        textTheme: text.copyWith(
          titleLarge: text.titleLarge
              ?.copyWith(fontSize: 21, fontWeight: FontWeight.w800),
          titleMedium: text.titleMedium
              ?.copyWith(fontSize: 16, fontWeight: FontWeight.w700),
          bodySmall: text.bodySmall?.copyWith(color: hallMuted),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: field,
          enabledBorder: field,
          focusedBorder: field.copyWith(
              borderSide: const BorderSide(color: hallGreen, width: 1.7)),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        ),
        filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
          shape: shape,
          minimumSize: const Size(44, 46),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          backgroundColor: hallGreen,
          foregroundColor: Colors.white,
          textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w700),
        )),
        outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
          shape: shape,
          minimumSize: const Size(44, 44),
          foregroundColor: hallGreen,
          side: const BorderSide(color: hallGreen),
        )),
        textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(
          foregroundColor: hallGreen,
          textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w700),
        )),
      ),
      child: Scaffold(
        backgroundColor: canvas,
        body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle.light
                .copyWith(statusBarColor: Colors.transparent),
            child: Material(
                color: hallGreen,
                child: SafeArea(
                    bottom: false,
                    child: _ColumnWidth(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(5, 8, 12, 8),
                        child: Row(children: [
                          BackButton(onPressed: onBack, color: Colors.white),
                          const SizedBox(width: 5),
                          Expanded(
                              child: Semantics(
                                  header: true,
                                  child: Text(title,
                                      style: text.titleLarge?.copyWith(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 19,
                                          height: 1.17)))),
                          IconTheme(
                              data: const IconThemeData(color: Colors.white),
                              child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: actions)),
                        ]),
                      ),
                    ))),
          ),
          Expanded(
              child: SafeArea(
                  top: false,
                  bottom: footer == null,
                  child: _ColumnWidth(child: body))),
          if (footer != null)
            Material(
                color: Colors.white,
                elevation: 5,
                child:
                    SafeArea(top: false, child: _ColumnWidth(child: footer!))),
        ]),
      ),
    );
  }
}

class _ColumnWidth extends StatelessWidget {
  const _ColumnWidth({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680), child: child),
      );
}

class HallBookingsButton extends StatelessWidget {
  const HallBookingsButton({super.key});
  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 356 ||
        MediaQuery.textScalerOf(context).scale(14) > 17;
    void open() => Navigator.push(context,
        MaterialPageRoute<void>(builder: (_) => const HallBookingsScreen()));
    if (compact) {
      return IconButton(
          tooltip: 'Bookings',
          onPressed: open,
          icon: const Icon(Icons.calendar_month_outlined, color: Colors.white));
    }
    return TextButton.icon(
      onPressed: open,
      icon: const Icon(Icons.calendar_month_outlined, size: 18),
      label: const Text('Bookings',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
      style: TextButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: Colors.white.withValues(alpha: .14),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(11))),
    );
  }
}

class HallPanel extends StatelessWidget {
  const HallPanel(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(16),
      this.color});
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  @override
  Widget build(BuildContext context) => Material(
        color: color ?? Colors.white,
        clipBehavior: Clip.antiAlias,
        elevation: 2,
        shadowColor: const Color(0x221E3826),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: hallBorder)),
        child: Padding(padding: padding, child: child),
      );
}

class HallFooter extends StatelessWidget {
  const HallFooter(
      {super.key, required this.label, required this.onPressed, this.summary});
  final String label;
  final VoidCallback? onPressed;
  final Widget? summary;

  @override
  Widget build(BuildContext context) {
    final action = FilledButton(
        onPressed: onPressed, child: Text(label, textAlign: TextAlign.center));
    final stacked = MediaQuery.sizeOf(context).width < 355 ||
        MediaQuery.textScalerOf(context).scale(14) > 17;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: summary == null
          ? SizedBox(width: double.infinity, child: action)
          : stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 6,
                  mainAxisSize: MainAxisSize.min,
                  children: [summary!, action])
              : Row(spacing: 10, children: [
                  Expanded(child: summary!),
                  Expanded(flex: 1, child: action)
                ]),
    );
  }
}

class HallSteps extends StatelessWidget {
  const HallSteps(this.step, {super.key});
  final int step;
  @override
  Widget build(BuildContext context) => Row(children: [
        for (final (i, label) in const ['Hall', 'Package', 'Review'].indexed)
          Expanded(
              child: Semantics(
                  selected: step == i + 1,
                  child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.center,
                      spacing: 6,
                      children: [
                        CircleAvatar(
                            radius: 11,
                            backgroundColor: i < step ? hallGreen : hallBorder,
                            child: i + 1 < step
                                ? const Icon(Icons.check_rounded,
                                    color: Colors.white, size: 15)
                                : Text('${i + 1}',
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: i < step
                                            ? Colors.white
                                            : hallMuted))),
                        Text(label,
                            style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: i < step ? hallGreen : hallMuted,
                                fontSize: 13))
                      ]))),
      ]);
}

class HallVenueMini extends StatelessWidget {
  const HallVenueMini(this.hall, {super.key});
  final Map<String, dynamic> hall;
  @override
  Widget build(BuildContext context) {
    final url = resolveProfileImageUrl(hall['coverImageUrl']?.toString());
    const fallback = ColoredBox(
        color: hallTint,
        child: Icon(Icons.account_balance_outlined, color: hallGreen));
    return Row(spacing: 12, children: [
      ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox.square(
              dimension: 60,
              child: url == null
                  ? fallback
                  : Image.network(url,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => fallback))),
      Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(hall['hallName']?.toString() ?? 'Hall',
            style: Theme.of(context).textTheme.titleMedium),
        Text(hall['businessName']?.toString() ?? '',
            style: Theme.of(context).textTheme.bodySmall),
      ])),
    ]);
  }
}

class HallBadge extends StatelessWidget {
  const HallBadge(this.text, {super.key, this.muted = false});
  final String text;
  final bool muted;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
            color: muted ? const Color(0xFFEDF0EE) : hallTint,
            borderRadius: BorderRadius.circular(20)),
        child: Text(text,
            style: TextStyle(
                color: muted ? hallMuted : hallGreen,
                fontWeight: FontWeight.w700,
                fontSize: 12)),
      );
}

class HallFact extends StatelessWidget {
  const HallFact(this.label, this.value, {super.key});
  final String label, value;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Expanded(
                  child: Text(label,
                      style: const TextStyle(color: hallMuted, fontSize: 13))),
              Expanded(
                  child: Text(value,
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 13))),
            ]),
      );
}
