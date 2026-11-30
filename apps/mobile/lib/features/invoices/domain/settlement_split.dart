/// Exact whole-rial split minimizing the deviation of the total weighted maturity.
typedef SplitCandidate = ({int day, BigInt capacity});
typedef ChequeSplit = ({int firstDay,int secondDay,BigInt firstAmount,BigInt secondAmount});
ChequeSplit? suggestChequeSplit({
  required BigInt amount,
  required BigInt targetMoment,
  required List<SplitCandidate> candidates,
}) {
  if(amount<BigInt.two)return null;
  final dates=[...candidates]..sort((a,b)=>a.day.compareTo(b.day));
  ChequeSplit? best;
  BigInt? bestError;
  bool bestEarly=true;
  for(var i=0;i<dates.length;i++){
    for(var j=i+1;j<dates.length;j++){
      final a=dates[i],b=dates[j];
      if(a.day==b.day)continue;
      final low=amount-b.capacity>BigInt.one?amount-b.capacity:BigInt.one;
      final high=a.capacity<amount-BigInt.one?a.capacity:amount-BigInt.one;
      if(low>high)continue;
      final ideal=(amount*BigInt.from(b.day)-targetMoment)~/BigInt.from(b.day-a.day);
      for(final raw in [ideal,ideal+BigInt.one,ideal-BigInt.one]){
        final x=raw<low?low:raw>high?high:raw;
        final delta=x*BigInt.from(a.day)+(amount-x)*BigInt.from(b.day)-targetMoment;
        final error=delta.abs(),early=delta<BigInt.zero;
        if(bestError==null||error<bestError||(error==bestError&&bestEarly&&!early)){
          bestError=error;bestEarly=early;
          best=(firstDay:a.day,secondDay:b.day,firstAmount:x,secondAmount:amount-x);
        }
      }
    }
  }
  return best;
}
