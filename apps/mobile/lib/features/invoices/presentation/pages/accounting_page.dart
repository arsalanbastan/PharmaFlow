import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shamsi_date/shamsi_date.dart';

import '../../../../shared/app_shell/app_scaffold.dart';
import '../../../../shared/app_shell/app_bottom_navigation.dart';
import '../../../settings/presentation/providers/communication_settings_provider.dart';
import '../../data/manager_invoices_repository.dart';
import '../../domain/manager_invoice.dart';
import 'invoice_settlement_page.dart';
import 'invoices_page.dart';
import 'receivables_page.dart';
import 'financial_recovery_page.dart';
import 'company_offset_dialog.dart';

class AccountingPage extends ConsumerStatefulWidget {
  const AccountingPage({super.key});
  @override
  ConsumerState<AccountingPage> createState() => _AccountingPageState();
}

class _AccountingPageState extends ConsumerState<AccountingPage> {
  final _currentYear = Jalali.now().year;
  late int _year = _currentYear;
  String? _company;
  List<ManagerInvoiceCompany> _companies = [];
  List<ManagerInvoiceSummary> _rows = [];
  Map<String, dynamic>? _summary;
  bool _includeCarry = true;
  final _selected = <String>{};
  final _filters = List.generate(4, (_) => TextEditingController());
  String _status = 'ALL';
  int? _sort;
  bool _ascending = false;
  bool _loading = true;
  String? _error;
  int _request = 0;
  ManagerInvoicesRepository get _repository => ManagerInvoicesRepository(ref.read(apiClientProvider));

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadCompanies);
  }
  @override
  void dispose() {
    for (final c in _filters) { c.dispose(); }
    super.dispose();
  }

  Future<void> _loadCompanies() async {
    try {
      final companies = await _repository.accountingCompanies();
      companies.sort((a,b) => a.name.compareTo(b.name));
      if (!mounted) return;
      setState(() {
        _companies = companies;
        _company = companies.isEmpty ? null : companies.first.id;
      });
      await _load();
    } catch (_) {
      if (mounted) setState(() { _loading = false; _error = 'دریافت شرکت‌ها انجام نشد.'; });
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    final request = ++_request;
    final company = _company;
    final year = _year;
    setState(() { _loading = true; _error = null; _rows = []; _summary = null; _reset(); });
    try {
      final rows = <ManagerInvoiceSummary>[];
      Map<String, dynamic>? summary;
      if (company != null) {
        summary = await _repository.accountingSummary(company, year);
        if (!mounted || request != _request) return;
        var page = 1;
        while (true) {
          final result = await _repository.getPage(companyId: company,
            dateFrom: '$year/01/01', dateTo: '$year/12/30', page: page, pageSize: 100);
          if (!mounted || request != _request) return;
          rows.addAll(result.items.where((r) => !r.isDeletedInArsen));
          if (page >= result.totalPages) break;
          page++;
        }
        final carryIds = (summary['carryInvoiceIds'] as List? ?? []).map((id) => id.toString()).toSet();
        if (carryIds.isNotEmpty) {
          page = 1;
          while (true) {
            final result = await _repository.getPage(companyId: company,
              dateTo: '${year-1}/12/30', page: page, pageSize: 100);
            if (!mounted || request != _request) return;
            rows.addAll(result.items.where((r) => !r.isDeletedInArsen && carryIds.contains(r.id)));
            if (page >= result.totalPages) break;
            page++;
          }
        }
      }
      if (mounted && request == _request) setState(() { _rows = rows; _summary = summary; _loading = false; });
    } catch (_) {
      if (mounted && request == _request) setState(() { _loading = false; _error = 'دریافت فاکتورها انجام نشد.'; });
    }
  }

  void _reset() {
    _selected.clear();
    for (final c in _filters) { c.clear(); }
    _status = 'ALL'; _sort = null; _ascending = false; _includeCarry = true;
  }

  BigInt _units(String? text) {
    final raw = text ?? '0';
    final negative = raw.startsWith('-');
    final parts = (negative ? raw.substring(1) : raw).split('.');
    final units = BigInt.parse(parts[0]) * BigInt.from(10000) +
      BigInt.parse((parts.length > 1 ? parts[1] : '').padRight(4,'0'));
    return negative ? -units : units;
  }
  String _money(BigInt n) {
    final digits = (n ~/ BigInt.from(10000)).toString();
    return digits.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  }
  String _date(String? iso) {
    final d = DateTime.tryParse(iso ?? '');
    if (d == null) return '—';
    final j = Jalali.fromDateTime(d);
    return '${j.year}/${j.month.toString().padLeft(2,'0')}/${j.day.toString().padLeft(2,'0')}';
  }
  bool _eligible(ManagerInvoiceSummary r) => r.factorDocType == 1 && !r.isPaid && _units(r.remainingAmount) > BigInt.zero;
  List<ManagerInvoiceSummary> get _picked => _rows.where((r) => _selected.contains(r.id)).toList();
  BigInt _sum(Iterable<ManagerInvoiceSummary> rows) => rows.fold(BigInt.zero,(sum,r)=>sum+_units(r.remainingAmount));
  String get _maturity {
    var moment = BigInt.zero;
    final total = _sum(_picked);
    if (total == BigInt.zero) return '—';
    for (final r in _picked) {
      final d = DateTime.tryParse(r.dueDate ?? '');
      if (d == null) return 'نامشخص';
      moment += _units(r.remainingAmount) * BigInt.from(DateTime.utc(d.year,d.month,d.day).millisecondsSinceEpoch ~/ 86400000);
    }
    final day = (moment * BigInt.from(2) + total) ~/ (total * BigInt.from(2));
    return _date(DateTime.fromMillisecondsSinceEpoch(day.toInt()*86400000,isUtc:true).toIso8601String());
  }
  List<ManagerInvoiceSummary> get _visible {
    final carryIds = (_summary?['carryInvoiceIds'] as List? ?? []).toSet();
    final rows = _rows.where((r) {
      if (!_includeCarry && carryIds.contains(r.id)) return false;
      if (_status != 'ALL' && r.paymentStatus != _status) return false;
      final fields = [r.invoiceDate ?? '',r.invoiceNumber ?? r.arsenFactorId.toString(),_date(r.dueDate),_money(_units(r.remainingAmount))];
      for (var i=0;i<4;i++) {
        if (!fields[i].replaceAll(',','').contains(_filters[i].text.trim().replaceAll(',',''))) return false;
      }
      return true;
    }).toList();
    if (_sort != null) rows.sort((a,b) {
      final cmp = switch (_sort!) {
        0 => (a.invoiceDate ?? '').compareTo(b.invoiceDate ?? ''),
        1 => (a.invoiceNumber ?? a.arsenFactorId.toString()).compareTo(b.invoiceNumber ?? b.arsenFactorId.toString()),
        2 => (a.dueDate ?? '').compareTo(b.dueDate ?? ''),
        _ => _units(a.remainingAmount).compareTo(_units(b.remainingAmount)),
      };
      return _ascending ? cmp : -cmp;
    });
    return rows;
  }
  String _normalizeCompany(String value) => value.toLowerCase()
    .replaceAll('ي', 'ی').replaceAll('ك', 'ک').replaceAll('آ', 'ا')
    .replaceAll(RegExp(r'[\s\u200c\u200d]+'), '');

  Future<void> _pickCompany() async {
    var query = '';
    final chosen = await showDialog<String>(context: context, builder: (context) =>
      StatefulBuilder(builder: (context, update) {
        final matches = _companies.where((c) =>
          _normalizeCompany(c.name).contains(_normalizeCompany(query))).toList();
        return AlertDialog(
          title: const Text('انتخاب شرکت'),
          content: SizedBox(width: 440, height: MediaQuery.sizeOf(context).height * .45,
            child: Column(children: [
              TextField(autofocus: true, onChanged: (v) => update(() => query = v),
                decoration: const InputDecoration(hintText: 'جستجوی نام شرکت', prefixIcon: Icon(Icons.search))),
              Expanded(child: matches.isEmpty ? const Center(child: Text('شرکتی یافت نشد')) :
                ListView.builder(itemCount: matches.length, itemBuilder: (_, i) =>
                  ListTile(dense: true, title: Text(matches[i].name),
                    selected: matches[i].id == _company,
                    onTap: () => Navigator.pop(context, matches[i].id)))),
            ])),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('انصراف'))],
        );
      }));
    if (!mounted || chosen == null || chosen == _company) return;
    setState(() => _company = chosen);
    await _load();
  }

  Future<void> _openRecovery() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) =>
      FinancialRecoveryPage(repository: _repository)));
    if (mounted) await _load();
  }
  Future<void> _openReceivables() async {
    final company = _company;
    if (company == null) return;
    final name = _companies.firstWhere((c) => c.id == company).name;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) =>
      ReceivablesPage(companyId: company, companyName: name, repository: _repository)));
    if (mounted) await _load();
  }
  Future<void> _offset() async {
    final company = _company;
    if (company == null || _selected.isEmpty) return;
    final selected = _selected.toList();
    final payable = _sum(_picked);
    final receivable = _units(_summary?['receivable']?.toString());
    if (receivable <= BigInt.zero) return;
    final limit = payable < receivable ? payable : receivable;
    final name = _companies.firstWhere((c) => c.id == company).name;
    await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) =>
      CompanyOffsetDialog(companyId: company, companyName: name, invoiceIds: selected,
        payableUnits: payable, receivableUnits: receivable, limitUnits: limit, repository: _repository));
    if (mounted) await _load();
  }
  Future<void> _settle() async {
    if (_selected.isEmpty) return;
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) =>
      InvoiceSettlementPage(invoiceIds: _selected.toList(), repository: _repository)));
    if (done == true && mounted) await _load();
  }
  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    String money(String key) => _money(_units(summary?[key]?.toString()));
    final visible = _visible;
    return AppScaffold(title: 'حسابداری', currentDestination: AppShellDestination.accounting,
      body: Padding(padding: const EdgeInsets.all(8), child: Column(children: [
        Row(children: [
          Expanded(child: InkWell(onTap: _companies.isEmpty ? null : _pickCompany,
            child: Row(children: [
              Expanded(child: Text(_companies.where((c) => c.id == _company).firstOrNull?.name ?? 'انتخاب شرکت', maxLines: 1, overflow: TextOverflow.ellipsis)),
              const Icon(Icons.search, size: 20), const Icon(Icons.arrow_drop_down),
            ]))),
          const SizedBox(width:8),
          DropdownButton<int>(value:_year,items:List.generate(_currentYear-1299,(i)=>_currentYear-i).map((y)=>DropdownMenuItem(value:y,child:Text('$y'))).toList(),
            onChanged:(v){if(v!=null){setState(()=>_year=v);_load();}}),
          IconButton(onPressed:_loading?null:(_companies.isEmpty?_loadCompanies:_load),icon:const Icon(Icons.refresh)),
        ]),
        Row(children: [
          Expanded(child: TextButton.icon(onPressed: _openRecovery, icon: const Icon(Icons.restore, size: 18),
            label: const Text('عملیات ناتمام', maxLines: 1, overflow: TextOverflow.ellipsis))),
          Expanded(child: TextButton.icon(onPressed: _company == null ? null : _openReceivables,
            icon: const Icon(Icons.receipt_long, size: 18),
            label: const Text('دفتر مطالبات', maxLines: 1, overflow: TextOverflow.ellipsis))),
        ]),
        if (_loading) const Expanded(child:Center(child:CircularProgressIndicator()))
        else if (_error != null) Expanded(child:Center(child:Text(_error!)))
        else ...[
          if (summary != null) Card(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: SizedBox(height: (MediaQuery.textScalerOf(context).scale(16) * 2.8).clamp(48.0, 100.0).toDouble(),
              child: Scrollbar(child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children:[
                Text('تعداد فاکتورهای باز فعلی: ${summary['currentUnpaidCount']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                Text('مانده پرداختنی فعلی: ${_money(_sum(_rows.where(_eligible)))} ریال', maxLines: 1, overflow: TextOverflow.ellipsis),

            if (summary != null) ...[
              Text('مانده ابتدای سال: ${money('openingPayable')} ریال'),
              Text('خرید طی سال: ${money('purchases')} ریال'),
              Text('نقد: ${money('cashAllocated')} | چک: ${money('chequesAllocated')} ریال'),
              Text('تخفیف: ${money('discountsAllocated')} ریال'),
              Text('تهاتر طی سال: ${money('offsetsAllocated')} ریال'),
              Text('مانده محاسباتی پایان دوره: ${money('closingPayable')} ریال'),
              Text('مانده فعلی سنوات قبل: ${money('currentPriorYearPayable')} ریال'),
              Text('آخرین پرداخت تخصیص‌یافته: ${_date(summary['latestPaymentDate']?.toString())}'),
              if (summary['receivable'] != null) ...[
                Text('مانده مطالبات ثبت‌شده: ${money('receivable')} ریال'),
                Text('دریافت طی سال: ${money('receipts')} ریال'),
                Text('خالص حساب ثبت‌شده: ${money('recordedNetPayable')} ریال'),
                const Text('مطالبات فقط بر اساس دفتر دستی؛ اسناد قدیمی خودکار وارد نشده‌اند.'),
              ] else const Text('مطالبات فروش: اطلاعات وصول موجود نیست'),
              if (summary['unclassifiedInvoiceCount'] != 0) Text('اسناد ناقص: ${summary['unclassifiedInvoiceCount']}'),
              const Text('بازسازی بر اساس تخصیص‌های فعال فعلی؛ نه مانده قطعی دفتر کل.'),
            ],
          ])))))),

          Row(children:[
            Expanded(child:DropdownButton<String>(value:_status,isExpanded:true,items:const [
              DropdownMenuItem(value:'ALL',child:Text('همه وضعیت‌ها')),
              DropdownMenuItem(value:'PAID',child:Text('تسویه کامل')),
              DropdownMenuItem(value:'PARTIAL',child:Text('تسویه ناقص')),
              DropdownMenuItem(value:'UNPAID',child:Text('پرداخت نشده')),
            ],onChanged:(v){if(v!=null)setState(()=>_status=v);})),
            FilterChip(label: const Text('سنوات'), selected: _includeCarry,
              onSelected: (v) => setState(() { _includeCarry = v; if (!v) _selected.removeWhere((id) => (_summary?['carryInvoiceIds'] as List? ?? []).contains(id)); })),
            IconButton(tooltip: 'پاک کردن فیلترها', onPressed:()=>setState(_reset),icon:const Icon(Icons.filter_alt_off)),
          ]),
          Expanded(child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:SizedBox(width:560,child:Column(children:[
            Row(children:List.generate(4,(i)=>Expanded(child:Padding(padding:const EdgeInsets.all(3),child:TextField(controller:_filters[i],onChanged:(_)=>setState((){}),
              decoration:InputDecoration(isDense:true,labelText:['تاریخ','شماره','سررسید','مبلغ'][i],border:const OutlineInputBorder())))))),
            Expanded(child:SingleChildScrollView(child:DataTable(
              horizontalMargin: 8, columnSpacing: 12, dataRowMinHeight: 40, dataRowMaxHeight: 48, headingRowHeight: 42, showCheckboxColumn:true,sortColumnIndex:_sort,sortAscending:_ascending,
              columns:List.generate(4,(i)=>DataColumn(label:Text(['تاریخ فاکتور','شماره فاکتور','موعد پرداخت','مانده (ریال)'][i]),
                onSort:(index,asc)=>setState((){_sort=index;_ascending=asc;}))),
              rows:visible.map((r)=>DataRow(selected:_selected.contains(r.id),
                color:WidgetStatePropertyAll(r.isPaid?Colors.green.withValues(alpha:.13):r.paymentStatus=='PARTIAL'?Colors.orange.withValues(alpha:.13):null),
                onSelectChanged:_eligible(r)?(v)=>setState((){if(v==true && _selected.length<200){_selected.add(r.id);}else if(v!=true){_selected.remove(r.id);}}):null,
                cells:[
                  DataCell(Text(((_summary?['carryInvoiceIds'] as List? ?? []).contains(r.id) ? 'سنواتی · ' : '') + (r.invoiceDate??'—'))),
                  DataCell(Text(r.invoiceNumber??r.arsenFactorId.toString()),onTap:()=>Navigator.of(context).push(MaterialPageRoute(builder:(_)=>InvoiceDetailsPage(invoiceId:r.id,repository:_repository)))),
                  DataCell(Text(_date(r.dueDate))),
                  DataCell(Text(_money(_units(r.remainingAmount)))),
                ])).toList(),
            ))),
          ])))),
          Card(child:Padding(padding:const EdgeInsets.all(8),child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:Text('انتخاب: ${_selected.length}  |  رأس: $_maturity  |  جمع: ${_money(_sum(_picked))} ریال')))),
          if(_selected.isNotEmpty) Row(children:[
            Expanded(child:FilledButton(onPressed:_settle,child:const Text('پرداخت'))),
            const SizedBox(width:8),
            Expanded(child:OutlinedButton(onPressed:_units(summary?['receivable']?.toString()) > BigInt.zero ? _offset : null,child:const Text('تهاتر'))),
            const SizedBox(width:8),
            Expanded(child:OutlinedButton(onPressed:()=>setState(_reset),child:const Text('انصراف'))),
          ]),
        ],
      ])));
  }
}
