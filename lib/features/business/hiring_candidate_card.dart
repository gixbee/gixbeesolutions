part of 'hiring_requests_screen.dart';

/// Only the job profile shared for this interest may be displayed. Reuse the
/// seeker's formatters on the flattened, employer-safe detail response.
class _SharedCandidate {
  _SharedCandidate(this.data);
  final Map<String, dynamic> data;

  late final profile = JobProfileInfo({
    ...data,
    'positionLabel': data['position'],
    'drivingPreferencesEnabled': data['drivingPreferences'] != null,
    'seekerDetails': {...data, 'locations': data['preferredLocations']},
  }, HiringCatalog.fallback, ready: true);

  String text(String key) => data[key]?.toString().trim() ?? '';
  String get name => text('name').isEmpty ? 'Candidate' : text('name');
  String get schedule => profile.schedules
      .map((code) => JobProfileInfo.scheduleNames[code]!)
      .join(', ');

  String get availability {
    final date = DateTime.tryParse(text('availableOn'));
    return date == null
        ? profile.joining
        : DateFormat('d MMM yyyy').format(date);
  }

  String get phone => data['phoneLocked'] != true &&
          data['canChat'] != false &&
          hiringContactUnlocked(response: text('response'), progress: data)
      ? text('phone')
      : '';

  Widget avatar() => GxProfileAvatar(
        key: ValueKey('avatar-${text('interestId')}'),
        name: name,
        imageUrl: text('photoUrl'),
        size: 48,
        colors: businessActionGradient,
      );
}

class _HiringCandidateCard extends StatelessWidget {
  const _HiringCandidateCard({
    required this.candidate,
    required this.status,
    required this.completed,
    required this.busy,
    required this.onDecision,
    required this.onChat,
    required this.onRequestContact,
    required this.onViewProfile,
  });

  final Map<String, dynamic> candidate;
  final String status;
  final bool completed;
  final bool busy;
  final ValueChanged<String> onDecision;
  final VoidCallback onChat;
  final VoidCallback onRequestContact;
  final VoidCallback onViewProfile;

