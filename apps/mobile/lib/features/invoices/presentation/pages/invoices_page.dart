import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../dashboard/presentation/providers/dashboard_provider.dart';
import 'package:shamsi_date/shamsi_date.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../settings/presentation/providers/communication_settings_provider.dart';
import '../../data/manager_invoices_repository.dart';
import '../../domain/manager_invoice.dart';
import 'invoice_settlement_page.dart';

class InvoicesPage extends ConsumerStatefulWidget {
  const InvoicesPage({super.key});

  @override
  ConsumerState<InvoicesPage> createState() => _InvoicesPageState();
}

class _InvoicesPageState extends ConsumerState<InvoicesPage> {
  final _searchController = TextEditingController();
  final List<ManagerInvoiceSummary> _items = [];
  final Set<String> _selectedInvoiceIds = <String>{};

  bool _loading = true;
  bool _loadingMore = false;

  String? _error;
  String _query = '';

  int _page = 1;
  int _totalPages = 1;
  int _totalCount = 0;

  ManagerInvoicesRepository get _repository =>
      ManagerInvoicesRepository(ref.read(apiClientProvider));

  @override
  void initState() {
    super.initState();
    Future.microtask(() => _load(reset: true));
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load({required bool reset}) async {
    if (reset) {
      if (mounted) {
        setState(() {
          _loading = true;
          _error = null;
          _page = 1;
          _selectedInvoiceIds.clear();
        });
      }
    } else {
      if (_loadingMore || _page >= _totalPages) {
        return;
      }

      setState(() {
        _loadingMore = true;
      });
    }

    try {
      final requestedPage = reset ? 1 : _page + 1;

      final result = await _repository.getPage(
        query: _query,
        page: requestedPage,
      );

      if (!mounted) {
        return;
      }

      setState(() {
        if (reset) {
          _items
            ..clear()
            ..addAll(result.items);
        } else {
          _items.addAll(result.items);
        }

        _page = result.page;
        _totalPages = result.totalPages;
        _totalCount = result.totalCount;
        _error = null;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _error = 'دریافت فاکتورها انجام نشد. اتصال به سرور را بررسی کنید.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _search() async {
    FocusScope.of(context).unfocus();

    setState(() {
      _query = _searchController.text.trim();
    });

    await _load(reset: true);
  }

  Future<void> _clearSearch() async {
    _searchController.clear();

    setState(() {
      _query = '';
    });

    await _load(reset: true);
  }

  Iterable<ManagerInvoiceSummary> get _selectedInvoices =>
      _items.where((invoice) => _selectedInvoiceIds.contains(invoice.id));

  String? get _selectedCompanyId {
    for (final invoice in _selectedInvoices) {
      return invoice.company.id;
    }
    return null;
  }

  double get _selectedTotal => _selectedInvoices.fold<double>(
    0,
    (sum, invoice) => sum + (double.tryParse(invoice.remainingAmount) ?? 0),
  );

  bool _canSelect(ManagerInvoiceSummary invoice) {
    return invoice.factorDocType == 1 &&
        !invoice.isDeletedInArsen &&
        invoice.paymentStatus != 'PAID' &&
        (double.tryParse(invoice.remainingAmount) ?? 0) > 0;
  }

  void _toggleSelection(ManagerInvoiceSummary invoice, bool selected) {
    if (!selected) {
      setState(() => _selectedInvoiceIds.remove(invoice.id));
      return;
    }

    if (!_canSelect(invoice)) {
      return;
    }

    final companyId = _selectedCompanyId;
    if (companyId != null && companyId != invoice.company.id) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('فاکتورهای انتخابی باید متعلق به یک شرکت باشند.'),
        ),
      );
      return;
    }

    setState(() => _selectedInvoiceIds.add(invoice.id));
  }

  Future<void> _openSettlement() async {
    if (_selectedInvoiceIds.isEmpty) {
      return;
    }

    final completed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => InvoiceSettlementPage(
          invoiceIds: _selectedInvoiceIds.toList(growable: false),
          repository: _repository,
        ),
      ),
    );

