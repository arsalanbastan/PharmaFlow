import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../settings/presentation/providers/communication_settings_provider.dart';
import '../../../cheques/presentation/providers/active_cheques_provider.dart';
import '../../../cash_payments/presentation/providers/active_cash_payments_provider.dart';
import '../../../dashboard/presentation/providers/dashboard_provider.dart';
import '../../data/manager_invoices_repository.dart';

class FinancialRecoveryPage extends ConsumerStatefulWidget {
  const FinancialRecoveryPage({super.key, required this.repository});
  final ManagerInvoicesRepository repository;
  @override
  ConsumerState<FinancialRecoveryPage> createState() => _FinancialRecoveryPageState();
}

class _FinancialRecoveryPageState extends ConsumerState<FinancialRecoveryPage> {
  Map<String,dynamic>? _record;
  bool _legacy = false;
  int _fileRequests = 0;
  bool _loading = true;
  bool _sending = false;
  String? _message;
  @override
  void initState() {
    super.initState();
    _load();
  }
  Future<void> _load() async {
    if (!mounted) return;
    setState(() { _loading = true; _message = null; });
    try {
      final recovery = widget.repository.recovery;
      final legacy = await recovery.hasLegacySettlement();
      final record = await recovery.pending();
      final files = await recovery.attachments.confirmedRequests();
      if (mounted) setState(() { _legacy=legacy; _record=record; _fileRequests=files.length; _loading=false; });
    } catch (_) {
      if (mounted) setState(() { _loading=false; _message='خواندن اطلاعات بازیابی انجام نشد. هیچ درخواست جدیدی ثبت نکنید.'; });
    }
  }
  String _type(String endpoint) {
    if (endpoint == '/invoices/settlement') return 'تسویه فاکتورهای خرید';
    if (endpoint.endsWith('/offsets')) return 'تهاتر';
    if (endpoint.endsWith('/receivables')) return 'مطالبه یا دریافت وجه';
    if (endpoint == '/sales-invoices/company') return 'فروش شرکتی';
    return 'عملیات مالی';
  }
  Future<void> _refreshPayments() async {
    await ref.read(syncServiceProvider).syncNow();
    if(!mounted)return;
    await widget.repository.recovery.attachments.enqueueConfirmed();
    if(!mounted)return;
    await ref.read(syncServiceProvider).syncNow();
    if(!mounted)return;
    ref.invalidate(activeChequesProvider);
    ref.invalidate(activeChequeLookupProvider);
    ref.invalidate(activeCashPaymentsProvider);
    ref.invalidate(activeCashPaymentLookupProvider);
    ref.invalidate(closedChequeCommitmentsProvider);
    ref.invalidate(dashboardSummaryProvider);
    ref.invalidate(unregisteredChequesCardProvider);
  }
  Future<void> _retryFiles() async {
    if(_sending)return;
    setState(()=>_sending=true);
    try{
      await _refreshPayments();
      await _load();
      if(mounted)setState(()=>_message='پیوست‌ها به صف همگام‌سازی منتقل شدند؛ وضعیت ارسال را در صف بررسی کنید.');
    }catch(_){
      if(mounted)setState(()=>_message='بازیابی پیوست کامل نشد. فایل‌ها محفوظ هستند.');
    }finally{if(mounted)setState(()=>_sending=false);}
  }
  Future<void> _retry() async {
    if (_sending || _legacy || _record == null) return;
    final confirm = await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('بازیابی عملیات مالی'),
      content:const Text('همان درخواست ذخیره‌شده با همان شناسه به سرور مبدأ ارسال می‌شود. در صورت ثبت قبلی، نتیجه همان عملیات بازگردانده می‌شود.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('انصراف')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('تأیید و بازیابی'))],
    ));
    if (confirm != true || !mounted || _sending) return;
    setState(() { _sending=true; _message=null; });
    try {
      await widget.repository.recovery.retry();
      if (!mounted) return;
      var refreshed=true;
      try { await _refreshPayments(); } catch (_) { refreshed=false; }
      await _load();
      if (mounted) setState(() => _message=refreshed?'ثبت عملیات در سرور تأیید شد؛ پیوست‌ها در صف ارسال قرار گرفتند.':'ثبت عملیات تأیید شد؛ بازخوانی یا پیوست‌ها کامل نشد. پرداخت را تکرار نکنید.');
    } catch (_) {
      if (mounted) setState(() => _message='نتیجه قطعی دریافت نشد؛ درخواست حفظ شده است. پیش از ثبت مجدد، وضعیت را بررسی کنید.');
    } finally {
      if (mounted) setState(() => _sending=false);
    }
  }
  @override
  Widget build(BuildContext context) {
    final body = _record == null ? null : Map<String,dynamic>.from(_record!['body'] as Map);
    final endpoint = _record?['endpoint']?.toString() ?? '';
    return Directionality(textDirection:TextDirection.rtl,child:PopScope(canPop:!_sending,child:Scaffold(
      appBar:AppBar(title:const Text('بازیابی عملیات مالی'),actions:[
        IconButton(onPressed:_sending||_loading?null:_load,icon:const Icon(Icons.refresh),tooltip:'بازخوانی'),
      ]),
      body:_loading?const Center(child:CircularProgressIndicator()):ListView(padding:const EdgeInsets.all(16),children:[
        if(_legacy) const Card(child:Padding(padding:EdgeInsets.all(12),child:Text('یک تسویه قدیمی بدون شناسه محیط اتصال موجود است. برای جلوگیری از ارسال به سرور اشتباه، بازیابی خودکار و ثبت عملیات جدید متوقف است. ابتدا سوابق سرور مبدأ را با مدیر سیستم بررسی کنید.'))),
        if(body!=null) Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text(_type(endpoint),style:Theme.of(context).textTheme.titleLarge),
          const Text('در انتظار تأیید قطعی سرور'),
          Text('سرور: ${_record!['scope']}',textDirection:TextDirection.ltr),
          Text('شناسه درخواست: ${body['requestId'] ?? body['accountingRequestId'] ?? body['id'] ?? 'نامشخص'}',textDirection:TextDirection.ltr),
          if(body['amount']!=null) Text('مبلغ: ${body['amount']} ریال'),
          if(body['reference']!=null) Text('مرجع: ${body['reference']}'),
          if(body['invoiceIds'] is List) Text('تعداد فاکتورها: ${(body['invoiceIds'] as List).length}'),
          const SizedBox(height:12),
          FilledButton.icon(onPressed:_sending||_legacy?null:_retry,icon:const Icon(Icons.restore),label:Text(_sending?'در حال بررسی...':'بررسی و بازیابی همان عملیات')),
        ]))),
        if(_fileRequests>0) Card(child:ListTile(title:Text('پیوست‌های در انتظار بازیابی: $_fileRequests تسویه'),subtitle:const Text('پرداخت ثبت شده؛ فقط پیوست‌ها بازیابی می‌شوند.'),trailing:IconButton(onPressed:_sending?null:_retryFiles,icon:const Icon(Icons.sync),tooltip:'بازیابی پیوست‌ها'))),
        if(!_legacy&&body==null&&_fileRequests==0&&_message==null) const Text('عملیات مالی ناتمام برای این سرور وجود ندارد.'),
        if(_message!=null) Padding(padding:const EdgeInsets.all(12),child:Text(_message!)),
        const SizedBox(height:12),
        const Text('درخواست بدون تأیید شما ارسال نمی‌شود. اطلاعات تأییدنشده به‌صورت خودکار حذف نمی‌شوند.'),
      ]),
    )));
  }
}
