import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'api_client.dart';
import 'settlement_attachment_recovery.dart';

/// One unresolved operation per API connection on this device. No silent replay.
class FinancialRecovery {
  FinancialRecovery(this.client);
  final ApiClient client;
  SettlementAttachmentRecovery get attachments => SettlementAttachmentRecovery(client.financialRecoveryScope);
  static const _storage = FlutterSecureStorage();
  static bool _busy = false;
  String get _key => 'financial_pending_v2_${base64Url.encode(utf8.encode(client.financialRecoveryScope))}';

  bool _allowed(String endpoint) =>
    endpoint == '/invoices/settlement' || endpoint == '/sales-invoices/company' ||
    RegExp(r'^/invoices/accounting/companies/[0-9a-fA-F-]{36}/(receivables|offsets|opening-adjustments)$').hasMatch(endpoint);

  static const legacyKey = 'pharmaflow_pending_invoice_settlement_v1';
  Future<bool> hasLegacySettlement() async => await _storage.read(key:legacyKey) != null;

  Future<Map<String,dynamic>?> pending() async {
    final raw = await _storage.read(key:_key);
    if (raw == null) return attachments.stagedRequest();
    final value = Map<String,dynamic>.from(jsonDecode(raw) as Map);
    if (value['scope'] != client.financialRecoveryScope ||
        value['endpoint'] is! String || !_allowed(value['endpoint'] as String) ||
        value['body'] is! Map) {
      throw StateError('Invalid pending financial operation; do not overwrite.');
    }
    return value;
  }

  Future<dynamic> submit(String endpoint, Map<String,dynamic> body) async {
    if (_busy) throw StateError('A financial operation is in progress.');
    _busy = true;
    try {
      if (!_allowed(endpoint)) throw ArgumentError('Unsupported recovery endpoint.');
      if (await hasLegacySettlement()) throw StateError('Legacy settlement requires manual reconciliation before new operations.');
      final existing = await pending();
      final record = {'scope':client.financialRecoveryScope,'endpoint':endpoint,'body':body};
      if (existing != null && jsonEncode(existing) != jsonEncode(record)) {
        throw StateError('Recover the previous financial operation before creating another.');
      }
      await _storage.write(key:_key,value:jsonEncode(record));
      final result = await client.post(endpoint,body:body);
      if (result is! Map<String,dynamic>) throw StateError('Unconfirmed financial response.');
      if (endpoint == '/invoices/settlement' && body['requestId'] is String) {
        await attachments.recordResult(body['requestId'] as String,result);
      }
      await _storage.delete(key:_key);
      return result;
    } finally { _busy = false; }
  }

  Future<dynamic> retry() async {
    final record = await pending();
    if (record == null) throw StateError('No pending financial operation.');
    return submit(record['endpoint'] as String,Map<String,dynamic>.from(record['body'] as Map));
  }
}
