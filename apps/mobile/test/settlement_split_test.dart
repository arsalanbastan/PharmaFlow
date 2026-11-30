import 'package:flutter_test/flutter_test.dart';
import '../lib/features/invoices/domain/settlement_split.dart';

SplitCandidate candidate(int day,int capacity)=>(day:day,capacity:BigInt.from(capacity));
void main(){
  test('one billion rials at day 12 splits 300/700 million',(){
    final p=suggestChequeSplit(amount:BigInt.from(1000000000),
      targetMoment:BigInt.from(12000000000),
      candidates:[candidate(5,800000000),candidate(15,800000000)])!;
    expect(p.firstAmount,BigInt.from(300000000));
    expect(p.secondAmount,BigInt.from(700000000));
  });
  test('limited capacity clamps allocation and preserves total',(){
    final p=suggestChequeSplit(amount:BigInt.from(1000),targetMoment:BigInt.from(12000),
      candidates:[candidate(5,500),candidate(15,600)])!;
    expect(p.firstAmount,BigInt.from(400));
    expect(p.secondAmount,BigInt.from(600));
  });
  test('insufficient capacity or only one eligible date returns null',(){
    expect(suggestChequeSplit(amount:BigInt.from(1000),targetMoment:BigInt.from(12000),
      candidates:[candidate(5,400),candidate(15,400)]),isNull);
    expect(suggestChequeSplit(amount:BigInt.from(1000),targetMoment:BigInt.from(12000),
      candidates:[candidate(5,1000)]),isNull);
  });
  test('existing third cheque moment is subtracted from the overall target',(){
    // 1000 total at day 15; an existing 200 at day 25 leaves 10000 moment for 800.
    final p=suggestChequeSplit(amount:BigInt.from(800),targetMoment:BigInt.from(10000),
      candidates:[candidate(5,800),candidate(15,800)])!;
    expect(p.firstAmount,BigInt.from(200));
    expect(p.secondAmount,BigInt.from(600));
    expect(p.firstAmount*BigInt.from(5)+p.secondAmount*BigInt.from(15)+BigInt.from(5000),BigInt.from(15000));
  });
  test('equal absolute error prefers later weighted maturity',(){
    final p=suggestChequeSplit(amount:BigInt.from(3),targetMoment:BigInt.from(30),
      candidates:[candidate(5,3),candidate(15,3)])!;
    expect(p.firstAmount,BigInt.one);
    expect(p.secondAmount,BigInt.two);
  });
  test('matches exhaustive whole-rial search over small capacities and targets',(){
    for(var amount=2;amount<=10;amount++){
      for(var cap=1;cap<=8;cap++){
        for(var target=amount*4;target<=amount*18;target++){
          final cs=[candidate(5,cap),candidate(10,4),candidate(15,7)];
          int? bestError;
          bool bestEarly=true;
          for(var i=0;i<cs.length;i++){
            for(var j=i+1;j<cs.length;j++){
              for(var x=1;x<amount;x++){
                if(BigInt.from(x)>cs[i].capacity||BigInt.from(amount-x)>cs[j].capacity)continue;
                final delta=x*cs[i].day+(amount-x)*cs[j].day-target;
                if(bestError==null||delta.abs()<bestError||(delta.abs()==bestError&&bestEarly&&delta>=0)){
                  bestError=delta.abs();bestEarly=delta<0;
                }
              }
            }
          }
          final p=suggestChequeSplit(amount:BigInt.from(amount),targetMoment:BigInt.from(target),candidates:cs);
          if(bestError==null){expect(p,isNull);continue;}
          expect(p,isNotNull);
          final delta=p!.firstAmount*BigInt.from(p.firstDay)+p.secondAmount*BigInt.from(p.secondDay)-BigInt.from(target);
          expect(delta.abs(),BigInt.from(bestError));
          expect(delta<BigInt.zero,bestEarly);
        }
      }
    }
  });
}
