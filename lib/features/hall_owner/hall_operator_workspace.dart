import 'package:flutter/material.dart';

import '../../shared/models/business.dart';
import 'hall_calendar_screen.dart';
import 'hall_enquiries_inbox_screen.dart';

/// Hall assignments are scoped independently of the business staff list.
class HallOperatorWorkspace extends StatelessWidget {
  const HallOperatorWorkspace({
    super.key,
    required this.businessId,
    required this.businessName,
    required this.hallId,
    required this.hallName,
    this.bookingsOnly = false,
  });

  final String businessId;
  final String businessName;
  final String hallId;
  final String hallName;
  final bool bookingsOnly;

  @override
  Widget build(BuildContext context) {
    final business = Business(
      id: businessId,
      name: businessName,
      type: 'SERVICE',
      serviceType: 'HALL',
      ownerId: '',
      status: 'VERIFIED',
    );
    final key = ValueKey((businessId, hallId));
    if (bookingsOnly) {
      return HallEnquiriesInboxScreen(
        key: key,
        business: business,
        hallId: hallId,
        operatorHallName: hallName,
      );
    }
    return HallCalendarScreen(
      key: key,
      business: business,
      hallId: hallId,
      operatorHallName: hallName,
    );
  }
}
