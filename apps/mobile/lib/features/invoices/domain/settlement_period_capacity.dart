import 'package:shamsi_date/shamsi_date.dart';

import '../../dashboard/presentation/providers/dashboard_provider.dart';

class PlannedChequeCommitment {
  const PlannedChequeCommitment(this.dueDate, this.amountRial);
  final DateTime dueDate;
  final int amountRial;
}

class SettlementPeriodCapacity {
  const SettlementPeriodCapacity({required this.start, required this.end,
    required this.existing, required this.planned, required this.limit});
  final DateTime start;
  final DateTime end;
  final int existing;
  final int planned;
  final int limit;
  int get projected => existing + planned;
  int get remaining => limit - projected;
}

List<SettlementPeriodCapacity> settlementPeriodCapacity({
  required List<PlannedChequeCommitment> existing,
  required List<PlannedChequeCommitment> planned,
  required int limit,
}) {
  final starts = planned.map((c) => commitmentPeriodStart(c.dueDate)).toSet().toList()..sort();
  return starts.map((start) {
    final end = commitmentPeriodEnd(start);
    int sum(List<PlannedChequeCommitment> entries) => entries
      .where((c) => !c.dueDate.isBefore(start) && c.dueDate.isBefore(end))
      .fold(0, (total, c) => total + c.amountRial);
    return SettlementPeriodCapacity(start: start, end: end, existing: sum(existing),
      planned: sum(planned), limit: limit);
  }).toList(growable: false);
}

List<Jalali> nearbyCommitmentDates(Jalali target) {
  final start = commitmentPeriodStart(target.toDateTime());
  final end = Jalali.fromDateTime(commitmentPeriodEnd(start)).addDays(-1);
  final previous = Jalali.fromDateTime(start).addDays(-1);
  final nextStart = commitmentPeriodStart(end.addDays(1).toDateTime());
  final next = Jalali.fromDateTime(commitmentPeriodEnd(nextStart)).addDays(-1);
  return [previous, end, next];
}
