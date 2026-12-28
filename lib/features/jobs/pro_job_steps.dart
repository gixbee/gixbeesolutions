import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme.dart';
import 'pro_skill_provider.dart';
import 'pro_skill_taxonomy.dart';

@immutable
class ProDocument {
  const ProDocument({required this.id, required this.name});

  final String id;
  final String name;
}

@immutable
class ProJob {
  const ProJob({
    required this.trade,
    this.approvedId,
    this.skills = const [],
    this.hourlyRate = 200,
    this.documents = const [],
    this.general = false,
  });

  final ProTrade trade;
  // Only populated for a job explicitly approved by the server.
  final String? approvedId;
  final List<ProSkill> skills;
  final int hourlyRate;
  final List<ProDocument> documents;
  final bool general;

  static const minRate = 100;
  static const maxRate = 500;
  static const maxDocuments = 5;

  bool get rateValid => hourlyRate >= minRate && hourlyRate <= maxRate;

  bool sameRequirements(ProJob other) =>
      trade.name == other.trade.name &&
      general == other.general &&
      setEquals(skills.map((s) => s.id).toSet(),
          other.skills.map((s) => s.id).toSet()) &&
      setEquals(documents.map((d) => d.id).toSet(),
          other.documents.map((d) => d.id).toSet());

  bool get valid =>
      rateValid &&
      (general ? skills.isEmpty : skills.isNotEmpty) &&
      skills.length <= maxProSkills &&
      skills.every((s) => s.id.isNotEmpty) &&
      skills.map((s) => s.id).toSet().length == skills.length &&
      documents.length <= maxDocuments &&
      documents.every((doc) => doc.id.isNotEmpty) &&
      documents.map((doc) => doc.id).toSet().length == documents.length;

  // A removed skill must never silently opt a worker into general requests.
  bool matches(List<ProSkill> options) => options.isEmpty
      ? general && skills.isEmpty
      : !general &&
          skills.isNotEmpty &&
          skills.every((saved) =>
              options.any((s) => s.id == saved.id && s.label == saved.label));

  ProJob copyWith({
    List<ProSkill>? skills,
    int? hourlyRate,
    List<ProDocument>? documents,
    bool? general,
  }) =>
      ProJob(
        trade: trade,
        approvedId: approvedId,
        skills: skills ?? this.skills,
        hourlyRate: hourlyRate ?? this.hourlyRate,
        documents: documents ?? this.documents,
        general: general ?? this.general,
      );

  Map<String, dynamic> toJson() => {
        'name': trade.name,
        'hourlyRate': hourlyRate,
        'subSkillIds': skills.map((s) => s.id).toList(),
        'documentIds': documents.map((doc) => doc.id).toList(),
      };
}

const _heading =
    TextStyle(fontWeight: FontWeight.w800, fontSize: 24, height: 1.2);
const _title =
    TextStyle(fontWeight: FontWeight.w800, fontSize: 17, height: 1.25);

// Short examples for familiar categories. Only the live master supplies choices.
const _examples = {
  'Electrician': 'Electrical installation, repair & maintenance',
  'Plumber': 'Pipe fitting, leak repair',
  'Carpenter': 'Woodwork, furniture',
  'AC Technician': 'AC installation, service',
  'Painter': 'Wall painting, putty',
  'General Maintenance': 'Small repairs, upkeep',
  'Driver': 'Local and long-distance driving',
  'Cleaner': 'Home and office cleaning',
  'Appliance Technician': 'Appliance installation and repairs',
  'Cook': 'Cooking and meal preparation',
  'Security': 'Guarding and patrolling',
  'Beautician': 'Beauty and grooming services',
  'Nurse': 'Nursing and patient care',
};

class ProJobPicker extends ConsumerStatefulWidget {
  const ProJobPicker({
    super.key,
    required this.existing,
    required this.selected,
    required this.onSelect,
  });

  final Set<String> existing;
  final ProTrade? selected;
  final ValueChanged<ProTrade> onSelect;

  @override
  ConsumerState<ProJobPicker> createState() => _ProJobPickerState();
}

