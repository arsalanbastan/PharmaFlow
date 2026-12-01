import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:shamsi_date/shamsi_date.dart';
import 'connect_view.dart' show ConnectRequest;

typedef Json = Map<String,dynamic>;
List<Json> rows(dynamic value) => (value as List).map((v)=>Json.from(v as Map)).toList();
const taskLabels={'PENDING':'در انتظار','OVERDUE':'عقب‌افتاده','AWAITING_APPROVAL':'در انتظار تأیید','COMPLETED':'انجام‌شده','CANCELED':'لغوشده'};
const priorityLabels={'NORMAL':'عادی','IMPORTANT':'مهم','URGENT':'فوری'};
const reminders={0:'بدون یادآوری',15:'۱۵ دقیقه قبل',60:'یک ساعت قبل',1440:'یک روز قبل'};
String taskId() {
  final random=Random.secure();
  final b=List.generate(16,(_)=>random.nextInt(256));
  b[6]=(b[6]&15)|64; b[8]=(b[8]&63)|128;
  final h=b.map((v)=>v.toRadixString(16).padLeft(2,'0')).join();
  return '${h.substring(0,8)}-${h.substring(8,12)}-${h.substring(12,16)}-${h.substring(16,20)}-${h.substring(20)}';
}
// Pharmacy deadlines are shown in Iran time, irrespective of device zone.
DateTime iranNow()=>DateTime.now().toUtc().add(const Duration(hours:3,minutes:30));
String dateLabel(dynamic value) {
  final utc=DateTime.tryParse(value?.toString()??'')?.toUtc();
  if(utc==null)return '—';
  final t=utc.add(const Duration(hours:3,minutes:30));
  final j=Jalali.fromDateTime(t);
  String p(int n)=>n.toString().padLeft(2,'0');
  return '${j.year}/${p(j.month)}/${p(j.day)} ـ ${p(t.hour)}:${p(t.minute)}';
}

