import 'package:flutter/material.dart';

import '../../theme.dart';
import '../business/hiring_location_pay.dart';
import 'job_profile_card.dart';
import 'job_profile_info.dart';
import 'job_profile_resume.dart';

class JobProfileDetailsScreen extends StatefulWidget {
  const JobProfileDetailsScreen({
    super.key,
    required this.info,
    required this.deleteInDays,
    required this.onEdit,
    required this.onDelete,
  });

  final JobProfileInfo info;
  final int deleteInDays;
  final Future<bool> Function() onEdit;
  final Future<bool> Function() onDelete;

  @override
  State<JobProfileDetailsScreen> createState() =>
      _JobProfileDetailsScreenState();
}

class _JobProfileDetailsScreenState extends State<JobProfileDetailsScreen> {
  bool _busy = false;

  Future<void> _run(Future<bool> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final changed = await action();
      if (changed && mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final gx = context.gx;
    final info = widget.info;
    return Scaffold(
      backgroundColor: gx.card,
      appBar: jobProfileBar(context),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
        children: [
          Text('Job Profile Details',
              style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  color: gx.ink,
                  letterSpacing: -.4)),
          const SizedBox(height: 2),
          Text('View your job profile information.',
              style: TextStyle(fontSize: 13, color: context.gxMutedInk)),
          const SizedBox(height: 12),
          ProfilePanel(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: JobProfileSummary(info),
          ),
          _Overview(info),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        top: false,
        child: ProfileActions(
          deleteInDays: widget.deleteInDays,
          onEdit: _busy ? null : () => _run(widget.onEdit),
          onDelete: _busy ? null : () => _run(widget.onDelete),
        ),
      ),
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview(this.info);
  final JobProfileInfo info;

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    final gx = context.gx;
    final profile = info.profile;
    final bio = info.details['bio']?.toString().trim() ?? '';
    final education = {
      if (info.qualification.isNotEmpty) 'Qualification': info.qualification,
      if (info.marks.isNotEmpty) 'Marks': info.marks,
      if (info.experience.isNotEmpty) 'Experience': info.experience,
    };
    final pay = {
      if (info.pay.isNotEmpty) 'Expected Pay': info.pay,
      if (info.pay.isNotEmpty &&
          !info.unpaid &&
          profile['salaryNegotiable'] is bool)
        'Salary Negotiable': profile['salaryNegotiable'] == true ? 'Yes' : 'No',
      if (info.joining.isNotEmpty) 'Available to Join': info.joining,
    };
    final sections = <Widget>[
      if (info.specializations.isNotEmpty)
        _section(context, Icons.school_outlined, 'Specialization', [
          Container(
            decoration: BoxDecoration(
                color: gx.card2, borderRadius: BorderRadius.circular(8)),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            child: Text(info.specializations.join(', ')),
          ),
        ]),
      if (education.isNotEmpty ||
          info.courseStatus != null ||
          info.skills.isNotEmpty ||
          bio.isNotEmpty)
        _section(context, Icons.school_outlined, 'Qualifications & Skills', [
          if (education.isNotEmpty) _facts(context, education),
          if (info.courseStatus case final status?)
            _field(context, 'Course status', [Text(status)]),
          if (info.skills.isNotEmpty)
            _field(context, 'Skills', [
              for (final skill in info.skills) ProfileChip(skill),
            ]),
          if (bio.isNotEmpty) _field(context, 'Short bio', [Text(bio)]),
        ]),
      if (info.modes.isNotEmpty ||
          info.locations.isNotEmpty ||
          info.travel.isNotEmpty ||
          info.driving.isNotEmpty)
        _section(context, Icons.work_outline_rounded,
            workModeApplicable(profile) ? 'Work Preferences' : 'Location & Travel', [
          if (info.modes.isNotEmpty)
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final code in info.modes)
                ProfileChip(hiringWorkModeLabel(code),
                    icon: workPreferenceIcon(code)),
            ]),
          if (info.locations.isNotEmpty)
            _field(context, 'Preferred Locations', [
              for (final place in info.locations) ProfileChip(place),
            ]),
          if (info.travel.isNotEmpty)
            _field(context, 'Travel Distance', [
              Icon(Icons.my_location, size: 15, color: gx.ink),
              Text(info.travel),
            ]),
          if (info.driving.isNotEmpty)
            _field(context, 'Driving Preferences', [Text(info.driving)]),
        ]),
      if (info.schedules.isNotEmpty)
        _section(context, Icons.calendar_today_outlined, 'Work Schedule', [
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final entry in workScheduleLabels.entries)
              Semantics(
                checked: info.schedules.contains(entry.key),
                child: ProfileChip(entry.value,
                    selected: info.schedules.contains(entry.key),
                    icon: info.schedules.contains(entry.key)
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded),
              ),
          ]),
        ]),
      if (pay.isNotEmpty)
        _section(context, Icons.toll_outlined, 'Pay & Availability', [
          _facts(context, pay, highlight: true),
        ]),
      if (JobProfileResume.hasResume(profile))
        _section(context, Icons.description_outlined, 'Resume', [
          JobProfileResume(profile: profile),
        ]),
    ];
    if (sections.isEmpty) return const SizedBox.shrink();
    return ProfilePanel(
      padding: EdgeInsets.zero,
      child: DefaultTextStyle.merge(
        style: TextStyle(fontSize: 13, height: 1.28, color: gx.ink),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            color: context.gxSuccessSurface,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(children: [
              Icon(Icons.person_outline, color: green, size: 22),
              const SizedBox(width: 8),
              Expanded(
                  child: Text('Profile Overview',
                      style: TextStyle(
                          color: green,
                          fontSize: 17,
                          height: 1.2,
                          fontWeight: FontWeight.w900))),
            ]),
          ),
          for (final (index, section) in sections.indexed) ...[
            if (index > 0)
              Divider(height: 1, indent: 12, endIndent: 12, color: gx.border),
            section,
          ],
        ]),
      ),
    );
  }

  Widget _section(BuildContext context, IconData icon, String title,
          List<Widget> children) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 21, color: context.gxSuccessInk),
          const SizedBox(width: 8),
          Expanded(
              child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w800)),
              const SizedBox(height: 7),
              Column(
                  spacing: 7,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children),
            ],
          )),
        ]),
      );

  Widget _field(BuildContext context, String name, List<Widget> values) {
    final label = Text(name,
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12));
    final content = Wrap(
        spacing: 5,
        runSpacing: 5,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: values);
    return LayoutBuilder(builder: (_, constraints) {
      if (constraints.maxWidth < MediaQuery.textScalerOf(context).scale(270)) {
        return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [label, content]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
            width: MediaQuery.textScalerOf(context).scale(119),
            child:
                Padding(padding: const EdgeInsets.only(top: 2), child: label)),
        Expanded(child: content),
      ]);
    });
  }

  Widget _facts(BuildContext context, Map<String, String> facts,
      {bool highlight = false}) {
    return LayoutBuilder(builder: (_, box) {
      final width = box.maxWidth / MediaQuery.textScalerOf(context).scale(1);
      if (width < facts.length * (highlight ? 99 : 93)) {
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              for (final field in facts.entries)
                _field(context, field.key, [
                  if (highlight && field.key != 'Expected Pay')
                    ProfileChip(field.value)
                  else
                    Text(field.value),
                ]),
            ]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (i, field) in facts.entries.indexed)
          Expanded(
            flex: i == 0 || field.key == 'Available to Join' ? 13 : 10,
            child: Container(
              padding: EdgeInsets.only(left: i == 0 ? 0 : 8, right: 4),
              decoration: i == 0
                  ? null
                  : BoxDecoration(
                      border:
                          Border(left: BorderSide(color: context.gx.border))),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(field.key,
                        style: const TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 3),
                    if (highlight && field.key != 'Expected Pay')
                      ProfileChip(field.value)
                    else
                      Text(field.value,
                          style: TextStyle(
                              fontWeight: highlight
                                  ? FontWeight.w800
                                  : FontWeight.w500)),
                  ]),
            ),
          ),
      ]);
    });
  }
}
