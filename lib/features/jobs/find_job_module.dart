import '../../shared/widgets/module_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/matching_repository.dart';
import '../../repositories/talent_repository.dart';
import '../../services/journey_tracker.dart';
import '../../theme.dart';
import 'application_tracker_screen.dart';
import 'job_alerts_screen.dart';
import 'job_types_screen.dart';
import 'seeker_profile_wizard.dart';

/// Root screen for Find a Job.
class FindJobModule extends ConsumerStatefulWidget {
  /// Optional initial tab: 0 Jobs, 1 Applications, 2 Profile.
  final int initialIndex;
  final String? focusApplicationId;
  final String? focusRequestId;
  final bool showInvitations;
  final String? focusInvitationJobId;

  const FindJobModule({
    super.key,
    this.initialIndex = 0,
    this.focusApplicationId,
    this.focusRequestId,
    this.showInvitations = false,
    this.focusInvitationJobId,
  });

  static Future<void> openInvitations(BuildContext context,
      {String? jobId}) async {
    final target = jobId?.trim();
    final focus = target == null || target.isEmpty ? null : target;
    final module = context.findAncestorStateOfType<_FindJobModuleState>();
    if (module != null) {
      module._showApplication(null,
          showInvitations: true, invitationJobId: focus);
      return;
    }
    await Navigator.push<void>(
        context,
        ModuleRoute.findJob(
          builder: (_) => FindJobModule(
              initialIndex: 1,
              showInvitations: true,
              focusInvitationJobId: focus),
        ));
  }

  /// Capture before opening a detail route. The snackbar can outlive that route.
  static ValueChanged<String?> applicationOpener(BuildContext context) {
    final module = context.findAncestorStateOfType<_FindJobModuleState>();
    final navigator = Navigator.of(context);
    return (id) {
      if (!navigator.mounted) return;
      if (module != null && module.mounted) {
        module._showApplication(id);
      } else {
        navigator.push<void>(ModuleRoute.findJob(
          builder: (_) =>
              FindJobModule(initialIndex: 1, focusApplicationId: id),
        ));
      }
    };
  }

  @override
  ConsumerState<FindJobModule> createState() => _FindJobModuleState();
}

class _FindJobModuleState extends ConsumerState<FindJobModule> {
  late int _currentIndex;
  String? _focusApplicationId;
  String? _focusRequestId;
  late bool _showInvitations;
  String? _focusInvitationJobId;
  bool _gateChecked = false;
  int _jobsReload = 0;
  int _applicationVisit = 0;

  void _showApplication(String? id,
      {bool showInvitations = false, String? invitationJobId}) {
    setState(() {
      _currentIndex = 1;
      _focusRequestId = null;
      _focusApplicationId = id;
      _showInvitations = showInvitations;
      _focusInvitationJobId = invitationJobId;
      // A repeat tap must also clear filters and reload the latest status.
      _applicationVisit++;
    });
  }

  @override
  void initState() {
    super.initState();
    ref.read(journeyTrackerProvider).track('find_job', 'entered');
    _currentIndex = widget.initialIndex.clamp(0, 2);
    _focusApplicationId = widget.focusApplicationId;
    _showInvitations = widget.showInvitations;
    _focusInvitationJobId = widget.focusInvitationJobId;
    _focusRequestId = widget.focusRequestId;
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeOpenSeekerGate());
  }

  /// Opens the job profile wizard when the seeker profile is missing or incomplete.
  Future<void> _maybeOpenSeekerGate() async {
    if (_gateChecked ||
        !mounted ||
        _currentIndex == 1 ||
        _focusRequestId != null) {
      return;
    }
    _gateChecked = true;
    try {
      final profiles =
          await ref.read(matchingRepositoryProvider).listPreferences();
      if (!mounted) return;
      final profile = await ref.read(talentRepositoryProvider).getProfile();
      if (!mounted ||
          _currentIndex == 1 ||
          ModalRoute.of(context)?.isCurrent == false ||
          (profiles.isNotEmpty && !jobProfileNeedsWizard(profile))) {
        return;
      }
      await _openWizard(
        existing: profiles.isEmpty
            ? null
            : {
                ...profiles.first,
                'availableOn': profile['availableOn'],
              },
      );
    } catch (_) {
      // Soft-fail — user can still open the tabs.
    }
  }

  Future<void> _openWizard({Map<String, dynamic>? existing}) async {
    var profile = existing;
    while (mounted) {
      final result = await Navigator.push<SeekerProfileResult>(
        context,
        ModuleRoute.findJob(
            builder: (_) => SeekerProfileWizard(existing: profile)),
      );
      if (!mounted || result == null) return;
      setState(() {
        _jobsReload++;
        _currentIndex = 2;
      });
      if (result != SeekerProfileResult.createAnother) return;
      profile = null;
    }
  }

  void _goToTab(int i) {
    if (!mounted) return;
    setState(() {
      if (_currentIndex == 1 && i != 1) {
        _focusApplicationId = null;
        _focusInvitationJobId = null;
        _showInvitations = false;
      }
      if (i != 0) _focusRequestId = null;
      _currentIndex = i.clamp(0, 2);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = context.gxSuccessInk;

    final screens = [
      JobAlertsScreen(
        focusRequestId: _focusRequestId,
        reloadToken: _jobsReload,
        onCreateProfile: () => _openWizard(),
        onEditProfile: () => _goToTab(2),
      ),
      ApplicationTrackerScreen(
        key: ValueKey(_applicationVisit),
        focusApplicationId: _focusApplicationId,
        showInvitations: _showInvitations,
        focusInvitationJobId: _focusInvitationJobId,
        onGoToProfiles: () => _goToTab(2),
      ),
      JobTypesScreen(
        onCreatedHint: () => _goToTab(0),
      ),
    ];

    return Scaffold(
      backgroundColor: context.gx.bg,
      body: screens[_currentIndex],
      bottomNavigationBar: Semantics(
        label: 'Find a Job navigation',
        child: NavigationBar(
          selectedIndex: _currentIndex,
          onDestinationSelected: _goToTab,
          backgroundColor: cs.surface,
          surfaceTintColor: Colors.transparent,
          indicatorColor: context.gxSuccessSurface,
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final selected = states.contains(WidgetState.selected);
            return TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? accent : cs.onSurface,
            );
          }),
          destinations: [
            NavigationDestination(
              icon: const Icon(Icons.work_outline),
              selectedIcon: Icon(Icons.work, color: accent),
              label: 'Jobs',
            ),
            NavigationDestination(
              icon: const Icon(Icons.assignment_outlined),
              selectedIcon: Icon(Icons.assignment, color: accent),
              label: 'Applications',
            ),
            NavigationDestination(
              icon: const Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person, color: accent),
              label: 'Profile',
            ),
          ],
        ),
      ),
    );
  }
}
