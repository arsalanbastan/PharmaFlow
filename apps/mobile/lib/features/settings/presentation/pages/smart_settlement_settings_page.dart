import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/app_preferences_provider.dart';

class SmartSettlementSettingsPage extends ConsumerStatefulWidget {
  const SmartSettlementSettingsPage({super.key});
  @override
  ConsumerState<SmartSettlementSettingsPage> createState()=>_SmartSettlementSettingsPageState();
}
class _SmartSettlementSettingsPageState extends ConsumerState<SmartSettlementSettingsPage>{
  int? _percent;
  bool _saving=false;
  Future<void> _save(int value) async {
    setState(()=>_saving=true);
    try{
      await ref.read(appPreferencesActionsProvider).saveSmartCashPercent(value);
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تنظیمات ذخیره شد.')));
    }catch(_){
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('ذخیره تنظیمات انجام نشد.')));
    }finally{if(mounted)setState(()=>_saving=false);}
  }
  @override
  Widget build(BuildContext context)=>Directionality(textDirection:TextDirection.rtl,child:Scaffold(
    appBar:AppBar(title:const Text('پیشنهاد هوشمند پرداخت')),
    body:ref.watch(appPreferencesProvider).when(
      loading:()=>const Center(child:CircularProgressIndicator()),
      error:(_,__)=>const Center(child:Text('خطا در خواندن تنظیمات')),
      data:(p){
        final value=_percent??p.smartCashPercent;
        return ListView(padding:const EdgeInsets.all(16),children:[
          Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            const Text('حداکثر سهم نقدی پیشنهادی',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),
            Text('$value٪',textAlign:TextAlign.center,style:const TextStyle(fontSize:36,fontWeight:FontWeight.bold,color:Color(0xFFD39A44))),
            Slider(value:value.toDouble(),min:0,max:99,divisions:99,label:'$value٪',onChanged:_saving?null:(v)=>setState(()=>_percent=v.round())),
            LinearProgressIndicator(value:value/100,color:const Color(0xFFD39A44),backgroundColor:const Color(0xFF258B78)),
            const SizedBox(height:8),
            Text('حداقل سهم چک: ${100-value}٪'),
            const Text('این عدد سقف است، نه مبلغ نقدی الزامی. موتور همیشه کمترین نقد ممکن را پیشنهاد می‌دهد. صفر یعنی فقط چک. تنظیم روی همین دستگاه ذخیره می‌شود.'),
            const SizedBox(height:12),
            FilledButton(onPressed:_saving?null:()=>_save(value),child:Text(_saving?'در حال ذخیره...':'ذخیره')),
          ]))),
        ]);
      },
    ),
  ));
}
