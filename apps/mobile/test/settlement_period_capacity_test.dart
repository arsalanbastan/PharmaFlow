import 'package:flutter_test/flutter_test.dart';
import 'package:shamsi_date/shamsi_date.dart';
import '../lib/features/dashboard/presentation/providers/dashboard_provider.dart';
import '../lib/features/invoices/domain/settlement_period_capacity.dart';

void main() {
  test('day 25 belongs to the third period and day 26 begins the next period', () {
    expect(commitmentPeriodStart(Jalali(1405, 11, 25).toDateTime()), Jalali(1405, 11, 16).toDateTime());
    expect(commitmentPeriodStart(Jalali(1405, 12, 1).toDateTime()), Jalali(1405, 11, 26).toDateTime());
    expect(commitmentPeriodEnd(Jalali(1405, 11, 26).toDateTime()), Jalali(1405, 12, 6).toDateTime());
  });
  test('groups multiple proposed cheques and calculates projected excess', () {
    final date = Jalali(1405, 12, 15).toDateTime();
    final result = settlementPeriodCapacity(
      existing: [PlannedChequeCommitment(date, 600)],
      planned: [PlannedChequeCommitment(date, 100), PlannedChequeCommitment(date, 150)],
      limit: 800,
    ).single;
    expect(result.existing, 600);
    expect(result.planned, 250);
    expect(result.projected, 850);
    expect(result.remaining, -50);
  });
  test('suggests adjacent dates across the fiscal year boundary', () {
    final result = nearbyCommitmentDates(Jalali(1405, 12, 28));
    expect(result.map((d) => [d.year, d.month, d.day]).toList(),
      [[1405, 12, 25], [1406, 1, 5], [1406, 1, 15]]);
  });
}
