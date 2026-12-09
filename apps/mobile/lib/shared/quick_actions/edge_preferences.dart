import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const edgeCatalog=<String,({String label,IconData icon})>{
 'cheque':(label:'ثبت چک',icon:Icons.receipt_long_outlined),
 'cash':(label:'ثبت واریزی',icon:Icons.account_balance_outlined),
 'price_create':(label:'ثبت افزایش قیمت',icon:Icons.trending_up),
 'sales':(label:'فاکتور فروش',icon:Icons.point_of_sale_outlined),
 'orders':(label:'سفارشات',icon:Icons.shopping_cart_outlined),
 'accounting':(label:'حسابداری',icon:Icons.calculate_outlined),
 'reports':(label:'گزارشات',icon:Icons.bar_chart_outlined),
 'credit':(label:'پرداخت‌های تخصیص‌نیافته',icon:Icons.link),
 'connect':(label:'ارتباطات و وظایف',icon:Icons.chat_outlined),
 'price_list':(label:'افزایش قیمت‌ها',icon:Icons.price_change_outlined),
 'cheque_list':(label:'چک‌ها',icon:Icons.receipt_outlined),
 'cash_list':(label:'واریزی‌ها',icon:Icons.payments_outlined),
 'companies':(label:'شرکت‌ها',icon:Icons.apartment_outlined),
 'banks':(label:'حساب‌های بانکی',icon:Icons.account_balance),
 'invoices':(label:'فاکتورهای خرید',icon:Icons.description_outlined),
 'catalog':(label:'دارو / کالاها',icon:Icons.inventory_2_outlined),
 'calendar':(label:'تقویم تعهدات',icon:Icons.calendar_month_outlined),
 'sync':(label:'صف همگام‌سازی',icon:Icons.sync),
 'settings':(label:'تنظیمات',icon:Icons.settings_outlined),
};
class EdgePreferences {
 const EdgePreferences({this.enabled=true,this.left=false,this.position=0,this.size=76,this.opacity=.88,this.compact=false,this.items=const ['cheque','cash','price_create','sales']});
 final bool enabled,left,compact;
 final double position,size,opacity;
 final List<String> items;
 EdgePreferences copyWith({bool? enabled,bool? left,double? position,double? size,double? opacity,bool? compact,List<String>? items})=>EdgePreferences(enabled:enabled??this.enabled,left:left??this.left,position:position??this.position,size:size??this.size,opacity:opacity??this.opacity,compact:compact??this.compact,items:List.unmodifiable(items??this.items));
 Map<String,dynamic> toJson()=>{'enabled':enabled,'left':left,'position':position,'size':size,'opacity':opacity,'compact':compact,'items':items};
 factory EdgePreferences.fromJson(Map<String,dynamic> j){
  double n(String k,double fallback,double min,double max){final v=j[k];return v is num&&v.isFinite?v.toDouble().clamp(min,max).toDouble():fallback;}
  return EdgePreferences(enabled:j['enabled']!=false,left:j['left']==true,compact:j['compact']==true,position:n('position',0,-1,1),size:n('size',76,44,140),opacity:n('opacity',.88,.2,1),items:j['items'] is List?(j['items'] as List).whereType<String>().where(edgeCatalog.containsKey).toSet().toList():const ['cheque','cash','price_create','sales']);
 }
}
final edgePreferencesProvider=StateNotifierProvider<EdgePreferencesController,EdgePreferences>((ref)=>EdgePreferencesController());
class EdgePreferencesController extends StateNotifier<EdgePreferences>{
 EdgePreferencesController():super(const EdgePreferences()){_ready=_load();}
 static const key='manager_edge_panel_v1';
 late final Future<void> _ready;
 Future<void> _writes=Future.value();
 int _revision=0;
 Future<void> _load()async{
  try{final prefs=await SharedPreferences.getInstance();final raw=prefs.getString(key);if(mounted&&_revision==0&&raw!=null)state=EdgePreferences.fromJson(Map<String,dynamic>.from(jsonDecode(raw) as Map));}catch(_){}
 }
 Future<void> update(EdgePreferences next)async{
  _revision++;
  state=next;
  final snapshot=jsonEncode(next.toJson());
  _writes=_writes.catchError((Object _){}).then((_)async{await _ready;final prefs=await SharedPreferences.getInstance();if(!await prefs.setString(key,snapshot))throw StateError('Edge preferences not saved.');});
  await _writes;
 }
}
