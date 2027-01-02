part of 'shop_offers_screen.dart';

enum _OfferState {
  active('Active'),
  inactive('Inactive'),
  draft('Draft'),
  expired('Expired'),
  scheduled('Scheduled');

  const _OfferState(this.label);
  final String label;
}

_OfferState _offerState(_Record offer, String today) {
  final status = offer['status'];
  if (status == 'DRAFT') return _OfferState.draft;
  if (status == 'ENDED' || status == 'EXPIRED') return _OfferState.expired;
  if (offer['paused'] == true || status == 'PAUSED') {
    return _OfferState.inactive;
  }
  if ((offer['validFrom'] as String? ?? '').compareTo(today) > 0) {
    return _OfferState.scheduled;
  }
  return status == 'LIVE' && offer['isActive'] != false
      ? _OfferState.active
      : _OfferState.inactive;
}

class _OfferTabs extends StatelessWidget {
  const _OfferTabs({
    required this.selected,
    required this.onSelect,
    this.labels = const ['Walk-in offers', 'Daily coupons'],
    this.margin = const EdgeInsets.fromLTRB(14, 10, 14, 0),
  });
  final int selected;
  final ValueChanged<int> onSelect;
  final List<String> labels;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: margin,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
          color: colors.primaryContainer,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: colors.outlineVariant)),
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (index, label) in labels.indexed)
            Expanded(
                child: Semantics(
                    selected: selected == index,
                    child: TextButton(
                        style: TextButton.styleFrom(
                            minimumSize: const Size(0, 42),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 8),
                            backgroundColor: selected == index
                                ? colors.surface
                                : Colors.transparent,
                            foregroundColor: selected == index
                                ? colors.primary
                                : colors.onSurfaceVariant,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(9))),
                        onPressed: () => onSelect(index),
                        child: Text(label,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 13))))),
        ]),
      ),
    );
  }
}

class _OfferFilters extends StatelessWidget {
  const _OfferFilters(
      {required this.search,
      required this.counts,
      required this.total,
      required this.value,
      required this.select});
  final TextEditingController search;
  final Map<_OfferState, int> counts;
  final int total;
  final _OfferState? value;
  final ValueChanged<_OfferState?> select;

  @override
  Widget build(BuildContext context) => Material(
        type: MaterialType.transparency,
        child: ExpansionTile(
          key: const PageStorageKey('shop-offer-search'),
          initiallyExpanded: value != null || search.text.isNotEmpty,
          tilePadding: EdgeInsets.zero,
          dense: true,
          leading: const Icon(Icons.search, size: 20),
          title: const Text('Search & filter'),
          children: [
            TextField(
              key: const PageStorageKey('shop-offer-query'),
              controller: search,
              decoration: InputDecoration(
                hintText: 'Search offers',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          search.clear();
                          select(value);
                        }),
              ),
              onChanged: (_) => select(value),
            ),
            const SizedBox(height: 8),
            Align(
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                  key: const PageStorageKey('shop-offer-status'),
                  scrollDirection: Axis.horizontal,
                  child: Row(spacing: 7, children: [
                    for (final status in const <_OfferState?>[
                      null,
                      ..._OfferState.values
                    ])
                      ChoiceChip(
                          selected: value == status,
                          showCheckmark: false,
                          onSelected: (_) => select(status),
                          label: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 6,
                              children: [
                                Text(status?.label ?? 'All'),
                                Text(
                                    '${status == null ? total : counts[status] ?? 0}',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w800)),
                              ])),
                  ]),
                )),
          ],
        ),
      );
}

class _OwnerEmpty extends StatelessWidget {
  const _OwnerEmpty(
      {required this.icon,
      required this.title,
      required this.message,
      this.reset});
  final IconData icon;
  final String title;
  final String message;
  final VoidCallback? reset;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 15),
        child: Column(spacing: 7, children: [
          Icon(icon, color: businessAccent(context), size: 36),
          Text(title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium),
          Text(message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall),
          if (reset != null)
            OutlinedButton(
                onPressed: reset, child: const Text('Show all offers')),
        ]),
      );
}

