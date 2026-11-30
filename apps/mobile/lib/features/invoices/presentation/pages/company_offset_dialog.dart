import 'dart:math';
import 'package:flutter/material.dart';
import 'package:shamsi_date/shamsi_date.dart';
import '../../data/manager_invoices_repository.dart';

class CompanyOffsetDialog extends StatefulWidget {
  const CompanyOffsetDialog({super.key, required this.companyId, required this.companyName,
    required this.invoiceIds, required this.payableUnits, required this.receivableUnits,
    required this.limitUnits, required this.repository});
  final String companyId, companyName;
  final List<String> invoiceIds;
  final BigInt payableUnits, receivableUnits, limitUnits;
  final ManagerInvoicesRepository repository;
  @override
  State<CompanyOffsetDialog> createState() => _CompanyOffsetDialogState();
}

class _CompanyOffsetDialogState extends State<CompanyOffsetDialog> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  final _description = TextEditingController();
  late final String _id = _uuid();
  late final Jalali _today = Jalali.now();
  Map<String,dynamic>? _pending;
  bool _saving = false;
  String? _error;
  String _uuid() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final h = bytes.map((b) => b.toRadixString(16).padLeft(2,'0')).join();
    return '${h.substring(0,8)}-${h.substring(8,12)}-${h.substring(12,16)}-${h.substring(16,20)}-${h.substring(20)}';
  }
  BigInt get _scale => BigInt.from(10000);
  String _decimal(BigInt units) {
    final whole = units ~/ _scale;
    final fraction = (units % _scale).toString().padLeft(4,'0').replaceFirst(RegExp(r'0+$'),'');
    return fraction.isEmpty ? whole.toString() : '$whole.$fraction';
  }
  String _money(BigInt units) {
    final parts = _decimal(units).split('.');
    final whole = parts[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    return parts.length == 1 ? whole : '$whole.${parts[1]}';
  }
  BigInt? _units(String value) {
    for(var i=0;i<10;i++) {
      value = value.replaceAll(String.fromCharCode(1776+i),'$i').replaceAll(String.fromCharCode(1632+i),'$i');
    }
    value = value.trim().replaceAll(',','').replaceAll('٬','').replaceAll('٫','.');
    if (!RegExp(r'^\d{1,16}(\.\d{1,4})?$').hasMatch(value)) return null;
    final parts = value.split('.');
    return BigInt.parse(parts[0]) * _scale + BigInt.parse((parts.length == 2 ? parts[1] : '').padRight(4,'0'));
  }
  String get _date => '${_today.year}/${_today.month.toString().padLeft(2,'0')}/${_today.day.toString().padLeft(2,'0')}';
  @override
  void initState() {
    super.initState();
    _amount.text = _decimal(widget.limitUnits);
  }
  @override
  void dispose() {
    _amount.dispose(); _reference.dispose(); _description.dispose();
    super.dispose();
  }
  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    if (_pending == null) {
      final confirm = await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('تأیید نهایی تهاتر'),
        content:Text('مبلغ ${_money(_units(_amount.text)!)} ریال از بدهی فاکتورها و مطالبات شرکت کسر خواهد شد.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('انصراف')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تأیید'))]));
      if (confirm != true || !mounted) return;
      _pending = {'id':_id,'invoiceIds':widget.invoiceIds,'amount':_decimal(_units(_amount.text)!),
        'effectiveDate':_date,'reference':_reference.text.trim(),'description':_description.text.trim()};
    }
    setState((){_saving=true;_error=null;});
    try {
      await widget.repository.createCompanyOffset(widget.companyId,_pending!);
      if (mounted) Navigator.pop(context,true);
    } catch (_) {
      if (mounted) setState((){_saving=false;_error='نتیجه ثبت تأیید نشد. همان درخواست را دوباره ارسال کنید یا پیش از ثبت جدید سوابق و مانده‌ها را بررسی کنید.';});
    }
  }
  @override
  Widget build(BuildContext context) {
    final amount = _units(_amount.text);
    final valid = amount != null && amount > BigInt.zero && amount <= widget.limitUnits;
    return Directionality(textDirection:TextDirection.rtl,child:PopScope(canPop:!_saving,child:AlertDialog(
      title:Text('تهاتر با ${widget.companyName}'),
      content:SingleChildScrollView(child:Form(key:_form,child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('تعداد فاکتورها: ${widget.invoiceIds.length}'),
        Text('مانده فاکتورهای انتخابی: ${_money(widget.payableUnits)} ریال'),
        Text('مطالبات ثبت‌شده: ${_money(widget.receivableUnits)} ریال'),
        Text('حداکثر تهاتر پیشنهادی: ${_money(widget.limitUnits)} ریال'),
        Text('تاریخ سند: $_date'),
        const Text('تخصیص از قدیمی‌ترین سررسید؛ کنترل مانده نهایی در سرور.'),
        TextFormField(controller:_amount,enabled:_pending==null,keyboardType:const TextInputType.numberWithOptions(decimal:true),
          decoration:const InputDecoration(labelText:'مبلغ تهاتر (ریال)'),onChanged:(_)=>setState((){}),
          validator:(v)=>valid?null:'مبلغ مثبت و در محدوده مجاز وارد کنید'),
        if(valid) ...[
          Text('مانده انتخابی پس از تهاتر: ${_money(widget.payableUnits-amount)} ریال'),
          Text('مانده مطالبات پس از تهاتر: ${_money(widget.receivableUnits-amount)} ریال'),
        ],
        TextFormField(controller:_reference,enabled:_pending==null,maxLength:200,decoration:const InputDecoration(labelText:'شماره مرجع سند'),
          validator:(v)=>v==null||v.trim().isEmpty?'الزامی':null),
        TextFormField(controller:_description,enabled:_pending==null,maxLength:1000,decoration:const InputDecoration(labelText:'شرح توافق تهاتر'),
          validator:(v)=>v==null||v.trim().isEmpty?'الزامی':null),
        if(_error!=null) Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
      ]))),
      actions:[TextButton(onPressed:_saving?null:()=>Navigator.pop(context,false),child:const Text('بستن')),
        FilledButton(onPressed:_saving?null:_submit,child:Text(_pending==null?'ثبت تهاتر':'ارسال مجدد'))],
    )));
  }
}
