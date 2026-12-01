import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/auth/manager_app_auth_gate.dart';
import '../../core/network/api_client.dart';
import '../../shared/app_shell/app_bottom_navigation.dart';
import '../../shared/app_shell/app_scaffold.dart';
import '../settings/presentation/providers/communication_settings_provider.dart';

typedef _Json = Map<String, dynamic>;
List<_Json> _rows(dynamic value) =>
    (value as List).map((e) => _Json.from(e as Map)).toList();

String _messageId() {
  final random = Random.secure();
  final b = List.generate(16, (_) => random.nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final h = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0,8)}-${h.substring(8,12)}-${h.substring(12,16)}-${h.substring(16,20)}-${h.substring(20)}';
}

class ConnectPage extends ConsumerStatefulWidget {
  const ConnectPage({super.key});
  @override
  ConsumerState<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends ConsumerState<ConnectPage> {
  List<_Json> _items = [];
  String _search = '';
  String _filter = 'ALL';
  bool _busy = false;
  bool _failed = false;
  Timer? _timer;
  ApiClient get _api => ref.read(apiClientProvider);

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted || _busy) return;
    _busy = true;
    try {
      final rows = _rows(await _api.get('/connect/conversations'));
      if (!mounted) return;
      rows.sort((a,b) => _lastDate(b).compareTo(_lastDate(a)));
      setState(() { _items = rows; _failed = false; });
    } catch (_) {
      if (mounted) setState(() { _failed = true; _items = []; });
    } finally { _busy = false; }
  }

  String _lastDate(_Json row) {
    final messages = _rows(row['messages']);
    return (messages.isEmpty ? row['createdAt'] : messages.first['createdAt']).toString();
  }

  String _title(_Json row, String me) {
    if (row['kind'] == 'GROUP') return row['title'].toString();
    final others = _rows(row['members']).map((m) => _Json.from(m['user'] as Map)).where((u) => u['id'] != me);
    return others.isEmpty ? 'گفتگوی خصوصی' : others.first['displayName'].toString();
  }

  void _error() {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('عملیات انجام نشد. اتصال و دسترسی را بررسی کنید.')));
  }

  Future<void> _initialize() async {
    try {
      await _api.post('/connect/groups/initialize');
      await _load();
    } catch (_) { _error(); }
  }

  Future<void> _open(String id, String title, String me) async {
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _ConversationPage(api: _api, id: id, title: title, me: me)));
    await _load();
  }

  Future<void> _direct(String me) async {
    try {
      final users = _rows(await _api.get('/connect/users'));
      if (!mounted) return;
      final selected = await showModalBottomSheet<_Json>(context: context, builder: (context) => SafeArea(child: ListView(children: [
        const ListTile(title: Text('گفتگوی جدید')),
        for (final u in users) ListTile(leading: const CircleAvatar(child: Icon(Icons.person_outline)), title: Text(u['displayName'].toString()), onTap: () => Navigator.pop(context,u)),
      ])));
      if (selected == null || !mounted) return;
      final result = _Json.from(await _api.post('/connect/direct',body: {'userId': selected['id']}) as Map);
      await _open(result['id'].toString(), selected['displayName'].toString(), me);
    } catch (_) { _error(); }
  }

  @override
  Widget build(BuildContext context) {
    final user = ManagerAccessScope.of(context).user;
    final visible = _items.where((r) => (_filter == 'ALL' || r['kind'] == _filter) && _title(r,user.userId).contains(_search)).toList();
    return AppScaffold(title: 'گفتگوها', currentDestination: AppShellDestination.conversations, body: Column(children: [
      Row(children: [
        Expanded(child: Padding(padding: const EdgeInsets.all(8),child: TextField(onChanged: (v) => setState(() => _search = v.trim()), decoration: const InputDecoration(hintText:'جستجوی گفتگوها',prefixIcon: Icon(Icons.search))))),
        IconButton(tooltip:'گفتگوی خصوصی جدید',onPressed: () => _direct(user.userId),icon: const Icon(Icons.chat_outlined)),
        if (user.isManager) IconButton(tooltip:'ایجاد گروه‌های پیش‌فرض',onPressed: _initialize,icon: const Icon(Icons.group_add_outlined)),
      ]),
      Wrap(spacing: 8, children: [
        for (final entry in {'ALL':'همه','GROUP':'گروه‌ها','DIRECT':'خصوصی'}.entries)
          ChoiceChip(label: Text(entry.value),selected: _filter == entry.key,onSelected: (_) => setState(() => _filter = entry.key)),
      ]),
      if (_failed) const ListTile(title: Text('دریافت گفتگوها ناموفق بود'),leading: Icon(Icons.cloud_off)),
      Expanded(child: RefreshIndicator(onRefresh:_load,child: ListView(physics: const AlwaysScrollableScrollPhysics(),children:[
        if (visible.isEmpty && !_failed) const Padding(padding:EdgeInsets.all(24),child: Text('گفتگویی برای نمایش وجود ندارد.',textAlign:TextAlign.center)),
        for (final row in visible) ListTile(
          leading: CircleAvatar(child: Icon(row['kind']=='GROUP'?Icons.groups_outlined:Icons.person_outline)),
          title: Text(_title(row,user.userId)),
          subtitle: Text(_rows(row['messages']).isEmpty?'هنوز پیامی ارسال نشده':_rows(row['messages']).first['body'].toString(),maxLines:1,overflow:TextOverflow.ellipsis),
          onTap: () => _open(row['id'].toString(),_title(row,user.userId),user.userId),
        ),
      ]))),
    ]));
  }
}

