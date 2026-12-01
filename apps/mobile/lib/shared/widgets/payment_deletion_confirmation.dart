import 'package:flutter/material.dart';
import '../../core/network/api_client.dart';

/// Server preview is required before deleting an existing remote payment.
Future<bool> confirmPaymentDeletion(BuildContext context, ApiClient api, {
  required String endpoint, required String uuid, required String title,
}) async {
  final raw=await api.get('$endpoint/$uuid/deletion-impact');
  if(raw is Map && raw['paymentId']==uuid && raw['deleted']==true) return true;
  if(raw is! Map || raw['paymentId']!=uuid || raw['confirmationToken'] is! String || raw['allocations'] is! List) {
    throw StateError('Invalid deletion preview.');
  }
  final allocations=raw['allocations'] as List;
  if(!context.mounted)return false;
  final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>Directionality(
    textDirection:TextDirection.rtl,child:AlertDialog(
      title:Text('حذف $title'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('مبلغ پرداخت: ${raw['amount']} ریال'),
        if(allocations.isNotEmpty)...[
          Text('این پرداخت به ${allocations.length} فاکتور متصل است. با حذف، فقط مبلغ تخصیص‌یافته همین پرداخت به بدهی فاکتورها بازمی‌گردد.'),
          const SizedBox(height:8),
          for(final a in allocations) Text('فاکتور ${a['invoiceNumber'] ?? a['invoiceId']}: ${a['amount']} ریال'),
        ]else const Text('این پرداخت به فاکتوری تخصیص نیافته است.'),
        const Text('آیا حذف پرداخت را تأیید می‌کنید؟'),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('انصراف')),
        FilledButton(style:FilledButton.styleFrom(backgroundColor:Theme.of(ctx).colorScheme.error,foregroundColor:Theme.of(ctx).colorScheme.onError),
          onPressed:()=>Navigator.pop(ctx,true),child:const Text('تأیید حذف'))],
    )));
  if(confirmed!=true)return false;
  await api.delete('$endpoint/$uuid',queryParameters:{'confirmationToken':raw['confirmationToken'] as String});
  return true;
}
