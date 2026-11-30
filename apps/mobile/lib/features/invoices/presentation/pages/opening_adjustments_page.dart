import 'dart:math';
import 'package:flutter/material.dart';
import 'package:shamsi_date/shamsi_date.dart';
import '../../../../shared/widgets/date_picker/financial_date_picker.dart';
import '../../../cheques/presentation/utils/cheque_input_formatters.dart';
import '../../data/manager_invoices_repository.dart';

class OpeningAdjustmentsPage extends StatefulWidget {
  const OpeningAdjustmentsPage({super.key,required this.companyId,required this.companyName,required this.repository});
  final String companyId,companyName;
  final ManagerInvoicesRepository repository;
  @override
  State<OpeningAdjustmentsPage> createState()=>_OpeningAdjustmentsPageState();
}
class _OpeningAdjustmentsPageState extends State<OpeningAdjustmentsPage> {
  late Future<List<Map<String,dynamic>>> _rows;
  @override
  void initState(){super.initState();_refresh();}
  void _refresh(){_rows=widget.repository.openingAdjustments(widget.companyId);}
  String _date(Object? raw){
    final d=DateTime.tryParse(raw?.toString()??'');
    if(d==null)return '—';
    return _jalali(Jalali.fromDateTime(d));
  }
  Future<void> _add()async{
    final result=await showDialog<bool>(context:context,barrierDismissible:false,
      builder:(_)=>_AdjustmentDialog(companyId:widget.companyId,repository:widget.repository));
    if(mounted && result==true)setState(_refresh);
  }
  @override
  Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,child:Scaffold(
    appBar:AppBar(title:Text('اصلاح مانده ${widget.companyName}')),
    body:Column(children:[
      const Padding(padding:EdgeInsets.all(12),child:Text('فقط اختلاف مانده تأییدشده با مانده ثبت‌شده را وارد کنید. این سند پرداخت نیست و وضعیت فاکتورها را تغییر نمی‌دهد. برای اصلاح سند اشتباه، سند معکوس ثبت کنید.')),
      FilledButton.icon(onPressed:_add,icon:const Icon(Icons.add),label:const Text('ثبت اصلاح مانده')),
      Expanded(child:FutureBuilder<List<Map<String,dynamic>>>(future:_rows,builder:(context,snapshot){
        if(snapshot.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
        if(snapshot.hasError)return Center(child:TextButton(onPressed:()=>setState(_refresh),child:const Text('خطا در دریافت؛ تلاش مجدد')));
        final rows=snapshot.data??[];
        if(rows.isEmpty)return const Center(child:Text('سند اصلاح مانده ثبت نشده است.'));
        return ListView.builder(itemCount:rows.length,itemBuilder:(context,i){
          final row=rows[i];
          final amount=row['amount'].toString();
          return Card(child:ListTile(
            title:Text('${amount.startsWith('-')?'کاهش':'افزایش'} بدهی: ${_group(amount)} ریال'),
            subtitle:Text('${_date(row['effectiveDate'])}\n${row['reason']}'),
          ));
        });
      })),
    ]),
  ));
}
String _jalali(Jalali j)=>'${j.year}/${j.month.toString().padLeft(2,'0')}/${j.day.toString().padLeft(2,'0')}';
String _group(String raw){
  final parts=raw.split('.');
  return parts.first.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'),(_)=>',')+(parts.length>1?'.${parts[1]}':'');
}
String _uuid(){
  final random=Random.secure();
  final bytes=List.generate(16,(_)=>random.nextInt(256));
  bytes[6]=(bytes[6]&15)|64;bytes[8]=(bytes[8]&63)|128;
  final h=bytes.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();
  return '${h.substring(0,8)}-${h.substring(8,12)}-${h.substring(12,16)}-${h.substring(16,20)}-${h.substring(20)}';
}
class _AdjustmentDialog extends StatefulWidget{
  const _AdjustmentDialog({required this.companyId,required this.repository});
  final String companyId;
  final ManagerInvoicesRepository repository;
  @override
  State<_AdjustmentDialog> createState()=>_AdjustmentDialogState();
}
class _AdjustmentDialogState extends State<_AdjustmentDialog>{
  final _amount=TextEditingController(),_reason=TextEditingController();
  Jalali _date=Jalali.now();
  bool _decrease=true,_saving=false;
  Map<String,dynamic>? _pending;
  String? _error;
  @override
  void dispose(){_amount.dispose();_reason.dispose();super.dispose();}
  Future<void> _submit()async{
    if(_saving)return;
    if(_pending==null){
      final amount=_amount.text.replaceAll(',','');
      if(!RegExp(r'^\d{1,16}$').hasMatch(amount)||BigInt.parse(amount)<=BigInt.zero||_reason.text.trim().isEmpty){
        setState(()=>_error='مبلغ مثبت و دلیل اصلاح را وارد کنید.');return;
      }
      final date=_date.toDateTime();
      final iso='${date.year.toString().padLeft(4,'0')}-${date.month.toString().padLeft(2,'0')}-${date.day.toString().padLeft(2,'0')}';
      if(date.isAfter(Jalali.now().toDateTime())){setState(()=>_error='تاریخ آینده مجاز نیست.');return;}
      final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('تأیید سند اصلاح مانده'),
        content:Text('${_decrease?'کاهش':'افزایش'} بدهی به مبلغ ${_group(amount)} ریال در تاریخ ${_jalali(_date)}؛ این سند پرداخت نیست.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('انصراف')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تأیید'))],
      ));
      if(!mounted||confirmed!=true)return;
      _pending={'id':_uuid(),'effectiveDate':iso,'amount':_decrease?'-$amount':amount,'reason':_reason.text.trim()};
    }
    setState((){_saving=true;_error=null;});
    try{
      await widget.repository.createOpeningAdjustment(widget.companyId,_pending!);
      if(mounted)Navigator.pop(context,true);
    }catch(_){if(mounted)setState((){_saving=false;_error='نتیجه ثبت تأیید نشد. همان درخواست را دوباره بررسی کنید یا از عملیات ناتمام پیگیری کنید.';});}
  }
  @override
  Widget build(BuildContext context)=>PopScope(canPop:!_saving,child:AlertDialog(
    title:const Text('اصلاح مانده حساب'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      DropdownButton<bool>(value:_decrease,isExpanded:true,items:const [
        DropdownMenuItem(value:true,child:Text('کاهش بدهی')),
        DropdownMenuItem(value:false,child:Text('افزایش بدهی')),
      ],onChanged:_pending!=null?null:(v){if(v!=null)setState(()=>_decrease=v);}),
      TextField(controller:_amount,enabled:_pending==null,keyboardType:TextInputType.number,
        inputFormatters:const [ChequeAmountFormatter()],decoration:const InputDecoration(labelText:'اختلاف مانده (ریال)')),
      OutlinedButton.icon(onPressed:_pending!=null?null:()async{
        final d=await pickFinancialDate(context,_date);
        if(mounted&&d!=null)setState(()=>_date=d);
      },icon:const Icon(Icons.calendar_month),label:Text(_jalali(_date))),
      TextField(controller:_reason,enabled:_pending==null,maxLength:1000,decoration:const InputDecoration(labelText:'دلیل اصلاح (الزامی)')),
      if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    ])),
    actions:[TextButton(onPressed:_saving?null:()=>Navigator.pop(context,false),child:const Text('بستن')),
      FilledButton(onPressed:_saving?null:_submit,child:Text(_pending==null?'ثبت سند':'بررسی مجدد'))],
  ));
}
