import 'dart:math';
import '../../../../core/network/settlement_attachment_recovery.dart';
import '../../../cash_payments/presentation/widgets/cash_payment_attachment_section.dart';
import '../../../cheques/presentation/widgets/cheque_attachment_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shamsi_date/shamsi_date.dart';

import '../../../../shared/widgets/date_picker/financial_date_picker.dart';
import '../../../cheques/presentation/utils/cheque_input_formatters.dart';
import '../../../cheques/presentation/utils/cheque_text_utils.dart';
import '../../data/manager_invoices_repository.dart';
import '../../domain/manager_invoice_settlement.dart';
import '../../domain/settlement_period_capacity.dart';
import '../../domain/settlement_split.dart';
import '../../domain/smart_settlement.dart';
import '../../../cheques/presentation/providers/active_cheques_provider.dart';
import '../../../dashboard/presentation/providers/dashboard_provider.dart';
import '../../../cash_payments/presentation/providers/active_cash_payments_provider.dart';
import '../../../settings/presentation/providers/communication_settings_provider.dart';
import '../../../settings/presentation/providers/app_preferences_provider.dart';

class _ExtraCheque {
  final amount = TextEditingController();
  final number = TextEditingController();
  final sayad = TextEditingController();
  String? bankId;
  Jalali? due;
  List<ChequeAttachmentDraft> drafts = const [];
  void dispose() { amount.dispose(); number.dispose(); sayad.dispose(); }
}

class InvoiceSettlementPage extends ConsumerStatefulWidget {
  const InvoiceSettlementPage({
    required this.invoiceIds,
    required this.repository,
    super.key,
  });

  final List<String> invoiceIds;
  final ManagerInvoicesRepository repository;

  @override
  ConsumerState<InvoiceSettlementPage> createState() => _InvoiceSettlementPageState();
}

class _InvoiceSettlementPageState extends ConsumerState<InvoiceSettlementPage> {
  final _formKey = GlobalKey<FormState>();
  final _chequeAmountController = TextEditingController();
  final _chequeNumberController = TextEditingController();
  final _sayadController = TextEditingController();
  bool _notesInitialized = false;
  List<ChequeAttachmentDraft> _chequeDrafts = const [];
  List<CashPaymentAttachmentDraft> _cashDrafts = const [];
  final _cashAmountController = TextEditingController();
  final _trackingNumberController = TextEditingController();
  final _discountController = TextEditingController();
  BigInt _previousDiscount = BigInt.zero;
  final _discountDescriptionController = TextEditingController();
  final _notesController = TextEditingController();

  late Future<InvoiceSettlementPreparation> _preparation;
  bool _useCheque = false;
  bool _useCash = false;
  final _oldPayments = <String, BigInt>{};
  String _paymentKey(ExistingSettlementPayment p) => '${p.kind}:${p.paymentId}';
  BigInt get _oldTotal => _oldPayments.values.fold<BigInt>(BigInt.zero, (a,b) => a+b);
  bool _showCombined = false;
  int _combinedExtension = 0;
  String? _combinedBasis;
  bool _autoBalance = true;
  bool _adjusting = false;
  InvoiceSettlementPreparation? _formData;
  bool _saving = false;
  Map<String, dynamic>? _pendingRequest;
  bool _checkingPending = true;
  bool _pendingReadFailed = false;

