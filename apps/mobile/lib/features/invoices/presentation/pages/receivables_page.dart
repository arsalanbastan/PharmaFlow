import 'dart:math';
import 'package:flutter/material.dart';
import 'package:shamsi_date/shamsi_date.dart';
import '../../data/manager_invoices_repository.dart';

class ReceivablesPage extends StatefulWidget {
  const ReceivablesPage({super.key, required this.companyId, required this.companyName, required this.repository});
  final String companyId;
  final String companyName;
  final ManagerInvoicesRepository repository;
  @override
  State<ReceivablesPage> createState() => _ReceivablesPageState();
}

class _ReceivablesPageState extends State<ReceivablesPage> {
  late Future<List<Map<String,dynamic>>> _entries;
  bool _changed = false;
  @override
  void initState() {
    super.initState();
    _entries = widget.repository.receivableEntries(widget.companyId);
  }
  String _uuid() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final h = bytes.map((b) => b.toRadixString(16).padLeft(2,'0')).join();
    return '${h.substring(0,8)}-${h.substring(8,12)}-${h.substring(12,16)}-${h.substring(16,20)}-${h.substring(20)}';
  }
  String _date(dynamic raw) {
    final date = DateTime.tryParse(raw?.toString() ?? '');
    if (date == null) return '—';
    final j = Jalali.fromDateTime(date);
    return '${j.year}/${j.month.toString().padLeft(2,'0')}/${j.day.toString().padLeft(2,'0')}';
  }
  Future<void> _add(String kind) async {
    final result = await showDialog<bool>(context: context, barrierDismissible: false,
      builder: (_) => _EntryDialog(kind: kind, id: _uuid(), companyId: widget.companyId, repository: widget.repository));
    if (result == true && mounted) {
      setState(() { _changed = true; _entries = widget.repository.receivableEntries(widget.companyId); });
    }
  }
  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: Text('دفتر مطالبات ${widget.companyName}'),
      leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context,_changed))),
    body: Column(children: [
      const Padding(padding: EdgeInsets.all(12), child: Text('اسناد دستی، فروش نسیه شرکتی و تهاتر؛ فروش‌های قدیمی خودکار وارد نشده‌اند.')),
      Wrap(spacing: 8, children: [
        FilledButton(onPressed: () => _add('RECEIVABLE'), child: const Text('ثبت مطالبه')),
        OutlinedButton(onPressed: () => _add('RECEIPT'), child: const Text('ثبت دریافت وجه')),
      ]),
      Expanded(child: FutureBuilder<List<Map<String,dynamic>>>(future: _entries, builder: (context,snapshot) {
        if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return Center(child: TextButton(onPressed: () => setState(() => _entries = widget.repository.receivableEntries(widget.companyId)), child: const Text('خطا در دریافت؛ تلاش مجدد')));
        final rows = snapshot.data ?? [];
        if (rows.isEmpty) return const Center(child: Text('سندی ثبت نشده است.'));
        return ListView.builder(itemCount: rows.length, itemBuilder: (_,i) {
          final row = rows[i];
          return Card(child: ListTile(
            title: Text(switch(row['kind']) {'RECEIVABLE'=>'مطالبه','OFFSET'=>'تهاتر',_=>'دریافت وجه'}),
            subtitle: Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text('${_date(row['effectiveDate'])} | ${row['reference']}\n${row['description']}'),
              for(final allocation in (row['allocations'] as List? ?? []))
                Text('فاکتور ${allocation['invoice']['invoiceNumber'] ?? allocation['invoice']['arsenFactorId']} — ${allocation['amount']} ریال'),
            ]),
            trailing: Text('${row['amount']} ریال'),
          ));
        });
      })),
    ]),
  ));
}

class _EntryDialog extends StatefulWidget {
  const _EntryDialog({required this.kind, required this.id, required this.companyId, required this.repository});
  final String kind, id, companyId;
  final ManagerInvoicesRepository repository;
  @override
  State<_EntryDialog> createState() => _EntryDialogState();
}
class _EntryDialogState extends State<_EntryDialog> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  final _description = TextEditingController();
  final _date = TextEditingController();
  bool _saving = false;
  Map<String,dynamic>? _pending;
  String? _error;
  @override
  void initState() {
    super.initState();
    final j = Jalali.now();
    _date.text = '${j.year}/${j.month.toString().padLeft(2,'0')}/${j.day.toString().padLeft(2,'0')}';
  }
  @override
  void dispose() {
    for (final c in [_amount,_reference,_description,_date]) { c.dispose(); }
    super.dispose();
  }
  String _normalize(String value) {
    for (var i=0;i<10;i++) {
      value = value.replaceAll(String.fromCharCode(1776+i),'$i').replaceAll(String.fromCharCode(1632+i),'$i');
    }
    return value.trim();
  }
  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    _pending ??= {'id':widget.id,'kind':widget.kind,'amount':_normalize(_amount.text).replaceAll(',',''),
      'effectiveDate':_normalize(_date.text),'reference':_reference.text.trim(),'description':_description.text.trim()};
    setState(() { _saving=true; _error=null; });
    try {
      await widget.repository.createReceivableEntry(widget.companyId,_pending!);
      if (mounted) Navigator.pop(context,true);
    } catch (_) {
      if (mounted) setState(() { _saving=false; _error='نتیجه ثبت تأیید نشد؛ همان درخواست را مجدداً بررسی کنید یا قبل از ثبت جدید دفتر را بازخوانی کنید.'; });
    }
  }
  @override
  Widget build(BuildContext context) => PopScope(canPop: !_saving, child: AlertDialog(
    title: Text(widget.kind=='RECEIVABLE'?'ثبت مطالبه':'ثبت دریافت وجه'),
    content: SingleChildScrollView(child: Form(key:_form,child:Column(mainAxisSize:MainAxisSize.min,children:[
      TextFormField(controller:_amount,enabled:_pending==null,keyboardType:TextInputType.number,
        decoration:const InputDecoration(labelText:'مبلغ (ریال)'),validator:(v){
          final a=_normalize(v??'').replaceAll(',','');
          return RegExp(r'^\d{1,16}$').hasMatch(a) && BigInt.parse(a)>BigInt.zero ? null:'مبلغ مثبت وارد کنید';
        }),
      TextFormField(controller:_date,enabled:_pending==null,decoration:const InputDecoration(labelText:'تاریخ شمسی (سال/ماه/روز)'),validator:(v)=>RegExp(r'^\d{4}/\d{1,2}/\d{1,2}$').hasMatch(_normalize(v??''))?null:'تاریخ را بررسی کنید'),
      TextFormField(controller:_reference,enabled:_pending==null,maxLength:200,decoration:const InputDecoration(labelText:'شماره مرجع / پیگیری'),validator:(v)=>v==null||v.trim().isEmpty?'الزامی':null),
      TextFormField(controller:_description,enabled:_pending==null,maxLength:1000,decoration:const InputDecoration(labelText:'شرح عملیات'),validator:(v)=>v==null||v.trim().isEmpty?'الزامی':null),
      if (_error!=null) Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    ]))),
    actions:[
      TextButton(onPressed:_saving?null:()=>Navigator.pop(context,false),child:const Text('بستن')),
      FilledButton(onPressed:_saving?null:_submit,child:Text(_pending==null?'ثبت':'بررسی مجدد')),
    ],
  ));
}
