import 'dart:async';
import 'connect_tasks.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:image_picker/image_picker.dart';
import 'package:record/record.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

typedef ConnectRequest = Future<dynamic> Function(String method, String path, {Object? body, Map<String,String>? query});

class ConnectView extends StatefulWidget {
  const ConnectView({super.key, required this.request, required this.userId, required this.manager,this.openPriceNotice,this.initialMessageId,this.initialTaskId});
  final String? initialTaskId;
  final String? initialMessageId;
  final ConnectRequest request;
  final String userId;
  final bool manager;
  final Future<void> Function(BuildContext,String)? openPriceNotice;
  @override
  State<ConnectView> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectView> {
  List<_Json> _items = [];
  String _search = '';
  String _filter = 'ALL';
  bool _tasksSelected = false;
  bool _busy = false;
  bool _reloadQueued = false;
  bool _failed = false;
  String? _changeToken;
  Timer? _presenceTimer;
  final _changes = StreamController<void>.broadcast();
  ConnectRequest get _request => widget.request;
  Future<_Json>? _notificationConversation;

  Future<_Json> _resolveNotification() async => _Json.from(await _request('GET', '/connect/messages/${widget.initialMessageId}/conversation') as Map);

  @override
  void initState() {
    super.initState();
    if (widget.initialMessageId != null) _notificationConversation = _resolveNotification();
    Future.microtask(_load);
    unawaited(_watchChanges());
    _presenceTimer=Timer.periodic(const Duration(seconds:20), (_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _presenceTimer?.cancel();
    unawaited(_changes.close());
    super.dispose();
  }

  Future<void> _watchChanges() async {
    while (mounted) {
      try {
        final result = _Json.from(await _request('GET', '/connect/changes',
          query: _changeToken == null ? null : {'since': _changeToken!}) as Map);
        if (!mounted) return;
        final token = result['token'] as String;
        if (token == _changeToken && !_failed) {
          // Prevent a tight loop if a proxy returns immediately.
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        if (!mounted) return;
        if (token != _changeToken || _failed) {
          _changeToken = token;
          await _load();
          if (mounted) _changes.add(null);
        }
      } catch (_) {
        if (!mounted) return;
        await _load();
        if (mounted) _changes.add(null);
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    if (_busy) { _reloadQueued = true; return; }
    _busy = true;
    try {
      final rows = _rows(await _request('GET', '/connect/conversations'));
      if (!mounted) return;
      rows.sort((a,b) => _lastDate(b).compareTo(_lastDate(a)));
      setState(() { _items = rows; _failed = false; });
    } catch (_) {
      if (mounted) setState(() { _failed = true; _items = []; });
    } finally {
      _busy = false;
      if (_reloadQueued && mounted) { _reloadQueued = false; unawaited(_load()); }
    }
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

  String _presence(_Json row) {
    if(row['kind']!='DIRECT') return '';
    final peers=_rows(row['members']).map((m)=>m['user'] as Map).where((u)=>u['id']!=widget.userId);
    if(peers.isEmpty) return '';
    final seen=DateTime.tryParse(peers.first['connectLastSeenAt']?.toString() ?? '');
    if(seen==null) return 'آخرین فعالیت نامشخص';
    final elapsed=DateTime.now().difference(seen).inSeconds;
    if(elapsed>=-5 && elapsed<=45) return 'فعال';
    final local=seen.toLocal();
    final time='${local.hour.toString().padLeft(2,'0')}:${local.minute.toString().padLeft(2,'0')}';
    if(elapsed<86400) return 'آخرین فعالیت: $time';
    return 'آخرین فعالیت: بیش از یک روز قبل';
  }
  void _error() {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('عملیات انجام نشد. اتصال و دسترسی را بررسی کنید.')));
  }

  Future<void> _initialize() async {
    try {
      await _request('POST', '/connect/groups/initialize');
      await _load();
    } catch (_) { _error(); }
  }

  Future<void> _editGroup([_Json? group]) async {
    if (!widget.manager) return;
    try {
      final users = _rows(await _request('GET', '/connect/users'));
      if (!mounted) return;
      final result = await showDialog<_Json>(
        context: context,
        builder: (_) => _GroupEditor(users: users, group: group, me: widget.userId),
      );
      if (!mounted || result == null) return;
      await _request(group == null ? 'POST' : 'PUT',
        group == null ? '/connect/groups' : '/connect/groups/${group['id']}', body: result);
      await _load();
    } catch (_) { _error(); }
  }

  Future<void> _archive(_Json group) async {
    if (!widget.manager || group['systemKey'] != null) return;
    final confirm = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('بایگانی گروه'),
      content: Text('گروه «${group['title']}» از فهرست اعضا خارج شود؟ پیام‌ها در سرور حفظ می‌شوند.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context,false), child: const Text('انصراف')),
        FilledButton(onPressed: () => Navigator.pop(context,true), child: const Text('بایگانی')),
      ],
    ));
    if (confirm != true || !mounted) return;
    try {
      await _request('DELETE', '/connect/groups/${group['id']}');
      await _load();
    } catch (_) { _error(); }
  }

  Future<void> _open(String id, String title, String me) async {
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _ConversationPage(request: _request, changes: _changes.stream, id: id, title: title, me: me,openPriceNotice:widget.openPriceNotice)));
    await _load();
  }

  Future<void> _direct(String me) async {
    try {
      final users = _rows(await _request('GET', '/connect/users'));
      if (!mounted) return;
      final selected = await showModalBottomSheet<_Json>(context: context, builder: (context) => SafeArea(child: ListView(children: [
        const ListTile(title: Text('گفتگوی جدید')),
        for (final u in users) ListTile(leading: const CircleAvatar(child: Icon(Icons.person_outline)), title: Text(u['displayName'].toString()), onTap: () => Navigator.pop(context,u)),
      ])));
      if (selected == null || !mounted) return;
      final result = _Json.from(await _request('POST', '/connect/direct',body: {'userId': selected['id']}) as Map);
      await _open(result['id'].toString(), selected['displayName'].toString(), me);
    } catch (_) { _error(); }
  }

  @override
  Widget build(BuildContext context) {
    final me = widget.userId;
    if(widget.initialTaskId!=null) {
      return Scaffold(appBar:AppBar(title:const Text('جزئیات وظیفه')),
        body:ConnectTasks(request:_request,manager:widget.manager,userId:me,initialTaskId:widget.initialTaskId));
    }
    if (_notificationConversation != null) {
      return FutureBuilder<_Json>(
        future: _notificationConversation,
        builder: (context, snapshot) {
          if (snapshot.hasData) {
            final row = snapshot.data!;
            return _ConversationPage(request: _request, changes: _changes.stream,
              id: row['id'].toString(), title: _title(row, me), me: me,
              openPriceNotice: widget.openPriceNotice);
          }
          return Scaffold(appBar: AppBar(title: const Text('گفتگوها')),
            body: Center(child: snapshot.hasError
              ? Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('گفتگوی مربوط به اعلان در دسترس نیست.'),
                  TextButton(onPressed: () => setState(() { _notificationConversation = _resolveNotification(); }), child: const Text('تلاش مجدد')),
                ])
              : const CircularProgressIndicator()));
        },
      );
    }
    final visible = _items.where((r) => (_filter == 'ALL' || r['kind'] == _filter) && _title(r,me).contains(_search)).toList();
    return Column(children: [
      Padding(padding:const EdgeInsets.symmetric(horizontal:8,vertical:4),child:SegmentedButton<bool>(segments:const [ButtonSegment(value:false,label:Text('گفتگوها'),icon:Icon(Icons.chat_outlined)),ButtonSegment(value:true,label:Text('وظایف'),icon:Icon(Icons.assignment_outlined))],selected:{_tasksSelected},onSelectionChanged:(v)=>setState(()=>_tasksSelected=v.first))),
      if(_tasksSelected) Expanded(child:ConnectTasks(request:_request,manager:widget.manager,userId:widget.userId)) else ...[
      Row(children: [
        Expanded(child: Padding(padding: const EdgeInsets.all(8),child: TextField(onChanged: (v) => setState(() => _search = v.trim()), decoration: const InputDecoration(hintText:'جستجوی گفتگوها',prefixIcon: Icon(Icons.search))))),
        IconButton(tooltip:'گفتگوی خصوصی جدید',onPressed: () => _direct(me),icon: const Icon(Icons.chat_outlined)),
        if (widget.manager) PopupMenuButton<String>(
          tooltip: 'مدیریت گروه‌ها',
          icon: const Icon(Icons.group_add_outlined),
          onSelected: (value) { if (value == 'initial') { unawaited(_initialize()); } else { unawaited(_editGroup()); } },
          itemBuilder: (_) => const [
            PopupMenuItem(value:'new',child:Text('گروه جدید')),
            PopupMenuItem(value:'initial',child:Text('ایجاد سه گروه پیش‌فرض')),
          ],
        ),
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
          title: Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(_title(row,me)),if(row['kind']=='DIRECT') Text(_presence(row),style:Theme.of(context).textTheme.labelSmall)]),
          subtitle: Text(_rows(row['messages']).isEmpty?'هنوز پیامی ارسال نشده':(_rows(row['messages']).first['body'].toString().isNotEmpty ? _rows(row['messages']).first['body'].toString() : '📎 فایل پیوست'),maxLines:1,overflow:TextOverflow.ellipsis),
          trailing: Row(mainAxisSize:MainAxisSize.min,children:[
            if ((row['unreadCount'] as num? ?? 0)>0) Badge(label:Text(row['unreadCount'].toString())),
            if (widget.manager && row['kind']=='GROUP') PopupMenuButton<String>(
            tooltip: 'تنظیمات گروه',
            onSelected: (value) { if (value == 'edit') { unawaited(_editGroup(row)); } else { unawaited(_archive(row)); } },
            itemBuilder: (_) => [
              const PopupMenuItem(value:'edit',child:Text('ویرایش نام و اعضا')),
              if (row['systemKey'] == null) const PopupMenuItem(value:'archive',child:Text('بایگانی گروه')),
            ],
          ),
          ]),
          onTap: () => _open(row['id'].toString(),_title(row,me),me),
        ),
      ]))),
      ],
    ]);
  }
}

