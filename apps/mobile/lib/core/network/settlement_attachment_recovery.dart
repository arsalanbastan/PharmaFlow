import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../database/database_service.dart';
import '../utils/uuid_v4.dart';
import '../../data/models/cash_payment_attachment.dart';
import '../../data/models/cheque_attachment.dart';
import '../../data/repositories/local/local_cash_payment_attachment_repository.dart';
import '../../data/repositories/local/local_cheque_attachment_repository.dart';

typedef SettlementFile = ({int chequeIndex, String kind, String fileName, String mimeType, int fileSize, String sha256, String localPath});

/// A durable manifest, scoped to the originating server, with stable file IDs.
/// chequeIndex -1 denotes cash. Files are copied before the financial POST.
class SettlementAttachmentRecovery {
  SettlementAttachmentRecovery(this.scope);
  final String scope;
  static const _storage = FlutterSecureStorage();
  static bool _busy = false;
  String get _prefix => 'settlement_files_v1_${base64Url.encode(utf8.encode(scope))}_';
  String _key(String id) => '$_prefix$id';
  Future<Map<String,dynamic>?> _read(String id) async {
    final raw=await _storage.read(key:_key(id));
    return raw==null?null:Map<String,dynamic>.from(jsonDecode(raw) as Map);
  }
  Future<void> stage(String id,List<SettlementFile> files,Map<String,dynamic> body) async {
    if(files.isEmpty)return;
    if(await _read(id)!=null)throw StateError('Attachment request already staged.');
    final dir=Directory(p.join((await getApplicationDocumentsDirectory()).path,'settlement_files',id));
    await dir.create(recursive:true);
    final manifest=<Map<String,dynamic>>[];
    try {
      for(final f in files){
        final uuid=generateUuidV4();
        final source=File(f.localPath);
        if(await source.length()!=f.fileSize)throw StateError('Attachment size changed.');
        final dest=await source.copy(p.join(dir.path,uuid+p.extension(f.fileName).toLowerCase()));
        final hash=(await sha256.bind(dest.openRead()).first).toString();
        if(hash!=f.sha256.toLowerCase())throw StateError('Attachment checksum mismatch.');
        manifest.add({'uuid':uuid,'index':f.chequeIndex,'kind':f.kind,'name':f.fileName,'mime':f.mimeType,'size':f.fileSize,'sha':hash,'path':dest.path});
      }
      await _storage.write(key:_key(id),value:jsonEncode({'scope':scope,'files':manifest,'body':body}));
    }catch(_){
      // Do not remove files if a manifest write may have succeeded.
      rethrow;
    }
  }
  Future<void> recordResult(String id,Map<String,dynamic> result) async {
    final record=await _read(id);
    if(record==null)return;
    final cheques=result['chequeIds'];
    final cash=result['cashPaymentId'];
    for(final raw in record['files'] as List){
      final f=raw as Map;
      final index=f['index'] as int;
      final parent=index==-1?cash:(cheques is List && index>=0 && index<cheques.length?cheques[index]:null);
      if(parent is! String || parent.isEmpty)throw StateError('Missing confirmed attachment parent.');
      f['parent']=parent;
    }
    await _storage.write(key:_key(id),value:jsonEncode(record));
  }
  Future<Map<String,dynamic>?> stagedRequest() async {
    final all=await _storage.readAll();
    Map<String,dynamic>? pending;
    for(final e in all.entries){
      if(!e.key.startsWith(_prefix))continue;
      final m=jsonDecode(e.value) as Map;
      if(m['scope']!=scope)throw StateError('Attachment scope mismatch.');
      final files=m['files'] as List;
      if(files.isEmpty||files.every((f)=>(f as Map)['parent'] is String))continue;
      if(m['body'] is! Map||pending!=null)throw StateError('Unresolved attachment manifest requires reconciliation.');
      pending={'scope':scope,'endpoint':'/invoices/settlement','body':m['body']};
    }
    return pending;
  }
  Future<List<String>> confirmedRequests() async {
    final all=await _storage.readAll();
    final ids=<String>[];
    for(final e in all.entries){
      if(!e.key.startsWith(_prefix))continue;
      final m=jsonDecode(e.value) as Map;
      if(m['scope']!=scope)continue;
      final files=m['files'] as List;
      if(files.isNotEmpty && files.every((f)=>(f as Map)['parent'] is String))ids.add(e.key.substring(_prefix.length));
    }
    return ids;
  }
  /// Queue attachments only once. The durable file becomes the local
  /// attachment source; never delete it when removing the manifest.
  Future<int> enqueueConfirmed() async {
    if(_busy)throw StateError('Attachment recovery already running.');
    _busy=true;
    try{
      var count=0;
      final db=DatabaseService.instance;
      for(final id in await confirmedRequests()){
        final record=await _read(id);
        if(record==null)continue;
        final files=record['files'] as List;
        for(final raw in files){
          final f=Map<String,dynamic>.from(raw as Map);
          final cash=f['index']==-1;
          final table=cash?'cash_payments':'cheques';
          final attachments=cash?'cash_payment_attachments':'cheque_attachments';
          final parentColumn=cash?'cash_payment_id':'cheque_id';
          final parents=db.database.select('SELECT id FROM $table WHERE server_uuid=?',[f['parent']]);
          if(parents.length!=1)throw StateError('Confirmed payment not synchronized locally.');
          final parent=parents.single['id'] as int;
          final existing=db.database.select('SELECT $parentColumn,sha256 FROM $attachments WHERE server_uuid=?',[f['uuid']]);
          if(existing.isNotEmpty){
            if(existing.single[parentColumn]!=parent||existing.single['sha256']!=f['sha'])throw StateError('Attachment identity conflict.');
            continue;
          }
          final file=File(f['path'] as String);
          if(!await file.exists()||await file.length()!=f['size']||(await sha256.bind(file.openRead()).first).toString()!=f['sha'])throw StateError('Staged attachment missing or changed.');
          final now=DateTime.now().toUtc();
          if(cash){
            await LocalCashPaymentAttachmentRepository(db).insert(CashPaymentAttachment(serverUuid:f['uuid'] as String,cashPaymentId:parent,kind:CashPaymentAttachmentKind.values.byName(f['kind'] as String),fileName:f['name'] as String,mimeType:f['mime'] as String,originalFileSize:f['size'] as int,fileSize:f['size'] as int,sha256:f['sha'] as String,localPath:file.path,createdAt:now,updatedAt:now));
          }else{
            await LocalChequeAttachmentRepository(db).insert(ChequeAttachment(serverUuid:f['uuid'] as String,chequeId:parent,kind:ChequeAttachmentKind.values.byName(f['kind'] as String),fileName:f['name'] as String,mimeType:f['mime'] as String,originalFileSize:f['size'] as int,fileSize:f['size'] as int,sha256:f['sha'] as String,localPath:file.path,createdAt:now,updatedAt:now));
          }
          count++;
        }
        await _storage.delete(key:_key(id));
      }
      return count;
    }finally{_busy=false;}
  }
}
