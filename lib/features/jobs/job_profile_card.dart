import 'package:flutter/material.dart';

import '../../repositories/events_repository.dart' show eventDate;
import '../../theme.dart';
import '../business/hiring_sector_grid.dart' show hiringSectorIcon;
import 'job_profile_info.dart';

AppBar jobProfileBar(BuildContext context, {List<Widget>? actions}) => AppBar(
      backgroundColor: context.gx.card,
      surfaceTintColor: Colors.transparent,
      centerTitle: true,
      toolbarHeight: 48,
      title: Text('Gixbee',
          style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w900,
              letterSpacing: -1,
              color: context.gxSuccessInk)),
      actions: actions,
    );

class JobProfileCard extends StatelessWidget {
  const JobProfileCard({
    super.key,
    required this.info,
    required this.deleteInDays,
    required this.onChanged,
    required this.onView,
    required this.onEdit,
    required this.onDelete,
  });

  final JobProfileInfo info;
  final int deleteInDays;
  final ValueChanged<bool>? onChanged;
  final VoidCallback? onView;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    return ProfilePanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(onTap: onView, child: JobProfileSummary(info)),
        if (info.isPaid || info.isPro)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
                info.expired
                    ? 'Matching paused. Renew your ${info.isPro ? 'Pro plan' : 'paid profile'} to resume.'
                    : info.expiry == null
                        ? 'Paid profile'
                        : '${info.isPro ? 'Pro access' : 'Paid profile'} until ${eventDate(info.expiry)}',
                style: TextStyle(
                    fontSize: 12,
                    color: info.expired
                        ? context.gxWarningInk
                        : context.gxMutedInk)),
          ),
        Divider(height: 1, color: context.gx.border),
        ListTileTheme(
          minLeadingWidth: 25,
          horizontalTitleGap: 8,
          child: SwitchListTile(
            key: ValueKey('job-profile-switch-${info.profile['id']}'),
            dense: true,
            visualDensity: const VisualDensity(vertical: -2),
            contentPadding: EdgeInsets.zero,
            secondary: DecoratedBox(
              decoration: BoxDecoration(
                  color: context.gxSuccessSurface,
                  borderRadius: BorderRadius.circular(10)),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child:
                    Icon(Icons.notifications_outlined, size: 21, color: green),
              ),
            ),
            title: Text('Available for Work',
                semanticsLabel: 'Available for Work, ${info.role}',
                style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    height: 1.2,
                    color: green)),
            subtitle: Text(
                !info.ready
                    ? 'Finish matching details'
                    : info.expired
                        ? 'Renew to receive matching jobs'
                        : 'Receive matching job notifications for this profile',
                style: TextStyle(
                    fontSize: 11.5, height: 1.2, color: context.gxMutedInk)),
            value: info.active,
            activeThumbColor: context.gx.onAccent,
            activeTrackColor: GixbeeTheme.greenAction,
            onChanged: info.expired ? null : onChanged,
          ),
        ),
        ProfileActions(
          showView: true,
          onView: onView,
          onEdit: onEdit,
          onDelete: onDelete,
          deleteInDays: deleteInDays,
        ),
      ]),
    );
  }
}

class ProfilePanel extends StatelessWidget {
  const ProfilePanel(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.fromLTRB(12, 10, 12, 10)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        color: context.gx.card,
        surfaceTintColor: Colors.transparent,
        elevation: 3,
        shadowColor: context.gx.ink.withValues(alpha: .2),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: context.gx.border),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(padding: padding, child: child),
      );
}

class ProfileChip extends StatelessWidget {
  const ProfileChip(this.text, {super.key, this.icon, this.selected = true});
  final String text;
  final IconData? icon;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final ink = selected ? context.gxSuccessInk : context.gxMutedInk;
    return Container(
      decoration: BoxDecoration(
        color: selected ? context.gxSuccessSurface : context.gx.card,
        border: selected ? null : Border.all(color: context.gx.border),
        borderRadius: BorderRadius.circular(10),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, color: ink, size: 15),
          const SizedBox(width: 4),
        ],
        Flexible(
            child: Text(text,
                style: TextStyle(
                    fontSize: 12,
                    height: 1.2,
                    color: ink,
                    fontWeight: FontWeight.w600))),
      ]),
    );
  }
}

