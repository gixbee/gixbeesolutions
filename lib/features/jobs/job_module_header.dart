import '../../shared/widgets/module_route.dart';
import 'package:flutter/material.dart';

import '../../theme.dart';
import '../business/hiring_sector_grid.dart' show hiringSectorIcon;
import 'find_job_module.dart';
import 'hiring_offers_screen.dart';

/// Returns true when the caller should refresh after returning from Invites.
/// A tab change already loads its own data and must not trigger a second fetch.
Future<bool> openJobInvites(BuildContext context,
    {VoidCallback? onGoToProfiles}) async {
  final openApplication = FindJobModule.applicationOpener(context);
  final result =
      await Navigator.of(context).push<({bool profiles, String? id})>(
    ModuleRoute.findJob(
      builder: (routeContext) => Scaffold(
        appBar: AppBar(),
        body: HiringOffersScreen(
          onOpenApplication: (id) {
            // A success snackbar may outlive the invite route.
            if (routeContext.mounted &&
                ModalRoute.isCurrentOf(routeContext) == true) {
              Navigator.pop(routeContext, (profiles: false, id: id));
            } else {
              openApplication(id);
            }
          },
          onGoToProfiles: onGoToProfiles == null
              ? null
              : () => Navigator.pop(routeContext, (profiles: true, id: null)),
        ),
      ),
    ),
  );
  if (result == null) return true;
  if (context.mounted) {
    if (result.profiles) {
      onGoToProfiles?.call();
    } else {
      openApplication(result.id);
    }
  }
  return false;
}

/// Use the existing sector artwork even on profile chips with only a title.
IconData jobPositionIcon(String name, {String? sectorId}) {
  final label = name.toLowerCase();
  final id = switch (label) {
    _ when label.contains('electric') => 'electrical',
    _ when label.contains('paint') => 'painting',
    _ when label.contains('plumb') => 'plumbing',
    _ when label.contains('driver') => 'driving',
    _ when label.contains('clean') => 'cleaning',
    _ => sectorId ?? label,
  };
  return hiringSectorIcon({'id': id});
}

class JobModuleHeader extends StatelessWidget {
  const JobModuleHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.onGoToProfiles,
    this.onBell,
  });

  final String title;
  final String subtitle;
  final VoidCallback? onGoToProfiles;
  final VoidCallback? onBell;

  @override
  Widget build(BuildContext context) {
    final colors = context.gx;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 12),
      child: LayoutBuilder(builder: (context, constraints) {
        final compact = constraints.maxWidth < 320 ||
            MediaQuery.textScalerOf(context).scale(16) > 19;
        return Row(
          children: [
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                      text: 'G',
                      style: TextStyle(
                        color: context.gxSuccessInk,
                        fontSize: 28,
                      )),
                  if (!compact) const TextSpan(text: 'ixbee'),
                ],
              ),
              semanticsLabel: 'Gixbee',
              style: TextStyle(
                  color: colors.ink,
                  fontSize: 21,
                  letterSpacing: -1.1,
                  fontWeight: FontWeight.w900),
            ),
            Container(
              width: 1,
              height: 31,
              margin: const EdgeInsets.symmetric(horizontal: 10),
              color: colors.border,
            ),
            Expanded(
                child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                      color: colors.ink,
                      fontSize: 22,
                      height: 1.15,
                      letterSpacing: -.6,
                      fontWeight: FontWeight.w900,
                    )),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: TextStyle(
                      color: context.gxMutedInk,
                      height: 1.25,
                      fontSize: 13,
                    )),
              ],
            )),
            IconButton(
              tooltip: 'Job invitations',
              icon: Icon(Icons.notifications_none_rounded,
                  color: colors.ink, size: 28),
              onPressed: onBell ??
                  () => openJobInvites(context, onGoToProfiles: onGoToProfiles),
            ),
          ],
        );
      }),
    );
  }
}