class _ConversationPage extends StatefulWidget {
  const _ConversationPage({required this.api,required this.id,required this.title,required this.me});
  final ApiClient api;
  final String id,title,me;
  @override
  State<_ConversationPage> createState() => _ConversationPageState();
}

class _ConversationPageState extends State<_ConversationPage> {
  final _text = TextEditingController();
  List<_Json> _messages = [];
  Timer? _timer;
  bool _loading = false, _sending = false, _failed = false;
  _Json? _pending;
  String get _path => '/connect/conversations/${widget.id}/messages';
  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _timer = Timer.periodic(const Duration(seconds:5),(_) => unawaited(_load()));
  }
  @override
  void dispose() { _timer?.cancel(); _text.dispose(); super.dispose(); }
  Future<void> _load() async {
    if (!mounted || _loading) return;
    _loading = true;
    try {
      final rows = _rows(await widget.api.get(_path));
      if (mounted) setState(() { _messages = rows; _failed = false; });
    } catch (_) {
      if (mounted) setState(() { _messages = []; _failed = true; });
    } finally { _loading = false; }
  }
  Future<void> _send() async {
    if (_sending) return;
    final body = _text.text.trim();
    if (_pending == null && body.isEmpty) return;
    setState(() { _sending = true; _pending ??= {'id':_messageId(),'body':body}; });
    try {
      await widget.api.post(_path,body:_pending);
      if (!mounted) return;
      setState(() { _pending = null; _text.clear(); });
      await _load();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('ارسال تأیید نشد؛ برای تلاش مجدد دکمه ارسال را بزنید.')));
    } finally { if (mounted) setState(() => _sending = false); }
  }
  @override
  Widget build(BuildContext context) => Directionality(textDirection:TextDirection.rtl,child:Scaffold(
    appBar:AppBar(title:Text(widget.title),actions:[IconButton(onPressed:_load,icon:const Icon(Icons.refresh))]),
    body:SafeArea(child:Column(children:[
      if (_failed) const ListTile(leading:Icon(Icons.cloud_off),title:Text('دریافت پیام‌ها ناموفق بود')),
      Expanded(child:ListView.builder(reverse:true,padding:const EdgeInsets.all(12),itemCount:_messages.length,itemBuilder:(context,index){
        final m = _messages[index];
        final sender = _Json.from(m['sender'] as Map);
        final mine = sender['id']==widget.me;
        final colors = Theme.of(context).colorScheme;
        final date = DateTime.tryParse(m['createdAt'].toString())?.toLocal();
        return Align(alignment:mine?Alignment.centerRight:Alignment.centerLeft,child:Container(
          margin:const EdgeInsets.symmetric(vertical:4),padding:const EdgeInsets.all(10),
          constraints:BoxConstraints(maxWidth:MediaQuery.sizeOf(context).width*.78),
          decoration:BoxDecoration(color:mine?colors.primaryContainer:colors.surfaceContainerHighest,borderRadius:BorderRadius.circular(14)),
          child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
            if (!mine) Text(sender['displayName'].toString(),style:TextStyle(color:colors.primary,fontWeight:FontWeight.bold)),
            SelectableText(m['body'].toString()),
            if (date!=null) Text(TimeOfDay.fromDateTime(date).format(context),style:Theme.of(context).textTheme.labelSmall),
          ]),
        ));
      })),
      if (_pending!=null && !_sending) const Text('پیام در انتظار تأیید ارسال'),
      Padding(padding:const EdgeInsets.all(8),child:Row(children:[
        Expanded(child:TextField(controller:_text,enabled:!_sending && _pending==null,minLines:1,maxLines:4,maxLength:10000,decoration:const InputDecoration(hintText:'پیام خود را بنویسید...',counterText:''))),
        IconButton(tooltip:'ارسال',onPressed:_sending?null:_send,icon:const Icon(Icons.send)),
      ])),
    ])),
  ));
}