  String _newRequestId() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0,8)}-${hex.substring(8,12)}-${hex.substring(12,16)}-${hex.substring(16,20)}-${hex.substring(20)}';
  }

  Future<void> _restorePending() async {
    try {
      final recovery = widget.repository.recovery;
      if (await recovery.hasLegacySettlement()) throw StateError('Legacy settlement requires reconciliation.');
      final record = await recovery.pending();
      if (record != null && record['endpoint'] != '/invoices/settlement') {
        throw StateError('Recover previous financial operation in accounting.');
      }
      final request = record == null ? null : Map<String,dynamic>.from(record['body'] as Map);
      if (mounted) setState(() { _pendingRequest=request; _checkingPending=false; _pendingReadFailed=false; });
    } catch (_) {
      if (mounted) setState(() { _checkingPending=false; _pendingReadFailed=true; });
    }
  }

  Future<void> _sendPending() async {
    final request = _pendingRequest;
    if (request == null || _saving) return;
    setState(() => _saving=true);
    try {
      await widget.repository.createSettlement(request);
      if (!mounted) return;
      setState(() => _pendingRequest=null);
      var refreshed = false;
      var filesQueued = true;
      try {
        final result = await ref.read(syncServiceProvider).syncNow();
        refreshed = result.performedServerCheck && !result.hasFailures && !result.serverUnavailable;
      } catch (_) { /* Payment already committed: never retry because refresh failed. */ }
      try {
        if (await widget.repository.recovery.attachments.enqueueConfirmed() > 0 && mounted) {
          await ref.read(syncServiceProvider).syncNow();
        }
      } catch (_) { filesQueued = false; }
      if (!mounted) return;
      ref.invalidate(activeChequesProvider);
      ref.invalidate(activeChequeLookupProvider);
      ref.invalidate(activeCashPaymentsProvider);
      ref.invalidate(activeCashPaymentLookupProvider);
      ref.invalidate(closedChequeCommitmentsProvider);
      ref.invalidate(dashboardSummaryProvider);
      ref.invalidate(unregisteredChequesCardProvider);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(!filesQueued ? 'پرداخت ثبت شد؛ پیوست‌ها در مرکز بازیابی مالی محفوظ هستند. پرداخت را تکرار نکنید.' : refreshed ? 'پرداخت فاکتورها با موفقیت ثبت شد.' : 'پرداخت در سرور ثبت شد؛ همگام‌سازی لیست‌ها کامل نشد. پرداخت را تکرار نکنید.')));
      Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('نتیجه پرداخت تأیید نشد؛ همان درخواست را بررسی کنید.')));
    } finally {
      if (mounted) setState(() => _saving=false);
    }
  }
  String? _chequeBankAccountId;
  String? _cashBankAccountId;
  String _cashPaymentMethod = 'BANK_DEPOSIT';
  Jalali _chequeDate = Jalali.now();
  Jalali? _chequeDueDate;
  int _graceDays = 0;
  String _allocationOrder = 'OLDEST_DUE_FIRST';
  final _manual = <String, String>{};
  final _percentController = TextEditingController();
  final _extraCheques = <_ExtraCheque>[];

  BigInt? _units(String value) {
    final match = RegExp(r'^(\d+)(?:\.(\d{1,4}))?$').firstMatch(value.replaceAll(',', '').trim());
    if (match == null) return null;
    return BigInt.parse(match.group(1)!) * BigInt.from(10000) +
        BigInt.parse((match.group(2) ?? '').padRight(4, '0'));
  }

  Jalali? _initialMaturity(InvoiceSettlementPreparation data) {
    final date = DateTime.tryParse(data.weightedDueDate ?? '');
    return date == null ? null : Jalali.fromDateTime(date);
  }

  Map<String, BigInt>? _allocationPlan(InvoiceSettlementPreparation data, BigInt total) {
    final rows = [...data.invoices]..sort((a,b) {
      final order = (a.dueDate ?? '9999-12-31').compareTo(b.dueDate ?? '9999-12-31');
      return order != 0 ? order : a.id.compareTo(b.id);
    });
    final balances = <String, BigInt>{};
    for (final row in rows) {
      final value = _units(row.remainingAmount);
      if (value == null) return null;
      balances[row.id] = value;
    }
    final capacity = balances.values.fold(BigInt.zero, (a,b) => a+b);
    if (total < BigInt.zero || total > capacity) return null;
    final result = <String, BigInt>{};
    if (_allocationOrder == 'MANUAL') {
      for (final row in rows) {
        final value = _units(_manual[row.id] ?? '0');
        if (value == null || value > balances[row.id]!) return null;
        result[row.id] = value;
      }
      return result.values.fold(BigInt.zero, (a,b) => a+b) == total ? result : null;
    }
    if (_allocationOrder == 'PROPORTIONAL' && capacity > BigInt.zero) {
      final ids = balances.keys.toList();
      for (final id in ids) { result[id] = total * balances[id]! ~/ capacity; }
      ids.sort((a,b) {
        final cmp = (total * balances[b]! % capacity).compareTo(total * balances[a]! % capacity);
        return cmp != 0 ? cmp : a.compareTo(b);
      });
      var left = total - result.values.fold(BigInt.zero, (a,b) => a+b);
      for (final id in ids) {
        if (left == BigInt.zero) break;
        result[id] = result[id]! + BigInt.one;
        left -= BigInt.one;
      }
      return result;
    }
    var left = total;
    for (final row in rows) {
      final balance = balances[row.id]!;
      final value = balance < left ? balance : left;
      result[row.id] = value;
      left -= value;
    }
    return result;
  }

  Jalali? _computedMaturity(InvoiceSettlementPreparation data) {
    if (!_useCheque) return null;
    final cash = _useCash ? _units(_cashAmountController.text) : BigInt.zero;
    final firstCheque = _units(_chequeAmountController.text);
    final extras = _extraCheques.map((c) => _units(c.amount.text)).toList();
    if (firstCheque == null || extras.any((a) => a == null)) return null;
    final cheque = extras.fold(firstCheque, (sum, a) => sum + a!);
    final discount = _discountController.text.trim().isEmpty ? BigInt.zero : _units(_discountController.text);
    final total = _units(data.totalRemainingAmount);
    if (cash == null || discount == null || total == null ||
        cheque <= BigInt.zero || cash + cheque + discount + _oldTotal > total) return null;
    // Match server allocation: cash and cheque settle the oldest maturities first;
    // discounts consume the remaining selected balance, without a cash time value.
    final plan = _allocationPlan(data, cash + cheque + discount + _oldTotal);
    if (plan == null) return null;
    var payable = cash + cheque + _oldTotal;
    var moment = BigInt.zero;
    final invoices = [...data.invoices]..sort((a, b) {
      if (_allocationOrder != 'OLDEST_DUE_FIRST') return data.invoices.indexOf(a).compareTo(data.invoices.indexOf(b));
      final order = (a.dueDate ?? '9999-12-31').compareTo(b.dueDate ?? '9999-12-31');
      return order != 0 ? order : a.id.compareTo(b.id);
    });
    for (final invoice in invoices) {
      if (payable == BigInt.zero) break;
      final date = DateTime.tryParse(invoice.dueDate ?? '');
      final amount = plan[invoice.id];
      if (amount == BigInt.zero) continue;
      if (date == null || amount == null) return null;
      final allocated = amount < payable ? amount : payable;
      final days = DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/ 86400000;
      moment += allocated * BigInt.from(days);
      payable -= allocated;
    }
    if (payable != BigInt.zero) return null;
    final cashDate = _cashDate.toDateTime();
    final cashDays = DateTime.utc(cashDate.year, cashDate.month, cashDate.day).millisecondsSinceEpoch ~/ 86400000;
    var oldMoment = BigInt.zero;
    for (final p in data.existingPayments) {
      final amount = _oldPayments[_paymentKey(p)] ?? BigInt.zero;
      if (amount == BigInt.zero) continue;
      final date = DateTime.tryParse(p.kind == 'CHEQUE' ? (p.dueDate ?? '') : p.date);
      if (date == null) return null;
      oldMoment += amount * BigInt.from(DateTime.utc(date.year,date.month,date.day).millisecondsSinceEpoch ~/ 86400000);
    }
    final numerator = moment - cash * BigInt.from(cashDays) - oldMoment;
    var rounded = numerator ~/ cheque;
    final rem = numerator - rounded * cheque;
    if (rem >= BigInt.zero && rem * BigInt.from(2) >= cheque) rounded += BigInt.one;
    if (rem < BigInt.zero && -rem * BigInt.from(2) > cheque) rounded -= BigInt.one;
    if (rounded.abs() > BigInt.from(100000)) return null;
    final result = DateTime.fromMillisecondsSinceEpoch(rounded.toInt() * 86400000, isUtc: true);
    return Jalali.fromDateTime(result);
  }

  Jalali? _automaticDueDate(InvoiceSettlementPreparation data) {
    final date = _computedMaturity(data);
    if (date == null) return null;
    final civil = date.toDateTime();
    return Jalali.fromDateTime(DateTime.utc(civil.year, civil.month, civil.day).add(Duration(days: _graceDays)));
  }

  Jalali _cashDate = Jalali.now();

  @override
  void initState() {
    super.initState();
    _preparation = widget.repository.prepareSettlement(widget.invoiceIds);
    _restorePending();
    for (final controller in <TextEditingController>[
      _chequeAmountController,
      _cashAmountController,
    ]) {
      controller.addListener(_amountChanged);
    }
    _discountController.addListener(_discountChanged);
  }

  @override
  void dispose() {
    for (final controller in <TextEditingController>[
      _chequeAmountController,
      _cashAmountController,
    ]) {
      controller.removeListener(_amountChanged);
    }
    _discountController.removeListener(_discountChanged);
    for (final cheque in _extraCheques) { cheque.dispose(); }
    _chequeAmountController.dispose();
    _chequeNumberController.dispose();
    _sayadController.dispose();
    _cashAmountController.dispose();
    _trackingNumberController.dispose();
    _discountController.dispose();
    _percentController.dispose();
    _discountDescriptionController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _discountChanged() {
    final current = _units(_discountController.text) ?? BigInt.zero;
    final delta = current - _previousDiscount;
    _previousDiscount = current;
    if (!mounted || _adjusting) return;
    if (_autoBalance && _formData != null) {
      _balancePayments(_formData!);
    } else if (delta != BigInt.zero && (_useCheque || _useCash)) {
      // Preserve the manually selected settlement total as far as possible.
      // A discount reduces actual payment, never increases it.
      _adjusting = true;
      try {
        final controller = _useCheque ? _chequeAmountController : _cashAmountController;
        final amount = _units(controller.text) ?? BigInt.zero;
        final revised = amount - delta;
        _setAmount(controller, revised > BigInt.zero ? revised : BigInt.zero);
      } finally { _adjusting = false; }
    }
    setState(() {});
  }

  void _amountChanged() {
    if (_adjusting || !mounted) return;
    if (_autoBalance && _formData != null) _balancePayments(_formData!);
    setState(() {});
  }

  void _setAmount(TextEditingController controller, BigInt units) {
    final digits = (units ~/ BigInt.from(10000)).toString();
    final remainder = (units % BigInt.from(10000)).toString().padLeft(4, '0').replaceFirst(RegExp(r'0+$'), '');
    final text = digits.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',') + (remainder.isEmpty ? '' : '.$remainder');
    controller.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }

  void _balancePayments(InvoiceSettlementPreparation data) {
    if (_adjusting) return;
    _adjusting = true;
    try {
      final total = _units(data.totalRemainingAmount) ?? BigInt.zero;
      final discount = _units(_discountController.text) ?? BigInt.zero;
      final cash = _useCheque && _useCash ? (_units(_cashAmountController.text) ?? BigInt.zero) : BigInt.zero;
      final extra = _extraCheques.fold(BigInt.zero, (a, c) => a + (_units(c.amount.text) ?? BigInt.zero));
      final remaining = total - _oldTotal - discount - cash - (_useCheque ? extra : BigInt.zero);
      if (_useCheque) _setAmount(_chequeAmountController, remaining > BigInt.zero ? remaining : BigInt.zero);
      else if (_useCash) _setAmount(_cashAmountController, remaining > BigInt.zero ? remaining : BigInt.zero);
    } finally { _adjusting = false; }
  }

  Jalali _officialDate(Jalali date) {
    final candidates = <Jalali>[
      Jalali(date.year,date.month,5), Jalali(date.year,date.month,15), Jalali(date.year,date.month,25),
    ];
    final previous = Jalali(date.year,date.month,1).addMonths(-1);
    final next = Jalali(date.year,date.month,1).addMonths(1);
    candidates.addAll([Jalali(previous.year,previous.month,25), Jalali(next.year,next.month,5)]);
    candidates.sort((a,b) {
      final ad = a.toDateTime().difference(date.toDateTime()).inDays.abs();
      final bd = b.toDateTime().difference(date.toDateTime()).inDays.abs();
      final cmp = ad.compareTo(bd);
      return cmp != 0 ? cmp : b.toDateTime().compareTo(a.toDateTime());
    });
    return candidates.first;
  }

  Future<void> _suggestNumber(String? bankId, TextEditingController controller) async {
    if (bankId == null) return;
    final original = controller.text;
    try {
      final lookup = await ref.read(activeChequeLookupProvider.future);
      final account = lookup.bankAccountsById.values.where((b) => b.serverUuid == bankId).firstOrNull;
      if (account?.id == null || !mounted) return;
      final latest = await ref.read(localChequeRepositoryProvider).suggestLatestChequeNumber(account!.id!);
      if (!mounted || (!identical(controller, _chequeNumberController) && !_extraCheques.any((c) => identical(c.number,controller)))) return;
      if (controller.text != original) return;
      final currentBank = identical(controller, _chequeNumberController) ? _chequeBankAccountId :
        _extraCheques.where((c) => identical(c.number, controller)).firstOrNull?.bankId;
      if (currentBank != bankId) return;
      final parsed = BigInt.tryParse(latest ?? '');
      if (parsed == null) return;
      var next = parsed + BigInt.one;
      final reserved = <String>{
        if (!identical(controller, _chequeNumberController) && _chequeBankAccountId == bankId) _chequeNumberController.text,
        for (final c in _extraCheques) if (!identical(c.number, controller) && c.bankId == bankId) c.number.text,
      };
      while (reserved.contains(next.toString().padLeft((latest ?? '').length, '0')) || reserved.contains(next.toString())) { next += BigInt.one; }
      controller.text = next.toString().padLeft((latest ?? '').length, '0');
    } catch (_) { /* Number remains editable when local history is unavailable. */ }
  }

  void _addSuggestedCheque(InvoiceSettlementPreparation data) {
    final current = _units(_chequeAmountController.text) ?? BigInt.zero;
    final target = _automaticDueDate(data);
    if (current < BigInt.from(20000) || target == null) return;
    final active = ref.read(activeChequesProvider).valueOrNull;
    final closed = ref.read(closedChequeCommitmentsProvider).valueOrNull;
    final settings = ref.read(appPreferencesProvider).valueOrNull;
    if (active == null || closed == null || settings == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ابتدا ظرفیت دوره‌ها را دریافت کنید.')));
      return;
    }
    final existing = commitmentEligibleCheques(active, closedIds: closed).map((c) =>
      PlannedChequeCommitment(c.dueDate,c.amountRial)).toList();
    for (final c in _extraCheques) {
      if (c.due != null) existing.add(PlannedChequeCommitment(c.due!.toDateTime(),_amount(c.amount).round()));
    }
    final base = _officialDate(target);
    final dates = <Jalali>{base,..._alternativeDates(base)};
    for (final d in dates.toList()) { dates.addAll(_alternativeDates(d)); }
    final ordered = dates.where((d) => !d.toDateTime().isBefore(_chequeDate.toDateTime())).toList()
      ..sort((a,b) => a.toDateTime().compareTo(b.toDateTime()));
    BigInt capacity(Jalali d) {
      final p = settlementPeriodCapacity(existing: existing, planned: [PlannedChequeCommitment(d.toDateTime(),0)], limit: settings.thresholds.red).first;
      return BigInt.from(max(0,p.remaining))*BigInt.from(10000);
    }
    int day(Jalali d) {
      final civil=d.toDateTime();
      return DateTime.utc(civil.year,civil.month,civil.day).millisecondsSinceEpoch ~/ 86400000;
    }
    final unit=BigInt.from(10000);
    if(current % unit != BigInt.zero || _extraCheques.any((c)=>c.due==null || (_units(c.amount.text)??BigInt.zero)%unit!=BigInt.zero)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('برای تقسیم خودکار، مبالغ چک‌ها باید ریال کامل و تاریخ‌ها مشخص باشند.')));
      return;
    }
    var total=current ~/ unit;
    var fixedMoment=BigInt.zero;
    for(final c in _extraCheques) {
      final amount=(_units(c.amount.text)??BigInt.zero) ~/ unit;
      total+=amount;
      fixedMoment+=amount*BigInt.from(day(c.due!));
    }
    final proposal=suggestChequeSplit(amount:current~/unit,
      targetMoment:total*BigInt.from(day(target))-fixedMoment,
      candidates:ordered.map((d)=>(day:day(d),capacity:capacity(d)~/unit)).toList());
    final first=proposal==null?null:ordered.firstWhere((d)=>day(d)==proposal.firstDay);
    final second=proposal==null?null:ordered.firstWhere((d)=>day(d)==proposal.secondDay);
    final firstAmount=proposal==null?null:proposal.firstAmount*unit;
    if (first == null || second == null || firstAmount == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('در دوره‌های نزدیک ظرفیت کافی برای تقسیم خودکار پیدا نشد؛ مبلغ و تاریخ را دستی تنظیم کنید.')));
      final c = _ExtraCheque()..bankId = _chequeBankAccountId;
      c.due = _alternativeDates(base)[1];
      c.amount.addListener(_amountChanged);
      setState(() { _extraCheques.add(c); _autoBalance = true; });
      _suggestNumber(c.bankId,c.number);
      return;
    }
    final c = _ExtraCheque()..bankId = _chequeBankAccountId;
    c.due = second;
    _adjusting = true;
    _setAmount(c.amount, current-firstAmount);
    _setAmount(_chequeAmountController,firstAmount);
    _adjusting = false;
    c.amount.addListener(_amountChanged);
    setState(() { _chequeDueDate = first; _extraCheques.add(c); _autoBalance = true; });
    _suggestNumber(c.bankId,c.number);
  }

  BigInt maxBigInt(BigInt a, BigInt b) => a>b?a:b;
  BigInt minBigInt(BigInt a, BigInt b) => a<b?a:b;

  // Work in exact 1/10000 rial units; derive the base moment using the
  // same invoice allocation and existing-payment dates as the settlement.
  ({BigInt total, BigInt moment, int cashDay})? _combinedBasisFor(InvoiceSettlementPreparation data) {
    final total = _units(data.totalRemainingAmount);
    final discount = _discountController.text.trim().isEmpty ? BigInt.zero : _units(_discountController.text);
    if (total == null || discount == null || _extraCheques.isNotEmpty) return null;
    final net = total - discount - _oldTotal;
    if (net <= BigInt.zero) return null;
    final plan = _allocationPlan(data,total);
    if (plan == null) return null;
    int day(DateTime d) => DateTime.utc(d.year,d.month,d.day).millisecondsSinceEpoch ~/ 86400000;
    var payable = net + _oldTotal;
    var moment = BigInt.zero;
    final rows = [...data.invoices];
    if (_allocationOrder == 'OLDEST_DUE_FIRST') {
      rows.sort((a,b) {
        final cmp = (a.dueDate ?? '9999-12-31').compareTo(b.dueDate ?? '9999-12-31');
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });
    }
    for (final row in rows) {
      final allocated = minBigInt(payable,plan[row.id] ?? BigInt.zero);
      if (allocated == BigInt.zero) continue;
      final date = DateTime.tryParse(row.dueDate ?? '');
      if (date == null) return null;
      moment += allocated * BigInt.from(day(date));
      payable -= allocated;
    }
    if (payable != BigInt.zero) return null;
    for (final p in data.existingPayments) {
      final amount = _oldPayments[_paymentKey(p)] ?? BigInt.zero;
      if (amount == BigInt.zero) continue;
      final date = DateTime.tryParse(p.kind == 'CHEQUE' ? (p.dueDate ?? '') : p.date);
      if (date == null) return null;
      moment -= amount * BigInt.from(day(date));
    }
    return (total:net,moment:moment,cashDay:day(_cashDate.toDateTime()));
  }

  int _baseDay(({BigInt total, BigInt moment, int cashDay}) b) =>
    ((b.moment * BigInt.two + b.total) ~/ (b.total * BigInt.two)).toInt();

  BigInt? _cashForDay(({BigInt total, BigInt moment, int cashDay}) b, int target) {
    if (target <= b.cashDay) return null;
    final numerator = b.total * BigInt.from(target) - b.moment;
    if (numerator <= BigInt.zero) return BigInt.zero;
    final denominator = BigInt.from(target-b.cashDay);
    final cash = (numerator + denominator - BigInt.one) ~/ denominator;
    // Round upward to whole rials so the proposed cheque is not later than its computed maturity.
    final unit = BigInt.from(10000);
    final rounded = ((cash + unit - BigInt.one) ~/ unit) * unit;
    return rounded >= b.total ? null : rounded;
  }

  void _applyCombined(BigInt total, BigInt cash, {Jalali? due}) {
    _adjusting = true;
    try {
      setState(() {
        _useCheque = true;
        _useCash = cash > BigInt.zero;
        _autoBalance = true;
        _chequeDueDate = due;
        _setAmount(_cashAmountController,cash);
        _setAmount(_chequeAmountController,total-cash);
      });
    } finally { _adjusting = false; }
  }

  void _suggestCash(InvoiceSettlementPreparation data, {int? extension}) {
    final b = _combinedBasisFor(data);
    if (b == null || _baseDay(b) <= b.cashDay) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('برای پیشنهاد ترکیبی، رأس معتبر و یک چک جدید لازم است. چک‌های اضافی را ابتدا جداگانه مدیریت کنید.')));
      return;
    }
    final signature = '${b.total}:${b.moment}:${b.cashDay}';
    final previous = _combinedBasis == signature ? _combinedExtension : 0;
    final next = extension ?? (previous + 10);
    final target = _baseDay(b) + next;
    final cash = next == 0 ? BigInt.zero : _cashForDay(b,target);
    if (cash == null || target.abs() > 100000) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('با افزایش بیشتر، مبلغ مؤثری برای صدور چک باقی نمی‌ماند؛ آخرین پیشنهاد معتبر حفظ شد.')));
      return;
    }
    _combinedBasis = signature;
    _combinedExtension = next;
    _applyCombined(b.total,cash);
  }

  bool _smartBusy = false;

  Future<void> _suggestSmart(InvoiceSettlementPreparation data) async {
    if (_smartBusy || _saving) return;
    final basis = _combinedBasisFor(data);
    final unit = BigInt.from(10000);
    if (basis == null || basis.total % unit != BigInt.zero) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('برای پیشنهاد هوشمند، مانده ریالی کامل، رأس معتبر و بدون چک اضافی لازم است.')));
      return;
    }
    final grace = _graceDays;
    setState(()=>_smartBusy=true);
    try {
      final sync = await ref.read(syncServiceProvider).syncNow();
      if (!mounted) return;
      if (!sync.performedServerCheck || sync.serverUnavailable || sync.hasFailures) {
        throw StateError('Commitments could not be refreshed safely.');
      }
      final active = await ref.refresh(activeChequesProvider.future);
      if (!mounted) return;
      final closed = await ref.refresh(closedChequeCommitmentsProvider.future);
      if (!mounted) return;
      final settings = await ref.read(appPreferencesProvider.future);
      if (!mounted) return;
      final current = _combinedBasisFor(data);
      if (current != basis || _graceDays != grace) throw StateError('Payment inputs changed.');
      final existing = commitmentEligibleCheques(active,closedIds:closed).map((c)=>PlannedChequeCommitment(c.dueDate,c.amountRial)).toList();
      final ceiling = settings.thresholds.red;
      int civilDay(DateTime d)=>DateTime.utc(d.year,d.month,d.day).millisecondsSinceEpoch~/86400000;
      Jalali jalali(int d)=>Jalali.fromDateTime(DateTime.fromMillisecondsSinceEpoch(d*86400000,isUtc:true));
      final base = _baseDay(basis) + grace;
      final issueDay = civilDay(_chequeDate.toDateTime());
      final first = max(max(basis.cashDay,issueDay),base-30);
      final last = max(first,base+90);
      final candidates = <SmartPeriod>[];
      for(var d=first;d<=last;d++){
        final date=jalali(d);
        if(!const [5,15,25].contains(date.day))continue;
        final period=settlementPeriodCapacity(existing:existing,planned:[PlannedChequeCommitment(date.toDateTime(),0)],limit:ceiling).first;
        candidates.add((day:d,existing:BigInt.from(period.existing),limit:BigInt.from(ceiling)));
      }
      final total=basis.total~/unit;
      final plans=smartSettlementPlans(total:total,targetMoment:basis.moment~/unit,cashDay:basis.cashDay,periods:candidates,maxCashPercent:settings.smartCashPercent,graceDays:grace);
      if(!mounted)return;
      if(plans.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('با سقف فعلی تعهدات و حداکثر ${settings.smartCashPercent}٪ نقد، پیشنهاد سازگار با رأس پیدا نشد. مبالغ را دستی تنظیم کنید.')));
        return;
      }
      final chosen=await showModalBottomSheet<SmartPlan>(context:context,isScrollControlled:true,builder:(ctx)=>Directionality(
        textDirection:TextDirection.rtl,child:SafeArea(child:FractionallySizedBox(heightFactor:0.85,child:ListView(padding:const EdgeInsets.all(16),children:[
          const Text('پیشنهاد هوشمند پرداخت',style:TextStyle(fontSize:22,fontWeight:FontWeight.bold)),
          Text('حداکثر ${settings.smartCashPercent}٪ نقد | اضافه مهلت توافقی: $grace روز | بررسی ۳۰ روز پیش تا ۹۰ روز پس از رأس توافقی. اولویت: کمترین نقد، سپس کمترین فشار تعهدات.'),
          const SizedBox(height:12),
          for(var i=0;i<plans.length;i++) Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text(i==0?'پیشنهاد اول':'پیشنهاد ${i+1}',style:const TextStyle(fontWeight:FontWeight.bold,fontSize:18)),
            Text('نقد: ${_formatMoney(plans[i].cash.toDouble()/10)} تومان (${(100*plans[i].cash.toDouble()/total.toDouble()).toStringAsFixed(1)}٪)'),
            LinearProgressIndicator(value:plans[i].cash.toDouble()/total.toDouble(),color:const Color(0xFFD39A44),backgroundColor:const Color(0xFF258B78)),
            const SizedBox(height:8),
            for(final c in plans[i].cheques)...[
              Text('چک ${_formatJalali(jalali(c.period.day))}: ${_formatMoney(c.amount.toDouble()/10)} تومان',style:const TextStyle(fontWeight:FontWeight.bold)),
              Text('تعهد قبل: ${_formatMoney(c.period.existing.toDouble()/10)} | بعد: ${_formatMoney((c.period.existing+c.amount).toDouble()/10)} تومان'),
              LinearProgressIndicator(value:((c.period.existing+c.amount).toDouble()/c.period.limit.toDouble()).clamp(0.0,1.0).toDouble(),color:const Color(0xFF258B78)),
              const SizedBox(height:8),
            ],
            FilledButton(onPressed:()=>Navigator.pop(ctx,plans[i]),child:const Text('اعمال در فرم پرداخت')),
          ]))),
        ])))));
      if(!mounted||chosen==null)return;
      if(_combinedBasisFor(data)!=basis || _graceDays!=grace)throw StateError('Payment inputs changed.');
      _combinedBasis=null; _combinedExtension=0;
      _applyCombined(basis.total,chosen.cash*unit,due:jalali(chosen.cheques.first.period.day));
      _adjusting=true;
      try{
        setState((){
          _setAmount(_chequeAmountController,chosen.cheques.first.amount*unit);
          for(final c in chosen.cheques.skip(1)){
            final extra=_ExtraCheque()..bankId=_chequeBankAccountId..due=jalali(c.period.day);
            _setAmount(extra.amount,c.amount*unit);
            extra.amount.addListener(_amountChanged);
            _extraCheques.add(extra);
          }
        });
      }finally{_adjusting=false;}
      for(final c in _extraCheques){ _suggestNumber(c.bankId,c.number); }
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('دریافت اطلاعات مطمئن تعهدات یا محاسبه پیشنهاد ممکن نشد؛ فرم تغییر نکرده است.')));
    }finally{
      if(mounted)setState(()=>_smartBusy=false);
    }
  }

  Widget _combinedCard(InvoiceSettlementPreparation data) {
    final cash = _useCash ? _amount(_cashAmountController) : 0.0;
    final cheque = _amount(_chequeAmountController) + _extraCheques.fold<double>(0,(sum,c)=>sum+_amount(c.amount));
    final total = cash+cheque;
    final share = total > 0 ? (cash/total).clamp(0.0,1.0).toDouble() : 0.0;
    const gold = Color(0xFFD39A44);
    const teal = Color(0xFF258B78);
    final b = _combinedBasisFor(data);
    final base = b == null ? null : Jalali.fromDateTime(DateTime.fromMillisecondsSinceEpoch(_baseDay(b)*86400000,isUtc:true));
    final maturity = _computedMaturity(data);
    final due = _chequeDueDate ?? _automaticDueDate(data);
    final extension = base == null || maturity == null ? 0 : maturity.toDateTime().difference(base.toDateTime()).inDays;
    return Card(child: Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Text('مدیریت پرداخت ترکیبی',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),
      const SizedBox(height:8),
      const Text('مجموع پرداخت جدید (تومان)',textAlign:TextAlign.center),
      Text(_formatMoney(total/10),textAlign:TextAlign.center,style:const TextStyle(fontSize:24,fontWeight:FontWeight.w800)),
      const Divider(),
      Row(children:[
        Expanded(child:Column(children:[const Text('رأس پایه'),Text(base==null?'—':_formatJalali(base),style:const TextStyle(fontWeight:FontWeight.bold))])),
        Expanded(child:Column(children:[const Text('مهلت حاصل از نقد'),Text('$extension روز',style:const TextStyle(color:teal,fontSize:20,fontWeight:FontWeight.bold))])),
      ]),
      const SizedBox(height:16),
      Center(child:SizedBox(width:146,height:146,child:Stack(alignment:Alignment.center,children:[
        SizedBox.expand(child:CircularProgressIndicator(value:1-share,strokeWidth:15,color:teal,backgroundColor:gold)),
        Column(mainAxisSize:MainAxisSize.min,children:[Text('${(100*(1-share)).toStringAsFixed(1)}٪',style:const TextStyle(fontSize:25,fontWeight:FontWeight.bold)),const Text('سهم چک')]),
      ]))),
      const SizedBox(height:14),
      Row(children:[
        Expanded(child:Column(children:[const Text('نقدی (تومان)',style:TextStyle(color:gold)),FittedBox(child:Text(_formatMoney(cash/10),style:const TextStyle(fontSize:18,fontWeight:FontWeight.bold))),Text('${(share*100).toStringAsFixed(1)}٪')])),
        Expanded(child:Column(children:[const Text('چکی (تومان)',style:TextStyle(color:teal)),FittedBox(child:Text(_formatMoney(cheque/10),style:const TextStyle(fontSize:18,fontWeight:FontWeight.bold))),Text('${((1-share)*100).toStringAsFixed(1)}٪')])),
      ]),
      const Divider(),
      const Text('سررسید چک',textAlign:TextAlign.center),
      Text(due==null?'—':_formatJalali(due),textAlign:TextAlign.center,style:const TextStyle(fontSize:24,fontWeight:FontWeight.bold)),
      Row(children:[
        Expanded(child:OutlinedButton(onPressed:_saving||b==null||extension<=0?null:()=>_suggestCash(data,extension:max(0,extension-10)),child:const Text('− ۱۰ روز'))),
        const SizedBox(width:8),
        Expanded(child:FilledButton(onPressed:_saving||b==null?null:()=>_suggestCash(data),child:const Text('+ ۱۰ روز'))),
      ]),
      FilledButton.icon(onPressed:_saving||_smartBusy||b==null?null:()=>_suggestSmart(data),icon:const Icon(Icons.auto_awesome),label:Text(_smartBusy?'در حال بررسی تعهدات...':'پیشنهاد هوشمند')),
      TextButton(onPressed:_saving||b==null?null:()=>_suggestCash(data,extension:0),child:const Text('بازنشانی محاسبات ترکیبی')),
    ])));
  }

  double _amount(TextEditingController controller) {
    return double.tryParse(controller.text.replaceAll(',', '').trim()) ?? 0;
  }

  BigInt? get _enteredUnits {
    final amounts = <BigInt?>[
      _oldTotal,
      if (_useCheque) _units(_chequeAmountController.text),
      if (_useCheque) for (final c in _extraCheques) _units(c.amount.text),
      if (_useCash) _units(_cashAmountController.text),
      _discountController.text.trim().isEmpty ? BigInt.zero : _units(_discountController.text),
    ];
    if (amounts.any((a) => a == null)) return null;
    return amounts.fold<BigInt>(BigInt.zero, (sum,a) => sum + a!);
  }

  double get _enteredTotal =>
      (_useCheque ? _amount(_chequeAmountController) + _extraCheques.fold<double>(0, (sum, c) => sum + _amount(c.amount)) : 0) +
      (_useCash ? _amount(_cashAmountController) : 0) +
      _amount(_discountController) + _oldTotal.toDouble()/10000;

  Future<void> _pickDate({required String field, Jalali? initial}) async {
    final current = switch (field) {
      'cheque' => _chequeDate,
      'due' => initial ?? _chequeDueDate ?? _chequeDate,
      _ => _cashDate,
    };
    final picked = await pickFinancialDate(context, current);
    if (picked == null || !mounted) {
      return;
    }
    setState(() {
      if (field == 'cheque') {
        _chequeDate = picked;
      } else if (field == 'due') {
        _chequeDueDate = picked;
      } else {
        _cashDate = picked;
      }
    });
  }

  Future<void> _submit(InvoiceSettlementPreparation data) async {
    if (_saving || _checkingPending || _pendingReadFailed || _pendingRequest != null) return;
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) {
      return;
    }

    final numbers = <String>{};
    if (_useCheque) {
      final entries = [
        (_chequeBankAccountId, _chequeNumberController.text.trim()),
        for (final c in _extraCheques) (c.bankId, c.number.text.trim()),
      ];
      for (final entry in entries) {
        final key = '${entry.$1}:${BigInt.tryParse(entry.$2)?.toString() ?? entry.$2}';
        if (!numbers.add(key)) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('شماره چک در یک حساب نباید تکراری باشد.')));
          return;
        }
      }
    }
    final finalDueDate = _chequeDueDate ?? _automaticDueDate(data);
    if (_useCheque && finalDueDate == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تاریخ سررسید چک را انتخاب کنید.')),
      );
      return;
    }

    if (_useCheque && _extraCheques.any((c) => c.due == null || c.bankId == null || _amount(c.amount) <= 0 || c.number.text.trim().isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('اطلاعات همه چک‌ها را تکمیل کنید.')));
      return;
    }
    final totalRemaining = _units(data.totalRemainingAmount)!;
    final enteredUnits = _enteredUnits;
    if (enteredUnits == null || enteredUnits <= BigInt.zero || enteredUnits > totalRemaining) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            enteredUnits == null || enteredUnits <= BigInt.zero
                ? 'حداقل یک مبلغ برای چک، نقد یا تخفیف وارد کنید.'
                : 'جمع پرداخت و تخفیف از مانده فاکتورها بیشتر است.',
          ),
        ),
      );
      return;
    }

    if (_allocationPlan(data, enteredUnits) == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('جمع تخصیص فاکتورها یا مبالغ واردشده معتبر نیست.')));
      return;
    }
    setState(() => _saving = true);
    try {
      final request = <String, dynamic>{
        'requestId': _newRequestId(),
        'invoiceIds': widget.invoiceIds,
        'allocationOrder': _allocationOrder,
        if (_oldPayments.isNotEmpty) 'existingPayments': [for (final p in data.existingPayments) if ((_oldPayments[_paymentKey(p)] ?? BigInt.zero) > BigInt.zero) {'paymentId':p.paymentId,'kind':p.kind,'amount':_oldPayments[_paymentKey(p)]!.toDouble()/10000}],
        if (_allocationOrder == 'MANUAL') 'manualAllocations': [for (final row in data.invoices) {'invoiceId': row.id, 'amount': double.tryParse((_manual[row.id] ?? '0').replaceAll(',', '')) ?? 0}],
        if (_useCheque)
          'cheques': <Map<String, dynamic>>[<String, dynamic>{
            'amount': _amount(_chequeAmountController),
            'bankAccountId': _chequeBankAccountId,
            'chequeNumber': _chequeNumberController.text.trim(),
            'sayadId': extractEnglishDigits(_sayadController.text),
            'chequeDate': _chequeDate.toDateTime().toIso8601String(),
            if (finalDueDate != null)
              'dueDate': finalDueDate.toDateTime().toIso8601String(),
          },
          for (final c in _extraCheques) <String, dynamic>{
            'amount': _amount(c.amount),
            'bankAccountId': c.bankId,
            'chequeNumber': c.number.text.trim(),
            'sayadId': extractEnglishDigits(c.sayad.text),
            'chequeDate': _chequeDate.toDateTime().toIso8601String(),
            'dueDate': c.due!.toDateTime().toIso8601String(),
          }],
        if (_useCash)
          'cash': <String, dynamic>{
            'amount': _amount(_cashAmountController),
            'bankAccountId': _cashBankAccountId,
            'paymentDate': _cashDate.toDateTime().toIso8601String(),
            'paymentMethod': _cashPaymentMethod,
            if (_trackingNumberController.text.trim().isNotEmpty)
              'trackingNumber': _trackingNumberController.text.trim(),
          },
        'discountAmount': _amount(_discountController),
        if (_discountDescriptionController.text.trim().isNotEmpty)
          'discountDescription': _discountDescriptionController.text.trim(),
        if (_notesController.text.trim().isNotEmpty)
          'notes': _notesController.text.trim(),
      };
      final files = <SettlementFile>[
        if (_useCash) for(final f in _cashDrafts) (chequeIndex:-1,kind:f.kind.name,fileName:f.fileName,mimeType:f.mimeType,fileSize:f.fileSize,sha256:f.sha256,localPath:f.localPath),
        if (_useCheque) for(final f in _chequeDrafts) (chequeIndex:0,kind:f.kind.name,fileName:f.fileName,mimeType:f.mimeType,fileSize:f.fileSize,sha256:f.sha256,localPath:f.localPath),
        if (_useCheque) for(var i=0;i<_extraCheques.length;i++) for(final f in _extraCheques[i].drafts) (chequeIndex:i+1,kind:f.kind.name,fileName:f.fileName,mimeType:f.mimeType,fileSize:f.fileSize,sha256:f.sha256,localPath:f.localPath),
      ];
      await widget.repository.recovery.attachments.stage(request['requestId'] as String,files,request);
      if (!mounted) return;
      setState(() { _pendingRequest = request; _saving = false; });
      await _sendPending();
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ذخیره امن درخواست انجام نشد؛ وضعیت را دوباره بررسی کنید.')));
        await _restorePending();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: PopScope(canPop:!_saving,child: Scaffold(
        appBar: AppBar(automaticallyImplyLeading:!_saving,title: const Text('تسویه فاکتورهای انتخابی')),
        body: _checkingPending ? const Center(child: CircularProgressIndicator()) :
          _pendingReadFailed ? Center(child: TextButton(onPressed: _restorePending, child: const Text('درخواست قبلی را در مرکز بازیابی حسابداری بررسی کنید؛ تلاش مجدد'))) :
          _pendingRequest != null ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(
            mainAxisSize: MainAxisSize.min, children: [
              const Text('یک عملیات تسویه تعیین تکلیف نشده وجود دارد. برای جلوگیری از ثبت تکراری، همان درخواست قبلی ارسال می‌شود.'),
              const SizedBox(height: 12),
              Text('شناسه عملیات: ${_pendingRequest!['requestId']}'),
              FilledButton(onPressed: _saving ? null : _sendPending, child: const Text('بررسی و ارسال مجدد همان پرداخت')),
            ],
          ))) : FutureBuilder<InvoiceSettlementPreparation>(
          future: _preparation,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError || snapshot.data == null) {
              return Center(
                child: FilledButton.icon(
                  onPressed: () {
                    setState(() {
                      _preparation = widget.repository.prepareSettlement(
                        widget.invoiceIds,
                      );
                    });
                  },
                  icon: const Icon(Icons.refresh),
                  label: const Text('تلاش مجدد'),
                ),
              );
            }
            return _buildForm(snapshot.data!);
          },
        ),
      )),
    );
  }

  Widget _buildForm(InvoiceSettlementPreparation data) {
    _formData = data;
    if (!_notesInitialized) {
      _notesInitialized = true;
      final numbers = data.invoices.map((i) => i.invoiceNumber ?? i.id).join('، ');
      _notesController.text = 'بابت تسویه فاکتورهای شماره $numbers';
    }
    final remaining = double.parse(data.totalRemainingAmount);
    final afterSettlement = remaining - _enteredTotal;

    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    data.company.name,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text('${data.invoices.length} فاکتور انتخاب شده'),
                  const SizedBox(height: 6),
                  Text(
                    'جمع مانده: ${_formatMoney(remaining)} ریال',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(_initialMaturity(data) == null
                      ? 'رأس اولیه: موعد پرداخت یک یا چند فاکتور نامشخص است'
                      : 'رأس اولیه فاکتورها: ${_formatJalali(_initialMaturity(data)!)}'),
                  const Divider(height: 22),
                  ...data.invoices.map(
                    (invoice) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'فاکتور ${invoice.invoiceNumber ?? '-'} — ${invoice.invoiceDate ?? '-'}',
                            ),
                          ),
                          Text(
                            '${_formatMoney(double.parse(invoice.remainingAmount))} ریال',
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          _existingPaymentCard(data),
          SwitchListTile(
            value: _useCheque,
            title: const Text('صدور چک'),
            secondary: const Icon(Icons.receipt_long_outlined),
            onChanged: _saving
                ? null
                : (value) { setState(() { _useCheque = value; _autoBalance = true; _chequeDueDate = null; }); _balancePayments(data); },
          ),
          if (_useCheque) ...[
            _chequeFields(data.bankAccounts, data),
            for (final c in _extraCheques) _extraChequeFields(c, data),
            if (_extraCheques.isNotEmpty)
              Text('رأس مجموع چک‌ها: ${_combinedMaturity(data) == null ? "—" : _formatJalali(_combinedMaturity(data)!)}'),
            Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_computedMaturity(data) == null ? 'رأس خودکار قابل محاسبه نیست؛ مبلغ و موعد فاکتورها را بررسی کنید یا تاریخ توافقی را انتخاب کنید.' : 'رأس چک: ${_formatJalali(_computedMaturity(data)!)}'),
                Row(children: [
                  const Expanded(child: Text('اضافه مهلت (روز)')),
                  IconButton(onPressed: _graceDays == 0 || _saving ? null : () => setState(() { _graceDays--; _chequeDueDate = null; }), icon: const Icon(Icons.remove)),
                  Text('$_graceDays'),
                  IconButton(onPressed: _saving || _graceDays >= 365 ? null : () => setState(() { _graceDays++; _chequeDueDate = null; }), icon: const Icon(Icons.add)),
                ]),
                OutlinedButton.icon(onPressed: _saving ? null : () => setState(() => _showCombined = !_showCombined),
                  icon: Icon(_showCombined ? Icons.expand_less : Icons.expand_more), label: const Text('پرداخت ترکیبی')),
                if (_showCombined) ...[
                  OutlinedButton.icon(onPressed: _saving || _extraCheques.length >= 99 ? null : () => _addSuggestedCheque(data),
                    icon: const Icon(Icons.add), label: const Text('افزودن چک جدید')),
                  _combinedCard(data),
                ],
                Text(_automaticDueDate(data) == null ? 'سررسید پیشنهادی: —' : 'سررسید پیشنهادی: ${_formatJalali(_automaticDueDate(data)!)}'),
                if (_chequeDueDate != null) TextButton(onPressed: _saving ? null : () => setState(() => _chequeDueDate = null), child: const Text('بازگشت به سررسید خودکار')),
              ],
            ))),
            _capacityCard(data),
          ],
          SwitchListTile(
            value: _useCash,
            title: const Text('پرداخت نقدی / واریز'),
            secondary: const Icon(Icons.payments_outlined),
            onChanged: _saving
                ? null
                : (value) { setState(() { _useCash = value; _autoBalance = true; _chequeDueDate = null; }); _balancePayments(data); },
          ),
          if (_useCash) _cashFields(data.bankAccounts),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Row(children: [
                    Expanded(child: TextField(controller: _percentController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'درصد تخفیف از کل مانده', suffixText: '%'))),
                    TextButton(onPressed: _saving ? null : () {
                      final rate = double.tryParse(_percentController.text);
                      if (rate == null || !rate.isFinite || rate < 0 || rate > 100) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('درصد تخفیف باید بین صفر و صد باشد.')));
                        return;
                      }
                      _discountController.text = _formatMoney(remaining * rate / 100);
                    }, child: const Text('محاسبه')),
                  ]),
                  const SizedBox(height: 10),
                  _amountField(
                    controller: _discountController,
                    label: 'تخفیف نقدی شرکت (ریال)',
                    isRequired: false,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _discountDescriptionController,
                    decoration: const InputDecoration(
                      labelText: 'شرح تخفیف نقدی',
                      hintText: 'مثلاً تخفیف تسویه همان روز شرکت الیت',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          _allocationCard(data),
          const SizedBox(height: 8),
          TextFormField(
            controller: _notesController,
            maxLength: 1000,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'توضیحات تسویه',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            color: afterSettlement < 0
                ? Theme.of(context).colorScheme.errorContainer
                : afterSettlement == 0
                ? Colors.green.withValues(alpha: 0.12)
                : Theme.of(context).colorScheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'پرداخت جدید: ${_formatMoney(_enteredTotal - _amount(_discountController) - _oldTotal.toDouble()/10000)} ریال | تخفیف: ${_formatMoney(_amount(_discountController))} ریال',
                  ),
                  const SizedBox(height: 5),
                  Text(
                    afterSettlement < 0
                        ? 'مبلغ ${_formatMoney(-afterSettlement)} ریال بیشتر از مانده است'
                        : afterSettlement == 0
                        ? 'فاکتورهای انتخابی به‌طور کامل تسویه می‌شوند'
                        : 'پس از ثبت ${_formatMoney(afterSettlement)} ریال مانده باقی می‌ماند',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _saving ? null : () => _submit(data),
            icon: _saving
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check_circle_outline),
            label: Text(_oldPayments.isNotEmpty && !_useCheque && !_useCash ? 'تخصیص و تسویه فاکتورها' : 'ثبت پرداخت و تسویه'),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  void _applyOldPayment(InvoiceSettlementPreparation data, ExistingSettlementPayment p, BigInt amount) {
    final key = _paymentKey(p);
    setState(() {
      if (amount == BigInt.zero) { _oldPayments.remove(key); } else { _oldPayments[key] = amount; }
      _autoBalance = true;
      _chequeDueDate = null;
      final net = (_units(data.totalRemainingAmount) ?? BigInt.zero) - _oldTotal - (_units(_discountController.text) ?? BigInt.zero);
      if (net <= BigInt.zero) { _useCheque = false; _useCash = false; }
    });
    _balancePayments(data);
  }

  BigInt _oldLimit(InvoiceSettlementPreparation data, ExistingSettlementPayment p) {
    final available = _units(p.available) ?? BigInt.zero;
    final remaining = (_units(data.totalRemainingAmount) ?? BigInt.zero) - (_units(_discountController.text) ?? BigInt.zero) - _oldTotal + (_oldPayments[_paymentKey(p)] ?? BigInt.zero);
    return maxBigInt(BigInt.zero,minBigInt(available,remaining));
  }

  Future<void> _editOldAmount(InvoiceSettlementPreparation data, ExistingSettlementPayment p) async {
    final maxAmount = _oldLimit(data,p);
    final controller = TextEditingController();
    _setAmount(controller,_oldPayments[_paymentKey(p)] ?? maxAmount);
    final chosen = await showDialog<BigInt>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update){
      final value = _units(controller.text);
      return AlertDialog(title: const Text('مبلغ تخصیص پرداخت قبلی'),content: Column(mainAxisSize:MainAxisSize.min,children:[
        Text('حداکثر: ${_formatMoney(maxAmount.toDouble()/10000)} ریال'),
        TextField(controller:controller,keyboardType:TextInputType.number,inputFormatters:const [ChequeAmountFormatter()],
          decoration:const InputDecoration(labelText:'مبلغ (ریال)'),onChanged:(_)=>update((){})),
      ]),actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('انصراف')),
        FilledButton(onPressed:value==null || value>maxAmount ? null : ()=>Navigator.pop(ctx,value),child:const Text('تأیید')),
      ]);
    }));
    WidgetsBinding.instance.addPostFrameCallback((_)=>controller.dispose());
    if (mounted && chosen!=null) _applyOldPayment(data,p,chosen);
  }

  Widget _existingPaymentCard(InvoiceSettlementPreparation data) {
    final net = maxBigInt(BigInt.zero,(_units(data.totalRemainingAmount) ?? BigInt.zero)-_oldTotal-(_units(_discountController.text) ?? BigInt.zero));
    final sortedPayments = [...data.existingPayments]..sort((a,b) {
      final cmp = (DateTime.tryParse(b.date)?.millisecondsSinceEpoch ?? 0).compareTo(DateTime.tryParse(a.date)?.millisecondsSinceEpoch ?? 0);
      return cmp != 0 ? cmp : b.paymentId.compareTo(a.paymentId);
    });
    String paymentDate(ExistingSettlementPayment p) {
      final date = DateTime.tryParse(p.date);
      return date == null ? '—' : _formatJalali(Jalali.fromDateTime(date));
    }
    return Card(child: ExpansionTile(
      leading: const Icon(Icons.account_balance_wallet_outlined),
      title: const Text('استفاده از پرداخت‌های قبلی'),
      subtitle: Text('اعتبار انتخاب‌شده: ${_formatMoney(_oldTotal.toDouble()/10000)} ریال'),
      children:[
        if(data.existingPayments.isEmpty) const ListTile(title:Text('پرداخت تخصیص‌نیافته‌ای برای این شرکت وجود ندارد.')),
        for(final p in sortedPayments) ListTile(
          leading: Checkbox(value:_oldPayments.containsKey(_paymentKey(p)),
            onChanged:_saving ? null : (v)=>_applyOldPayment(data,p,v==true?_oldLimit(data,p):BigInt.zero)),
          title:Text('${p.kind=='CHEQUE'?'چک':'واریز'} ${p.reference ?? ''}'),
          subtitle:Text('اعتبار: ${_formatMoney(double.parse(p.available))} ریال\nتاریخ: ${paymentDate(p)} | تخصیص: ${_formatMoney((_oldPayments[_paymentKey(p)]??BigInt.zero).toDouble()/10000)} ریال'),
          trailing:IconButton(tooltip:'تغییر مبلغ تخصیص',icon:const Icon(Icons.edit_outlined),onPressed:_saving?null:()=>_editOldAmount(data,p)),
        ),
        Padding(padding:const EdgeInsets.all(12),child:Text('باقی‌مانده برای پرداخت جدید: ${_formatMoney(net.toDouble()/10000)} ریال',style:const TextStyle(fontWeight:FontWeight.bold))),
      ],
    ));
  }

  Widget _allocationCard(InvoiceSettlementPreparation data) {
    final units = _enteredUnits;
    final plan = units == null ? null : _allocationPlan(data, units);
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('نحوه تخصیص پرداخت', style: TextStyle(fontWeight: FontWeight.bold)),
        DropdownButton<String>(value: _allocationOrder, isExpanded: true,
          items: const [
            DropdownMenuItem(value: 'OLDEST_DUE_FIRST', child: Text('قدیمی‌ترین سررسید')),
            DropdownMenuItem(value: 'PROPORTIONAL', child: Text('نسبتی')),
            DropdownMenuItem(value: 'MANUAL', child: Text('دستی')),
          ], onChanged: _saving ? null : (v) { if (v != null) setState(() => _allocationOrder = v); }),
        for (final row in data.invoices) ...[
          const Divider(),
          Text('فاکتور ${row.invoiceNumber ?? row.id}'),
          if (_allocationOrder == 'MANUAL')
            TextFormField(key: ValueKey('manual-${row.id}'), initialValue: _manual[row.id] ?? '',
              keyboardType: TextInputType.number,
              inputFormatters: const [ChequeAmountFormatter()],
              decoration: const InputDecoration(labelText: 'مبلغ تخصیص (ریال)'),
              onChanged: (v) => setState(() => _manual[row.id] = v.isEmpty ? '0' : v)),
          if (plan != null) ...[
            Text('تخصیص: ${_formatMoney((plan[row.id] ?? BigInt.zero).toDouble()/10000)} ریال'),
            Text('مانده پس از ثبت: ${_formatMoney(((_units(row.remainingAmount) ?? BigInt.zero) - (plan[row.id] ?? BigInt.zero)).toDouble()/10000)} ریال'),
          ],
        ],
        if (plan == null) const Text('جمع تخصیص باید برابر مجموع پرداخت و تخفیف باشد.'),
      ],
    )));
  }

  Widget _capacityCard(InvoiceSettlementPreparation data) {
    final active = ref.watch(activeChequesProvider);
    final closed = ref.watch(closedChequeCommitmentsProvider);
    final settings = ref.watch(appPreferencesProvider);
    if (active.isLoading || settings.isLoading || closed.isLoading) return const Text('در حال بررسی ظرفیت دوره‌ها...');
    if (active.hasError || settings.hasError || closed.hasError || closed.valueOrNull == null || active.valueOrNull == null || settings.valueOrNull == null) {
      return const Text('ظرفیت دوره‌ها در دسترس نیست؛ اطلاعات تعهدات را بررسی کنید.');
    }
    final existing = commitmentEligibleCheques(active.valueOrNull!, closedIds: closed.valueOrNull!).map((c) =>
      PlannedChequeCommitment(c.dueDate, c.amountRial)).toList();
    final thresholds = settings.valueOrNull!.thresholds;
    final target = _automaticDueDate(data);
    final first = _chequeDueDate ?? target;
    final planned = <PlannedChequeCommitment>[
      if (first != null && _amount(_chequeAmountController) > 0)
        PlannedChequeCommitment(first.toDateTime(), _amount(_chequeAmountController).round()),
      for (final c in _extraCheques)
        if (c.due != null && _amount(c.amount) > 0)
          PlannedChequeCommitment(c.due!.toDateTime(), _amount(c.amount).round()),
    ];
    final periods = settlementPeriodCapacity(existing: existing, planned: planned, limit: thresholds.red);
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('ظرفیت دوره‌های پرداخت', style: TextStyle(fontWeight: FontWeight.bold)),
        for (final p in periods) ...[
          const Divider(),
          Text('${_formatJalali(Jalali.fromDateTime(p.start))} تا ${_formatJalali(Jalali.fromDateTime(p.end).addDays(-1))}'),
          Text('تعهد قبلی: ${_formatMoney(p.existing.toDouble())} ریال'),
          Text('چک‌های جدید: ${_formatMoney(p.planned.toDouble())} ریال'),
          Text('جمع پس از ثبت: ${_formatMoney(p.projected.toDouble())} ریال'),
          LinearProgressIndicator(value: (p.projected / p.limit).clamp(0.0, 1.0).toDouble(),
            color: p.projected >= thresholds.orange ? Colors.red : p.projected >= thresholds.green ? Colors.orange : Colors.green),
          Text(p.remaining < 0
            ? 'مازاد سقف: ${_formatMoney((-p.remaining).toDouble())} ریال'
            : 'ظرفیت باقی‌مانده: ${_formatMoney(p.remaining.toDouble())} ریال',
            style: TextStyle(color: p.remaining < 0 ? Colors.red : null)),
        ],
        if (target != null) ...[
          const Divider(),
          const Text('سررسیدهای پیشنهادی چک اول (با تأیید شرکت)'),
          for (final date in _alternativeDates(_officialDate(first ?? target)))
            ListTile(dense: true, contentPadding: EdgeInsets.zero,
              title: Text(_formatJalali(date)),
              trailing: Text('${_formatMoney(settlementPeriodCapacity(existing: existing, planned: [PlannedChequeCommitment(date.toDateTime(), 0)], limit: thresholds.red).first.existing.toDouble())} ریال'),
              onTap: _saving ? null : () => setState(() => _chequeDueDate = date)),
        ],
      ],
    )));
  }

  List<Jalali> _alternativeDates(Jalali base) {
    Jalali step(Jalali d, int direction) {
      if (direction == 1 && d.day == 25) return Jalali(d.year,d.month,1).addMonths(1).addDays(4);
      if (direction == -1 && d.day == 5) return Jalali(d.year,d.month,1).addMonths(-1).addDays(24);
      return Jalali(d.year,d.month,d.day + direction*10);
    }
    final next = step(base,1);
    return [step(base,-1), next, step(next,1)];
  }

  Jalali? _combinedMaturity(InvoiceSettlementPreparation data) {
    final dates = [_chequeDueDate ?? _automaticDueDate(data), ..._extraCheques.map((c) => c.due)];
    final amounts = [_units(_chequeAmountController.text), ..._extraCheques.map((c) => _units(c.amount.text))];
    var total = BigInt.zero;
    var moment = BigInt.zero;
    for (var i = 0; i < dates.length; i++) {
      final date = dates[i];
      final amount = amounts[i];
      if (date == null || amount == null || amount <= BigInt.zero) return null;
      final civil = date.toDateTime();
      total += amount;
      moment += amount * BigInt.from(DateTime.utc(civil.year, civil.month, civil.day).millisecondsSinceEpoch ~/ 86400000);
    }
    if (total == BigInt.zero) return null;
    final rounded = (moment * BigInt.from(2) + total) ~/ (total * BigInt.from(2));
    return Jalali.fromDateTime(DateTime.fromMillisecondsSinceEpoch(rounded.toInt() * 86400000, isUtc: true));
  }

  Widget _extraChequeFields(_ExtraCheque c, InvoiceSettlementPreparation data) {
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(children: [
      Row(children: [
        Expanded(child: Text('چک شماره ${_extraCheques.indexOf(c) + 2}')),
        IconButton(icon: const Icon(Icons.delete_outline), onPressed: _saving ? null : () {
          setState(() => _extraCheques.remove(c));
          if (_autoBalance) _balancePayments(data);
          c.amount.removeListener(_amountChanged);
          // Dispose after the fields have been removed from the widget tree.
          WidgetsBinding.instance.addPostFrameCallback((_) => c.dispose());
        }),
      ]),
      _amountField(controller: c.amount, label: 'مبلغ چک (ریال)', isRequired: true),
      const SizedBox(height: 8),
      TextFormField(controller: c.number, decoration: const InputDecoration(labelText: 'شماره چک', border: OutlineInputBorder()),
        validator: (v) => v == null || v.trim().isEmpty ? 'شماره چک را وارد کنید' : null),
      const SizedBox(height: 8),
      _sayadField(c.sayad),
      ChequeAttachmentSection(key:ObjectKey(c),chequeId:null,onDraftsChanged:(files)=>c.drafts=files),
      const SizedBox(height: 8),
      _bankField(accounts: data.bankAccounts, value: c.bankId, label: 'حساب صادرکننده چک', onChanged: (v) { setState(() => c.bankId = v); _suggestNumber(v,c.number); }),
      _dateButton(label: 'سررسید چک', value: c.due, onPressed: () async {
        final picked = await pickFinancialDate(context, c.due ?? _automaticDueDate(data) ?? _chequeDate);
        if (mounted && picked != null && _extraCheques.contains(c)) setState(() => c.due = picked);
      }),
    ])));
  }

  Widget _chequeFields(List<InvoiceSettlementBankAccount> accounts, InvoiceSettlementPreparation data) {
    return Card(child: Padding(padding: const EdgeInsets.all(10), child: Column(children: [
      _bankField(accounts: accounts, value: _chequeBankAccountId, label: 'حساب صادرکننده چک',
        onChanged: (v) { setState(() => _chequeBankAccountId = v); _suggestNumber(v,_chequeNumberController); }),
      const SizedBox(height: 8),
      TextFormField(controller: _chequeNumberController, keyboardType: TextInputType.number,
        inputFormatters: const [ChequeDigitOnlyFormatter()],
        decoration: const InputDecoration(labelText: 'شماره چک', border: OutlineInputBorder()),
        validator: (v) => v == null || v.trim().isEmpty ? 'شماره چک را وارد کنید' : null),
      const SizedBox(height: 8),
      _sayadField(_sayadController),
      ChequeAttachmentSection(key:const ValueKey('main-cheque-attachments'),chequeId:null,onDraftsChanged:(files)=>_chequeDrafts=files),
      const SizedBox(height: 8),
      _amountField(controller: _chequeAmountController, label: 'مبلغ چک (ریال)', isRequired: true),
      Row(children: [
        Expanded(child: _dateButton(label: 'تاریخ صدور', value: _chequeDate, onPressed: () => _pickDate(field: 'cheque'))),
        Expanded(child: _dateButton(label: 'سررسید', value: _chequeDueDate ?? _automaticDueDate(data),
          onPressed: () => _pickDate(field: 'due', initial: _chequeDueDate ?? _automaticDueDate(data)))),
        IconButton(tooltip: 'نزدیک‌ترین موعد رسمی ۵، ۱۵، ۲۵', icon: const Icon(Icons.event_available, size: 20),
          onPressed: () { final date = _chequeDueDate ?? _automaticDueDate(data);
            if (date != null) setState(() => _chequeDueDate = _officialDate(date)); }),
      ]),
    ])));
  }

  Widget _sayadField(TextEditingController controller) => TextFormField(
    controller: controller,
    textDirection: TextDirection.ltr,
    keyboardType: TextInputType.number,
    inputFormatters: [const ChequeDigitOnlyFormatter(), LengthLimitingTextInputFormatter(16)],
    decoration: const InputDecoration(labelText: 'شناسه ۱۶ رقمی صیاد', border: OutlineInputBorder()),
    validator: (v) => extractEnglishDigits(v ?? '').length == 16 ? null : 'شناسه صیاد باید ۱۶ رقم باشد',
  );

  Widget _cashFields(List<InvoiceSettlementBankAccount> accounts) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            _amountField(
              controller: _cashAmountController,
              label: 'مبلغ نقد / واریز (ریال)',
              isRequired: true,
            ),
            const SizedBox(height: 10),
            _bankField(
              accounts: accounts,
              value: _cashBankAccountId,
              label: 'حساب پرداخت',
              onChanged: (value) => setState(() => _cashBankAccountId = value),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _cashPaymentMethod,
              decoration: const InputDecoration(
                labelText: 'روش پرداخت',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: 'BANK_DEPOSIT',
                  child: Text('واریز بانکی / نقدی'),
                ),
                DropdownMenuItem(value: 'POS_PAYMENT', child: Text('کارتخوان')),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => _cashPaymentMethod = value);
                }
              },
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _trackingNumberController,
              decoration: const InputDecoration(
                labelText: 'شماره پیگیری (اختیاری)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            _dateButton(
              label: 'تاریخ پرداخت',
              value: _cashDate,
              onPressed: () => _pickDate(field: 'cash'),
            ),
            CashPaymentAttachmentSection(key:const ValueKey('settlement-cash-attachments'),cashPaymentId:null,onDraftsChanged:(files)=>_cashDrafts=files),
          ],
        ),
      ),
    );
  }

  Widget _amountField({
    required TextEditingController controller,
    required String label,
    required bool isRequired,
  }) {
    return TextFormField(
      controller: controller,
      onTap: () { if (identical(controller, _chequeAmountController) || (!_useCheque && identical(controller,_cashAmountController))) _autoBalance = false; },
      keyboardType: TextInputType.number,
      inputFormatters: const <TextInputFormatter>[ChequeAmountFormatter()],
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      validator: (value) {
        final amount = _amount(controller);
        if (isRequired && amount <= 0) {
          return 'مبلغ را وارد کنید';
        }
        return null;
      },
    );
  }

  Widget _bankField({
    required List<InvoiceSettlementBankAccount> accounts,
    required String? value,
    required String label,
    required ValueChanged<String?> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      items: accounts
          .map(
            (account) => DropdownMenuItem(
              value: account.id,
              child: Text(account.displayName, overflow: TextOverflow.ellipsis),
            ),
          )
          .toList(growable: false),
      onChanged: onChanged,
      validator: (selected) =>
          selected == null ? 'حساب بانکی را انتخاب کنید' : null,
    );
  }

  Widget _dateButton({
    required String label,
    required Jalali? value,
    required VoidCallback onPressed,
  }) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.calendar_month_outlined),
      label: Text(value == null ? label : '$label: ${_formatJalali(value)}'),
    );
  }
}

String _formatJalali(Jalali date) =>
    '${date.year}/${date.month.toString().padLeft(2, '0')}/${date.day.toString().padLeft(2, '0')}';

String _formatMoney(double amount) {
  final digits = amount.round().toString();
  final buffer = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(digits[index]);
  }
  return buffer.toString();
}