class _ProJobPickerState extends ConsumerState<ProJobPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Add Job', style: _heading),
        const SizedBox(height: 5),
        const Text('Select a job category you can do.'),
        const SizedBox(height: 12),
        TextField(
          decoration: InputDecoration(
            prefixIcon: Icon(Icons.search, color: green),
            hintText: 'Search job (e.g. Electrician, Plumber...)',
            hintStyle: TextStyle(color: context.gxMutedInk, fontSize: 14),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
            isDense: true,
          ),
          textInputAction: TextInputAction.search,
          onChanged: (value) =>
              setState(() => _query = value.trim().toLowerCase()),
        ),
        const SizedBox(height: 12),
        ref.watch(proTradesProvider).when(
              loading: () => const LinearProgressIndicator(),
              error: (_, __) => _Retry(
                message: 'Could not load job categories.',
                retry: () => ref.invalidate(proTradesProvider),
              ),
              data: (trades) {
                if (trades.isEmpty) {
                  return _Retry(
                    message: 'No job categories are available right now.',
                    retry: () => ref.invalidate(proTradesProvider),
                  );
                }
                final available =
                    trades.where((t) => !widget.existing.contains(t.name));
                if (available.isEmpty) {
                  return const Text('All available jobs have been added.');
                }
                final matches = available.where((t) =>
                    t.displayName.toLowerCase().contains(_query) ||
                    t.name.toLowerCase().contains(_query));
                if (matches.isEmpty) {
                  return const Text('No matching jobs. Try another search.');
                }
                return Column(
                  spacing: 8,
                  children: [
                    for (final trade in matches) _option(context, trade),
                  ],
                );
              },
            ),
      ],
    );
  }

  Widget _option(BuildContext context, ProTrade trade) {
    final green = context.gxSuccessInk;
    final selected = trade.name == widget.selected?.name;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
          side: BorderSide(color: selected ? green : context.gx.border),
        ),
        color: selected ? context.gxSuccessSurface : context.gx.card,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            FocusScope.of(context).unfocus();
            widget.onSelect(trade);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(
                    selected
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    size: 22,
                    color: selected ? green : context.gxMutedInk),
                const SizedBox(width: 10),
                Icon(trade.icon, size: 33, color: green),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(trade.displayName, style: _title),
                      if (_examples[trade.name] case final hint?)
                        Text(hint,
                            style: TextStyle(
                                color: context.gxMutedInk, fontSize: 13)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Retry extends StatelessWidget {
  const _Retry({required this.message, required this.retry});
  final String message;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Text(message),
          TextButton.icon(
            onPressed: retry,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        ],
      );
}

class ProJobEditor extends ConsumerWidget {
  const ProJobEditor({
    super.key,
    required this.job,
    required this.onChanged,
    required this.onUpload,
    required this.uploading,
  });