class ConnectTasks extends StatefulWidget {
  const ConnectTasks({super.key,required this.request,required this.manager,required this.userId});
  final ConnectRequest request;
  final bool manager;
  final String userId;
  @override
  State<ConnectTasks> createState()=>_ConnectTasksState();
}
class _ConnectTasksState extends State<ConnectTasks> {
  List<Json> _items=[];
  String _filter='OPEN';
  bool _loading=false,_failed=false,_working=false,_hasMore=false;
  String? _cursor;
  Timer? _timer;
  Json? _pendingCreate;
  @override
  void initState(){
    super.initState();
    unawaited(_load());
    _timer=Timer.periodic(const Duration(seconds:20),(_){if(mounted && WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed && !_working) unawaited(_load());});
  }
  @override
  void dispose(){_timer?.cancel();super.dispose();}
  Future<void> _load({bool older=false}) async {
    if(!mounted || _loading || (older && !_hasMore))return;
    setState(()=>_loading=true);
    try{
      // Refresh all loaded pages to avoid stale completed/canceled entries.
      final result=<Json>[];
      String? cursor=older?_cursor:null;
      final pages=older?1:max(1,(_items.length/100).ceil());
      List<Json> page=[];
      for(var i=0;i<pages;i++){
        page=rows(await widget.request('GET','/connect/tasks',query:cursor==null?null:{'before':cursor}));
        result.addAll(page);
        if(page.isNotEmpty)cursor=page.last['id'].toString();
        if(page.length<100)break;
      }
      if(!mounted)return;
      setState((){
        final merged=<String,Json>{if(older) for(final t in _items)t['id'].toString():t,for(final t in result)t['id'].toString():t};
        _items=merged.values.toList();_cursor=cursor;_hasMore=page.length==100;_failed=false;
      });
    }catch(_){if(mounted)setState(()=>_failed=true);}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  void _error(String message){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(message)));}
  Future<void> _create() async {
    if(_working||!widget.manager)return;
    setState(()=>_working=true);
    try{
      if(_pendingCreate==null){
        final users=rows(await widget.request('GET','/connect/users'));
        final groups=rows(await widget.request('GET','/connect/conversations')).where((g)=>g['kind']=='GROUP').toList();
        if(!mounted)return;
        final result=await showDialog<Json>(context:context,builder:(_)=>_TaskEditor(users:users,groups:groups,userId:widget.userId));
        if(!mounted||result==null)return;
        setState(()=>_pendingCreate=result);
      }
      await widget.request('POST','/connect/tasks',body:_pendingCreate);
      if(!mounted)return;
      setState((){_pendingCreate=null;_filter='OPEN';});
      await _load();
    }catch(_){_error(_pendingCreate==null?'دریافت فهرست پرسنل ناموفق بود.':'ثبت وظیفه تأیید نشد. برای تلاش مجدد همان دکمه را بزنید.');}
    finally{if(mounted)setState(()=>_working=false);}
  }
  Future<void> _edit(Json task) async {
    if(_working||!widget.manager)return;
    setState(()=>_working=true);
    try{
      final users=rows(await widget.request('GET','/connect/users'));
      final groups=rows(await widget.request('GET','/connect/conversations')).where((g)=>g['kind']=='GROUP').toList();
      if(!mounted)return;
      final result=await showDialog<Json>(context:context,builder:(_)=>_TaskEditor(users:users,groups:groups,userId:widget.userId,initial:task));
      if(!mounted||result==null)return;
      await widget.request('PUT','/connect/tasks/${task['id']}',body:result);
      await _load();
    }catch(_){_error('ویرایش تأیید نشد. وضعیت و مهلت وظیفه را بررسی کنید.');await _load();}
    finally{if(mounted)setState(()=>_working=false);}
  }
  Future<void> _download(Json task,Json assignment) async {
    if(_working)return;
    setState(()=>_working=true);
    try{
      final result=Json.from(await widget.request('GET','/connect/tasks/${task['id']}/evidence/${assignment['userId']}') as Map);
      final bytes=base64Decode(result['data'].toString());
      if(bytes.isEmpty||bytes.length>5242880)throw StateError('Invalid file');
      if(!mounted)return;
      await SharePlus.instance.share(ShareParams(files:[XFile.fromData(bytes,name:result['fileName'].toString(),mimeType:'application/octet-stream')],fileNameOverrides:[result['fileName'].toString()]));
    }catch(_){_error('دریافت مستند ناموفق بود.');}
    finally{if(mounted)setState(()=>_working=false);}
  }
  Future<void> _act(Json task,String action) async {
    if(_working)return;
    Json? completion;
    bool? ok;
    if(action=='complete'){
      completion=await showDialog<Json>(context:context,builder:(_)=>_CompleteTaskDialog(requiredEvidence:task['requiresEvidence']==true));
      ok=completion!=null;
    }else{
      final labels={'approve':'تأیید نهایی','cancel':'لغو وظیفه'};
      ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:Text(labels[action]!),
        content:Text('وظیفه «${task['title']}»؟'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('انصراف')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تأیید'))],
      ));
    }
    if(ok!=true||!mounted||_working)return;
    setState(()=>_working=true);
    try{
      await widget.request('POST','/connect/tasks/${task['id']}/$action',body:action=='complete'?{...completion!,'revision':task['revision']??0}:null);
      await _load();
    }catch(_){_error('عملیات تأیید نشد. وضعیت وظیفه را دوباره بررسی کنید.');await _load();}
    finally{if(mounted)setState(()=>_working=false);}
  }
  bool _visible(Json t){
    final status=t['status'];
    return _filter=='ALL'||(_filter=='OPEN'&&['PENDING','OVERDUE','AWAITING_APPROVAL'].contains(status))||status==_filter;
  }
  @override
  Widget build(BuildContext context){
    final visible=_items.where(_visible).toList();
    return Directionality(textDirection:TextDirection.rtl,child:Column(children:[
      Padding(padding:const EdgeInsets.symmetric(horizontal:8,vertical:4),child:Row(children:[
        Expanded(child:Text(widget.manager?'مدیریت وظایف':'وظایف من',style:Theme.of(context).textTheme.titleMedium)),
        IconButton(tooltip:'به‌روزرسانی وظایف',onPressed:_loading?null:()=>_load(),icon:const Icon(Icons.refresh)),
        if(widget.manager) FilledButton.icon(onPressed:_working?null:_create,icon:const Icon(Icons.add_task),label:Text(_pendingCreate==null?'وظیفه جدید':'تلاش مجدد ثبت')),
      ])),
      SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
        for(final e in {'OPEN':'باز','OVERDUE':'عقب‌افتاده','AWAITING_APPROVAL':'تأیید مدیر','COMPLETED':'انجام‌شده','ALL':'همه'}.entries)
          Padding(padding:const EdgeInsets.symmetric(horizontal:3),child:ChoiceChip(label:Text(e.value),selected:_filter==e.key,onSelected:(_)=>setState(()=>_filter=e.key))),
      ])),
      if(_loading)const LinearProgressIndicator(),
      if(_failed)const ListTile(leading:Icon(Icons.cloud_off),title:Text('دریافت وظایف ناموفق بود؛ اطلاعات ممکن است قدیمی باشد.')),
      Expanded(child:RefreshIndicator(onRefresh:()=>_load(),child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(8),children:[
        if(visible.isEmpty&&!_loading&&!_failed)const Padding(padding:EdgeInsets.all(24),child:Center(child:Text('وظیفه‌ای برای نمایش وجود ندارد.'))),
        for(final t in visible)_taskCard(t),
        if(_hasMore)TextButton(onPressed:_loading?null:()=>_load(older:true),child:const Text('نمایش وظایف قدیمی‌تر')),
      ]))),
    ]));
  }
  Widget _taskCard(Json t){
    final status=t['status'].toString();
    final color=switch(status){'COMPLETED'=>Colors.green,'OVERDUE'=>Colors.red,'AWAITING_APPROVAL'=>Colors.orange,_=>Theme.of(context).colorScheme.primary};
    final assignees=rows(t['assignments']);
    return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Expanded(child:Text(t['title'].toString(),style:Theme.of(context).textTheme.titleMedium)),Text(taskLabels[status]??status,style:TextStyle(color:color,fontWeight:FontWeight.bold))]),
      if(t['description'].toString().isNotEmpty)Text(t['description'].toString()),
      const SizedBox(height:8),
      Text('مهلت: ${dateLabel(t['dueAt'])} (ایران)'),
      Text('اولویت: ${priorityLabels[t['priority']]??'—'}'),
      Text('روش انجام: ${t['completionMode']=='ANY'?'یک نفر کافی است':'همه مسئولان'}'),
      Text('انجام‌شده: ${t['completedCount']} از ${t['assigneeCount']} نفر'),
      if(t['requiresApproval']==true)const Text('نیازمند تأیید مدیر'),
      if(t['requiresEvidence']==true)const Text('ارسال مستند الزامی است'),
      for(final a in assignees) ListTile(dense:true,contentPadding:EdgeInsets.zero,
        leading:Icon(a['completedAt']==null?Icons.radio_button_unchecked:Icons.check_circle,color:a['completedAt']==null?null:Colors.green),
        title:Text(a['displayName'].toString()),trailing:a['hasEvidence']==true?IconButton(tooltip:'دریافت مستند',onPressed:_working?null:()=>_download(t,a),icon:const Icon(Icons.attach_file)):null,subtitle:a['completedAt']==null?null:Text('${dateLabel(a['completedAt'])}${a['completionNote']==null?'':'\n${a['completionNote']}'}')),
      if(t['approvedAt']!=null)Text('تأیید مدیر: ${dateLabel(t['approvedAt'])}'),
      Wrap(spacing:8,children:[
        if(widget.manager&&t['canEdit']==true)OutlinedButton.icon(onPressed:_working||_failed?null:()=>_edit(t),icon:const Icon(Icons.edit),label:const Text('ویرایش وظیفه')),
        if(t['canComplete']==true)FilledButton.icon(onPressed:_working||_failed?null:()=>_act(t,'complete'),icon:const Icon(Icons.check),label:const Text('انجام شد')),
        if(widget.manager&&status=='AWAITING_APPROVAL')FilledButton(onPressed:_working||_failed?null:()=>_act(t,'approve'),child:const Text('تأیید نهایی')),
        if(widget.manager&&!['CANCELED','COMPLETED'].contains(status))TextButton(onPressed:_working||_failed?null:()=>_act(t,'cancel'),child:const Text('لغو وظیفه')),
      ]),
    ])));
  }
}

