import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/hiring_pipeline_screen.dart';
import 'package:gixbee/shared/models/job_post.dart';

void main() {
  test('hidden arrangements suppress stale single and multiple job fields', () {
    final job = JobPost.fromJson({
      'workMode': 'REMOTE',
      'workModes': ['HYBRID', 'REMOTE'],
      'location': 'Remote',
      'match': {'isWorkModeApplicable': false},
    });
    expect(job.isWorkModeApplicable, isFalse);
    expect(job.workMode, isNull);
    expect(job.location, isEmpty);
    expect(job.workModes, isEmpty);
    expect(job.toJson(), isNot(contains('workMode')));
    expect(job.toJson(), isNot(contains('workModes')));
    expect(job.toJson(), isNot(contains('isWorkModeApplicable')));
  });

  test('job post accepts comma-separated skills and decimal salary strings', () {
    final job = JobPost.fromJson({
      'id': '1',
      'title': 'Electrician',
      'description': 'Wire a shop',
      'requiredSkills': 'Wiring, MCB',
      'salaryMin': '18000.00',
      'salaryMax': '24000.50',
      'jobType': 'Electrician',
      'experience': '1 year',
      'location': 'Kochi',
      'isActive': true,
      'employerId': 'emp',
    });
    expect(job.requiredSkills, ['Wiring', 'MCB']);
    expect(job.salaryMin, 18000);
    expect(job.salaryMax, 24000.50);
  });

  test('job schedules round-trip in display order and keep one legacy value',
      () {
    final job = JobPost.fromJson({
      'workSchedule': 'NIGHT',
      'workSchedules': ['NIGHT', ' shift ', 'DAY', 'NIGHT', 'UNKNOWN', null],
    });
    expect(job.workSchedules, ['DAY', 'SHIFT', 'NIGHT']);
    expect(job.workSchedule, 'DAY');
    final payload = job.toJson();
    expect(payload['workSchedules'], ['DAY', 'SHIFT', 'NIGHT']);
    expect(payload['workSchedule'], 'DAY');
    expect(JobPost.fromJson(payload).workSchedules, job.workSchedules);
  });

  test('legacy job schedules work on flat and nested match responses', () {
    final legacy = JobPost.fromJson({'workSchedule': 'NIGHT'});
    expect(legacy.workSchedules, ['NIGHT']);
    expect(legacy.toJson()['workSchedule'], 'NIGHT');
    expect(legacy.toJson()['workSchedules'], ['NIGHT']);
    final detail = JobPost.fromJson({
      'match': {
        'workSchedules': ['NIGHT', 'SHIFT'],
      },
    });
    expect(detail.workSchedules, ['SHIFT', 'NIGHT']);
    expect(detail.workSchedule, 'SHIFT');
  });

  test('empty schedules stay unset without a stale scalar or a Day default',
      () {
    for (final record in <Map<String, dynamic>>[
      {},
      {'workSchedule': 'DAY', 'workSchedules': []},
      {'workSchedule': 'UNKNOWN'},
    ]) {
      final job = JobPost.fromJson(record);
      expect(job.workSchedules, isEmpty);
      expect(job.workSchedule, isNull);
      expect(job.toJson(), isNot(contains('workSchedules')));
      expect(job.toJson(), isNot(contains('workSchedule')));
    }
  });

  test('pipeline only offers the forward transitions the API accepts', () {
    expect(nextApplicationStages(ApplicationStatus.applied), [
      ApplicationStatus.interview,
      ApplicationStatus.rejected,
    ]);
    expect(nextApplicationStages(ApplicationStatus.interview), [
      ApplicationStatus.selected,
      ApplicationStatus.rejected,
    ]);
    expect(nextApplicationStages(ApplicationStatus.selected), isEmpty);
    expect(applicationStageLabel(ApplicationStatus.selected), 'Hired');
    expect(applicationStageLabel(ApplicationStatus.rejected), 'Not Selected');
  });
}