    if (completed == true && mounted) {
      await _load(reset: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('فاکتورها'),
          actions: [
            IconButton(
              tooltip: 'بروزرسانی',
              onPressed: _loading ? null : () => _load(reset: true),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: TextField(
                controller: _searchController,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  labelText: 'جستجو در فاکتورها',
                  hintText: 'شماره فاکتور یا نام شرکت',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _query.isEmpty
                      ? IconButton(
                          tooltip: 'جستجو',
                          onPressed: _search,
                          icon: const Icon(Icons.arrow_back),
                        )
                      : IconButton(
                          tooltip: 'پاک کردن',
                          onPressed: _clearSearch,
                          icon: const Icon(Icons.close),
                        ),
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            if (!_loading && _error == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    'نمایش ${_items.length} از $_totalCount فاکتور',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
            Expanded(child: _buildBody()),
          ],
        ),
        bottomNavigationBar: _selectedInvoiceIds.isEmpty
            ? null
            : _InvoiceSelectionBar(
                count: _selectedInvoiceIds.length,
                companyName: _selectedInvoices.first.company.name,
                total: _selectedTotal,
                onClear: () => setState(_selectedInvoiceIds.clear),
                onSettle: _openSettlement,
              ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null && _items.isEmpty) {
      return _InvoiceErrorView(
        message: _error!,
        onRetry: () => _load(reset: true),
      );
    }

    if (_items.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _load(reset: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: const [
            SizedBox(height: 120),
            Icon(Icons.receipt_long_outlined, size: 60),
            SizedBox(height: 12),
            Center(child: Text('فاکتوری پیدا نشد.')),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 24),
        itemCount: _items.length + 1,
        itemBuilder: (context, index) {
          if (index == _items.length) {
            if (_page >= _totalPages) {
              return const SizedBox(height: 12);
            }

            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: _loadingMore
                    ? const CircularProgressIndicator()
                    : OutlinedButton.icon(
                        onPressed: () => _load(reset: false),
                        icon: const Icon(Icons.expand_more),
                        label: const Text('نمایش فاکتورهای بیشتر'),
                      ),
              ),
            );
          }

          final invoice = _items[index];

          return _InvoiceCard(
            invoice: invoice,
            selected: _selectedInvoiceIds.contains(invoice.id),
            selectionEnabled:
                _canSelect(invoice) &&
                (_selectedCompanyId == null ||
                    _selectedCompanyId == invoice.company.id),
            onSelectionChanged: (value) => _toggleSelection(invoice, value),
            onTap: () async {
              await Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => InvoiceDetailsPage(
                    invoiceId: invoice.id,
                    repository: _repository,
                  ),
                ),
              );

              if (mounted) {
                await _load(reset: true);
              }
            },
          );
        },
      ),
    );
  }
}

class _InvoiceCard extends StatelessWidget {
  const _InvoiceCard({
    required this.invoice,
    required this.selected,
    required this.selectionEnabled,
    required this.onSelectionChanged,
    required this.onTap,
  });

  final ManagerInvoiceSummary invoice;
  final bool selected;
  final bool selectionEnabled;
  final ValueChanged<bool> onSelectionChanged;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final invoiceNumber =
        invoice.invoiceNumber ?? invoice.arsenFactorId.toString();

    final colorScheme = Theme.of(context).colorScheme;
    final cardColor = selected
        ? colorScheme.primaryContainer.withValues(alpha: 0.55)
        : invoice.paymentStatus == 'PAID'
        ? Colors.green.withValues(alpha: 0.09)
        : invoice.paymentStatus == 'PARTIAL'
        ? Colors.orange.withValues(alpha: 0.10)
        : null;

