import 'package:flutter/material.dart';

import '../../shared/models/business.dart';
import 'hall_calendar_screen.dart';

/// Hall assignments are scoped independently of the business staff list.
class HallOperatorWorkspace extends StatelessWidget {
  const HallOperatorWorkspace({
    super.key,
    required this.businessId,
    required this.businessName,
    required this.hallId,
    required this.hallName,
  });

  final String businessId;
  final String businessName;
  final String hallId;
  final String hallName;

  @override
  Widget build(BuildContext context) => HallCalendarScreen(
        key: ValueKey((businessId, hallId)),
        business: Business(
          id: businessId,
          name: businessName,
          type: 'SERVICE',
          serviceType: 'HALL',
          ownerId: '',
          status: 'VERIFIED',
        ),
        hallId: hallId,
        operatorHallName: hallName,
      );
}
