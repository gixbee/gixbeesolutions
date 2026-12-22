import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../theme.dart';
import 'business_operators_screen.dart';
import 'business_thumbnail.dart';
import 'operator_destinations.dart';

typedef OperatorGrant = Map<String, dynamic>;

enum BusinessTab { all, owned, operator }

/// Keep the owner and operator feeds separate. A business can delegate
/// multiple halls or both an individual hall and a service calendar.
class BusinessActivity {
  BusinessActivity(List<Business> businesses, List<OperatorGrant> access) {
    final owners = {for (final b in businesses) b.id: b};
    final invites = <String, OperatorGrant>{};
    final grants = <String, List<OperatorGrant>>{};
    for (final row in access) {
      final id = row['businessId'];
      if (id is! String || id.isEmpty || owners.containsKey(id)) continue;
      switch (row['status']) {
        case 'INVITED':
          invites[id] = row;
        case 'ACTIVE':
          (grants[id] ??= []).add(row);
      }
    }
    owned = owners.values.toList();
    pending = invites.values.toList();
    active = grants.values.toList();
  }

  late final List<Business> owned;
  late final List<OperatorGrant> pending;
  late final List<List<OperatorGrant>> active;

  bool get isEmpty => owned.isEmpty && pending.isEmpty && active.isEmpty;

  List<BusinessTab> get tabs => [
        BusinessTab.all,
        if (owned.isNotEmpty) BusinessTab.owned,
        if (pending.isNotEmpty || active.isNotEmpty) BusinessTab.operator,
      ];
}

class BusinessTabs extends StatelessWidget {
  const BusinessTabs(
      {super.key,
      required this.activity,
      required this.selected,
      required this.onSelect});
  final BusinessActivity activity;
  final BusinessTab selected;
  final ValueChanged<BusinessTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final tabs = activity.tabs;
    final green = businessAccent(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        elevation: 3,
        shadowColor: green.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(16),
        color: context.gx.card,
        child: LayoutBuilder(builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
          final icons =
              constraints.maxWidth >= (tabs.length == 3 ? 325 : 245) * scale;
          final stacked =
              constraints.maxWidth < (tabs.length == 3 ? 255 : 195) * scale;
          Widget item(BusinessTab tab) {
            final (title, icon) = switch (tab) {
              BusinessTab.all => ('All', null),
              BusinessTab.owned => ('My Business', Icons.storefront_outlined),
              BusinessTab.operator => ('Operator', Icons.groups_outlined),
            };
            final current = selected == tab;
            return Semantics(
              selected: current,
              button: true,
              child: Material(
                color: current ? businessActionGreen : Colors.transparent,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  key: ValueKey('business-tab-${tab.name}'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => onSelect(tab),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 4,
                      children: [
                        if (icon != null && icons)
                          Icon(icon,
                              size: 20, color: current ? Colors.white : green),
                        Flexible(
                            child: Text(title,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                    color: current
                                        ? Colors.white
                                        : context.gx.ink))),
                        if (tab == BusinessTab.operator &&
                            activity.pending.isNotEmpty)
                          _PendingBadge(count: activity.pending.length),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }

          if (stacked) return Column(children: tabs.map(item).toList());
          return IntrinsicHeight(
              child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final tab in tabs)
                Expanded(
                  flex: tab == BusinessTab.all ? 5 : 10,
                  child: item(tab),
                ),
            ],
          ));
        }),
      ),
    );
  }
}

class _PendingBadge extends StatelessWidget {
  const _PendingBadge({required this.count, this.showLabel = false});
  final int count;
  final bool showLabel;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
            color: const Color(0xFFFFDD67),
            borderRadius: BorderRadius.circular(18)),
        padding:
            EdgeInsets.symmetric(horizontal: showLabel ? 9 : 6, vertical: 3),
        child: Text(
            showLabel
                ? '$count Pending'
                : count > 99
                    ? '99+'
                    : '$count',
            semanticsLabel: '$count pending invitations',
            style: const TextStyle(
                color: Color(0xff412900),
                fontSize: 12,
                fontWeight: FontWeight.w800)),
      );
}