    return Card(
      color: cardColor,
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Checkbox(
                    value: selected,
                    onChanged: selectionEnabled
                        ? (value) => onSelectionChanged(value == true)
                        : null,
                  ),
                  Expanded(
                    child: Text(
                      invoice.company.name,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (invoice.isDeletedInArsen)
                    const _InvoiceBadge(
                      text: 'حذف‌شده در آرسن',
                      icon: Icons.warning_amber_rounded,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 14,
                runSpacing: 7,
                children: [
                  _InvoiceInfo(icon: Icons.tag, text: 'شماره: $invoiceNumber'),
                  _InvoiceInfo(
                    icon: Icons.calendar_today_outlined,
                    text: 'تاریخ: ${invoice.invoiceDate ?? '-'}',
                  ),
                  _InvoiceInfo(
                    icon: Icons.inventory_2_outlined,
                    text: '${invoice.itemCount} قلم',
                  ),
                  if (invoice.paymentDays != null)
                    _InvoiceInfo(
                      icon: Icons.schedule,
                      text: 'مهلت ${invoice.paymentDays} روز',
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    invoice.paymentStatus == 'PAID'
                        ? Icons.check_circle
                        : invoice.paymentStatus == 'PARTIAL'
                        ? Icons.timelapse
                        : Icons.radio_button_unchecked,
                    color: invoice.paymentStatus == 'PAID'
                        ? Colors.green
                        : invoice.paymentStatus == 'PARTIAL'
                        ? Colors.orange.shade800
                        : colorScheme.outline,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    invoice.paymentStatus == 'PAID'
                        ? 'پرداخت شده'
                        : invoice.paymentStatus == 'PARTIAL'
                        ? 'پرداخت بخشی'
                        : 'پرداخت نشده',
                    style: TextStyle(
                      fontWeight: invoice.paymentStatus != 'UNPAID'
                          ? FontWeight.w700
                          : FontWeight.w400,
                    ),
                  ),
                  if (invoice.paymentStatus == 'PARTIAL') ...[
                    const Spacer(),
                    Text(
                      '${_formatAmount(invoice.remainingAmount)} ریال مانده',
                      style: TextStyle(
                        color: Colors.orange.shade900,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
              const Divider(height: 12),
              Row(
                children: [
                  const Icon(Icons.payments_outlined, size: 19),
                  const SizedBox(width: 6),
                  Text(
                    invoice.paymentStatus == 'UNPAID'
                        ? 'مبلغ قابل پرداخت:'
                        : 'مانده فاکتور:',
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      _formatAmount(invoice.remainingAmount),
                      textAlign: TextAlign.left,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(Icons.chevron_left),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InvoiceSelectionBar extends StatelessWidget {
  const _InvoiceSelectionBar({
    required this.count,
    required this.companyName,
    required this.total,
    required this.onClear,
    required this.onSettle,
  });

  final int count;
  final String companyName;
  final double total;
  final VoidCallback onClear;
  final VoidCallback onSettle;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Material(
        elevation: 12,
        color: Theme.of(context).colorScheme.surface,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$count فاکتور از $companyName',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  TextButton(
                    onPressed: onClear,
                    child: const Text('لغو انتخاب'),
                  ),
                ],
              ),
              Row(
                children: [
                  const Text('جمع مانده:'),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${_formatAmount(total.toString())} ریال',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: onSettle,
                    icon: const Icon(Icons.account_balance_wallet_outlined),
                    label: const Text('ثبت پرداخت'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class InvoiceDetailsPage extends StatefulWidget {
  const InvoiceDetailsPage({
    required this.invoiceId,
    required this.repository,
    super.key,
  });

  final String invoiceId;
  final ManagerInvoicesRepository repository;

  @override
  State<InvoiceDetailsPage> createState() => _InvoiceDetailsPageState();
}

class _InvoiceDetailsPageState extends State<InvoiceDetailsPage> {
  late Future<ManagerInvoiceDetails> _future;

  @override
  void initState() {
    super.initState();

    _future = widget.repository.getById(widget.invoiceId);
  }

  void _retry() {
    setState(() {
      _future = widget.repository.getById(widget.invoiceId);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('جزئیات فاکتور')),
        body: FutureBuilder<ManagerInvoiceDetails>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }

            if (snapshot.hasError || snapshot.data == null) {
              return _InvoiceErrorView(
                message: 'دریافت جزئیات فاکتور انجام نشد.',
                onRetry: () async => _retry(),
              );
            }

            return _InvoiceDetailsBody(invoice: snapshot.data!, repository: widget.repository, onChanged: _retry);
          },
        ),
      ),
    );
  }
}

class _InvoiceDetailsBody extends StatelessWidget {
  const _InvoiceDetailsBody({required this.invoice, required this.repository, required this.onChanged});

  final ManagerInvoicesRepository repository;

  final ManagerInvoiceDetails invoice;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final invoiceNumber =
        invoice.invoiceNumber ?? invoice.arsenFactorId.toString();

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        invoice.company.name,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (invoice.isDeletedInArsen)
                      const _InvoiceBadge(
                        text: 'حذف‌شده در آرسن',
                        icon: Icons.warning_amber_rounded,
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                _DetailRow(
                  label: 'وضعیت پرداخت',
                  value: invoice.paymentStatus == 'PAID'
                      ? 'پرداخت شده'
                      : invoice.paymentStatus == 'PARTIAL'
                      ? 'پرداخت بخشی'
                      : 'پرداخت نشده',
                  emphasize: invoice.paymentStatus != 'UNPAID',
                ),
                _DetailRow(label: 'شماره فاکتور', value: invoiceNumber),
                _DetailRow(
                  label: 'تاریخ فاکتور',
                  value: invoice.invoiceDate ?? '-',
                ),
                _DetailRow(
                  label: 'تاریخ تسویه',
                  value: invoice.settlementDate ?? '-',
                ),
                _DetailRow(
                  label: 'نوع سند',
                  value: invoice.factorDocTypeName ?? '-',
                ),
                if (invoice.paymentDays != null)
                  _DetailRow(
                    label: 'مهلت پرداخت',
                    value: '${invoice.paymentDays} روز',
                  ),
                _DetailRow(
                  label: 'جمع فاکتور',
                  value: _formatAmount(invoice.factorTotalPrice),
                ),
                _DetailRow(
                  label: 'تخفیف',
                  value: _formatAmount(invoice.factorDiscount),
                ),
                _DetailRow(
                  label: 'مالیات',
                  value: _formatAmount(invoice.factorTax),
                ),
                _DetailRow(
                  label: 'مبلغ قابل پرداخت',
                  value: _formatAmount(invoice.factorPayablePrice),
                  emphasize: true,
                ),
                _DetailRow(
                  label: 'مبلغ پرداخت‌شده',
                  value: _formatAmount(invoice.paidAmount),
                ),
                if ((double.tryParse(invoice.discountAmount) ?? 0) > 0)
                  _DetailRow(
                    label: 'تخفیف نقدی',
                    value: _formatAmount(invoice.discountAmount),
                  ),
                _DetailRow(
                  label: 'مانده',
                  value: _formatAmount(invoice.remainingAmount),
                  emphasize: true,
                ),
                if (invoice.barbariPrice != null)
                  _DetailRow(
                    label: 'باربری',
                    value: _formatAmount(invoice.barbariPrice),
                  ),
                if (invoice.description != null)
                  _DetailRow(label: 'توضیحات', value: invoice.description!),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _SettlementHistory(invoiceId: invoice.id, repository: repository, onChanged: onChanged),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'اقلام فاکتور (${invoice.items.length})',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 6),
        ...invoice.items.asMap().entries.map(
          (entry) => _InvoiceItemCard(index: entry.key + 1, item: entry.value),
        ),
      ],
    );
  }
}

class _SettlementHistory extends ConsumerStatefulWidget {
  const _SettlementHistory({required this.invoiceId, required this.repository, required this.onChanged});
  final String invoiceId;
  final ManagerInvoicesRepository repository;
  final VoidCallback onChanged;
  @override
  ConsumerState<_SettlementHistory> createState() => _SettlementHistoryState();
}

class _SettlementHistoryState extends ConsumerState<_SettlementHistory> {
  late Future<List<Map<String, dynamic>>> _history;
  @override
  void initState() {
    super.initState();
    _history = widget.repository.settlementHistory(widget.invoiceId);
  }
  String _date(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    if (date == null) return '—';
    final j = Jalali.fromDateTime(date.toLocal());
    return '${j.year}/${j.month.toString().padLeft(2,'0')}/${j.day.toString().padLeft(2,'0')}';
  }
  String _status(Map<String,dynamic> row) {
    if (row['deleted'] == true) return 'حذف‌شده';
    if (row['type'] == 'OFFSET') return 'تهاتر ثبت‌شده';
    return switch ((row['clearingStatus'] ?? row['status'])?.toString().toUpperCase()) {
      'ISSUED' => 'صادرشده؛ وصول تأیید نشده',
      'REGISTERED' => 'ثبت‌شده؛ وصول تأیید نشده',
      'CANCELLED' || 'VOIDED' => 'ابطال‌شده',
      'BOUNCED' => 'برگشتی',
      'CLEARED' => 'وصول‌شده',
      'BANK_DEPOSIT' => 'واریز بانکی',
      'POS_PAYMENT' => 'کارتخوان',
      _ => row['type'] == 'DISCOUNT' ? 'تخفیف' : 'وضعیت نامشخص',
    };
  }
  bool _updating = false;
  Future<void> _changeClearing(Map<String,dynamic> row, String status) async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: const Text('تغییر وضعیت بانکی چک'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(status == 'CLEARED' ? 'وصول واقعی چک تأیید شود؟' : 'مانده همه فاکتورهای مرتبط با این چک مجدداً فعال می‌شود.'),
        TextField(controller: controller, decoration: const InputDecoration(labelText: 'دلیل تغییر (الزامی)')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('انصراف')),
        FilledButton(onPressed: () { if (controller.text.trim().isNotEmpty) Navigator.pop(context,controller.text.trim()); }, child: const Text('تأیید')),
      ],
    ));
    controller.dispose();
    if (!mounted || reason == null || _updating) return;
    setState(() => _updating = true);
    try {
      await widget.repository.updateChequeClearing(widget.invoiceId,row['paymentId'].toString(),status,reason,row['clearingStatus']?.toString());
      if (mounted) {
        ref.invalidate(closedChequeCommitmentsProvider);
        widget.onChanged();
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تغییر وضعیت انجام نشد؛ سوابق را مجدداً بررسی کنید.')));
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  Future<void> _releaseAllocation(Map<String,dynamic> row) async {
    if (_updating) return;
    var reason = '';
    final confirmed = await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
      title:const Text('لغو تخصیص پرداخت'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        Text('مبلغ ${_formatAmount(row['amount']?.toString())} ریال از تسویه این فاکتور آزاد می‌شود. اصل چک یا واریزی و گردش حساب شرکت تغییر نمی‌کند.'),
        TextField(maxLength:1000,decoration:const InputDecoration(labelText:'دلیل لغو (الزامی)'),
          onChanged:(v)=>update(()=>reason=v.trim())),
      ]),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('انصراف')),
        FilledButton(onPressed:reason.isEmpty?null:()=>Navigator.pop(ctx,true),child:const Text('لغو تخصیص')),
      ],
    )));
    if (!mounted || confirmed!=true || _updating) return;
    setState(()=>_updating=true);
    try {
      await widget.repository.releaseAllocation(widget.invoiceId,row,reason);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('تخصیص لغو شد؛ اصل پرداخت محفوظ است.')));
      setState(()=>_history=widget.repository.settlementHistory(widget.invoiceId));
      widget.onChanged();
    } catch (_) {
      if (mounted) {
        setState(()=>_history=widget.repository.settlementHistory(widget.invoiceId));
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('نتیجه لغو تأیید نشد؛ وضعیت جدید را بررسی کنید.')));
      }
    } finally { if(mounted) setState(()=>_updating=false); }
  }

  Future<void> _open(String type, String id) async {
    try {
      final uri = await widget.repository.settlementAttachmentUrl(type,id);
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) throw StateError('Cannot open attachment');
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('باز کردن پیوست انجام نشد.')));
    }
  }
  @override
  Widget build(BuildContext context) {
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: Text('سوابق تسویه', style: TextStyle(fontWeight: FontWeight.bold))),
          IconButton(onPressed: () => setState(() => _history = widget.repository.settlementHistory(widget.invoiceId)), icon: const Icon(Icons.refresh)),
        ]),
        FutureBuilder<List<Map<String,dynamic>>>(future: _history, builder: (context,snapshot) {
          if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (snapshot.hasError) return const Text('دریافت سوابق انجام نشد؛ دوباره تلاش کنید.');
          final rows = snapshot.data ?? [];
          if (rows.isEmpty) return const Text('سابقه تسویه‌ای ثبت نشده است.');
          return Column(children: [
            for (final row in rows) Card(
              color: row['active'] == false ? Theme.of(context).colorScheme.errorContainer : null,
              child: Padding(padding: const EdgeInsets.all(10), child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(switch (row['type']) {'CHEQUE' => 'چک', 'CASH' => 'واریز', 'OFFSET' => 'تهاتر', _ => 'تخفیف'}, style: const TextStyle(fontWeight: FontWeight.bold)),
                  _DetailRow(label: 'مبلغ تخصیص', value: _formatAmount(row['amount']?.toString())),
                  if (row['paymentAmount'] != null) _DetailRow(label: 'مبلغ کل پرداخت', value: _formatAmount(row['paymentAmount'].toString())),
                  _DetailRow(label: 'تاریخ', value: _date(row['date'])),
                  _DetailRow(label: 'وضعیت', value: _status(row)),
                  if (row['reference'] != null) _DetailRow(label: 'شماره / پیگیری', value: row['reference'].toString()),
                  if (row['dueDate'] != null) _DetailRow(label: 'سررسید', value: _date(row['dueDate'])),
                  if (row['type'] == 'CHEQUE') _DetailRow(label: 'صیاد', value: row['isRegisteredInSayad'] == true ? 'ثبت شده' : 'ثبت نشده / نامشخص'),
                  if (row['bank'] is Map) _DetailRow(label: 'بانک', value: '${row['bank']['bankName'] ?? ''} — ${row['bank']['accountTitle'] ?? ''}'),
                  if (row['description'] != null) _DetailRow(label: 'توضیحات', value: row['description'].toString()),
                  if (row['clearingUpdatedAt'] != null) _DetailRow(label: 'تاریخ تغییر وضعیت', value: _date(row['clearingUpdatedAt'])),
                  if (row['type'] == 'CHEQUE' && row['active'] == true && row['clearingStatus'] == null)
                    Wrap(spacing: 8, children: [
                      for (final option in const {'CLEARED':'تأیید وصول','BOUNCED':'ثبت برگشت','VOIDED':'ابطال'}.entries)
                        OutlinedButton(onPressed: _updating ? null : () => _changeClearing(row,option.key), child: Text(option.value)),
                    ]),
                  if (['CHEQUE','CASH'].contains(row['type']) && row['updatedAt'] != null)
                    OutlinedButton.icon(onPressed:_updating?null:()=>_releaseAllocation(row),
                      icon:const Icon(Icons.link_off),label:const Text('لغو تخصیص به این فاکتور')),
                  if (row['active'] == false) const Text('این پرداخت در مانده معتبر محاسبه نمی‌شود.'),
                  for (final attachment in (row['attachments'] as List? ?? []))
                    TextButton.icon(onPressed: () => _open(row['type'].toString(),attachment['id'].toString()),
                      icon: const Icon(Icons.attach_file), label: Text(attachment['fileName'].toString())),
                ],
              )),
            ),
          ]);
        }),
      ],
    )));
  }
}

