import 'package:flutter_test/flutter_test.dart';
import '../lib/features/invoices/domain/smart_settlement.dart';

void main(){
  SmartPeriod p(int day,int existing,int limit)=>(day:day,existing:BigInt.from(existing),limit:BigInt.from(limit));
  test('prefers zero cash and respects exact weighted maturity with two cheques',(){
    final plans=smartSettlementPlans(total:BigInt.from(100),targetMoment:BigInt.from(2000),cashDay:0,periods:[p(10,50,100),p(30,50,100)]);
    expect(plans,isNotEmpty);
    expect(plans.first.cash,BigInt.zero);
    expect(plans.first.cheques.length,2);
    expect(plans.first.cheques.every((c)=>c.amount+c.period.existing<=c.period.limit),isTrue);
  });
  test('finds minimum cash for later date',(){
    final plans=smartSettlementPlans(total:BigInt.from(100),targetMoment:BigInt.from(2000),cashDay:0,periods:[p(25,0,100)]);
    expect(plans.first.cash,BigInt.from(20));
    expect(plans.first.cheques.single.amount,BigInt.from(80));
  });
  test('zero cash cap and supplier grace permit later cheque without cash',(){
    final plans=smartSettlementPlans(total:BigInt.from(100),targetMoment:BigInt.from(2000),cashDay:0,periods:[p(30,0,100)],maxCashPercent:0,graceDays:10);
    expect(plans.single.cash,BigInt.zero);
    expect(plans.single.cheques.single.period.day,30);
  });
  test('cash cap is respected with grace applied to cheque only',(){
    final plans=smartSettlementPlans(total:BigInt.from(100),targetMoment:BigInt.from(2000),cashDay:0,periods:[p(35,0,100)],maxCashPercent:20,graceDays:10);
    expect(plans.single.cash,BigInt.from(20));
    expect(smartSettlementPlans(total:BigInt.from(100),targetMoment:BigInt.from(2000),cashDay:0,periods:[p(35,0,100)],maxCashPercent:19,graceDays:10),isEmpty);
  });
  test('excludes cheque dates whose grace-adjusted maturity precedes cash',(){
    final plans=smartSettlementPlans(total:BigInt.from(100),targetMoment:BigInt.from(1000),cashDay:10,periods:[p(15,0,100),p(20,0,100)],graceDays:10);
    expect(plans,isNotEmpty);
    expect(plans.every((plan)=>plan.cheques.every((c)=>c.period.day>=20)),isTrue);
  });
  test('rejects excessive cash and insufficient capacity',(){
    expect(smartSettlementPlans(total:BigInt.from(100),targetMoment:BigInt.from(2000),cashDay:0,periods:[p(40,0,100)]),isEmpty);
    expect(smartSettlementPlans(total:BigInt.from(100),targetMoment:BigInt.from(2000),cashDay:0,periods:[p(20,90,100)]),isEmpty);
  });
}
