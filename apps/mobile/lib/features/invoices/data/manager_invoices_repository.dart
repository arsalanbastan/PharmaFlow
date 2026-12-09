import '../../../core/network/api_client.dart';
import '../../../core/network/api_constants.dart';
import '../../../core/network/financial_recovery.dart';
import '../domain/manager_invoice.dart';
import '../domain/manager_invoice_settlement.dart';

class ManagerInvoicesRepository {
  const ManagerInvoicesRepository(this._apiClient);

  final ApiClient _apiClient;
  FinancialRecovery get recovery => FinancialRecovery(_apiClient);

  Future<ManagerInvoicePage> getPage({
    String? query,
    String? companyId,
    String? dateFrom,
    String? dateTo,
    int page = 1,
    int pageSize = 50,
  }) async {
    final normalizedQuery = query?.trim();

    final payload = await _apiClient.get(
      ApiConstants.invoicesEndpoint,
      queryParameters: <String, String>{
        'page': page.toString(),
        'pageSize': pageSize.toString(),
        if (companyId != null) 'companyId': companyId,
        if (dateFrom != null) 'dateFrom': dateFrom,
        if (dateTo != null) 'dateTo': dateTo,
        if (normalizedQuery != null && normalizedQuery.isNotEmpty)
          'q': normalizedQuery,
      },
    );

    if (payload is! Map<String, dynamic>) {
      throw const ApiDecodingException(
        'Expected a JSON object from the Invoices endpoint.',
      );
    }

    return ManagerInvoicePage.fromJson(payload);
  }

  Future<List<Map<String,dynamic>>> unallocatedPayments() async {
    final payload=await _apiClient.get('${ApiConstants.invoicesEndpoint}/accounting/unallocated-payments');
    if(payload is! List)throw const ApiDecodingException('Invalid available payment report.');
    return payload.map((r)=>Map<String,dynamic>.from(r as Map)).toList();
  }

  Future<Map<String,dynamic>> unallocatedPaymentDetails(String kind,String id) async {
    final payload=await _apiClient.get('${ApiConstants.invoicesEndpoint}/accounting/unallocated-payments/$kind/$id');
    if(payload is! Map<String,dynamic>)throw const ApiDecodingException('Invalid payment details.');
    return payload;
  }

  Future<Map<String, dynamic>> accountingSummary(String companyId, int year) async {
    final payload = await _apiClient.get(
      '${ApiConstants.invoicesEndpoint}/accounting/summary',
      queryParameters: {'companyId': companyId, 'year': year.toString()},
    );
    if (payload is! Map<String, dynamic>) throw const ApiDecodingException('Invalid fiscal summary.');
    return payload;
  }

  Future<List<Map<String,dynamic>>> openingAdjustments(String companyId) async {
    final payload = await _apiClient.get('${ApiConstants.invoicesEndpoint}/accounting/companies/$companyId/opening-adjustments');
    if (payload is! List) throw const ApiDecodingException('Invalid opening adjustment ledger.');
    return payload.map((row) => Map<String,dynamic>.from(row as Map)).toList();
  }

  Future<void> createOpeningAdjustment(String companyId, Map<String,dynamic> entry) async {
    await recovery.submit('${ApiConstants.invoicesEndpoint}/accounting/companies/$companyId/opening-adjustments', entry);
  }

  Future<void> createCompanyOffset(String companyId, Map<String,dynamic> entry) async {
    await recovery.submit('${ApiConstants.invoicesEndpoint}/accounting/companies/$companyId/offsets', entry);
  }

  Future<List<Map<String,dynamic>>> receivableEntries(String companyId) async {
    final payload = await _apiClient.get('${ApiConstants.invoicesEndpoint}/accounting/companies/$companyId/receivables');
    if (payload is! List) throw const ApiDecodingException('Invalid receivable ledger.');
    return payload.map((row) => Map<String,dynamic>.from(row as Map)).toList();
  }

  Future<void> createReceivableEntry(String companyId, Map<String,dynamic> entry) async {
    await recovery.submit('${ApiConstants.invoicesEndpoint}/accounting/companies/$companyId/receivables', entry);
  }

