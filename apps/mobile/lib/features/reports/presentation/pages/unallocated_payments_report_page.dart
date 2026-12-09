import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shamsi_date/shamsi_date.dart';
import 'package:excel/excel.dart' as xls;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../../../core/utils/uuid_v4.dart';
import '../../../../shared/widgets/date_picker/financial_date_picker.dart';
import '../../../settings/presentation/providers/communication_settings_provider.dart';
import '../../../invoices/data/manager_invoices_repository.dart';
import '../../../invoices/presentation/pages/financial_recovery_page.dart';

final _scale=BigInt.from(10000);
BigInt _units(Object? value){
  final text=value.toString().replaceAll(',','').trim();
  final m=RegExp(r'^([0-9]+)(?:\.([0-9]{1,4}))?$').firstMatch(text);
  if(m==null)throw const FormatException('Invalid amount.');
  return BigInt.parse(m.group(1)!)*_scale+BigInt.parse((m.group(2)??'').padRight(4,'0'));
}
String _decimal(BigInt units){
  final whole=units~/_scale;
  final fraction=(units%_scale).toString().padLeft(4,'0').replaceFirst(RegExp(r'0+$'),'');
  return fraction.isEmpty?'$whole':'$whole.$fraction';
}
String _money(BigInt units){
  final text=_decimal(units).split('.');
  return text[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'),(_)=>',')+(text.length==2?'.${text[1]}':'');
}
num _apiAmount(BigInt units){
  final text=_decimal(units);
  final number=num.parse(text);
  if(_units(number.toString())!=units)throw const FormatException('Amount cannot be sent without precision loss.');
  return number;
}
String _date(Object? value){
  final raw=value?.toString()??'';
  if(RegExp(r'^1\d{3}/\d{2}/\d{2}$').hasMatch(raw))return raw;
  final d=DateTime.tryParse(raw);
  if(d==null)return '—';
  // Financial timestamps are stored as civil dates or UTC timestamps.
  final j=Jalali.fromDateTime(d.isUtc?d.add(const Duration(hours:3,minutes:30)):d);
  return '${j.year}/${j.month.toString().padLeft(2,'0')}/${j.day.toString().padLeft(2,'0')}';
}
String _company(Map<String,dynamic> row)=>(row['company'] as Map)['name'].toString();
String _companyId(Map<String,dynamic> row)=>(row['company'] as Map)['id'].toString();
String _kind(Map<String,dynamic> row)=>row['kind']=='CHEQUE'?'چک':'واریز';
List<Map<String,dynamic>> _maps(Object? v)=>(v as List).map((r)=>Map<String,dynamic>.from(r as Map)).toList();

class UnallocatedPaymentsReportPage extends ConsumerStatefulWidget{
  const UnallocatedPaymentsReportPage({super.key});
  @override
  ConsumerState<UnallocatedPaymentsReportPage> createState()=>_UnallocatedPaymentsReportPageState();
}
class _UnallocatedPaymentsReportPageState extends ConsumerState<UnallocatedPaymentsReportPage>{
  ManagerInvoicesRepository get _repo=>ManagerInvoicesRepository(ref.read(apiClientProvider));
  List<Map<String,dynamic>> _rows=[];
  bool _loading=true,_exporting=false;
  String? _error,_companyFilter;
  String _type='ALL',_query='';
  int? _year;
  Jalali? _from,_to;
  bool _largest=false;
  @override
  void initState(){super.initState();Future.microtask(_load);}
  Future<void> _load() async {
    if(!mounted)return;
    setState((){_loading=true;_error=null;});
    try{
      final rows=await _repo.unallocatedPayments();
      if(mounted)setState((){_rows=rows;_loading=false;});
    }catch(_){if(mounted)setState((){_loading=false;_error='دریافت گزارش از سرور انجام نشد.';});}
  }
  List<Map<String,dynamic>> get _visible{
    final rows=_rows.where((r){
      final d=_date(r['date']);
      if(_type!='ALL'&&r['kind']!=_type)return false;
      if(_companyFilter!=null&&_companyId(r)!=_companyFilter)return false;
      if(_year!=null&&!d.startsWith('$_year/'))return false;
      if(_from!=null&&d.compareTo(_date(_from!.toDateTime().toIso8601String()))<0)return false;
      if(_to!=null&&d.compareTo(_date(_to!.toDateTime().toIso8601String()))>0)return false;
      return '${_company(r)} ${r['reference']??''}'.contains(_query);
    }).toList();
    if(_largest)rows.sort((a,b)=>_units(b['available']).compareTo(_units(a['available'])));
    return rows;
  }
  BigInt _sum(Iterable<Map<String,dynamic>> rows)=>rows.fold(BigInt.zero,(s,r)=>s+_units(r['available']));
  Future<void> _pick(bool start) async{
    final date=await pickFinancialDate(context,(start?_from:_to)??Jalali.now());
    if(!mounted||date==null)return;
    if(start&&_to!=null&&date.toDateTime().isAfter(_to!.toDateTime())||!start&&_from!=null&&date.toDateTime().isBefore(_from!.toDateTime())){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('بازه تاریخ نامعتبر است.')));return;
    }
    setState((){if(start){_from=date;}else{_to=date;}});
  }
  Future<void> _open(Map<String,dynamic> row) async {
    await Navigator.of(context).push(MaterialPageRoute(builder:(_)=>_AllocatePaymentPage(repository:_repo,row:row)));
    if(mounted)await _load();
  }
  Future<void> _export(bool pdf) async {
    final rows=_visible;
    if(rows.isEmpty||_exporting)return;
    setState(()=>_exporting=true);
    try{
      const headers=['شرکت','نوع','مرجع','تاریخ پرداخت','سررسید','مبلغ اولیه (ریال)','تخصیص (ریال)','اعتبار (ریال)'];
      List<String> cells(Map<String,dynamic> r)=>[_company(r),_kind(r),r['reference']?.toString()??'—',_date(r['date']),_date(r['dueDate']),_decimal(_units(r['amount'])),_decimal(_units(r['allocated'])),_decimal(_units(r['available']))];
      final data=rows.map(cells).toList();
      final List<int> bytes;
      if(pdf){
        final font=pw.Font.ttf(await rootBundle.load('assets/fonts/Vazirmatn-Regular.ttf'));
        final bold=pw.Font.ttf(await rootBundle.load('assets/fonts/Vazirmatn-Bold.ttf'));
        final doc=pw.Document(theme:pw.ThemeData.withFont(base:font,bold:bold));
        doc.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4.landscape,textDirection:pw.TextDirection.rtl,maxPages:300,build:(_)=>[
          pw.Text('گزارش پرداخت‌های تخصیص‌نیافته',style:pw.TextStyle(font:bold,fontSize:18)),
          pw.Text('جمع اعتبار: ${_money(_sum(rows))} ریال'),
          pw.SizedBox(height:8),
          pw.TableHelper.fromTextArray(headers:headers,data:data,cellStyle:const pw.TextStyle(fontSize:8),headerStyle:pw.TextStyle(font:bold,fontSize:8),headerDecoration:const pw.BoxDecoration(color:PdfColors.grey200),cellAlignment:pw.Alignment.centerRight),
        ]));
        bytes=await doc.save();
      }else{
        final excel=xls.Excel.createExcel();
        final sheet=excel[excel.getDefaultSheet()??'Sheet1']..isRTL=true;
        sheet.appendRow(headers.map(xls.TextCellValue.new).toList());
        for(final row in data){
          sheet.appendRow([for(var i=0;i<row.length;i++) if(i<5)xls.TextCellValue(row[i]) else if(int.tryParse(row[i])!=null)xls.IntCellValue(int.parse(row[i])) else xls.DoubleCellValue(double.parse(row[i]))]);
        }
        sheet.appendRow([xls.TextCellValue('جمع اعتبار (ریال)'),xls.TextCellValue(_decimal(_sum(rows)))]);
        bytes=excel.encode()!;
      }
      final dir=await getTemporaryDirectory();
      final file=File('${dir.path}/unallocated_payments_${DateTime.now().millisecondsSinceEpoch}.${pdf?'pdf':'xlsx'}');
      await file.writeAsBytes(bytes,flush:true);
      await SharePlus.instance.share(ShareParams(files:[XFile(file.path)],title:'گزارش پرداخت‌های تخصیص‌نیافته'));
    }catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('ساخت خروجی ناموفق بود.')));}
    finally{if(mounted)setState(()=>_exporting=false);}
  }
  @override
  Widget build(BuildContext context){
    final rows=_visible;
    final companies=<String,String>{for(final r in _rows)_companyId(r):_company(r)};
    final years=_rows.map((r)=>int.tryParse(_date(r['date']).split('/').first)).whereType<int>().toSet().toList()..sort((a,b)=>b.compareTo(a));
    return Directionality(textDirection:TextDirection.rtl,child:Scaffold(
      appBar:AppBar(title:const Text('پرداخت‌های تخصیص‌نیافته'),actions:[
        IconButton(onPressed:_loading?null:_load,icon:const Icon(Icons.refresh)),
        IconButton(onPressed:()async{await Navigator.push(context,MaterialPageRoute(builder:(_)=>FinancialRecoveryPage(repository:_repo)));if(mounted)await _load();},icon:const Icon(Icons.restore),tooltip:'بازیابی مالی'),
        PopupMenuButton<bool>(enabled:!_loading&&!_exporting&&_error==null&&rows.isNotEmpty,onSelected:_export,itemBuilder:(_)=>const [PopupMenuItem(value:false,child:Text('خروجی Excel')),PopupMenuItem(value:true,child:Text('خروجی PDF'))]),
      ]),
      body:_loading?const Center(child:CircularProgressIndicator()):_error!=null?Center(child:TextButton(onPressed:_load,child:Text(_error!))):RefreshIndicator(onRefresh:_load,child:ListView(padding:const EdgeInsets.all(12),children:[
        Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          const Text('مجموع اعتبار تخصیص‌نیافته (ریال)'),
          Text(_money(_sum(rows)),style:const TextStyle(fontSize:25,fontWeight:FontWeight.bold)),
          Text('چک: ${_money(_sum(rows.where((r)=>r['kind']=='CHEQUE')))}',style:const TextStyle(color:Color(0xFF258B78))),
          Text('واریز: ${_money(_sum(rows.where((r)=>r['kind']=='CASH')))}',style:const TextStyle(color:Color(0xFFD39A44))),
          Text('${rows.length} پرداخت'),
        ]))),
        Wrap(spacing:8,children:[for(final v in ['ALL','CHEQUE','CASH'])ChoiceChip(label:Text(v=='ALL'?'همه':v=='CHEQUE'?'چک':'واریز'),selected:_type==v,onSelected:(_)=>setState(()=>_type=v))]),
        TextField(decoration:const InputDecoration(labelText:'جستجوی شرکت یا شماره پرداخت',prefixIcon:Icon(Icons.search)),onChanged:(v)=>setState(()=>_query=v.trim())),
        DropdownButton<String>(isExpanded:true,value:companies.containsKey(_companyFilter)?_companyFilter:null,hint:const Text('همه شرکت‌ها'),items:[const DropdownMenuItem<String>(value:null,child:Text('همه شرکت‌ها')),for(final e in companies.entries)DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))],onChanged:(v)=>setState(()=>_companyFilter=v)),
        DropdownButton<int>(isExpanded:true,value:_year,hint:const Text('همه سال‌های مالی'),items:[const DropdownMenuItem<int>(value:null,child:Text('همه سال‌های مالی')),for(final y in years)DropdownMenuItem(value:y,child:Text('$y'))],onChanged:(v)=>setState(()=>_year=v)),
        Row(children:[Expanded(child:TextButton(onPressed:()=>_pick(true),child:Text(_from==null?'از تاریخ':_date(_from!.toDateTime().toIso8601String())))),Expanded(child:TextButton(onPressed:()=>_pick(false),child:Text(_to==null?'تا تاریخ':_date(_to!.toDateTime().toIso8601String())))),IconButton(onPressed:()=>setState((){_from=null;_to=null;}),icon:const Icon(Icons.clear))]),
        SwitchListTile(title:const Text('مرتب‌سازی بر اساس بیشترین اعتبار'),value:_largest,onChanged:(v)=>setState(()=>_largest=v)),
        if(rows.isEmpty)const Center(child:Padding(padding:EdgeInsets.all(24),child:Text('پرداخت تخصیص‌نیافته‌ای در این محدوده نیست.'))),
        for(final r in rows)Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          ListTile(contentPadding:EdgeInsets.zero,leading:Icon(r['kind']=='CHEQUE'?Icons.receipt_long:Icons.payments_outlined,color:r['kind']=='CHEQUE'?const Color(0xFF258B78):const Color(0xFFD39A44)),title:Text(_company(r)),subtitle:Text('${_kind(r)} ${r['reference']??''} | ${_date(r['date'])}')),
          Text('مبلغ اولیه: ${_money(_units(r['amount']))} ریال'),
          Text('تخصیص: ${_money(_units(r['allocated']))} ریال'),
          LinearProgressIndicator(value:(_units(r['allocated']).toDouble()/_units(r['amount']).toDouble()).clamp(0.0,1.0).toDouble(),color:const Color(0xFF258B78)),
          const SizedBox(height:8),
          Text('اعتبار: ${_money(_units(r['available']))} ریال',style:const TextStyle(fontSize:18,fontWeight:FontWeight.bold,color:Color(0xFFD39A44))),
          FilledButton.icon(onPressed:()=>_open(r),icon:const Icon(Icons.link),label:const Text('اتصال به فاکتورها')),
        ]))),
      ])),
    ));
  }
}