/// Shared header keeps the card and the read-only overview consistent.
class JobProfileSummary extends StatelessWidget {
  const JobProfileSummary(this.info, {super.key});
  final JobProfileInfo info;

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    final gx = context.gx;
    final statusInk = info.active ? green : context.gxMutedInk;
    final title = Text(info.role.isEmpty ? info.customName : info.role,
        style: TextStyle(
            color: gx.ink,
            fontWeight: FontWeight.w900,
            fontSize: 17,
            height: 1.2,
            letterSpacing: -.25));
    final status = Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: info.active ? context.gxSuccessSurface : gx.card2,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(info.active ? Icons.check : Icons.pause_circle_outline,
            color: statusInk, size: 14),
        const SizedBox(width: 3),
        Text(info.status,
            style: TextStyle(
                color: statusInk,
                fontSize: 11.5,
                height: 1.2,
                fontWeight: FontWeight.bold)),
      ]),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
              color: context.gxSuccessSurface,
              borderRadius: BorderRadius.circular(12)),
          child: Icon(
              hiringSectorIcon({
                'id': info.profile['sectorId'],
                'icon': info.profile['sectorIcon']
              }),
              color: green,
              size: 29),
        ),
        const SizedBox(width: 9),
        Expanded(
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
                builder: (_, box) => box.maxWidth <
                        MediaQuery.textScalerOf(context).scale(195)
                    ? Wrap(spacing: 8, runSpacing: 4, children: [title, status])
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                            Expanded(child: title),
                            const SizedBox(width: 6),
                            status
                          ])),
            if (info.role.isNotEmpty && info.customName.isNotEmpty)
              Text(info.customName,
                  style: TextStyle(color: context.gxMutedInk, fontSize: 12)),
            if (info.sector.isNotEmpty) ...[
              const SizedBox(height: 3),
              ProfileChip('Sector: ${info.sector}',
                  icon: Icons.layers_outlined),
            ],
            if (info.locations.isNotEmpty || info.modes.contains('REMOTE')) ...[
              const SizedBox(height: 3),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.location_on_outlined, size: 15, color: gx.ink),
                const SizedBox(width: 4),
                Expanded(
                    child: Text(
                        info.locations.isEmpty
                            ? 'Remote'
                            : info.locations.join(' · '),
                        style: TextStyle(
                            fontSize: 12,
                            height: 1.25,
                            color: context.gxMutedInk))),
              ]),
            ],
          ],
        )),
      ]),
      if (info.employment.isNotEmpty ||
          info.pay.isNotEmpty ||
          info.schedules.isNotEmpty) ...[
        Divider(height: 14, color: gx.border),
        _metrics(context),
        const SizedBox(height: 7),
      ],
    ]);
  }

  Widget _metrics(BuildContext context) {
    final schedules = [
      for (final code in info.schedules)
        ProfileChip(JobProfileInfo.scheduleNames[code]!,
            icon: switch (code) {
              'NIGHT' => Icons.dark_mode_outlined,
              'DAY' => Icons.light_mode_outlined,
              _ => Icons.schedule,
            }),
    ];
    Widget metric(IconData icon, String label) =>
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: context.gx.ink, size: 18),
          const SizedBox(width: 5),
          Flexible(
              child: Text(label,
                  style: TextStyle(
                      color: context.gx.ink,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                      height: 1.2))),
        ]);
    return LayoutBuilder(builder: (_, box) {
      final width = box.maxWidth / MediaQuery.textScalerOf(context).scale(1);
      final inline = schedules.length == 1 && width >= 308;
      final metrics = [
        if (info.employment.isNotEmpty)
          metric(Icons.work_outline, info.employment),
        if (info.pay.isNotEmpty) metric(Icons.toll_outlined, info.pay),
        if (inline) schedules.single,
      ];
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (width < 242)
          Wrap(runSpacing: 6, spacing: 10, children: metrics)
        else if (metrics.isNotEmpty)
          Row(children: [
            for (final (i, value) in metrics.indexed) ...[
              if (i > 0)
                Container(
                    width: 1,
                    height: 20,
                    color: context.gx.border,
                    margin: const EdgeInsets.symmetric(horizontal: 6)),
              Expanded(
                  flex: i == 0 && info.employment.isNotEmpty ? 9 : 11,
                  child: value),
            ],
          ]),
        if (!inline && schedules.isNotEmpty) ...[
          if (metrics.isNotEmpty) const SizedBox(height: 6),
          Wrap(spacing: 5, runSpacing: 5, children: schedules),
        ],
      ]);
    });
  }
}

class ProfileActions extends StatelessWidget {
  const ProfileActions(
      {super.key,
      required this.onEdit,
      required this.onDelete,
      required this.deleteInDays,
      this.showView = false,
      this.onView});
  final VoidCallback? onView;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final int deleteInDays;
  final bool showView;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (_, box) {
      final scaledWidth =
          box.maxWidth / MediaQuery.textScalerOf(context).scale(1);
      final stacked = showView && scaledWidth < 253;
      Widget button(String label, IconData icon, VoidCallback? action,
          {bool danger = false}) {
        final color =
            danger ? Theme.of(context).colorScheme.error : context.gxSuccessInk;
        return OutlinedButton.icon(
          onPressed: action,
          icon: Icon(icon, size: showView ? 17 : 20),
          label: Text(label, textAlign: TextAlign.center),
          style: OutlinedButton.styleFrom(
            minimumSize: Size(0, showView ? 36 : 46),
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
            textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w800, fontSize: showView ? 12.5 : 16),
            backgroundColor:
                danger ? color.withValues(alpha: .045) : context.gx.card,
            foregroundColor: color,
            side: BorderSide(color: color.withValues(alpha: .74)),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );
      }

      final view = button('View Details', Icons.visibility_outlined, onView);
      final editDelete = [
        Expanded(child: button('Edit', Icons.edit_outlined, onEdit)),
        const SizedBox(width: 7),
        Expanded(
            child: Tooltip(
          message: deleteInDays > 0
              ? 'Available in $deleteInDays days'
              : 'Delete profile',
          child: button('Delete', Icons.delete_outline, onDelete, danger: true),
        )),
      ];
      if (stacked) {
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              view,
              Row(children: editDelete),
            ]);
      }
      return Row(children: [
        if (showView) ...[
          Expanded(flex: 4, child: view),
          const SizedBox(width: 7),
        ],
        Expanded(flex: 6, child: Row(children: editDelete)),
      ]);
    });
  }
}
