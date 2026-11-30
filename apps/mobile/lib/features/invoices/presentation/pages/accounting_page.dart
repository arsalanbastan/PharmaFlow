import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shamsi_date/shamsi_date.dart';

import '../../../../shared/app_shell/app_scaffold.dart';
import '../../../../shared/widgets/date_picker/financial_date_picker.dart';
import '../../../../shared/app_shell/app_bottom_navigation.dart';
import '../../../settings/presentation/providers/communication_settings_provider.dart';
import '../../data/manager_invoices_repository.dart';
import '../../domain/manager_invoice.dart';
import 'invoice_settlement_page.dart';
import 'invoices_page.dart';
import 'receivables_page.dart';
import 'opening_adjustments_page.dart';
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
  bool _includeCarry = false;
  bool _summaryExpanded = false;
  final _filterFocus = List.generate(4, (_) => FocusNode());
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
    for (final node in _filterFocus) { node.addListener(_filterFocusChanged); }
    Future.microtask(_loadCompanies);
  }
  @override
  void dispose() {
    for (final node in _filterFocus) { node.removeListener(_filterFocusChanged); node.dispose(); }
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
    _status = 'ALL'; _sort = null; _ascending = false; _includeCarry = false; _summaryExpanded = false;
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
      final fields = [_invoiceDate(r.invoiceDate),r.invoiceNumber ?? r.arsenFactorId.toString(),_date(r.dueDate),_money(_units(r.remainingAmount))];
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
  Future<void> _openOpeningAdjustments() async {
    final company = _company;
    if (company == null) return;
    final name = _companies.firstWhere((c) => c.id == company).name;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) =>
      OpeningAdjustmentsPage(companyId: company, companyName: name, repository: _repository)));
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
  void _filterFocusChanged() {
    if (mounted) setState(() {});
  }

  String _invoiceDate(String? value) {
    final raw = value?.trim() ?? '';
    final match = RegExp(r'^(1[34]\d{2})[-/](\d{1,2})[-/](\d{1,2})').firstMatch(raw);
    if (match != null) {
      return '${match[1]}/${match[2]!.padLeft(2, '0')}/${match[3]!.padLeft(2, '0')}';
    }
    return _date(raw);
  }

  Future<void> _pickFilterDate(int index) async {
    FocusScope.of(context).unfocus();
    final parts = _filters[index].text.split('/');
    var initial = Jalali(_year, 1, 1);
    if (parts.length == 3) {
      try {
        initial = Jalali(int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]));
      } catch (_) {}
    }
    final chosen = await pickFinancialDate(context, initial);
    if (!mounted || chosen == null) return;
    setState(() {
      _filters[index].text = '${chosen.year}/${chosen.month.toString().padLeft(2, '0')}/${chosen.day.toString().padLeft(2, '0')}';
    });
  }

  Widget _fit(String value, {double size = 11, bool bold = false}) =>
    FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.center,
      child: Text(value, maxLines: 1, style: TextStyle(fontSize: size,
        fontWeight: bold ? FontWeight.w600 : FontWeight.normal)));

  Widget _cell(Widget child, int index) => Expanded(
    flex: const [24, 20, 24, 32][index],
    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: child));

  Widget _filter(int index) {
    final date = index == 0 || index == 2;
    final controller = _filters[index];
    return SizedBox(height: 32, child: TextField(
      controller: controller, focusNode: _filterFocus[index],
      readOnly: date, onTap: date ? () => _pickFilterDate(index) : null,
      keyboardType: index == 3 ? TextInputType.number : TextInputType.text,
      textAlign: TextAlign.center, style: const TextStyle(fontSize: 10),
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        isDense: true, hintText: const ['تاریخ', 'شماره', 'سررسید', 'مبلغ'][index],
        hintStyle: const TextStyle(fontSize: 10),
        contentPadding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
        border: const OutlineInputBorder(),
        suffixIcon: date && controller.text.isNotEmpty
          ? InkWell(onTap: () => setState(controller.clear), child: const Icon(Icons.close, size: 12))
          : null,
        suffixIconConstraints: const BoxConstraints(minWidth: 15, minHeight: 20),
      ),
    ));
  }

  Widget _check(bool? value, ValueChanged<bool?>? onChanged) => SizedBox(
    width: 30, height: 32, child: Checkbox(
      value: value, tristate: value == null, onChanged: onChanged,
      visualDensity: const VisualDensity(horizontal: -4, vertical: -4),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap));

  Widget _table(List<ManagerInvoiceSummary> visible) {
    final eligible = visible.where(_eligible).toList();
    final selectedCount = eligible.where((r) => _selected.contains(r.id)).length;
    final allSelected = eligible.isNotEmpty && selectedCount == eligible.length;
    return Column(children: [
      Row(children: [
        const SizedBox(width: 30),
        for (var i = 0; i < 4; i++) _cell(_filter(i), i),
      ]),
      ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest, child: Row(children: [
        _check(selectedCount == 0 ? false : allSelected ? true : null, eligible.isEmpty ? null : (_) {
          setState(() {
            if (allSelected) {
              _selected.removeAll(eligible.map((r) => r.id));
            } else {
              for (final r in eligible) {
                if (_selected.length >= 200) break;
                _selected.add(r.id);
              }
            }
          });
        }),
        for (var i = 0; i < 4; i++) _cell(
          InkWell(onTap: () => setState(() {
            _ascending = _sort == i ? !_ascending : true; _sort = i;
          }), child: SizedBox(height: 30, child: _fit(
            '${const ['تاریخ فاکتور','شماره فاکتور','سررسید','مانده (ریال)'][i]}${_sort == i ? (_ascending ? ' ↑' : ' ↓') : ''}',
            size: 10, bold: true))), i),
      ])),
      Expanded(child: visible.isEmpty ? const Center(child: Text('فاکتوری یافت نشد')) :
        ListView.builder(key: const PageStorageKey('accounting-invoice-rows'),
          itemCount: visible.length, itemBuilder: (context, index) {
            final r = visible[index];
            final selected = _selected.contains(r.id);
            return Container(
              decoration: BoxDecoration(
                color: selected ? Theme.of(context).colorScheme.primaryContainer :
                  r.isPaid ? Colors.green.withValues(alpha: .13) :
                  r.paymentStatus == 'PARTIAL' ? Colors.orange.withValues(alpha: .13) : null,
                border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: .35)))),
              child: Row(children: [
                _check(selected, _eligible(r) ? (v) => setState(() {
                  if (v == true && _selected.length < 200) { _selected.add(r.id); }
                  else if (v != true) { _selected.remove(r.id); }
                }) : null),
                _cell(_fit(_invoiceDate(r.invoiceDate)), 0),
                _cell(InkWell(onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) =>
                  InvoiceDetailsPage(invoiceId: r.id, repository: _repository))),
                  child: SizedBox(height: 32, child: _fit(r.invoiceNumber ?? r.arsenFactorId.toString()))), 1),
                _cell(_fit(_date(r.dueDate)), 2),
                _cell(_fit(_money(_units(r.remainingAmount))), 3),
              ]));
          })),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    String money(String key) => _money(_units(summary?[key]?.toString()));
    final visible = _visible;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final filterEditing = keyboard && _filterFocus.any((node) => node.hasFocus);
    final compactButton = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      minimumSize: const Size(0, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact);
    return AppScaffold(title: '', currentDestination: AppShellDestination.accounting,
      body: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Column(children: [
        if (!filterEditing) ...[
          Row(children: [
            Expanded(child: InkWell(onTap: _companies.isEmpty ? null : _pickCompany,
              child: Row(children: [
                Expanded(child: Text(_companies.where((c) => c.id == _company).firstOrNull?.name ?? 'انتخاب شرکت',
                  maxLines: 1, overflow: TextOverflow.ellipsis)),
                const Icon(Icons.search, size: 18), const Icon(Icons.arrow_drop_down),
              ]))),
            DropdownButton<int>(isDense: true, value: _year,
              items: List.generate(_currentYear-1299,(i)=>_currentYear-i).map((y)=>DropdownMenuItem(value:y,child:Text('$y'))).toList(),
              onChanged:(v){if(v!=null){setState(()=>_year=v);_load();}}),
            IconButton(visualDensity: VisualDensity.compact, onPressed:_loading?null:(_companies.isEmpty?_loadCompanies:_load),icon:const Icon(Icons.refresh,size:20)),
          ]),
          Row(children: [
            Expanded(child: TextButton.icon(style: compactButton, onPressed: _openRecovery, icon: const Icon(Icons.restore, size: 16),
              label: const Text('عملیات ناتمام', maxLines: 1, overflow: TextOverflow.ellipsis))),
            Expanded(child: TextButton.icon(style: compactButton, onPressed: _company == null ? null : _openReceivables,
              icon: const Icon(Icons.receipt_long, size: 16),
              label: const Text('دفتر مطالبات', maxLines: 1, overflow: TextOverflow.ellipsis))),
          ]),
          if (summary != null) Card(margin: const EdgeInsets.symmetric(vertical: 2),
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children:[
                Text('تعداد فاکتور باز: ${summary['currentUnpaidCount']}', style: const TextStyle(fontSize: 12)),
                Text('مانده حساب باز: ${money('closingPayable')} ریال', style: const TextStyle(fontSize: 12)),
                if (_summaryExpanded) ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .22),
                  child: SingleChildScrollView(child: DefaultTextStyle.merge(
                    style: const TextStyle(fontSize: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      TextButton.icon(onPressed: _openOpeningAdjustments, icon: const Icon(Icons.balance, size: 16), label: const Text('اصلاح مانده / سوابق')),
                      Text('اصلاح مانده طی سال: ${money('openingAdjustmentsInYear')} ریال'),
                      Text('مانده ابتدای سال: ${money('openingPayable')} ریال'),
                      Text('خرید طی سال: ${money('purchases')} ریال'),
                      Text('نقد: ${money('cashRecorded')} | چک: ${money('chequesRecorded')} ریال'),
                      Text('تخفیف: ${money('discountsAllocated')} ریال'),
                      Text('تهاتر طی سال: ${money('offsetsAllocated')} ریال'),
                      Text('مانده ثبت‌شده پایان دوره: ${money('closingPayable')} ریال'),
                      Text('مانده فاکتورهای باز: ${_money(_sum(_rows.where(_eligible)))} ریال'),
                      Text('اعتبار تخصیص‌نیافته: ${money('unallocatedPayments')} ریال'),
                      Text('مانده فعلی سنوات قبل: ${money('currentPriorYearPayable')} ریال'),
                      Text('آخرین پرداخت ثبت‌شده: ${_date(summary['latestPaymentDate']?.toString())}'),
                      if (summary['receivable'] != null) ...[
                        Text('مانده مطالبات ثبت‌شده: ${money('receivable')} ریال'),
                        Text('دریافت طی سال: ${money('receipts')} ریال'),
                        Text('خالص حساب ثبت‌شده: ${money('recordedNetPayable')} ریال'),
                        const Text('مطالبات فقط بر اساس دفتر دستی؛ اسناد قدیمی خودکار وارد نشده‌اند.'),
                      ] else const Text('مطالبات فروش: اطلاعات وصول موجود نیست'),
                      if (summary['unclassifiedInvoiceCount'] != 0) Text('اسناد ناقص: ${summary['unclassifiedInvoiceCount']}'),
                      const Text('گردش حساب بر اساس اسناد ثبت‌شده است؛ کامل بودن سوابق و مانده اولیه باید بررسی شود.'),
                    ])))),
                InkWell(onTap: () => setState(() => _summaryExpanded = !_summaryExpanded),
                  child: SizedBox(height: 24, child: Center(child: Icon(
                    _summaryExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down, size: 22)))),
              ]))),
        ],
        if (_loading) const Expanded(child:Center(child:CircularProgressIndicator()))
        else if (_error != null) Expanded(child:Center(child:Text(_error!)))
        else ...[
          if (!filterEditing) Row(children:[
            Expanded(child:DropdownButton<String>(value:_status,isExpanded:true,isDense:true,items:const [
              DropdownMenuItem(value:'ALL',child:Text('همه وضعیت‌ها')),
              DropdownMenuItem(value:'PAID',child:Text('تسویه کامل')),
              DropdownMenuItem(value:'PARTIAL',child:Text('تسویه ناقص')),
              DropdownMenuItem(value:'UNPAID',child:Text('پرداخت نشده')),
            ],onChanged:(v){if(v!=null)setState(()=>_status=v);})),
            FilterChip(label: const Text('سال های گذشته', style: TextStyle(fontSize: 11)), selected: _includeCarry,
              visualDensity: VisualDensity.compact, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onSelected: (v) => setState(() { _includeCarry = v; if (!v) _selected.removeWhere((id) => (_summary?['carryInvoiceIds'] as List? ?? []).contains(id)); })),
            IconButton(visualDensity: VisualDensity.compact, tooltip: 'پاک کردن فیلترها', onPressed:()=>setState(_reset),icon:const Icon(Icons.filter_alt_off,size:18)),
          ]),
          Expanded(child: _table(visible)),
          if (!filterEditing) ...[
            Card(margin: const EdgeInsets.symmetric(vertical: 2), child:Padding(padding:const EdgeInsets.all(4),
              child: SizedBox(width: double.infinity, child: _fit('انتخاب: ${_selected.length} | رأس: $_maturity | جمع: ${_money(_sum(_picked))} ریال', size: 12)))),
            if(_selected.isNotEmpty) Row(children:[
              Expanded(child:FilledButton(onPressed:_settle,child:const Text('پرداخت'))),
              const SizedBox(width:4),
              Expanded(child:OutlinedButton(onPressed:_units(summary?['receivable']?.toString()) > BigInt.zero ? _offset : null,child:const Text('تهاتر'))),
              const SizedBox(width:4),
              Expanded(child:OutlinedButton(onPressed:()=>setState(_reset),child:const Text('انصراف'))),
            ]),
          ],
        ],
      ])));
  }
}