class _AllocatePaymentPage extends ConsumerStatefulWidget{
  const _AllocatePaymentPage({required this.repository,required this.row});
  final ManagerInvoicesRepository repository;
  final Map<String,dynamic> row;
  @override
  ConsumerState<_AllocatePaymentPage> createState()=>_AllocatePaymentPageState();
}
class _AllocatePaymentPageState extends ConsumerState<_AllocatePaymentPage>{
  final _selected=<String,BigInt>{};
  List<Map<String,dynamic>> _invoices=[],_history=[];
  BigInt _available=BigInt.zero;
  bool _loading=true,_saving=false,_uncertain=false;
  String? _error;
  BigInt get _total=>_selected.values.fold(BigInt.zero,(s,v)=>s+v);
  @override
  void initState(){super.initState();Future.microtask(_load);}
  Future<void> _load()async{
    try{
      final result=await widget.repository.unallocatedPaymentDetails(widget.row['kind'] as String,widget.row['paymentId'] as String);
      if(result['companyId']!=_companyId(widget.row))throw StateError('Company changed.');
      if(mounted)setState((){_available=_units(result['available']);_invoices=_maps(result['invoices']);_history=_maps(result['history']);_selected.clear();_loading=false;_error=null;});
    }catch(_){if(mounted)setState((){_loading=false;_error='اعتبار یا فاکتورهای شرکت قابل دریافت نیست.';});}
  }
  BigInt _min(BigInt a,BigInt b)=>a<b?a:b;
  void _auto(){
    var left=_available;
    setState((){
      _selected.clear();
      for(final r in _invoices){
        if(left<=BigInt.zero||_selected.length>=200)break;
        final amount=_min(left,_units(r['remainingAmount']));
        if(amount>BigInt.zero){_selected[r['id'] as String]=amount;left-=amount;}
      }
    });
  }
  Future<void> _edit(Map<String,dynamic> row)async{
    final id=row['id'] as String;
    final max=_min(_units(row['remainingAmount']),_available-_total+(_selected[id]??BigInt.zero));
    if(max<=BigInt.zero)return;
    final c=TextEditingController(text:_decimal(_selected[id]??max));
    final key=GlobalKey<FormState>();
    final amount=await showDialog<BigInt>(context:context,builder:(ctx)=>AlertDialog(title:const Text('مبلغ تخصیص (ریال)'),content:Form(key:key,child:TextFormField(controller:c,keyboardType:const TextInputType.numberWithOptions(decimal:true),inputFormatters:[FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],decoration:InputDecoration(helperText:'حداکثر: ${_money(max)}'),validator:(v){try{final a=_units(v);if(a<=BigInt.zero||a>max)return 'مبلغ خارج از محدوده است.';return null;}catch(_){return 'مبلغ نامعتبر است.';}})),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('انصراف')),FilledButton(onPressed:(){if(key.currentState!.validate())Navigator.pop(ctx,_units(c.text));},child:const Text('تأیید'))]));
    c.dispose();
    if(mounted&&amount!=null&&(_selected.containsKey(id)||_selected.length<200))setState(()=>_selected[id]=amount);
  }
  Future<void> _submit()async{
    if(_saving||_uncertain||_total<=BigInt.zero||_total>_available||_selected.length>200)return;
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('تأیید تخصیص'),content:Text('${_money(_total)} ریال از پرداخت موجود به ${_selected.length} فاکتور متصل می‌شود. هیچ پرداخت جدیدی ایجاد نمی‌شود.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('انصراف')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('ثبت تخصیص'))]));
    if(yes!=true||!mounted)return;
    setState(()=>_saving=true);
    try{
      if(await widget.repository.recovery.pending()!=null)throw StateError('Unresolved financial request.');
      final body=<String,dynamic>{'requestId':generateUuidV4(),'invoiceIds':_selected.keys.toList(),'allocationOrder':'MANUAL','manualAllocations':[for(final e in _selected.entries){'invoiceId':e.key,'amount':_apiAmount(e.value)}],'existingPayments':[{'paymentId':widget.row['paymentId'],'kind':widget.row['kind'],'amount':_apiAmount(_total)}]};
      await widget.repository.createSettlement(body);
      if(!mounted)return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تخصیص ثبت شد؛ پرداخت جدید ایجاد نشد.')));
      Navigator.pop(context,true);
    }catch(_){
      if(mounted)setState(()=>_uncertain=true);
    }finally{if(mounted)setState(()=>_saving=false);}
  }
  @override
  Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,child:PopScope(canPop:!_saving,child:Scaffold(
    appBar:AppBar(title:Text(_company(widget.row)),automaticallyImplyLeading:!_saving),
    body:_loading?const Center(child:CircularProgressIndicator()):_error!=null?Center(child:Text(_error!)):Column(children:[
      Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('اعتبار پرداخت: ${_money(_available)} ریال',style:const TextStyle(fontSize:18,fontWeight:FontWeight.bold)),
        Text('تخصیص انتخابی: ${_money(_total)} | باقی‌مانده: ${_money(_available-_total)} ریال'),
        if(_available>BigInt.zero)LinearProgressIndicator(value:(_total.toDouble()/_available.toDouble()).clamp(0.0,1.0).toDouble(),color:const Color(0xFF258B78)),
        if(_uncertain)...[const Text('نتیجه قطعی نیست؛ قبل از تخصیص جدید، مرکز بازیابی مالی را بررسی کنید.'),TextButton(onPressed:()async{await Navigator.push(context,MaterialPageRoute(builder:(_)=>FinancialRecoveryPage(repository:widget.repository)));if(mounted)Navigator.pop(context);},child:const Text('مرکز بازیابی مالی'))],
        if(!_uncertain)Row(children:[Expanded(child:OutlinedButton(onPressed:_saving?null:_auto,child:const Text('تخصیص قدیمی‌ترین سررسید'))),TextButton(onPressed:_saving?null:()=>setState(()=>_selected.clear()),child:const Text('پاک کردن انتخاب'))]),
      ]))),
      Expanded(child:ListView(padding:const EdgeInsets.all(12),children:[
        if(_history.isNotEmpty)ExpansionTile(title:const Text('سوابق تخصیص همین پرداخت'),children:[for(final h in _history)ListTile(title:Text('فاکتور ${h['invoiceNumber']??h['invoiceId']}'),subtitle:Text('${_date(h['invoiceDate'])} | ${_money(_units(h['amount']))} ریال'))]),
        if(_invoices.isEmpty)const Text('فاکتور دارای مانده برای این شرکت وجود ندارد.'),
        for(final r in _invoices)Card(child:CheckboxListTile(value:_selected.containsKey(r['id']),onChanged:_saving||_uncertain?null:(v){
          final id=r['id'] as String;
          setState((){if(v==false){_selected.remove(id);}else if(_selected.length<200){final a=_min(_available-_total,_units(r['remainingAmount']));if(a>BigInt.zero)_selected[id]=a;}});
        },title:Text('فاکتور ${r['invoiceNumber']??r['id']}'),subtitle:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('تاریخ: ${_date(r['invoiceDate'])} | سررسید: ${_date(r['dueDate'])}'),
          Text('مانده: ${_money(_units(r['remainingAmount']))} ریال'),
          if(_selected.containsKey(r['id']))TextButton(onPressed:_saving||_uncertain?null:()=>_edit(r),child:Text('تخصیص: ${_money(_selected[r['id']]!)} ریال — ویرایش')),
        ]))),
      ])),
      SafeArea(child:Padding(padding:const EdgeInsets.all(12),child:SizedBox(width:double.infinity,child:FilledButton(onPressed:_saving||_uncertain||_total<=BigInt.zero||_total>_available?null:_submit,child:Text(_saving?'در حال ثبت...':'ثبت تخصیص پرداخت موجود'))))),
    ]),
  )));
}
