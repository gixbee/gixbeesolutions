import 'package:intl/intl.dart';

import 'photography_calendar_math.dart';

String makeupDate(DateTime day) => day.toIso8601String().split('T').first;

DateTime get makeupToday {
  final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
  return DateTime.utc(now.year, now.month, now.day);
}

class MakeupBooking {
  MakeupBooking(this.row)
      : details = row['details'] as Map? ?? const {},
        start = PhotographyCalendarMath.inIndia(row['startAt'])!,
        end = PhotographyCalendarMath.inIndia(row['endAt'])!;

  final Map<String, dynamic> row;
  final Map details;
  final DateTime start, end;
  String get id => row['id'];
  String get client => details['client'] ?? row['title'];
  String get event => details['event'] ?? '';
  bool get manual => details['service'] == 'MAKEUP';
  bool get online => row['planId'] != null;
  bool get gixbee => online || details['source'] == 'gixbee';
  bool get hasTime => details['hasTime'] != false;
  String get time {
    if (!hasTime) return 'TBD';
    final clock = DateFormat.jm('en_US');
    return '${clock.format(start)} – ${clock.format(end)}';
  }
}

class MakeupDay {
  MakeupDay(this.date, this.limit);

  final DateTime date;
  final int limit;
  final bookings = <MakeupBooking>[];
  String status = 'OPEN';
  String note = '';
  bool sharedClosure = false;

  bool get unavailable => sharedClosure || status == 'UNAVAILABLE';
  bool get full => status == 'FULL' || bookings.length >= limit;
  bool get canAdd => !full && !sharedClosure;
  String get label {
    if (sharedClosure) return 'Business calendar closed';
    if (unavailable) return 'Not available to customers';
    if (status == 'FULL') return 'Marked full';
    if (full) return 'Capacity reached';
    return '${bookings.length} of $limit bookings';
  }
}

/// Date keys are India calendar days. A booking ending at midnight belongs
/// only to the previous day, including on the first day of a new month.
class MakeupMonth {
  MakeupMonth(DateTime first, Map<String, dynamic> data)
      : actorId = data['actorId'],
        operators = (data['operators'] as List).cast<Map>(),
        settings = data['settings'] as Map? ?? const {} {
    final count = DateTime.utc(first.year, first.month + 1, 0).day;
    days = List.generate(
        count,
        (i) => MakeupDay(DateTime.utc(first.year, first.month, i + 1),
            settings['maxBookingsPerDay'] ?? 3));
    for (final flag in data['days'] as List) {
      final day = days[DateTime.parse(flag['date']).day - 1];
      day.status = flag['status'];
      day.note = flag['note'] ?? '';
    }
    for (final row in data['bookings'] as List) {
      final booking = MakeupBooking(Map<String, dynamic>.from(row));
      final closure = row['title'] == 'Unavailable' && !booking.online;
      if (!closure) bookings.add(booking);
      for (final day in days) {
        if (!day.date.isBefore(booking.end)) break;
        if (!day.date.add(const Duration(days: 1)).isAfter(booking.start)) {
          continue;
        }
        if (closure) {
          day.sharedClosure = true;
        } else {
          day.bookings.add(booking);
        }
      }
    }
    int order(MakeupBooking a, MakeupBooking b) => a.start.compareTo(b.start);
    bookings.sort(order);
    for (final day in days) {
      day.bookings.sort(order);
    }
  }

  final String actorId;
  final List<Map> operators;
  final Map settings;
  late final List<MakeupDay> days;
  final bookings = <MakeupBooking>[];
}
