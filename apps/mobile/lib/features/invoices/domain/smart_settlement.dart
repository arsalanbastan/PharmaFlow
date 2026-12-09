// Exact integer optimization, using whole rials and civil-day indices.
typedef SmartPeriod = ({int day, BigInt existing, BigInt limit});
typedef SmartCheque = ({SmartPeriod period, BigInt amount});
typedef SmartPlan = ({BigInt cash, List<SmartCheque> cheques, BigInt deviation});

BigInt _min(BigInt a, BigInt b) => a < b ? a : b;
BigInt _max(BigInt a, BigInt b) => a > b ? a : b;
BigInt _capacity(SmartPeriod p) => _max(BigInt.zero,p.limit-p.existing);

/// Search one or two distinct periods. Never exceed the configured ceiling,
/// cash cap, or weighted maturity including explicitly granted cheque grace. Permit at most half a day earlier
/// to account for rounding; do not silently add supplier grace.
List<SmartPlan> smartSettlementPlans({
  required BigInt total,
  required BigInt targetMoment,
  required int cashDay,
  required List<SmartPeriod> periods,
  int maxCashPercent = 25,
  int graceDays = 0,
}) {
  if (total <= BigInt.zero || maxCashPercent < 0 || maxCashPercent >= 100 || graceDays < 0) return [];
  // Grace is granted on the remaining cheque balance only, not cash.
  final grace = BigInt.from(graceDays);
  final maxCash = _min(total-BigInt.one,total*BigInt.from(maxCashPercent)~/BigInt.from(100));
  final dates = periods.where((p)=>p.day-graceDays>=cashDay && _capacity(p)>BigInt.zero && p.limit>BigInt.zero).toList()
    ..sort((a,b)=>a.day.compareTo(b.day));
  final plans = <SmartPlan>[];
  BigInt moment(BigInt cash, BigInt first, int d1, int d2) =>
      cash*BigInt.from(cashDay)+first*(BigInt.from(d1)-grace)+(total-cash-first)*(BigInt.from(d2)-grace);
  for(var i=0;i<dates.length;i++){
    final a=dates[i];
    for(var j=i;j<dates.length;j++){
      final b=dates[j];
      final single=i==j;
      if(!single && a.day==b.day) continue;
      final ca=_capacity(a), cb=single?BigInt.zero:_capacity(b);
      var low=_max(BigInt.zero,total-ca-cb);
      var high=maxCash;
      if(low>high)continue;
      BigInt earliest(BigInt c)=>moment(c,_min(ca,total-c),a.day,b.day);
      if(earliest(high)>targetMoment)continue;
      while(low<high){
        final mid=(low+high)~/BigInt.two;
        if(earliest(mid)<=targetMoment){high=mid;}else{low=mid+BigInt.one;}
      }
      final cash=low, q=total-cash;
      if(q<=BigInt.zero)continue;
      BigInt x=q;
      if(!single){
        final spread=BigInt.from(b.day-a.day);
        final excess=moment(cash,BigInt.zero,a.day,b.day)-targetMoment;
        final needed=excess<=BigInt.zero?BigInt.zero:(excess+spread-BigInt.one)~/spread;
        x=_max(_max(BigInt.zero,q-cb),needed);
        if(x>_min(ca,q))continue;
      }
      if(single && q>ca)continue;
      final deviation=targetMoment-moment(cash,x,a.day,b.day);
      if(deviation<BigInt.zero || deviation*BigInt.two>total)continue;
      final cheques=<SmartCheque>[
        if(x>BigInt.zero)(period:a,amount:x),
        if(q-x>BigInt.zero)(period:b,amount:q-x),
      ];
      if(cheques.isEmpty)continue;
      plans.add((cash:cash,cheques:cheques,deviation:deviation));
    }
  }
  int peak(SmartPlan p)=>p.cheques.map((c)=>((c.period.existing+c.amount)*BigInt.from(100000)~/c.period.limit).toInt()).reduce((a,b)=>a>b?a:b);
  plans.sort((a,b){
    var cmp=a.cash.compareTo(b.cash);
    if(cmp!=0)return cmp;
    cmp=peak(a).compareTo(peak(b));
    if(cmp!=0)return cmp;
    cmp=a.deviation.compareTo(b.deviation);
    if(cmp!=0)return cmp;
    return a.cheques.length.compareTo(b.cheques.length);
  });
  final seen=<String>{};
  return plans.where((p)=>seen.add('${p.cash}:${p.cheques.map((c)=>'${c.period.day}:${c.amount}').join(",")}')).take(3).toList();
}