class _TaskEditor extends StatefulWidget{
  const _TaskEditor({required this.users,required this.groups,required this.userId,this.initial});
  final Json? initial;
  final List<Json> users,groups;
  final String userId;
  @override
  State<_TaskEditor> createState()=>_TaskEditorState();
}
class _TaskEditorState extends State<_TaskEditor>{
  final _title=TextEditingController(),_description=TextEditingController(),_search=TextEditingController();
  final Set<String> _selected={};
  late Jalali _date;
  late TimeOfDay _time;
  String _priority='NORMAL',_mode='ALL';
  bool _approval=false,_evidence=false;
  int _reminder=0;
  String? _errorText;
  @override
  void initState(){
    super.initState();
    final tomorrow=iranNow().add(const Duration(days:1));
    _date=Jalali.fromDateTime(tomorrow);_time=const TimeOfDay(hour:12,minute:0);
    final task=widget.initial;
    if(task!=null){
      _title.text=task['title'].toString();_description.text=task['description'].toString();
      final due=DateTime.parse(task['dueAt'].toString()).toUtc().add(const Duration(hours:3,minutes:30));
      _date=Jalali.fromDateTime(due);_time=TimeOfDay(hour:due.hour,minute:due.minute);
      _priority=task['priority'].toString();_mode=task['completionMode'].toString();
      _approval=task['requiresApproval']==true;_evidence=task['requiresEvidence']==true;
      _reminder=(task['reminderMinutes'] as num?)?.toInt()??0;
      _selected.addAll(rows(task['assignments']).map((a)=>a['userId'].toString()));
    }
  }
  @override
  void dispose(){_title.dispose();_description.dispose();_search.dispose();super.dispose();}
  Future<void> _pickDate() async {
    final result=await showDialog<Jalali>(context:context,builder:(_)=>_JalaliPicker(initial:_date));
    if(mounted&&result!=null)setState(()=>_date=result);
  }
  Future<void> _pickTime() async{
    final result=await showTimePicker(context:context,initialTime:_time,builder:(ctx,child)=>MediaQuery(data:MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat:true),child:child!));
    if(mounted&&result!=null)setState(()=>_time=result);
  }
  void _submit(){
    final title=_title.text.trim(),description=_description.text.trim();
    final g=_date.toGregorian();
    final due=DateTime.utc(g.year,g.month,g.day,_time.hour,_time.minute).subtract(const Duration(hours:3,minutes:30));
    if(title.isEmpty||title.length>160||description.length>10000||_selected.isEmpty||_selected.length>200||!due.isAfter(DateTime.now().toUtc())){
      setState(()=>_errorText='عنوان، مسئول و مهلت آینده را به‌درستی مشخص کنید.');return;
    }
    Navigator.pop(context,{if(widget.initial==null)'id':taskId() else 'revision':widget.initial!['revision'],'title':title,'description':description,'dueAt':due.toIso8601String(),'priority':_priority,'completionMode':_mode,'requiresApproval':_approval,'requiresEvidence':_evidence,'reminderMinutes':_reminder==0?null:_reminder,'userIds':_selected.toList()});
  }
  @override
  Widget build(BuildContext context){
    final users=[...widget.users,{'id':widget.userId,'displayName':'خودم (مدیر)'}];
    return Directionality(textDirection:TextDirection.rtl,child:AlertDialog(
      title:Text(widget.initial==null?'تعریف وظیفه جدید':'ویرایش وظیفه'),
      content:SizedBox(width:460,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        TextField(controller:_title,maxLength:160,decoration:const InputDecoration(labelText:'عنوان وظیفه')),
        TextField(controller:_description,maxLength:10000,maxLines:3,decoration:const InputDecoration(labelText:'شرح وظیفه')),
        const Text('مهلت انجام (به وقت ایران)'),
        Wrap(spacing:8,children:[OutlinedButton.icon(onPressed:_pickDate,icon:const Icon(Icons.calendar_today),label:Text('${_date.year}/${_date.month}/${_date.day}')),OutlinedButton.icon(onPressed:_pickTime,icon:const Icon(Icons.schedule),label:Text('${_time.hour.toString().padLeft(2,'0')}:${_time.minute.toString().padLeft(2,'0')}'))]),
        const SizedBox(height:8),
        DropdownButtonFormField<String>(initialValue:_priority,decoration:const InputDecoration(labelText:'اولویت'),items:[for(final e in priorityLabels.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],onChanged:(v)=>setState(()=>_priority=v!)),
        DropdownButtonFormField<int>(initialValue:_reminder,decoration:const InputDecoration(labelText:'زمان یادآوری'),items:[for(final e in reminders.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],onChanged:(v)=>setState(()=>_reminder=v!)),
        const SizedBox(height:12),
        Text('مسئولان (${_selected.length} نفر)'),
        if(widget.groups.isNotEmpty)PopupMenuButton<Json>(tooltip:'انتخاب اعضای گروه',onSelected:(group){
          final valid=users.map((u)=>u['id'].toString()).toSet();
          setState(()=>_selected.addAll(rows(group['members']).map((m)=>(m['user'] as Map)['id'].toString()).where(valid.contains)));
        },itemBuilder:(_)=>[for(final group in widget.groups)PopupMenuItem(value:group,child:Text(group['title'].toString()))],child:const Padding(padding:EdgeInsets.symmetric(vertical:10),child:Text('＋ افزودن اعضای یک گروه'))),
        TextField(controller:_search,onChanged:(_)=>setState((){}),decoration:const InputDecoration(hintText:'جستجوی پرسنل',prefixIcon:Icon(Icons.search))),
        for(final u in users.where((u)=>u['displayName'].toString().contains(_search.text.trim())))CheckboxListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text(u['displayName'].toString()),value:_selected.contains(u['id'].toString()),onChanged:(v)=>setState((){if(v==true){_selected.add(u['id'].toString());}else{_selected.remove(u['id'].toString());}})),
        DropdownButtonFormField<String>(initialValue:_mode,decoration:const InputDecoration(labelText:'نحوه انجام'),items:const [DropdownMenuItem(value:'ALL',child:Text('همه افراد انجام دهند')),DropdownMenuItem(value:'ANY',child:Text('انجام توسط یک نفر کافی است'))],onChanged:(v)=>setState(()=>_mode=v!)),
        SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('تأیید نهایی مدیر'),value:_approval,onChanged:(v)=>setState(()=>_approval=v)),
        SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('ارسال مستندات الزامی است'),value:_evidence,onChanged:(v)=>setState(()=>_evidence=v)),
        if(_errorText!=null)Text(_errorText!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('انصراف')),FilledButton(onPressed:_submit,child:const Text('ثبت وظیفه'))],
    ));
  }
}