  @override
  Widget build(BuildContext context) {
    final person = _SharedCandidate(candidate);
    final profile = person.profile;
    final green = businessAccent(context);
    final rejected = status == 'REJECTED';
    final shortlisted = status == 'SHORTLISTED';
    final canDecide = status == 'NEW' || shortlisted;
    final requested = candidate['contactRequested'] == true;
    final canAsk =
        (candidate['canRequestContact'] ?? candidate['canChat']) == true;
    final showContact = !rejected &&
        !(completed && status == 'SELECTED') &&
        candidate['contactShared'] != true &&
        (requested || canAsk);
    // A read-only conversation can outlive permission to send or request contact.
    final showChat = person.text('jobChatId').isNotEmpty &&
        (!rejected || !completed && candidate['canChat'] == true);
    final started = candidate['chatStarted'] == true;
    final chat = _badge(
      started ? 'Chat Started' : 'No Chat Yet',
      Icons.sms_outlined,
      started ? green : context.gxMutedInk,
    );
    final statusBadge = switch (status) {
      'SHORTLISTED' =>
        _badge('Shortlisted', Icons.star_rounded, context.gxWarningInk),
      'SELECTED' => _badge('Selected', Icons.check_circle_rounded, green),
      'REJECTED' => _badge('Rejected', Icons.cancel_rounded,
          Theme.of(context).colorScheme.error),
      _ => null,
    };
    final facts = [
      profile.pay,
      profile.experience,
      person.availability,
    ].where((s) => s.isNotEmpty).join('  ·  ');
    final schedule = person.schedule;
    final location = profile.locations.join(' / ');
    final phone = person.phone;
    final red = Theme.of(context).colorScheme.error;
    return Material(
      color: context.gx.card,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: context.gx.border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            person.avatar(),
            const SizedBox(width: 10),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(person.name,
                          style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: context.gx.ink)),
                      statusBadge ?? chat,
                    ],
                  ),
                  if (facts.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(facts,
                        style: TextStyle(
                            fontSize: 13,
                            color: context.gx.ink,
                            fontWeight: FontWeight.w600)),
                  ],
                  if (location.isNotEmpty)
                    _line(context, Icons.location_on_outlined, location),
                  if (schedule.isNotEmpty || statusBadge != null)
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (schedule.isNotEmpty)
                          _line(context, Icons.schedule_rounded, schedule),
                        if (statusBadge != null) chat,
                      ],
                    ),
                  if (phone.isNotEmpty)
                    _line(context, Icons.phone_outlined, phone),
                ])),
          ]),
          if (profile.skills.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: context.gxSuccessSurface,
                borderRadius: BorderRadius.circular(10),
              ),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.assignment_outlined,
                    color: green, size: 18, semanticLabel: 'Skills'),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(profile.skills.join(', '),
                        style: TextStyle(fontSize: 13, color: context.gx.ink))),
              ]),
            ),
          const SizedBox(height: 8),
          if (busy) const LinearProgressIndicator(),
          if (canDecide)
            _buttons([
              _action('Reject', Icons.cancel_outlined, red,
                  () => onDecision('REJECTED')),
              _action(
                shortlisted ? 'Select' : 'Shortlist',
                shortlisted
                    ? Icons.check_rounded
                    : Icons.bookmark_border_rounded,
                green,
                () => onDecision(shortlisted ? 'SELECTED' : 'SHORTLISTED'),
                filled: true,
              ),
            ]),
          _buttons([
            if (showChat)
              _action('Open Chat', Icons.chat_bubble_outline_rounded, green,
                  onChat),
            if (showContact)
              _action(
                requested ? 'Contact requested' : 'Request Contact',
                requested
                    ? Icons.hourglass_top_rounded
                    : Icons.contact_phone_outlined,
                context.gxInfoInk,
                requested ? null : onRequestContact,
              ),
            _action('View Profile', Icons.badge_outlined, green, onViewProfile),
          ]),
        ]),
      ),
    );
  }

  Widget _badge(String label, IconData icon, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: color, size: 15),
          const SizedBox(width: 4),
          Flexible(
              child: Text(label,
                  style: TextStyle(
                      color: color,
                      fontSize: 12,
                      fontWeight: FontWeight.w700))),
        ]),
      );

  Widget _line(BuildContext context, IconData icon, String value) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 16, color: businessAccent(context)),
              const SizedBox(width: 4),
              Flexible(
                  child: Text(value,
                      style: TextStyle(fontSize: 13, color: context.gx.ink))),
            ]),
      );

  Widget _action(String label, IconData icon, Color color, VoidCallback? tap,
      {bool filled = false}) {
    final ink = filled ? Colors.white : color;
    return OutlinedButton(
      onPressed: busy ? null : tap,
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        backgroundColor: filled ? businessActionGreen : null,
        disabledBackgroundColor: color.withValues(alpha: .07),
        side: BorderSide(color: filled ? businessActionGreen : color),
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, size: 16),
        const SizedBox(width: 4),
        Flexible(
            child: Text(label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w700))),
      ]),
    );
  }

  Widget _buttons(List<Widget> actions) => LayoutBuilder(
        builder: (context, box) {
          final width =
              box.maxWidth / MediaQuery.textScalerOf(context).scale(1);
          final hasChatAndContact = actions.length == 3;
          if (!hasChatAndContact && width < 236) {
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: actions);
          }
          final wrapProfile = hasChatAndContact && width < 330;
          final row = Row(
            spacing: 6,
            crossAxisAlignment: hasChatAndContact
                ? CrossAxisAlignment.stretch
                : CrossAxisAlignment.center,
            children: [
              for (final action in wrapProfile ? actions.take(2) : actions)
                Expanded(child: action),
            ],
          );
          if (!hasChatAndContact) return row;

          // Let the taller label set the height for both buttons.
          final alignedRow = IntrinsicHeight(child: row);
          return wrapProfile
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [alignedRow, actions.last])
              : alignedRow;
        },
      );
}

