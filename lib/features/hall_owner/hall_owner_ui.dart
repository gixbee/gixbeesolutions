import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../repositories/hall_repository.dart';
import '../../shared/widgets/business_workspace.dart';

class OwnerPanel extends StatelessWidget {
  const OwnerPanel(this.children,
      {super.key, this.padding = 14, this.gap = 10});
  final List<Widget> children;
  final double padding, gap;

  @override
  Widget build(BuildContext context) => Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: Padding(
          padding: EdgeInsets.all(padding),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: gap,
              children: children)));
}

class OwnerHeading extends StatelessWidget {
  const OwnerHeading(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
            child: Text(title,
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w800))),
        if (trailing != null) trailing!,
      ]);
}

class HallGlyph extends StatelessWidget {
  const HallGlyph(this.icon, {super.key, this.danger = false});
  final IconData icon;
  final bool danger;
  @override
  Widget build(BuildContext context) {
    final ink =
        danger ? Theme.of(context).colorScheme.error : businessAccent(context);
    return DecoratedBox(
        decoration: BoxDecoration(
            color: ink.withValues(alpha: .09),
            borderRadius: BorderRadius.circular(13)),
        child: Padding(
            padding: const EdgeInsets.all(10),
            child: Icon(icon, color: ink, size: 23)));
  }
}

class HallIdentity extends StatelessWidget {
  const HallIdentity(this.name, this.subtitle,
      {super.key, this.status, this.icon = Icons.account_balance_outlined});
  final String name, subtitle;
  final String? status;
  final IconData icon;
  @override
  Widget build(BuildContext context) => OwnerPanel([
        Row(children: [
          HallGlyph(icon),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                Text(name,
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w800)),
                if (subtitle.trim().isNotEmpty)
                  Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
                if (status != null)
                  Text(status!,
                      style: TextStyle(
                          color: businessAccent(context),
                          fontWeight: FontWeight.w700)),
              ]))
        ])
      ]);
}

class HallMenuRow extends StatelessWidget {
  const HallMenuRow(this.icon, this.title, this.description, this.onTap,
      {super.key, this.danger = false});
  final String title, description;
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;
  @override
  Widget build(BuildContext context) => InkWell(
      onTap: onTap,
      child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          child: Row(children: [
            HallGlyph(icon, danger: danger),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 3,
                    children: [
                  Text(title,
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: danger
                              ? Theme.of(context).colorScheme.error
                              : null)),
                  Text(description,
                      style: Theme.of(context).textTheme.bodySmall),
                ])),
            Icon(Icons.chevron_right, color: businessAccent(context)),
          ])));
}

class HallMenu extends StatelessWidget {
  const HallMenu(this.rows, {super.key});
  final List<Widget> rows;
  @override
  Widget build(BuildContext context) => OwnerPanel([
        for (final (index, row) in rows.indexed) ...[
          if (index > 0) const Divider(height: 1, indent: 67),
          row,
        ],
      ], padding: 0, gap: 0);
}

class HallHistory extends ConsumerStatefulWidget {
  const HallHistory(this.businessId, {super.key, this.hallId});
  final String businessId;
  final String? hallId;
  @override
  ConsumerState<HallHistory> createState() => _HistoryState();
}

class _HistoryState extends ConsumerState<HallHistory> {
  Future<List<Map<String, dynamic>>>? _rows;
  void _read() {
    setState(() {
      _rows = ref.read(hallRepositoryProvider)
          .activity(widget.businessId, hallId: widget.hallId);
    });
  }
  @override
  Widget build(BuildContext context) => Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
          title: Text(
              widget.hallId == null
                  ? 'Venue activity history'
                  : 'Hall activity history',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          onExpansionChanged: (open) {
            if (open) _read();
          },
          children: [
            FutureBuilder(
                future: _rows,
                builder: (context, snap) {
                  if (snap.hasError) {
                    return TextButton(
                        onPressed: _read,
                        child: const Text('Retry loading activity'));
                  }
                  if (!snap.hasData) return const LinearProgressIndicator();
                  if (snap.data!.isEmpty) {
                    return const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text('No activity yet'));
                  }
                  return Column(children: [
                    for (final row in snap.data!)
                      ListTile(
                        leading: const Icon(Icons.history),
                        title: Text("${row['entityType']} · ${row['action']}"
                            .replaceAll('_', ' ')),
                        subtitle: Text([
                          row['actorName'],
                          if (DateTime.tryParse("${row['createdAt']}")
                              case final time?)
                            DateFormat('d MMM yyyy, h:mm a', 'en_US')
                                .format(time.toLocal()),
                        ].whereType<String>().join(' · ')),
                      )
                  ]);
                })
          ]));
}