class _JalaliPicker extends StatefulWidget{
  const _JalaliPicker({required this.initial});
  final Jalali initial;
  @override
  State<_JalaliPicker> createState()=>_JalaliPickerState();
}
class _JalaliPickerState extends State<_JalaliPicker>{
  late int year,month,day;
  @override
  void initState(){super.initState();year=widget.initial.year;month=widget.initial.month;day=widget.initial.day;}
  int get days=>Jalali(year,month,1).monthLength;
  void clampDay(){day=min(day,days);}
  @override
  Widget build(BuildContext context){
    final today=Jalali.fromDateTime(iranNow());
    return AlertDialog(title:const Text('انتخاب تاریخ شمسی'),content:Column(mainAxisSize:MainAxisSize.min,children:[
      DropdownButtonFormField<int>(initialValue:year,decoration:const InputDecoration(labelText:'سال'),items:[for(var y=min(today.year,widget.initial.year);y<=max(today.year+10,widget.initial.year);y++)DropdownMenuItem(value:y,child:Text('$y'))],onChanged:(v)=>setState((){year=v!;clampDay();})),
      DropdownButtonFormField<int>(initialValue:month,decoration:const InputDecoration(labelText:'ماه'),items:[for(var m=1;m<=12;m++)DropdownMenuItem(value:m,child:Text(const ['فروردین','اردیبهشت','خرداد','تیر','مرداد','شهریور','مهر','آبان','آذر','دی','بهمن','اسفند'][m-1]))],onChanged:(v)=>setState((){month=v!;clampDay();})),
      DropdownButtonFormField<int>(key:ValueKey('$year-$month'),initialValue:day,decoration:const InputDecoration(labelText:'روز'),items:[for(var d=1;d<=days;d++)DropdownMenuItem(value:d,child:Text('$d'))],onChanged:(v)=>setState(()=>day=v!)),
    ]),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('انصراف')),FilledButton(onPressed:()=>Navigator.pop(context,Jalali(year,month,day)),child:const Text('انتخاب'))]);
  }
}

