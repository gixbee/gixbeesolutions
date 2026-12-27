import 'package:flutter/material.dart';

import '../../theme.dart';

Color makeupHeading(BuildContext context) =>
    context.gxIsLight ? const Color(0xFF831843) : const Color(0xFFFBCFE8);
Color makeupAccent(BuildContext context) =>
    context.gxIsLight ? const Color(0xFFBE185D) : const Color(0xFFF9A8D4);

class MakeupChoice extends StatelessWidget {
  const MakeupChoice(
      {super.key,
      required this.title,
      required this.subtitle,
      required this.selected,
      required this.onTap});
  final String title, subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final blue =
        context.gxIsLight ? const Color(0xFF1D4ED8) : const Color(0xFF93C5FD);
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected
            ? Color.alphaBlend(blue.withValues(alpha: .08), context.gx.card)
            : context.gx.card,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
            side: BorderSide(
                color: selected ? blue : context.gx.border, width: 1.5),
            borderRadius: BorderRadius.circular(16)),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
            child:
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: selected ? blue : makeupHeading(context))),
              const SizedBox(height: 4),
              Text(subtitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: context.gxMutedInk)),
            ]),
          ),
        ),
      ),
    );
  }
}

class MakeupAction extends StatelessWidget {
  const MakeupAction(
      {super.key,
      required this.label,
      required this.onPressed,
      this.outlined = false});
  final String label;
  final VoidCallback? onPressed;
  final bool outlined;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor:
                outlined ? context.gx.card : const Color(0xFFBE185D),
            foregroundColor: outlined ? makeupAccent(context) : Colors.white,
            side: outlined ? BorderSide(color: makeupAccent(context)) : null,
            minimumSize: const Size(0, 50),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 12),
            textStyle: Theme.of(context)
                .textTheme
                .labelLarge
                ?.copyWith(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          child: Text(label, textAlign: TextAlign.center),
        ),
      );
}