class _ConversationPage extends StatefulWidget {
  const _ConversationPage({required this.request,required this.changes,required this.id,required this.title,required this.me,this.openPriceNotice});
  final Future<void> Function(BuildContext,String)? openPriceNotice;
  final ConnectRequest request;
  final Stream<void> changes;
  final String id,title,me;
  @override
  State<_ConversationPage> createState() => _ConversationPageState();
}

class _ConversationPageState extends State<_ConversationPage> {
  final _text = TextEditingController();
  List<_Json> _messages = [];
  StreamSubscription<void>? _subscription;
  bool _hasOlder = true;
  bool _reloadQueued = false;
  bool _loading = false, _sending = false, _failed = false;
  _Json? _pending;
  _Json? _reply;
  final Set<String> _acknowledged = {};
  bool _ackBusy = false;
  bool _actionBusy = false;
  PlatformFile? _file;
  bool _picking = false;
  bool _downloading = false;
  bool _recording = false;
  bool _recordBusy = false;
  bool _playingBusy = false;
  final _recorder = AudioRecorder();
  final _player = AudioPlayer();
  StreamSubscription<Uint8List>? _audioStream;
  StreamSubscription<void>? _playComplete;
  BytesBuilder? _recordBytes;
  Timer? _recordLimit;
  String? _playingId;
  final Map<String, Uint8List> _previews = {};
  String get _filePath => '/connect/conversations/${widget.id}/files';
  String get _path => '/connect/conversations/${widget.id}/messages';
  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _subscription = widget.changes.listen((_) => unawaited(_load()));
    _playComplete = _player.onPlayerComplete.listen((_) { if (mounted) setState(() => _playingId = null); });
  }
  @override
  void dispose() {
    _recordLimit?.cancel();
    unawaited(_subscription?.cancel());
    unawaited(_playComplete?.cancel());
    unawaited(_audioStream?.cancel());
    unawaited(_recorder.dispose().catchError((Object _) {}));
    unawaited(_player.dispose().catchError((Object _) {}));
    _previews.clear();
    _text.dispose();
    super.dispose();
  }
  Future<void> _load() async {
    if (!mounted) return;
    if (_loading) { _reloadQueued = true; return; }
    _loading = true;
    try {
      final rows = _rows(await widget.request('GET', _path));
      if (mounted) setState(() {
        final incomingIds = rows.map((r) => r['id']).toSet();
        final overlap = _messages.any((r) => incomingIds.contains(r['id']));
        // If a burst exceeded the latest page, reset the window instead of
        // presenting a discontinuous history. Older pages remain fetchable.
        if (overlap && rows.isNotEmpty) {
          final oldTail = _messages.skipWhile((m) => !incomingIds.contains(m['id']))
            .where((m) => !incomingIds.contains(m['id']));
          _messages = [...rows, ...oldTail];
        } else {
          _messages = rows;
          _hasOlder = rows.length == 50;
        }
        _failed = false;
      });
    } catch (_) {
      _previews.clear();
      unawaited(_player.stop().catchError((Object _) {}));
      if (mounted) setState(() { _playingId = null; _messages = []; _hasOlder = true; _failed = true; });
    } finally { _finishLoad(); }
  }
  Future<void> _acknowledge() async {
    if (!mounted || _ackBusy || ModalRoute.of(context)?.isCurrent != true ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    final ids = _messages.where((m) => m['deletedAt']==null && (m['sender'] as Map)['id']!=widget.me)
      .map((m)=>m['id'].toString()).where((id)=>!_acknowledged.contains(id)).take(50).toList();
    if(ids.isEmpty) return;
    _ackBusy=true;
    try {
      await widget.request('POST','/connect/conversations/${widget.id}/read',body:{'messageIds':ids});
      if(mounted) _acknowledged.addAll(ids);
    } catch (_) {
      // Retry on a subsequent refresh.
    } finally { _ackBusy=false; }
  }
  void _finishLoad() {
    _loading = false;
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) { if(mounted) unawaited(_acknowledge()); });
    if (_reloadQueued) { _reloadQueued = false; unawaited(_load()); }
  }
  Future<void> _older() async {
    if (_loading || !_hasOlder || _messages.isEmpty) return;
    setState(() => _loading = true);
    try {
      final rows = _rows(await widget.request('GET', _path, query: {'before': _messages.last['id'].toString()}));
      if (!mounted) return;
      final seen = _messages.map((m) => m['id']).toSet();
      setState(() {
        _messages.addAll(rows.where((m) => seen.add(m['id'])));
        _hasOlder = rows.length == 50;
      });
    } catch (_) {
      if (mounted) setState(() { _previews.clear(); _messages = []; _hasOlder = true; _failed = true; _playingId = null; });
      unawaited(_player.stop().catchError((Object _) {}));
    } finally { _finishLoad(); }
  }
  bool get _composerLocked => _sending || _picking || _pending != null || _recording || _recordBusy;
  void _mediaError(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _camera() async {
    if (_composerLocked) return;
    setState(() => _picking = true);
    try {
      final image = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 80, maxWidth: 1920, maxHeight: 1920);
      if (!mounted || image == null) return;
      final size = await image.length();
      if (size < 1 || size > 5242880) { _mediaError('حداکثر حجم عکس ۵ مگابایت است.'); return; }
      final bytes = await image.readAsBytes();
      if (!mounted) return;
      if (bytes.length != size) throw StateError('Invalid image size');
      setState(() => _file = PlatformFile(name: image.name, size: size, bytes: bytes));
    } catch (_) { _mediaError('دوربین در دسترس نیست یا مجوز آن داده نشده است.'); }
    finally { if (mounted) setState(() => _picking = false); }
  }

  Future<void> _startVoice() async {
    if (_composerLocked || _file != null || _playingBusy) return;
    setState(() => _recordBusy = true);
    try {
      if (!await _recorder.hasPermission()) { _mediaError('مجوز میکروفون داده نشده است.'); return; }
      if (!mounted) return;
      await _player.stop();
      final stream = await _recorder.startStream(const RecordConfig(encoder: AudioEncoder.pcm16bits, sampleRate: 16000, numChannels: 1));
      if (!mounted) { await _recorder.stop(); return; }
      _recordBytes = BytesBuilder(copy: false);
      _audioStream = stream.listen((bytes) {
        final buffer = _recordBytes;
        if (buffer == null) return;
        if (buffer.length + bytes.length <= 4800000) { buffer.add(bytes); }
        else { unawaited(_stopVoice()); }
      }, onError: (Object error) { unawaited(_stopVoice(discard: true)); });
      setState(() { _recording = true; _playingId = null; });
      _recordLimit = Timer(const Duration(seconds: 140), () => unawaited(_stopVoice()));
    } catch (_) { _mediaError('ضبط صدا در این دستگاه یا مرورگر ممکن نیست.'); }
    finally { if (mounted) setState(() => _recordBusy = false); }
  }

  Future<void> _stopVoice({bool discard = false}) async {
    if (!_recording || _recordBusy) return;
    setState(() => _recordBusy = true);
    _recordLimit?.cancel();
    try {
      await _recorder.stop();
      await _audioStream?.cancel();
      _audioStream = null;
      final bytes = _recordBytes?.takeBytes();
      if (!mounted || discard || bytes == null || bytes.length < 3200 || bytes.length.isOdd) return;
      final wav = _wav(bytes);
      setState(() => _file = PlatformFile(name: 'voice-${DateTime.now().millisecondsSinceEpoch}.wav', size: wav.length, bytes: wav));
    } catch (_) { _mediaError('ذخیره ویس ناموفق بود.'); }
    finally {
      _recordBytes = null;
      if (mounted) setState(() { _recording = false; _recordBusy = false; });
    }
  }

  Uint8List _wav(Uint8List pcm) {
    final header = ByteData(44);
    void ascii(int offset, String value) {
      for (var i = 0; i < value.length; i++) { header.setUint8(offset+i,value.codeUnitAt(i)); }
    }
    ascii(0,'RIFF'); header.setUint32(4,36+pcm.length,Endian.little);
    ascii(8,'WAVE'); ascii(12,'fmt '); header.setUint32(16,16,Endian.little);
    header.setUint16(20,1,Endian.little); header.setUint16(22,1,Endian.little);
    header.setUint32(24,16000,Endian.little); header.setUint32(28,32000,Endian.little);
    header.setUint16(32,2,Endian.little); header.setUint16(34,16,Endian.little);
    ascii(36,'data'); header.setUint32(40,pcm.length,Endian.little);
    return Uint8List.fromList([...header.buffer.asUint8List(), ...pcm]);
  }

  Future<Uint8List> _fetchMedia(_Json message) async {
    final result = _Json.from(await widget.request('GET', '$_filePath/${message['id']}') as Map);
    final bytes = base64Decode(result['data'] as String);
    if (bytes.length > 5242880 || bytes.length != (message['attachment'] as Map)['fileSize']) throw StateError('Invalid file size');
    return bytes;
  }

  bool _isImage(_Json message) => message['attachment'] is Map && (message['attachment'] as Map)['mimeType'].toString().startsWith('image/');

  String _summary(Map message) {
    final body = (message['body'] ?? '').toString();
    if (body.isNotEmpty) return body;
    final attachment = message['attachment'];
    if (attachment is Map) return (attachment['mimeType'].toString().startsWith('image/') ? 'عکس: ' : 'فایل: ') + attachment['fileName'].toString();
    return 'پیام';
  }

  Future<void> _saveMedia(_Json message, Uint8List bytes) async {
    final name = (message['attachment'] as Map)['fileName'].toString();
    try {
      final path = await FilePicker.platform.saveFile(dialogTitle: 'ذخیره فایل', fileName: name, bytes: bytes);
      if (path != null) _mediaError('فایل ذخیره شد.');
    } catch (_) { _mediaError('ذخیره فایل ناموفق بود.'); }
  }

  Future<void> _shareMedia(_Json message, Uint8List bytes) async {
    final attachment = message['attachment'] as Map;
    final name = attachment['fileName'].toString();
    try {
      final box = context.findRenderObject() as RenderBox?;
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(bytes, mimeType: attachment['mimeType'].toString(), name: name)],
        fileNameOverrides: [name],
        sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      ));
    } catch (_) { _mediaError('اشتراک‌گذاری فایل ناموفق بود.'); }
  }

  Future<void> _preview(_Json message) async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      final id = message['id'].toString();
      final bytes = await _fetchMedia(message);
      if (!mounted) return;
      setState(() {
        _previews.clear();
        _previews[id] = bytes;
      });
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (ctx) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white,
          title: Text((message['attachment'] as Map)['fileName'].toString(), overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(tooltip: 'دانلود', icon: const Icon(Icons.download), onPressed: () => _saveMedia(message, bytes)),
            IconButton(tooltip: 'اشتراک‌گذاری', icon: const Icon(Icons.share), onPressed: () => _shareMedia(message, bytes)),
          ]),
        body: SafeArea(child: Center(child: InteractiveViewer(minScale: 1, maxScale: 5,
          child: Image.memory(bytes, fit: BoxFit.contain, errorBuilder: (_,error,stack) => const Text('تصویر قابل نمایش نیست', style: TextStyle(color: Colors.white)))))),
      )));
    } catch (_) { _mediaError('نمایش عکس ناموفق بود.'); }
    finally { if (mounted) setState(() => _downloading = false); }
  }

  Future<void> _play(_Json message) async {
    if (_playingBusy || _recording || _recordBusy) return;
    setState(() => _playingBusy = true);
    try {
      final id = message['id'].toString();
      final wasPlaying = _playingId == id;
      await _player.stop();
      if (!mounted) return;
      if (wasPlaying) { setState(() => _playingId = null); return; }
      setState(() => _playingId = null);
      final bytes = await _fetchMedia(message);
      if (!mounted) return;
      await _player.play(BytesSource(bytes, mimeType: (message['attachment'] as Map)['mimeType'].toString()));
      if (mounted) setState(() => _playingId = id);
    } catch (_) { _mediaError('پخش فایل صوتی ناموفق بود.'); }
    finally { if (mounted) setState(() => _playingBusy = false); }
  }

  Future<void> _pickFile() async {
    if (_composerLocked) return;
    setState(() => _picking = true);
    try {
      final result = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
      if (!mounted || result == null) return;
      final file = result.files.single;
      if (file.bytes == null || file.size < 1 || file.size > 5242880 || file.bytes!.length != file.size || file.name.length > 200) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('حداکثر حجم فایل ۵ مگابایت است.')));
        return;
      }
      setState(() => _file = file);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('انتخاب فایل ناموفق بود.')));
    } finally { if (mounted) setState(() => _picking = false); }
  }
  String _mime(PlatformFile file) => const {
    'jpg':'image/jpeg','jpeg':'image/jpeg','png':'image/png','webp':'image/webp',
    'pdf':'application/pdf','mp4':'video/mp4','mp3':'audio/mpeg','m4a':'audio/mp4',
    'ogg':'audio/ogg','wav':'audio/wav','txt':'text/plain',
  }[(file.extension ?? '').toLowerCase()] ?? 'application/octet-stream';

  Future<void> _download(_Json message) async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      final bytes = await _fetchMedia(message);
      if (!mounted) return;
      await _saveMedia(message, bytes);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('دریافت یا اشتراک فایل ناموفق بود.')));
    } finally { if (mounted) setState(() => _downloading = false); }
  }
  Future<void> _actions(_Json m) async {
    if (_actionBusy || m['deletedAt'] != null) return;
    final mine = (m['sender'] as Map)['id'] == widget.me;
    final action = await showModalBottomSheet<String>(context:context,builder:(ctx)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[
      Wrap(children:[for(final emoji in ['👍','❤️','😂','😮','🙏','✅']) TextButton(onPressed:()=>Navigator.pop(ctx,'emoji:$emoji'),child:Text(emoji,style:const TextStyle(fontSize:24)))]),
      ListTile(leading:const Icon(Icons.reply),title:const Text('پاسخ'),onTap:()=>Navigator.pop(ctx,'reply')),
      ListTile(leading:const Icon(Icons.copy),title:const Text('کپی متن'),onTap:()=>Navigator.pop(ctx,'copy')),
      if(m['priceIncreaseId']==null) ListTile(leading:const Icon(Icons.forward),title:const Text('فوروارد'),onTap:()=>Navigator.pop(ctx,'forward')),
      ListTile(title:const Text('حذف واکنش من'),onTap:()=>Navigator.pop(ctx,'emoji:')),
      if(mine && m['priceIncreaseId']==null) ListTile(leading:const Icon(Icons.edit),title:const Text('ویرایش'),onTap:()=>Navigator.pop(ctx,'edit')),
      if(mine && m['priceIncreaseId']==null) ListTile(leading:const Icon(Icons.delete_outline),title:const Text('حذف برای همه'),onTap:()=>Navigator.pop(ctx,'delete')),
    ])));
    if (!mounted || action==null || _actionBusy) return;
    final path = '$_path/${m['id']}';
    setState(()=>_actionBusy=true);
    try {
      if(action=='reply') {
        if(!_composerLocked) setState(()=>_reply=m);
      } else if(action=='copy') {
        await Clipboard.setData(ClipboardData(text:m['body'].toString()));
      } else if(action.startsWith('emoji:')) {
        await widget.request('PUT','$path/reaction',body:{'emoji':action.substring(6)});
      } else if(action=='delete') {
        final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('حذف پیام برای همه؟'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('انصراف')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('حذف'))]));
        if(ok==true && mounted) await widget.request('DELETE',path);
      } else if(action=='edit') {
        String body=m['body'].toString();
        final edited=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('ویرایش پیام'),content:TextFormField(initialValue:body,maxLength:10000,maxLines:4,onChanged:(v)=>body=v),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('انصراف')),FilledButton(onPressed:()=>Navigator.pop(ctx,body),child:const Text('ذخیره'))]));
        if(edited!=null && mounted) await widget.request('PUT',path,body:{'body':edited});
      } else if(action=='forward') {
        final rows=_rows(await widget.request('GET','/connect/conversations'));
        if(!mounted) return;
        final target=await showModalBottomSheet<String>(context:context,builder:(ctx)=>SafeArea(child:ListView(children:[for(final row in rows) ListTile(title:Text(row['title']?.toString() ?? _rows(row['members']).map((v)=>v['user'] as Map).where((u)=>u['id']!=widget.me).map((u)=>u['displayName']).join('، ')),onTap:()=>Navigator.pop(ctx,row['id'].toString()))])));
        if(target!=null && mounted) {
          await widget.request('POST','$path/forward',body:{'id':_messageId(),'destinationId':target});
          _mediaError('پیام فوروارد شد.');
        }
      }
      await _load();
    } catch (_) { _mediaError('عملیات پیام انجام نشد.'); }
    finally { if(mounted) setState(()=>_actionBusy=false); }
  }
  Future<void> _send() async {
    if (_sending || _picking || _recording || _recordBusy) return;
    final body = _text.text.trim();
    if (_pending == null && body.isEmpty && _file == null) return;
    final file = _file;
    setState(() {
      _sending = true;
      _pending ??= {'id':_messageId(),'body':body,
        if (_reply != null) 'replyToId':_reply!['id'],
        if (file != null) ...{'fileName':file.name,'mimeType':_mime(file),'data':base64Encode(file.bytes!)}};
    });
    try {
      await widget.request('POST', _pending!.containsKey('data') ? _filePath : _path,body:_pending);
      if (!mounted) return;
      setState(() { _pending = null; _reply = null; _file = null; _text.clear(); });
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
      Expanded(child:ListView.builder(reverse:true,padding:const EdgeInsets.all(12),itemCount:_messages.length+(_hasOlder && _messages.isNotEmpty?1:0),itemBuilder:(context,index){
        if(index==_messages.length) return TextButton(onPressed:_loading?null:_older,child:const Text('نمایش پیام‌های قدیمی‌تر'));
        final m = _messages[index];
        final sender = _Json.from(m['sender'] as Map);
        final mine = sender['id']==widget.me;
        final colors = Theme.of(context).colorScheme;
        final date = DateTime.tryParse(m['createdAt'].toString())?.toLocal();
        return Align(alignment:mine?Alignment.centerRight:Alignment.centerLeft,child:GestureDetector(onLongPress:()=>_actions(m),child:Container(
          margin:const EdgeInsets.symmetric(vertical:4),padding:const EdgeInsets.all(10),
          constraints:BoxConstraints(maxWidth:MediaQuery.sizeOf(context).width*.78),
          decoration:BoxDecoration(color:mine?colors.primaryContainer:colors.surfaceContainerHighest,borderRadius:BorderRadius.circular(14)),
          child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
            if(m['deletedAt']!=null) const Text('این پیام حذف شد',style:TextStyle(fontStyle:FontStyle.italic)),
            if(m['forwarded']==true && m['deletedAt']==null) const Text('↪ فوروارد شده'),
            if(m['replyToId']!=null && m['deletedAt']==null)
              Container(padding: const EdgeInsets.all(8), margin: const EdgeInsets.only(bottom: 6),
                decoration: BoxDecoration(border: Border(right: BorderSide(color: colors.primary, width: 3))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(m['replyTo'] is Map ? ((m['replyTo'] as Map)['sender'] as Map)['displayName'].toString() : 'پیام اصلی در دسترس نیست', style: TextStyle(color: colors.primary, fontWeight: FontWeight.bold)),
                  if(m['replyTo'] is Map) Text(_summary(m['replyTo'] as Map), maxLines: 2, overflow: TextOverflow.ellipsis),
                ])),
            if (!mine) Text(sender['displayName'].toString(),style:TextStyle(color:colors.primary,fontWeight:FontWeight.bold)),
            if (m['attachment'] is Map && (m['attachment'] as Map)['mimeType'].toString().startsWith('image/'))
              if (_previews.containsKey(m['id'].toString()))
                InkWell(onTap:_downloading?null:()=>_preview(m),child:Image.memory(_previews[m['id'].toString()]!, width: 240, height: 180, fit: BoxFit.contain, cacheWidth: 720, errorBuilder: (_,error,stack) => const Text('تصویر قابل نمایش نیست')))
              else
                TextButton.icon(onPressed:_downloading?null:()=>_preview(m),icon:const Icon(Icons.image_outlined),label:const Text('نمایش عکس')),
            if (m['attachment'] is Map && (m['attachment'] as Map)['mimeType'].toString().startsWith('audio/'))
              TextButton.icon(onPressed:_playingBusy || _recording || _recordBusy?null:()=>_play(m),icon:Icon(_playingId==m['id']?Icons.stop_circle_outlined:Icons.play_circle_outline),label:Text(_playingId==m['id']?'توقف پخش':'پخش صدا')),
            if (m['attachment'] is Map)
              TextButton.icon(
                onPressed: _downloading ? null : () => _isImage(m) ? _preview(m) : _download(m),
                icon: Icon(_isImage(m) ? Icons.image_outlined : Icons.download_outlined),
                label: Text((m['attachment'] as Map)['fileName'].toString(),maxLines:2,overflow:TextOverflow.ellipsis),
              ),
            if (m['body'].toString().isNotEmpty) SelectableText(m['body'].toString()),
            if(m['deletedAt']==null) Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip:'پاسخ', onPressed:_composerLocked?null:()=>setState(()=>_reply=m), icon:const Icon(Icons.reply,size:20)),
              IconButton(tooltip:'گزینه‌های پیام', onPressed:()=>_actions(m), icon:const Icon(Icons.more_horiz,size:20)),
            ]),
            if(m['priceIncreaseId']!=null && m['deletedAt']==null && widget.openPriceNotice!=null) TextButton.icon(onPressed:()=>widget.openPriceNotice!(context,m['priceIncreaseId'].toString()),icon:const Icon(Icons.open_in_new),label:const Text('مشاهده اطلاعیه و اعمال قیمت')),
            if(m['reactions'] is List && (m['reactions'] as List).isNotEmpty) Text(_rows(m['reactions']).map((r)=>r['emoji']).join(' ')),
            if(m['editedAt']!=null && m['deletedAt']==null) const Text('ویرایش شده',style:TextStyle(fontSize:11)),
            Row(mainAxisSize:MainAxisSize.min,children:[
              if(date!=null) Text(TimeOfDay.fromDateTime(date).format(context),style:Theme.of(context).textTheme.labelSmall),
              if(mine && m['deletedAt']==null) ...[
                const SizedBox(width:4),
                Icon((m['readCount'] as num? ?? 0)>0 ? Icons.done_all : Icons.done,size:16,
                  color:(m['recipientCount'] as num? ?? 0)>0 && (m['readCount'] as num? ?? 0)==m['recipientCount'] ? Colors.blue : colors.onSurfaceVariant),
                if((m['recipientCount'] as num? ?? 0)>1) Text('${m['readCount'] ?? 0}/${m['recipientCount']}',style:Theme.of(context).textTheme.labelSmall),
              ],
            ]),
          ]),
        )));
      })),
      if (_reply!=null) ListTile(leading:const Icon(Icons.reply),title:Text(_summary(_reply!),maxLines:1,overflow:TextOverflow.ellipsis),trailing:IconButton(onPressed:_pending!=null?null:()=>setState(()=>_reply=null),icon:const Icon(Icons.close))),
      if (_pending!=null && !_sending) const Text('پیام در انتظار تأیید ارسال'),
      if (_recording) ListTile(leading:const Icon(Icons.mic,color:Colors.red),title:const Text('در حال ضبط صدا...'),trailing:Row(mainAxisSize:MainAxisSize.min,children:[IconButton(tooltip:'لغو ضبط',onPressed:_recordBusy?null:()=>_stopVoice(discard:true),icon:const Icon(Icons.delete_outline)),IconButton(tooltip:'پایان ضبط',onPressed:_recordBusy?null:()=>_stopVoice(),icon:const Icon(Icons.stop_circle_outlined))])),
      if (_file != null) ListTile(leading:const Icon(Icons.insert_drive_file_outlined),title:Text(_file!.name,maxLines:1,overflow:TextOverflow.ellipsis),trailing:IconButton(onPressed:_sending || _pending!=null?null:()=>setState(()=>_file=null),icon:const Icon(Icons.close))),
      Padding(padding:const EdgeInsets.all(8),child:Row(children:[
        IconButton(tooltip:'پیوست فایل',onPressed:_composerLocked?null:_pickFile,icon:const Icon(Icons.attach_file)),
        IconButton(tooltip:'دوربین',onPressed:_composerLocked?null:_camera,icon:const Icon(Icons.camera_alt_outlined)),
        Expanded(child:TextField(controller:_text,enabled:!_composerLocked,minLines:1,maxLines:4,maxLength:10000,decoration:const InputDecoration(hintText:'پیام خود را بنویسید...',counterText:''))),
        if (_file==null && _pending==null && !_recording) IconButton(tooltip:'ضبط ویس',onPressed:_composerLocked?null:_startVoice,icon:const Icon(Icons.mic_none)),
        IconButton(tooltip:'ارسال',onPressed:_sending || _picking || _recording || _recordBusy?null:_send,icon:const Icon(Icons.send)),
      ])),
    ])),
  ));
}