class _InvoiceItemCard extends StatelessWidget {
  const _InvoiceItemCard({required this.index, required this.item});

  final int index;
  final ManagerInvoiceItem item;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$index. ${item.drugName ?? 'بدون نام'}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              runSpacing: 7,
              children: [
                if (item.quantity != null)
                  _InvoiceInfo(
                    icon: Icons.numbers,
                    text: 'تعداد: ${_formatQuantity(item.quantity!)}',
                  ),
                if (item.packetQuantity != null)
                  _InvoiceInfo(
                    icon: Icons.inventory_outlined,
                    text: 'بسته: ${item.packetQuantity}',
                  ),
                if (item.purchasePrice != null)
                  _InvoiceInfo(
                    icon: Icons.shopping_cart_outlined,
                    text: 'خرید: ${_formatAmount(item.purchasePrice)}',
                  ),
                if (item.salePrice != null)
                  _InvoiceInfo(
                    icon: Icons.sell_outlined,
                    text: 'فروش: ${_formatAmount(item.salePrice)}',
                  ),
                if (item.expireDate != null)
                  _InvoiceInfo(
                    icon: Icons.event_outlined,
                    text: 'انقضا: ${item.expireDate}',
                  ),
                if (item.batchNumber != null)
                  _InvoiceInfo(
                    icon: Icons.qr_code_2,
                    text: 'بچ: ${item.batchNumber}',
                  ),
                if (item.barcode != null)
                  _InvoiceInfo(
                    icon: Icons.barcode_reader,
                    text: 'بارکد: ${item.barcode}',
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.label,
    required this.value,
    this.emphasize = false,
  });