class _StatusRow extends StatelessWidget {
  const _StatusRow(
      {required this.label,
      required this.live,
      required this.warning,
      this.toggle});
  final String label;
  final bool live;
  final bool warning;
  final Widget? toggle;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = live
        ? colors.primary
        : warning
            ? (Theme.of(context).brightness == Brightness.light
                ? const Color(0xFF865307)
                : const Color(0xFFFFD089))
            : colors.onSurfaceVariant;
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Flexible(
          child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                  color: ink.withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(20)),
              child: Text(label,
                  style: TextStyle(
                      color: ink, fontSize: 12, fontWeight: FontWeight.w700)))),
      if (toggle != null) ...[const SizedBox(width: 6), toggle!],
    ]);
  }
}

class _OwnerSwitch extends StatelessWidget {
  const _OwnerSwitch(
      {super.key,
      required this.value,
      required this.label,
      required this.onChanged});
  final bool value;
  final String label;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
        label: label,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (MediaQuery.sizeOf(context).width > 360)
            ExcludeSemantics(
                child: Text(value ? 'ON' : 'OFF',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: value ? businessAccent(context) : null))),
          Switch(value: value, onChanged: onChanged),
        ]),
      );
}

class _OfferLine extends StatelessWidget {
  const _OfferLine(this.icon, this.label);
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(spacing: 7, children: [
        Icon(icon, size: 16, color: businessAccent(context)),
        Expanded(
            child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
      ]);
}

class _OfferDetails extends StatelessWidget {
  const _OfferDetails(this.row, {this.batch = false});
  final _Record row;
  final bool batch;

  @override
  Widget build(BuildContext context) {
    final title = '${row['title'] ?? ''}'.trim();
    final summary = _offerSummary(row).trim();
    final note = (row['terms']?['exclusion_note'] as String? ?? '').trim();
    final code = (row['code'] as String? ?? '').trim();
    final end = DateTime.tryParse('${row['endsAt']}')?.toUtc().add(_ist);
    final validity = row['kind'] == 'FLASH' && end != null
        ? 'Flash · ${DateFormat('d MMM, h:mm a').format(end)} IST'
        : _validity(row['validFrom'], row['validUntil']);
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Text(title,
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          if (summary.isNotEmpty &&
              summary.toLowerCase() != title.toLowerCase())
            Text(summary,
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: businessAccent(context))),
          if (!batch) ...[
            if (note.isNotEmpty) Text(note),
            if (code.isNotEmpty) Text('Code · $code'),
            _OfferLine(Icons.calendar_today_outlined, validity),
          ],
        ]);
  }
}

class _BatchStock extends StatelessWidget {
  const _BatchStock(this.row, {required this.eligible, required this.onChange});
  final _Record row;
  final bool eligible;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final total = row['total'] as int? ?? 0;
    final left = row['available'] as int? ?? 0;
    final claimed = row['claimed'] as int? ?? 0;
    final redeemed = row['redeemed'] as int? ?? 0;
    final colors = Theme.of(context).colorScheme;
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 9,
        children: [
          Wrap(
              spacing: 7,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text.rich(TextSpan(children: [
                  TextSpan(
                      text: '$left',
                      style: TextStyle(
                          color: colors.primary,
                          fontWeight: FontWeight.w800,
                          fontSize: 24)),
                  TextSpan(
                      text: ' of $total unclaimed',
                      style: Theme.of(context).textTheme.bodySmall),
                ])),
                if (onChange != null)
                  OutlinedButton(
                      onPressed: onChange, child: const Text('Change total')),
              ]),
          if (eligible && total > 0)
            ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  height: 8,
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (amount, color) in [
                          (left, businessActionGreen),
                          (claimed, const Color(0xFFE8B24A)),
                          (redeemed, const Color(0xFF82B99D)),
                        ])
                          if (amount > 0)
                            Expanded(
                                flex: amount, child: ColoredBox(color: color)),
                      ]),
                )),
          IntrinsicHeight(
              child: Row(
                  spacing: 5,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                for (final (value, label) in [
                  (claimed, 'To redeem'),
                  (redeemed, 'Redeemed'),
                  (row['cancelled'] ?? 0, 'Cancelled')
                ])
                  Expanded(
                      child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 3, vertical: 8),
                          decoration: BoxDecoration(
                              color:
                                  colors.primaryContainer.withValues(alpha: .6),
                              borderRadius: BorderRadius.circular(9)),
                          child: Column(children: [
                            Text('$value',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700, fontSize: 17)),
                            Text(label,
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 11)),
                          ]))),
              ])),
        ]);
  }
}
