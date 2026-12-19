import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/hiring_flow.dart';

void main() {
  test('phone requires both interest and separate contact consent', () {
    expect(
      hiringContactUnlocked(response: 'INTERESTED', progress: {}),
      isFalse,
    );
    expect(
      hiringContactUnlocked(
        response: 'INTERESTED',
        progress: {'contactShared': true},
      ),
      isTrue,
    );
    expect(
      hiringContactUnlocked(
        response: 'PENDING',
        progress: {'contactShared': true},
      ),
      isFalse,
    );
    expect(
      hiringContactUnlocked(
        response: 'INTERESTED',
        progress: {'contactShared': true, 'stage': 'WITHDRAWN'},
      ),
      isFalse,
    );
  });

  test('mutual interest opens chat, not contact', () {
    expect(
      hiringCanChat(response: 'INTERESTED', decision: 'PENDING'),
      isTrue,
    );
    expect(
      hiringPipelineLabel(response: 'INTERESTED', decision: 'PENDING'),
      'CHATTING',
    );
    expect(
      hiringPipelineLabel(
        response: 'PENDING',
        decision: 'PENDING',
        progress: {'invited': true},
      ),
      'INVITED',
    );
    expect(
      hiringPipelineLabel(
        response: 'PENDING',
        decision: 'PENDING',
        progress: {'viewedByEmployer': true},
      ),
      'VIEWED',
    );
    expect(hiringInterviewTypeLabels['VIDEO'], 'Video');
  });
}