class ActivityHeading extends StatelessWidget {
  const ActivityHeading(
      {super.key,
      required this.title,
      required this.icon,
      this.trailing,
      this.pending = false});
  final String title;
  final IconData icon;
  final Widget? trailing;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final green = businessAccent(context);
    final color = pending
        ? Color.alphaBlend(const Color(0x36FFBF00), context.gx.card)
        : context.gx.card2;
    return Container(
      constraints: const BoxConstraints(minHeight: 42),
      padding: EdgeInsets.fromLTRB(12, 0, trailing == null ? 12 : 6, 0),
      margin: EdgeInsets.only(bottom: pending ? 0 : 4),
      decoration:
          BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
      child: Row(spacing: 8, children: [
        Icon(icon, size: 23, color: pending ? context.gx.ink : green),
        Expanded(
            child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Semantics(
              header: true,
              child: Text(title,
                  style: TextStyle(
                      fontSize: 16,
                      height: 1.15,
                      color: pending ? context.gx.ink : green,
                      fontWeight: FontWeight.w900))),
        )),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

class OperatorRequests extends StatelessWidget {
  const OperatorRequests(
      {super.key,
      required this.invitations,
      required this.responding,
      required this.onRespond});
  final List<OperatorGrant> invitations;
  final Set<String> responding;
  final void Function(String, bool) onRespond;

  @override
  Widget build(BuildContext context) {
    final surface = context.gx.card;
    const gold = Color(0xffEDB82B);
    return SliverPadding(
      padding: const EdgeInsets.only(bottom: 12),
      sliver: DecoratedSliver(
        decoration: BoxDecoration(
          color: Color.alphaBlend(gold.withValues(alpha: 0.08), surface),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: gold.withValues(alpha: 0.65)),
        ),
        sliver: SliverList.builder(
          itemCount: invitations.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return ActivityHeading(
                title: 'Operator Requests',
                icon: Icons.mail_outline_rounded,
                pending: true,
                trailing:
                    _PendingBadge(count: invitations.length, showLabel: true),
              );
            }
            final row = invitations[i - 1];
            final id = row['businessId'] as String;
            final busy = responding.contains(id);
            final supported = supportsOperatorInvitation(row);
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (i > 1) const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 12,
                          children: [
                            const BusinessThumbnail(size: 52),
                            Expanded(
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    spacing: 2,
                                    children: [
                                  Text(row['businessName'] as String,
                                      style: _nameStyle),
                                  Text(
                                      'Role: ${operatorRoleLabel(row['role'] as String?)}'),
                                  Text(
                                      supported
                                          ? 'You have received an invitation to manage this business.'
                                          : 'Ask the owner to update your staff role.',
                                      style: const TextStyle(fontSize: 13)),
                                ])),
                          ]),
                    ),
                    _Actions(
                      first: !supported
                          ? null
                          : FilledButton.icon(
                              onPressed:
                                  busy ? null : () => onRespond(id, true),
                              icon: const Icon(Icons.check_rounded),
                              label: const Text('Accept'),
                            ),
                      second: OutlinedButton.icon(
                        onPressed: busy ? null : () => onRespond(id, false),
                        style: _outline(context, danger: true),
                        icon: const Icon(Icons.close_rounded),
                        label: const Text('Decline'),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ]),
            );
          },
        ),
      ),
    );
  }
}

const _nameStyle =
    TextStyle(fontWeight: FontWeight.w900, fontSize: 16, height: 1.2);

ButtonStyle _outline(BuildContext context, {bool danger = false}) {
  final color =
      danger ? Theme.of(context).colorScheme.error : businessAccent(context);
  return OutlinedButton.styleFrom(
    foregroundColor: color,
    side: BorderSide(color: color.withValues(alpha: danger ? 0.9 : 0.6)),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
    textStyle: Theme.of(context)
        .textTheme
        .labelLarge
        ?.copyWith(fontWeight: FontWeight.w800, fontSize: 14),
  );
}

