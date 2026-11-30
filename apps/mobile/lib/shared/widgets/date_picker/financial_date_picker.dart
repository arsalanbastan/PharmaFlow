import 'package:flutter/material.dart';
import 'package:shamsi_date/shamsi_date.dart';
import '../../../features/dashboard/presentation/widgets/jalali_commitment_calendar_view.dart';

Future<Jalali?> pickFinancialDate(BuildContext context, Jalali initial) async {
  final date = await showModalBottomSheet<DateTime>(
    context: context, isScrollControlled: true, useSafeArea: true, showDragHandle: true,
    builder: (sheet) => SizedBox(height: MediaQuery.sizeOf(sheet).height * .9,
      child: Directionality(textDirection: TextDirection.rtl,
        child: JalaliCommitmentCalendarView(initialSelectedDate: initial.toDateTime(),
          firstDate: Jalali(1300, 1, 1).toDateTime(),
          lastDate: Jalali(1450, 12, 29).toDateTime(),
          requireExplicitSelection: true,
          onDateSelected: (date) => Navigator.of(sheet).pop(date)))),
  );
  return date == null ? null : Jalali.fromDateTime(date);
}
