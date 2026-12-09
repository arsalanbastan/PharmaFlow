import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/auth/manager_app_auth_gate.dart';
import 'edge_preferences.dart';

class EdgeSettingsPage extends ConsumerWidget{
 const EdgeSettingsPage({super.key});
 @override
 Widget build(BuildContext context,WidgetRef ref){
  final p=ref.watch(edgePreferencesProvider);
  final user=ManagerAccessScope.maybeOf(context)?.user;
  final available=edgeCatalog.keys.where((id){
   if(id=='cheque')return user?.permissions.canCreateCheques??true;
   if(id=='cash')return user?.permissions.canCreateCashPayments??true;
   if(['orders','connect','sales','price_list'].contains(id))return true;
   return user?.isManager??true;
  }).toList();
  final selected=p.items.where(available.contains).toList();
  Future<void> save(EdgePreferences next)async{
   try{await ref.read(edgePreferencesProvider.notifier).update(next);}catch(_){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('ذخیره تنظیمات انجام نشد.')));}
  }
  return Directionality(textDirection:TextDirection.rtl,child:Scaffold(
   appBar:AppBar(title:const Text('پنل میانبر'),actions:[IconButton(tooltip:'بازنشانی',icon:const Icon(Icons.restart_alt),onPressed:()=>save(const EdgePreferences()))]),
   body:ListView(padding:const EdgeInsets.all(14),children:[
    Card(child:SwitchListTile(title:const Text('فعال‌سازی پنل میانبر'),subtitle:const Text('نمایش دستگیره در کنار صفحه'),value:p.enabled,onChanged:(v)=>save(p.copyWith(enabled:v)))),
    const SizedBox(height:8),
    Text('ظاهر دستگیره',style:Theme.of(context).textTheme.titleMedium),
    Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(children:[
     SizedBox(height:105,child:Stack(children:[
      Positioned.fill(child:DecoratedBox(decoration:BoxDecoration(color:Theme.of(context).colorScheme.surfaceContainerHighest,borderRadius:BorderRadius.circular(14)))),
      Align(alignment:Alignment(p.left?-1:1,p.position),child:Container(width:18,height:p.size*.55,decoration:BoxDecoration(color:Theme.of(context).colorScheme.primary.withValues(alpha:p.opacity),borderRadius:BorderRadius.circular(12)))),
      const Center(child:Text('پیش‌نمایش')),
     ])),
     const SizedBox(height:10),
     SegmentedButton<bool>(segments:const [ButtonSegment(value:false,label:Text('راست')),ButtonSegment(value:true,label:Text('چپ'))],selected:{p.left},onSelectionChanged:(v)=>save(p.copyWith(left:v.single))),
     const Align(alignment:Alignment.centerRight,child:Text('موقعیت عمودی')),
     Slider(value:p.position,min:-1,max:1,onChanged:(v)=>save(p.copyWith(position:v))),
     const Align(alignment:Alignment.centerRight,child:Text('اندازه دستگیره')),
     Slider(value:p.size,min:44,max:140,onChanged:(v)=>save(p.copyWith(size:v))),
     const Align(alignment:Alignment.centerRight,child:Text('شفافیت')),
     Slider(value:p.opacity,min:.2,max:1,onChanged:(v)=>save(p.copyWith(opacity:v))),
     SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('نمایش فشرده (آیکون‌ها)'),value:p.compact,onChanged:(v)=>save(p.copyWith(compact:v))),
    ]))),
    const SizedBox(height:12),
    Text('میانبرهای انتخاب‌شده',style:Theme.of(context).textTheme.titleMedium),
    const Text('برای تغییر ترتیب، دستگیره کنار گزینه را بکشید.'),
    if(selected.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('هنوز میانبری انتخاب نشده است.')),
    ReorderableListView.builder(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),buildDefaultDragHandles:false,itemCount:selected.length,onReorder:(a,b){final items=[...selected];if(b>a)b--;items.insert(b,items.removeAt(a));save(p.copyWith(items:[...items,...p.items.where((id)=>!available.contains(id))]));},itemBuilder:(context,i){final id=selected[i];final item=edgeCatalog[id]!;return Card(key:ValueKey(id),child:ListTile(leading:Icon(item.icon),title:Text(item.label),trailing:Row(mainAxisSize:MainAxisSize.min,children:[IconButton(tooltip:'حذف میانبر',icon:const Icon(Icons.remove_circle_outline),onPressed:()=>save(p.copyWith(items:p.items.where((x)=>x!=id).toList()))),ReorderableDragStartListener(index:i,child:const Padding(padding:EdgeInsets.all(8),child:Icon(Icons.drag_handle)))])));}),
    const SizedBox(height:12),
    Text('میانبرهای قابل افزودن',style:Theme.of(context).textTheme.titleMedium),
    for(final id in available.where((id)=>!p.items.contains(id)))ListTile(leading:Icon(edgeCatalog[id]!.icon),title:Text(edgeCatalog[id]!.label),trailing:IconButton(tooltip:'افزودن',icon:const Icon(Icons.add_circle_outline),onPressed:()=>save(p.copyWith(items:[...p.items,id])))),
   ]),
  ));
 }
}
