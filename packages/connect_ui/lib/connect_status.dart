import 'dart:async';
import 'package:flutter/material.dart';
import 'connect_view.dart';

class ConnectStatus extends StatefulWidget {
  const ConnectStatus({super.key, required this.request, required this.builder});
  final ConnectRequest request;
  final Widget Function(BuildContext,int) builder;
  @override
  State<ConnectStatus> createState()=>_ConnectStatusState();
}
class _ConnectStatusState extends State<ConnectStatus> with WidgetsBindingObserver {
  int _count=0;
  bool _busy=false;
  Timer? _timer;
  @override
  void initState(){
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_)=>unawaited(_refresh()));
    _timer=Timer.periodic(const Duration(seconds:15),(_)=>unawaited(_refresh()));
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed) unawaited(_refresh());
  }
  Future<void> _refresh() async {
    if(!mounted || _busy || WidgetsBinding.instance.lifecycleState!=AppLifecycleState.resumed) return;
    _busy=true;
    try{
      final result=await widget.request('GET','/connect/unread-count') as Map;
      if(mounted) setState(()=>_count=(result['count'] as num).toInt());
      if(mounted && WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed) {
        await widget.request('POST','/connect/heartbeat');
      }
    }catch(_){
      if(mounted) setState(()=>_count=0);
    }finally{_busy=false;}
  }
  @override
  void dispose(){
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  @override
  Widget build(BuildContext context)=>widget.builder(context,_count);
}
