import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pharmaflow/core/network/api_client.dart';
import 'package:pharmaflow/core/network/financial_recovery.dart';

class _Client extends ApiClient {
  _Client(this.scope);
  final String scope;
  bool loseReply = true;
  int calls = 0;
  final committed = <String,Object?>{};
  @override
  String get financialRecoveryScope => scope;
  @override
  Future<dynamic> post(String endpoint,{Map<String,String>? headers,Map<String,String>? queryParameters,Object? body,Duration? timeout}) async {
    calls++;
    final request = body as Map;
    committed.putIfAbsent(request['requestId'] as String,()=>body);
    if (loseReply) throw StateError('simulated lost response');
    return {'ok':true};
  }
}
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  const request = <String,dynamic>{'requestId':'request-a','invoiceIds':['invoice-a']};
  test('lost response retains exact request across recovery instances',() async {
    final client = _Client('https://test-a.invalid/api/v1');
    await expectLater(FinancialRecovery(client).submit('/invoices/settlement',request),throwsStateError);
    final restored = FinancialRecovery(client);
    expect((await restored.pending())?['body'],request);
    client.loseReply=false;
    await restored.retry();
    expect(client.calls,2);
    expect(client.committed.length,1);
    expect(await restored.pending(),isNull);
  });
  test('different operation cannot replace unresolved request',() async {
    final client = _Client('https://test-a.invalid/api/v1');
    final recovery = FinancialRecovery(client);
    await expectLater(recovery.submit('/invoices/settlement',request),throwsStateError);
    await expectLater(recovery.submit('/invoices/settlement',{'requestId':'request-b'}),throwsStateError);
    expect(client.calls,1);
    expect((await recovery.pending())?['body'],request);
  });
  test('other connection cannot see or replay saved operation',() async {
    final a = _Client('https://test-a.invalid/api/v1');
    final b = _Client('https://test-b.invalid/api/v1');
    await expectLater(FinancialRecovery(a).submit('/invoices/settlement',request),throwsStateError);
    expect(await FinancialRecovery(b).pending(),isNull);
    await expectLater(FinancialRecovery(b).retry(),throwsStateError);
    expect(b.calls,0);
  });
  test('staged files recover the original request before the first POST',() async {
    final client=_Client('https://test-a.invalid/api/v1');
    final prefix='settlement_files_v1_${base64Url.encode(utf8.encode(client.scope))}_';
    FlutterSecureStorage.setMockInitialValues({
      '${prefix}request-a':jsonEncode({'scope':client.scope,'body':request,'files':[{'index':-1,'uuid':'file-a'}]})
    });
    final recovery=FinancialRecovery(client);
    expect((await recovery.pending())?['body'],request);
    expect(client.calls,0);
    await expectLater(recovery.submit('/invoices/settlement',{'requestId':'other'}),throwsStateError);
    expect(client.calls,0);
  });
  test('legacy request prevents new submission',() async {
    FlutterSecureStorage.setMockInitialValues({FinancialRecovery.legacyKey:'{}'});
    final client = _Client('https://test-a.invalid/api/v1');
    final recovery = FinancialRecovery(client);
    expect(await recovery.hasLegacySettlement(),isTrue);
    await expectLater(recovery.submit('/invoices/settlement',request),throwsStateError);
    expect(client.calls,0);
  });
}