  final ProJob job;
  final ValueChanged<ProJob> onChanged;
  final Future<ProDocument?> Function() onUpload;
  final bool uploading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final green = context.gxSuccessInk;
    final provider = subSkillsProvider(job.trade.name);
    return IgnorePointer(
      ignoring: uploading,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            decoration: BoxDecoration(
              color: context.gxSuccessSurface,
              borderRadius: BorderRadius.circular(14),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(children: [
              Icon(job.trade.icon, color: green, size: 34),
              const SizedBox(width: 10),
              Expanded(child: Text(job.trade.displayName, style: _heading)),
            ]),
          ),
          const SizedBox(height: 17),
          const Text.rich(TextSpan(
            text: 'Select Service Skills ',
            style: _title,
            children: [
              TextSpan(
                text: '(Select all that apply)',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ],
          )),
          const SizedBox(height: 6),
          ref.watch(provider).when(
                loading: () => const LinearProgressIndicator(),
                error: (_, __) => _Retry(
                  message:
                      'Could not load skills for ${job.trade.displayName}.',
                  retry: () => ref.invalidate(provider),
                ),
                data: (options) => _skills(context, options),
              ),
          const SizedBox(height: 16),
          const Text('Hourly Charge (₹)', style: _title),
          const SizedBox(height: 8),
          _rate(context),
          const SizedBox(height: 16),
          _documents(context),
        ],
      ),
    );
  }

  Widget _skills(BuildContext context, List<ProSkill> options) {
    final selected = job.skills.map((s) => s.id).toSet();
    final changed =
        (job.general || selected.isNotEmpty) && !job.matches(options);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (changed)
          Text('Skills have changed. Review your choices before saving.',
              style: TextStyle(color: context.gxWarningInk)),
        if (options.isEmpty)
          CheckboxListTile(
            value: job.general,
            onChanged: (value) => onChanged(
                job.copyWith(general: value == true, skills: const [])),
            contentPadding: EdgeInsets.zero,
            activeColor: context.gxSuccessInk,
            checkColor: context.gx.card,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Accept general requests'),
            subtitle: const Text(
                'This job has no listed skills. You can receive requests marked “Other” only.'),
          ),
        for (final skill in options)
          CheckboxListTile(
            key: ValueKey(skill.id),
            value: selected.contains(skill.id),
            onChanged: (checked) {
              final ids = {...selected};
              if (checked == true) {
                ids.add(skill.id);
              } else {
                ids.remove(skill.id);
              }
              onChanged(job.copyWith(
                skills: options.where((s) => ids.contains(s.id)).toList(),
                general: false,
              ));
            },
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: context.gxSuccessInk,
            checkColor: context.gx.card,
            visualDensity: VisualDensity.compact,
            title: Text(skill.label,
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            subtitle:
                skill.description.isEmpty ? null : Text(skill.description),
          ),
      ],
    );
  }

  Widget _rate(BuildContext context) {
    final green = context.gxSuccessInk;
    final rate = job.hourlyRate.clamp(ProJob.minRate, ProJob.maxRate);
    return Column(children: [
      if (job.rateValid)
        DecoratedBox(
          decoration: BoxDecoration(
            color: green,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 7),
            child: Text('₹$rate / hour',
                style: _title.copyWith(color: context.gx.card)),
          ),
        )
      else ...[
        Text(
            'Your saved rate is ₹${job.hourlyRate}. Select a rate from ₹100 to ₹500.',
            style: TextStyle(color: context.gxWarningInk)),
        OutlinedButton(
          onPressed: () => onChanged(job.copyWith(hourlyRate: rate.toInt())),
          child: Text('Use ₹$rate / hour'),
        ),
      ],
      SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 7,
          activeTrackColor: green,
          inactiveTrackColor: context.gx.border,
          thumbColor: green,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 12),
          overlayColor: green.withValues(alpha: .12),
          tickMarkShape: SliderTickMarkShape.noTickMark,
        ),
        child: Slider(
          min: ProJob.minRate.toDouble(),
          max: ProJob.maxRate.toDouble(),
          divisions: ProJob.maxRate - ProJob.minRate,
          value: rate.toDouble(),
          semanticFormatterCallback: (value) =>
              '${value.round()} rupees per hour',
          onChanged: (value) =>
              onChanged(job.copyWith(hourlyRate: value.round())),
        ),
      ),
      LayoutBuilder(builder: (context, bounds) {
        final compact =
            bounds.maxWidth < MediaQuery.textScalerOf(context).scale(220);
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final amount in [
              100,
              if (!compact) 200,
              300,
              if (!compact) 400,
              500
            ])
              Text('₹$amount',
                  style: TextStyle(
                    color:
                        amount == job.hourlyRate ? green : context.gxMutedInk,
                    fontSize: 13,
                    fontWeight: amount == job.hourlyRate
                        ? FontWeight.w800
                        : FontWeight.w500,
                  )),
          ],
        );
      }),
    ]);
  }

  Widget _documents(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: context.gx.border),
          borderRadius: BorderRadius.circular(16),
          color: context.gx.card,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.description_outlined,
                    color: context.gxSuccessInk, size: 30),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Supporting Documents (Optional)',
                          style: _title),
                      const SizedBox(height: 4),
                      const Text(
                          'Course certificates, experience letters, trade licences or other professional documents.'),
                      const SizedBox(height: 5),
                      Text('Up to 5 files · PDF, JPEG, PNG or WebP · 5 MB each',
                          style: TextStyle(
                              color: context.gxMutedInk, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
            for (final doc in job.documents)
              Row(children: [
                Icon(Icons.check_circle, size: 18, color: context.gxSuccessInk),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(doc.name,
                        maxLines: 2, overflow: TextOverflow.ellipsis)),
                IconButton(
                  tooltip: 'Remove ${doc.name}',
                  onPressed: () => onChanged(job.copyWith(
                      documents:
                          job.documents.where((d) => d.id != doc.id).toList())),
                  icon: const Icon(Icons.close),
                ),
              ]),
            if (uploading)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(
                    semanticsLabel: 'Uploading document'),
              )
            else if (job.documents.length < ProJob.maxDocuments)
              Align(
                alignment: Alignment.centerRight,
                child: _action(
                  context,
                  Icons.upload_file_rounded,
                  'Upload File',
                  () async {
                    final doc = await onUpload();
                    if (!context.mounted ||
                        doc == null ||
                        job.documents.any((d) => d.id == doc.id)) {
                      return;
                    }
                    onChanged(job.copyWith(documents: [...job.documents, doc]));
                  },
                ),
              ),
          ],
        ),
      );
}