  Future<List<ManagerInvoiceCompany>> accountingCompanies() async {
    final payload = await _apiClient.get('${ApiConstants.invoicesEndpoint}/accounting/companies');
    if (payload is! List) throw const ApiDecodingException('Invalid accounting companies.');
    return payload.map((row) => ManagerInvoiceCompany.fromJson(Map<String, dynamic>.from(row as Map))).toList();
  }

  Future<void> setPaid({
    required String invoiceId,
    required bool isPaid,
  }) async {
    final normalizedId = invoiceId.trim();

    if (normalizedId.isEmpty) {
      throw ArgumentError('invoiceId cannot be empty.');
    }

    await _apiClient.patch(
      '${ApiConstants.invoicesEndpoint}/$normalizedId/payment-status',
      body: <String, dynamic>{'isPaid': isPaid},
    );
  }

  Future<Uri> settlementAttachmentUrl(String type, String id) async {
    final endpoint = switch (type) {
      'CHEQUE' => ApiConstants.chequeAttachmentsEndpoint,
      'CASH' => ApiConstants.cashPaymentAttachmentsEndpoint,
      _ => throw ArgumentError('Invalid attachment type.'),
    };
    final payload = await _apiClient.get('$endpoint/$id/download-url');
    final url = payload is Map ? Uri.tryParse(payload['downloadUrl']?.toString() ?? '') : null;
    if (url == null || !url.hasAuthority || url.scheme != 'https') {
      throw const ApiDecodingException('Invalid attachment download URL.');
    }
    return url;
  }

  Future<void> updateChequeClearing(String invoiceId, String chequeId, String status, String reason, String? expectedStatus) async {
    await _apiClient.patch('${ApiConstants.invoicesEndpoint}/$invoiceId/cheques/$chequeId/clearing',
      body: {'status': status, 'reason': reason, 'expectedStatus': expectedStatus});
  }

  Future<void> releaseAllocation(String invoiceId, Map<String,dynamic> row, String reason) async {
    await _apiClient.patch('${ApiConstants.invoicesEndpoint}/$invoiceId/allocations/${row['id']}/release',
      body: {'kind':row['type'],'expectedAmount':row['amount'].toString(),
        'expectedUpdatedAt':row['updatedAt'],'reason':reason});
  }

  Future<List<Map<String, dynamic>>> settlementHistory(String id) async {
    final payload = await _apiClient.get('${ApiConstants.invoicesEndpoint}/$id/settlement-history');
    if (payload is! Map || payload['items'] is! List) throw const ApiDecodingException('Invalid settlement history.');
    return (payload['items'] as List).map((r) => Map<String, dynamic>.from(r as Map)).toList();
  }

  Future<ManagerInvoiceDetails> getById(String invoiceId) async {
    final normalizedId = invoiceId.trim();

    if (normalizedId.isEmpty) {
      throw ArgumentError('invoiceId cannot be empty.');
    }

    final payload = await _apiClient.get(
      '${ApiConstants.invoicesEndpoint}/$normalizedId',
    );

    if (payload is! Map<String, dynamic>) {
      throw const ApiDecodingException(
        'Expected a JSON object from the Invoice details endpoint.',
      );
    }

    return ManagerInvoiceDetails.fromJson(payload);
  }

  Future<InvoiceSettlementPreparation> prepareSettlement(
    Iterable<String> invoiceIds,
  ) async {
    final ids = invoiceIds.map((id) => id.trim()).where((id) => id.isNotEmpty);
    final joined = ids.join(',');
    if (joined.isEmpty) {
      throw ArgumentError('At least one invoice id is required.');
    }

    final payload = await _apiClient.get(
      '${ApiConstants.invoicesEndpoint}/settlement/prepare',
      queryParameters: <String, String>{'invoiceIds': joined},
    );
    if (payload is! Map<String, dynamic>) {
      throw const ApiDecodingException(
        'Expected a JSON object from the settlement preparation endpoint.',
      );
    }
    return InvoiceSettlementPreparation.fromJson(payload);
  }

  Future<Map<String, dynamic>> createSettlement(
    Map<String, dynamic> request,
  ) async {
    final payload = await recovery.submit('${ApiConstants.invoicesEndpoint}/settlement', request);
    if (payload is! Map<String, dynamic>) {
      throw const ApiDecodingException(
        'Expected a JSON object from the settlement endpoint.',
      );
    }
    return payload;
  }
}