  final String label;
  final String value;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final style = emphasize
        ? const TextStyle(fontWeight: FontWeight.w800)
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 115, child: Text('$label:', style: style)),
          Expanded(
            child: Text(value, textAlign: TextAlign.left, style: style),
          ),
        ],
      ),
    );
  }
}

class _InvoiceInfo extends StatelessWidget {
  const _InvoiceInfo({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [Icon(icon, size: 17), const SizedBox(width: 4), Text(text)],
    );
  }
}

class _InvoiceBadge extends StatelessWidget {
  const _InvoiceBadge({required this.text, required this.icon});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.error),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: Theme.of(context).colorScheme.error),
            const SizedBox(width: 4),
            Text(
              text,
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InvoiceErrorView extends StatelessWidget {
  const _InvoiceErrorView({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_outlined, size: 52),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('تلاش مجدد'),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatQuantity(double value) {
  if (value == value.roundToDouble()) {
    return value.toInt().toString();
  }

  return value.toString();
}

String _formatAmount(String? raw) {
  final normalized = raw?.trim();

  if (normalized == null || normalized.isEmpty) {
    return '-';
  }

  final split = normalized.split('.');
  var integerPart = split.first;

  final negative = integerPart.startsWith('-');

  if (negative) {
    integerPart = integerPart.substring(1);
  }

  final buffer = StringBuffer();

  for (var index = 0; index < integerPart.length; index++) {
    if (index > 0 && (integerPart.length - index) % 3 == 0) {
      buffer.write(',');
    }

    buffer.write(integerPart[index]);
  }

  final result = '${negative ? '-' : ''}$buffer';

  if (split.length < 2) {
    return result;
  }

  final decimalPart = split[1].replaceFirst(RegExp(r'0+$'), '');

  return decimalPart.isEmpty ? result : '$result.$decimalPart';
}