Future<void> _showHiringCandidateProfile(
  BuildContext context,
  Map<String, dynamic> candidate, {
  required void Function(String id, String filename) onSaveResume,
  required VoidCallback onProgress,
}) async {
  final person = _SharedCandidate(candidate);
  final profile = person.profile;
  final phone = person.phone;
  final resume = person.text('resumeName');
  final id = person.text('interestId');
  final languages = candidate['languages'];
  final stage = person.text('pipelineStage');
  final canManage = stage != 'WITHDRAWN' &&
      const {'SHORTLISTED', 'HIRED'}.contains(person.text('decision'));
  final responseTime = _localTime(candidate['respondedAt']);
  final rows = <String, String>{
    'Job profile': profile.customName,
    'Position': profile.role,
    'Sector': profile.sector,
    'About': person.text('bio'),
    'Employment type': profile.employment,
    'Experience': profile.experience,
    'Qualification': profile.qualification,
    'Course status':
        qualificationCourseStatuses[candidate['qualificationCourseStatus']] ??
            '',
    'Marks': profile.marks,
    'Specializations': profile.specializations.join(', '),
    'Skills': profile.skills.join(', '),
    if (languages is List)
      'Languages': languages.whereType<String>().join(', '),
    'Driving preferences': profile.driving,
    'Preferred locations': profile.locations.join(' / '),
    'Work arrangement': workModeListLabel(profile.modes),
    'Work schedule': person.schedule,
    'Expected pay': profile.pay,
    if (candidate['salaryNegotiable'] is bool)
      'Salary negotiable': candidate['salaryNegotiable'] == true ? 'Yes' : 'No',
    if (candidate['acceptUnpaidInternships'] is bool &&
        person.text('employmentType') == 'INTERN')
      'Accepts unpaid internships':
          candidate['acceptUnpaidInternships'] == true ? 'Yes' : 'No',
    'Available to join': person.availability,
    if (responseTime != null)
      'Interested on': DateFormat('d MMM y, h:mm a').format(responseTime),
    'Contact': phone.isNotEmpty ? phone : 'Phone number hidden',
  };
  final progress = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: context.gx.card,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (context) => AccessGuard(
      scope: 'hire_service',
      child: FractionallySizedBox(
        heightFactor: .88,
        child: SafeArea(
          top: false,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 8, 10),
              child: Row(children: [
                person.avatar(),
                const SizedBox(width: 12),
                Expanded(
                    child: Text(person.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 20,
                            color: context.gx.ink,
                            fontWeight: FontWeight.w800))),
                const CloseButton(),
              ]),
            ),
            const Divider(height: 1),
            Expanded(
                child: ListView(padding: const EdgeInsets.all(18), children: [
              for (final row in rows.entries)
                if (row.value.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(row.key,
                              style: TextStyle(
                                  fontSize: 13,
                                  color: businessAccent(context),
                                  fontWeight: FontWeight.w700)),
                          const SizedBox(height: 3),
                          SelectableText(row.value,
                              style: TextStyle(
                                  fontSize: 15, color: context.gx.ink)),
                        ]),
                  ),
              if (id.isNotEmpty && resume.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => onSaveResume(id, resume),
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Download résumé'),
                ),
              if (id.isNotEmpty && canManage)
                OutlinedButton.icon(
                  onPressed: () => Navigator.pop(context, true),
                  icon: const Icon(Icons.event_available_outlined),
                  label: const Text('Interview, offer & joining'),
                ),
            ])),
          ]),
        ),
      ),
    ),
  );
  if (progress == true && context.mounted) onProgress();
}