class _GroupEditor extends StatefulWidget {
  const _GroupEditor({required this.users,required this.group,required this.me});
  final List<_Json> users;
  final _Json? group;
  final String me;
  @override
  State<_GroupEditor> createState() => _GroupEditorState();
}

class _GroupEditorState extends State<_GroupEditor> {
  late final TextEditingController _title;
  final Map<String,bool> _members = {};
  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.group?['title']?.toString() ?? '');
    if (widget.group != null) {
      final available = widget.users.map((u) => u['id'].toString()).toSet();
      for (final m in _rows(widget.group!['members'])) {
        final id = (m['user'] as Map)['id'].toString();
        if (available.contains(id)) _members[id] = m['canSend'] == true;
      }
    }
  }
  @override
  void dispose() { _title.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Directionality(textDirection:TextDirection.rtl,child:AlertDialog(
    title: Text(widget.group == null ? 'گروه جدید' : 'تنظیمات گروه'),
    content: SizedBox(width: 440,child: SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      TextField(controller:_title,maxLength:120,decoration:const InputDecoration(labelText:'نام گروه'),onChanged: (_) => setState((){})),
      const Text('اعضا و اجازه ارسال پیام'),
      const ListTile(leading:Icon(Icons.admin_panel_settings),title:Text('شما (مدیر)'),subtitle:Text('عضویت و ارسال پیام فعال')),
      for (final u in widget.users) ...[
        CheckboxListTile(
          title:Text(u['displayName'].toString()),
          value:_members.containsKey(u['id'].toString()),
          onChanged:(v)=>setState((){ final id=u['id'].toString(); if(v==true){_members[id]=true;}else{_members.remove(id);} }),
        ),
        if (_members.containsKey(u['id'].toString()))
          SwitchListTile(title:const Text('اجازه ارسال پیام'),value:_members[u['id'].toString()]!,onChanged:(v)=>setState(()=>_members[u['id'].toString()]=v)),
      ],
    ]))),
    actions:[
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('انصراف')),
      FilledButton(onPressed:_title.text.trim().isEmpty?null:()=>Navigator.pop(context,{'title':_title.text.trim(),'members':_members.entries.map((e)=>{'userId':e.key,'canSend':e.value}).toList()}),child:const Text('ذخیره')),
    ],
  ));
}