class ProJobsSummary extends StatelessWidget {
  const ProJobsSummary({
    super.key,
    required this.jobs,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
  });

  final List<ProJob> jobs;
  final VoidCallback onAdd;
  final ValueChanged<ProJob> onEdit;
  final ValueChanged<ProJob> onDelete;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Your Jobs & Rates', style: _heading),
          const SizedBox(height: 6),
          const Text(
              'Add one or more jobs, set skills, hourly rate and upload supporting documents.'),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text('Selected Jobs (${jobs.length})', style: _title),
              _action(context, Icons.add, 'Add Job', onAdd),
            ],
          ),
          for (final job in jobs) ...[
            const SizedBox(height: 10),
            _card(context, job),
          ],
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(
              color: context.gxSuccessSurface,
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.all(13),
            child: Row(children: [
              Icon(Icons.info_outline, color: context.gxSuccessInk),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(jobs.isEmpty
                      ? 'Add at least one job to continue.'
                      : 'You can add multiple jobs. Tap Edit to update skills, hourly rate or documents.')),
            ]),
          ),
        ],
      );

  Widget _card(BuildContext context, ProJob job) {
    final green = context.gxSuccessInk;
    final count = job.documents.length;
    return Material(
      key: ValueKey(job.trade.name),
      color: context.gx.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: green.withValues(alpha: .5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
            border: Border(left: BorderSide(color: green, width: 5))),
        child: Column(
          children: [
            InkWell(
              onTap: () => onEdit(job),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(9, 12, 6, 7),
                child: Row(
                  children: [
                    Icon(job.trade.icon, size: 32, color: green),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 6,
                          children: [
                            Text(job.trade.displayName, style: _title),
                            Text('₹${job.hourlyRate} / hour',
                                style: _title.copyWith(
                                    color: green, fontSize: 15)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        if (job.general)
                          const Text('General requests')
                        else if (job.skills.isNotEmpty)
                          Text(
                              'Skills: ${job.skills.map((s) => s.label).join(', ')}'),
                        if (!job.valid)
                          Text('Review skills and hourly rate',
                              style: TextStyle(color: context.gxWarningInk)),
                        if (count > 0)
                          Row(children: [
                            Icon(Icons.task_outlined, size: 18, color: green),
                            const SizedBox(width: 5),
                            Expanded(
                                child: Text(
                              count == 1
                                  ? 'Document uploaded'
                                  : '$count documents uploaded',
                              style: TextStyle(color: green, fontSize: 13),
                            )),
                          ]),
                      ],
                    )),
                    Icon(Icons.chevron_right_rounded, color: context.gx.ink),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 7),
              child: LayoutBuilder(builder: (context, bounds) {
                final stack = bounds.maxWidth <
                    MediaQuery.textScalerOf(context).scale(218);
                final edit = _action(
                    context, Icons.edit_outlined, 'Edit', () => onEdit(job));
                final delete = _action(context, Icons.delete_outline, 'Delete',
                    () => _confirmDelete(context, job),
                    danger: true);
                return stack
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [edit, delete])
                    : Row(spacing: 10, children: [
                        Expanded(child: edit),
                        Expanded(child: delete)
                      ]);
              }),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, ProJob job) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Delete ${job.trade.displayName}?'),
        content: const Text(
            'This removes this job, its rate and attached documents from your application.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (context.mounted && confirmed == true) onDelete(job);
  }
}

Widget _action(
    BuildContext context, IconData icon, String label, VoidCallback onPressed,
    {bool danger = false}) {
  final ink =
      danger ? Theme.of(context).colorScheme.error : context.gxSuccessInk;
  return OutlinedButton.icon(
    style: OutlinedButton.styleFrom(
      foregroundColor: ink,
      side: BorderSide(color: ink),
      minimumSize: const Size(0, 38),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    onPressed: onPressed,
    icon: Icon(icon, size: 18),
    label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
  );
}