class _Actions extends StatelessWidget {
  const _Actions({required this.first, required this.second});
  final Widget? first;
  final Widget second;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final actions = [if (first != null) first!, second];
        if (constraints.maxWidth <
            MediaQuery.textScalerOf(context).scale(232)) {
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: actions);
        }
        return Row(
            spacing: 10,
            children: [for (final action in actions) Expanded(child: action)]);
      });
}

class OperatorBusinessCard extends ConsumerWidget {
  const OperatorBusinessCard({super.key, required this.grants});
  final List<OperatorGrant> grants;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = grants.first;
    final location = (access['location'] as String?)?.trim() ?? '';
    final green = businessAccent(context);
    final calendar = operatorDestination(grants, bookings: false);
    final bookings = operatorDestination(grants, bookings: true);

    Future<void> open(Widget page) async {
      await Navigator.push<void>(
          context, MaterialPageRoute(builder: (_) => page));
      if (context.mounted) ref.invalidate(myOperatorAccessProvider);
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: context.gx.card,
      elevation: 2,
      shadowColor: green.withValues(alpha: 0.22),
      child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Row(spacing: 12, children: [
                BusinessThumbnail(
                    coverImageUrl: access['coverImageUrl'] as String?),
                Expanded(
                    child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 5,
                  children: [
                    Text(access['businessName'] as String, style: _nameStyle),
                    Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                vertical: 3, horizontal: 10),
                            decoration: BoxDecoration(
                                color: context.gx.card2,
                                borderRadius: BorderRadius.circular(20)),
                            child: Text('Operator',
                                style: TextStyle(
                                    color: green,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800)),
                          ),
                          if (location.isNotEmpty)
                            Tooltip(
                                message: location,
                                child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: 3,
                                    children: [
                                      const Icon(Icons.location_on_outlined,
                                          size: 16),
                                      Flexible(
                                          child: Text(location,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall)),
                                    ])),
                        ]),
                  ],
                )),
              ]),
              if (calendar != null && bookings != null)
                _Actions(
                  first: OutlinedButton.icon(
                      onPressed: () => open(calendar),
                      icon: const Icon(Icons.calendar_month_outlined, size: 19),
                      style: _outline(context),
                      label: const Text('Calendar')),
                  second: OutlinedButton.icon(
                      onPressed: () => open(bookings),
                      icon:
                          const Icon(Icons.event_available_outlined, size: 19),
                      style: _outline(context),
                      label: const Text('Bookings')),
                )
              else
                Text(access['verified'] == true
                    ? 'Open Operator access in the top bar for your assigned tools.'
                    : 'Staff access starts once the business is verified.'),
            ],
          )),
    );
  }
}

class AddMoreBusinesses extends StatelessWidget {
  const AddMoreBusinesses({super.key});

  @override
  Widget build(BuildContext context) {
    final green = businessAccent(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 34),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Stack(alignment: Alignment.center, children: [
          Container(
            width: 152,
            height: 100,
            decoration: BoxDecoration(
                color: context.gx.card2,
                borderRadius:
                    const BorderRadius.all(Radius.elliptical(78, 55))),
            child: Icon(Icons.storefront_outlined, size: 90, color: green),
          ),
          const Positioned(
              right: 21,
              top: 6,
              child: CircleAvatar(
                  radius: 16,
                  backgroundColor: businessActionGreen,
                  child:
                      Icon(Icons.add_rounded, color: Colors.white, size: 26))),
        ]),
        const SizedBox(height: 8),
        Text('Add more businesses',
            textAlign: TextAlign.center,
            style: TextStyle(
                color: green, fontWeight: FontWeight.w900, fontSize: 21)),
        const SizedBox(height: 6),
        const Text(
            'Register another business and manage all your bookings in one place.',
            textAlign: TextAlign.center),
      ]),
    );
  }
}
