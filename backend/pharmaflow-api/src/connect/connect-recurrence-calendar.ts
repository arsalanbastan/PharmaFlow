const DAY=86400000;
const IRAN=12600000;
const persian=new Intl.DateTimeFormat('en-US-u-ca-persian-nu-latn',{timeZone:'UTC',year:'numeric',month:'numeric',day:'numeric'});
export function iranPersianParts(due:Date) {
  const local=new Date(due.getTime()+IRAN);
  const parts=persian.formatToParts(local);
  const part=(name:string)=>Number(parts.find(p=>p.type===name)?.value);
  return {year:part('year'),month:part('month'),day:part('day'),weekday:local.getUTCDay()};
}
export type RecurrenceRule={frequency:string;weekdays:number[];monthDay:number|null};
export function matchesOccurrence(due:Date,rule:RecurrenceRule):boolean {
  const p=iranPersianParts(due);
  if(rule.frequency==='DAILY')return true;
  if(rule.frequency==='WEEKLY')return rule.weekdays.includes(p.weekday);
  if(rule.frequency==='MONTHLY' && rule.monthDay!==null) {
    const tomorrow=iranPersianParts(new Date(due.getTime()+DAY));
    return p.day===rule.monthDay || (p.day<rule.monthDay && tomorrow.month!==p.month);
  }
  return false;
}
export function nextOccurrence(due:Date,rule:RecurrenceRule):Date {
  // Advance one local calendar day at a time; keep original local wall-clock
  // time. Iran currently uses UTC+03:30 year-round.
  for(let i=1;i<=370;i++){
    const candidate=new Date(due.getTime()+i*DAY);
    if(matchesOccurrence(candidate,rule))return candidate;
  }
  throw new Error('Invalid recurrence rule');
}
export function occurrenceCreateAt(due:Date,previousDue:Date,reminderMinutes:number|null):Date {
  // At least the reminder lead time; normally one day before the deadline.
  // Never create a subsequent occurrence before the preceding deadline.
  const lead=Math.max(DAY,(reminderMinutes??0)*60000);
  return new Date(Math.max(previousDue.getTime(),due.getTime()-lead));
}