class _CompleteTaskDialog extends StatefulWidget {
  const _CompleteTaskDialog({required this.requiredEvidence});
  final bool requiredEvidence;
  @override
  State<_CompleteTaskDialog> createState()=>_CompleteTaskDialogState();
}
class _CompleteTaskDialogState extends State<_CompleteTaskDialog>{
  final _note=TextEditingController();
  PlatformFile? _file;
  bool _busy=false;
  String? _error;
  @override
  void dispose(){_note.dispose();super.dispose();}
  Future<void> _pick() async{
    setState(()=>_busy=true);
    try{
      final result=await FilePicker.platform.pickFiles(withData:true,allowMultiple:false);
      if(!mounted||result==null)return;
      final file=result.files.single;
      if(file.bytes==null||file.size<1||file.size>5242880||file.name.length>200){
        setState(()=>_error='فایل باید حداکثر ۵ مگابایت باشد.');return;
      }
      setState((){_file=file;_error=null;});
    }catch(_){if(mounted)setState(()=>_error='انتخاب فایل ناموفق بود.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override
  Widget build(BuildContext context)=>AlertDialog(title:const Text('ثبت انجام وظیفه'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
    TextField(controller:_note,maxLength:2000,maxLines:3,decoration:const InputDecoration(labelText:'توضیح انجام کار (اختیاری)')),
    OutlinedButton.icon(onPressed:_busy?null:_pick,icon:const Icon(Icons.attach_file),label:Text(widget.requiredEvidence?'پیوست مستند (الزامی)':'پیوست مستند (اختیاری)')),
    if(_file!=null)ListTile(title:Text(_file!.name),trailing:IconButton(onPressed:_busy?null:()=>setState(()=>_file=null),icon:const Icon(Icons.close))),
    if(_error!=null)Text(_error!),
  ])),actions:[TextButton(onPressed:_busy?null:()=>Navigator.pop(context),child:const Text('انصراف')),FilledButton(onPressed:_busy||(widget.requiredEvidence&&_file==null)?null:()=>Navigator.pop(context,{'note':_note.text.trim(),if(_file!=null)'evidence':{'fileName':_file!.name,'data':base64Encode(_file!.bytes!)}}),child:const Text('ثبت انجام کار'))]);
}
