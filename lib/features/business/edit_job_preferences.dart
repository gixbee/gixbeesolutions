import 'package:flutter/material.dart';

import '../../shared/widgets/gx_sheet.dart';
import '../../theme.dart';
import '../jobs/hiring_master_picker.dart';
import 'hiring_location_pay.dart';

/// Keep the saved posting unchanged until the owner confirms the edit.
class EditJobPreferences extends StatelessWidget {
  const EditJobPreferences({
    super.key,
    required this.schedules,
    required this.modes,
    required this.isWorkModeApplicable,
    required this.hasLocation,
    required this.saveSchedules,
    required this.saveModes,
    this.allInvitationsSent = false,
  });

  final List<String> schedules;
  final List<String> modes;
  final bool isWorkModeApplicable;
  final bool hasLocation;
  final Future<void> Function(List<String>) saveSchedules;
  final Future<void> Function(List<String>, HiringLocationPick?) saveModes;
  final bool allInvitationsSent;

  Future<void> _edit(BuildContext context, {required bool arrangements}) async {
    // A legacy Remote-only posting may now require a physical workplace.
    final locationOnly = arrangements && !isWorkModeApplicable;
    // A posting created without a schedule previously accepted any shift.
    var selected = arrangements
        ? modes.toSet()
        : (schedules.isEmpty ? workScheduleLabels.keys : schedules).toSet();
    HiringLocationPick? place;
    var saving = false;
    var failed = false;
    await showGxSheet<void>(
      context,
      child: StatefulBuilder(builder: (context, setState) {
        final choosePlace = arrangements &&
            !hasLocation &&
            (locationOnly || needsWorkLocation(selected));
        void toggle(String code) => setState(() {
              selected = arrangements
                  ? toggleWorkMode(selected, code)
                  : toggleWorkSchedule(selected, code);
              failed = false;
            });
        return PopScope(
          canPop: !saving,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (!locationOnly)
                AbsorbPointer(
                  absorbing: saving,
                  child: arrangements
                      ? HiringWorkModeCards.multiple(
                          employer: true, selected: selected, onSelect: toggle)
                      : WorkScheduleChoices(
                          employer: true, selected: selected, onSelect: toggle),
                ),
              if (choosePlace) ...[
                if (!locationOnly) const SizedBox(height: 16),
                Text(locationOnly
                    ? 'Choose a job location for this position.'
                    : 'Choose a job location for onsite or hybrid work.'),
                const SizedBox(height: 8),
                AbsorbPointer(
                  absorbing: saving,
                  child: Material(
                    type: MaterialType.transparency,
                    child: HiringLocationSearch(
                      embedded: true,
                      selectedId: place?.id,
                      selectedLabel: place?.label,
                      onSelectionCleared: () => setState(() => place = null),
                      onPick: (pick) => setState(() => place = pick),
                    ),
                  ),
                ),
              ],
              if (allInvitationsSent)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                      'The last invitation round has finished. Changing job preferences may hide pending offers from candidates who no longer match. No new invitations will be sent.'),
                ),
              if (failed)
                Text(
                    'Could not save changes. Check that this job is still open and try again.',
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              const SizedBox(height: 12),
              Wrap(spacing: 12, children: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                      backgroundColor: GixbeeTheme.greenAction),
                  onPressed: saving ||
                          (!locationOnly && selected.isEmpty) ||
                          (choosePlace && place == null)
                      ? null
                      : () async {
                          setState(() => saving = true);
                          try {
                            if (arrangements) {
                              await saveModes(locationOnly ? const [] : selected.toList(),
                                  choosePlace ? place : null);
                            } else {
                              await saveSchedules(selected.toList());
                            }
                            if (context.mounted) Navigator.pop(context);
                          } catch (_) {
                            if (context.mounted) {
                              setState(() {
                                saving = false;
                                failed = true;
                              });
                            }
                          }
                        },
                  child: Text(saving ? 'Saving…' : 'Save changes'),
                ),
              ]),
            ]),
          ),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 4,
        children: [
          for (final arrangements in [if (isWorkModeApplicable || !hasLocation) true, false])
            TextButton.icon(
              onPressed: () => _edit(context, arrangements: arrangements),
              icon: Icon(
                  arrangements
                      ? Icons.edit_location_alt_outlined
                      : Icons.edit_calendar_outlined,
                  size: 18),
              label: Text(!arrangements
                  ? 'Edit work schedule'
                  : isWorkModeApplicable
                      ? 'Edit work arrangement'
                      : 'Add job location'),
              style:
                  TextButton.styleFrom(foregroundColor: context.gxSuccessInk),
            ),
        ],
      );
}
