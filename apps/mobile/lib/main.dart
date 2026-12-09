import 'features/price_increases/manager_price_increases_page.dart';
import 'features/sales_invoices/presentation/pages/sales_invoices_page.dart';
import 'dart:async';

import 'package:display_settings_ui/text_size_settings.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/auth/manager_app_auth_gate.dart';
import 'core/database/database_service.dart';
import 'core/notifications/fcm_dev_probe_service.dart';
import 'features/connect/connect_page.dart';
import 'core/notifications/manager_push_device_registration_service.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_colors.dart';
import 'core/theme/app_text_styles.dart';
import 'features/cash_payments/presentation/pages/cash_payment_form_page.dart';
import 'features/cheques/presentation/pages/cheque_form_page.dart';
import 'shared/quick_actions/quick_actions_edge_panel.dart';
import 'shared/quick_actions/edge_preferences.dart';
import 'shared/quick_actions/edge_settings_page.dart';
import 'features/reports/presentation/pages/unallocated_payments_report_page.dart';
import 'features/cheques/presentation/pages/cheque_list_page.dart';
import 'features/cash_payments/presentation/pages/cash_payment_list_page.dart';
import 'features/company/presentation/pages/company_list_page.dart';
import 'features/bank_accounts/presentation/pages/bank_account_list_page.dart';
import 'features/invoices/presentation/pages/invoices_page.dart';
import 'features/catalog/presentation/pages/catalog_page.dart';
import 'features/settings/presentation/pages/settings_page.dart';
import 'core/update/app_update_service.dart';
import 'features/settings/presentation/pages/software_update_settings_page.dart';
import 'features/settings/presentation/providers/communication_settings_provider.dart';

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp();
  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

  await DatabaseService.instance.initialize();

  runApp(const ProviderScope(child: _AppBootstrap()));
}

class _AppBootstrap extends ConsumerStatefulWidget {
  const _AppBootstrap();

  @override
  ConsumerState<_AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends ConsumerState<_AppBootstrap>
    with WidgetsBindingObserver {
  bool _startupUpdateCheckStarted = false;
  bool _notificationResetInFlight = false;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    Future.microtask(() => ref.read(syncServiceProvider).start());

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _runStartupUpdateCheck();
      unawaited(_resetNotificationsForAppOpen());

      FcmDevProbeService.initialize(
        onOrderOpened: _openOrderFromPush,
        onChequeOpened: _openChequeFromPush,
        onCashPaymentOpened: _openCashPaymentFromPush,
        onMessageOpened: (id) => _openConnectFromPush(id, task: false),
        onTaskOpened: (id) => _openConnectFromPush(id, task: true),
        onTokenAvailable: _registerPushToken,
        onNotificationAcknowledged: _acknowledgePushNotification,
      );
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_resetNotificationsForAppOpen());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _resetNotificationsForAppOpen() async {
    if (!mounted || _notificationResetInFlight) {
      return;
    }

    _notificationResetInFlight = true;

    try {
      await ManagerPushDeviceRegistrationService(
        apiClient: ref.read(apiClientProvider),
      ).acknowledgeAllNotifications();

      if (kDebugMode) {
        debugPrint('PHARMAFLOW_NOTIFICATION_RESET_ON_APP_OPEN=1');
      }
    } catch (error) {
      if (kDebugMode) {
        debugPrint(
          'PHARMAFLOW_NOTIFICATION_RESET_ON_APP_OPEN_ERROR='
          '${error.runtimeType}',
        );
      }
    } finally {
      _notificationResetInFlight = false;
    }
  }

  Future<void> _registerPushToken(String token) async {
    try {
      await ManagerPushDeviceRegistrationService(
        apiClient: ref.read(apiClientProvider),
      ).registerToken(token);
    } catch (error) {
      if (kDebugMode) {
        debugPrint(
          'PHARMAFLOW_PUSH_DEVICE_REGISTER_FAILED=${error.runtimeType}',
        );
      }
    }
  }

  Future<void> _acknowledgePushNotification(String deliveryId) async {
    await ManagerPushDeviceRegistrationService(
      apiClient: ref.read(apiClientProvider),
    ).acknowledgeNotification(deliveryId);
  }

  Future<void> _openOrderFromPush(String _) async {
    final navigator = await _waitForRootNavigator();

    if (!mounted || navigator == null) {
      return;
    }

    AppRouter.router.goNamed('orders');
  }

  final Set<String> _openConnectTargets = {};
  Future<void> _openConnectFromPush(String id, {required bool task}) async {
    final key = '${task ? 'task' : 'message'}:$id';
    if (!_openConnectTargets.add(key)) return;
    try {
      // The root router is mounted only after authentication.
      for (var attempt = 0; attempt < 120; attempt++) {
        if (!mounted) return;
        final navigator = AppRouter.rootNavigatorKey.currentState;
        final ctx = AppRouter.rootNavigatorKey.currentContext;
        if (navigator != null && ctx != null && ctx.mounted && ManagerAccessScope.maybeOf(ctx) != null) {
          await navigator.push<void>(MaterialPageRoute<void>(
            settings: RouteSettings(name: 'push-connect/$key'),
            builder: (_) => ConnectPage(initialMessageId: task ? null : id, initialTaskId: task ? id : null),
          ));
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } finally { _openConnectTargets.remove(key); }
  }

  Future<NavigatorState?> _waitForRootNavigator() async {
    for (var attempt = 0; attempt < 20; attempt++) {
      if (!mounted) {
        return null;
      }

      final navigator = AppRouter.rootNavigatorKey.currentState;

      if (navigator != null) {
        return navigator;
      }

      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    return null;
  }

  Future<int?> _waitForLocalEntityId({
    required String table,
    required String serverUuid,
  }) async {
    final normalized = serverUuid.trim();

    if (normalized.isEmpty) {
      return null;
    }

    await ref.read(syncServiceProvider).start();

    for (var attempt = 0; attempt < 40; attempt++) {
      if (!mounted) {
        return null;
      }

      final rows = DatabaseService.instance.database.select(
        'SELECT id FROM $table WHERE server_uuid = ? '
        'AND deleted_at IS NULL LIMIT 1',
        <Object?>[normalized],
      );

      if (rows.isNotEmpty) {
        final value = rows.first['id'];

        if (value is int) {
          return value;
        }

        if (value is num) {
          return value.toInt();
        }
      }

      await Future<void>.delayed(const Duration(milliseconds: 250));
    }

    return null;
  }

  Future<void> _openChequeFromPush(String chequeId) async {
    final navigator = await _waitForRootNavigator();

    if (!mounted || navigator == null) {
      return;
    }

    final localId = await _waitForLocalEntityId(
      table: 'cheques',
      serverUuid: chequeId,
    );

    if (!mounted) {
      return;
    }

    if (localId == null) {
      final context = AppRouter.rootNavigatorKey.currentContext;

      if (context != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'چک هنوز روی این دستگاه همگام نشده است. چند لحظه دیگر دوباره اعلان را باز کنید.',
            ),
          ),
        );
      }

      return;
    }

    await navigator.push<void>(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: 'push-cheque-details/$chequeId'),
        builder: (_) =>
            ChequeFormPage(chequeId: localId, pageTitle: 'جزئیات چک'),
      ),
    );
  }

  Future<void> _openCashPaymentFromPush(String cashPaymentId) async {
    final navigator = await _waitForRootNavigator();

    if (!mounted || navigator == null) {
      return;
    }

    final localId = await _waitForLocalEntityId(
      table: 'cash_payments',
      serverUuid: cashPaymentId,
    );

    if (!mounted) {
      return;
    }

    if (localId == null) {
      final context = AppRouter.rootNavigatorKey.currentContext;

      if (context != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'واریزی هنوز روی این دستگاه همگام نشده است. چند لحظه دیگر دوباره اعلان را باز کنید.',
            ),
          ),
        );
      }

      return;
    }

    await navigator.push<void>(
      MaterialPageRoute<void>(
        settings: RouteSettings(
          name: 'push-cash-payment-details/$cashPaymentId',
        ),
        builder: (_) => CashPaymentFormPage(paymentId: localId),
      ),
    );
  }

  Future<void> _runStartupUpdateCheck() async {
    if (_startupUpdateCheckStarted) {
      return;
    }

    _startupUpdateCheckStarted = true;

    try {
      final service = AppUpdateService(apiClient: ref.read(apiClientProvider));

      final result = await service.check();

      if (!mounted || !result.decision.updateAvailable) {
        return;
      }

      final navigatorContext = AppRouter.rootNavigatorKey.currentContext;

      if (navigatorContext == null || !navigatorContext.mounted) {
        return;
      }

      await _showStartupUpdateDialog(navigatorContext, result);
    } catch (_) {
      // Startup update failure must never block the app.
      // Manual update checking remains available in Settings.
    }
  }

  Future<void> _showStartupUpdateDialog(
    BuildContext rootContext,
    AppUpdateCheckResult result,
  ) async {
    final mandatory = result.decision.mandatory;

    final versionName = result.manifest.latestVersionName ?? '-';

    final releaseNotes = result.manifest.releaseNotes?.trim() ?? '';

    await showDialog<void>(
      context: rootContext,
      barrierDismissible: !mandatory,
      useRootNavigator: true,
      builder: (dialogContext) {
        return PopScope<void>(
          canPop: !mandatory,
          child: AlertDialog(
            title: Text(mandatory ? 'بروزرسانی الزامی' : 'بروزرسانی جدید'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  mandatory
                      ? 'نسخه $versionName برای ادامه استفاده از PharmaFlow باید نصب شود.'
                      : 'نسخه جدید $versionName برای PharmaFlow آماده است.',
                  textAlign: TextAlign.right,
                ),
                if (releaseNotes.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Text(
                    'تغییرات نسخه:',
                    textAlign: TextAlign.right,
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(releaseNotes, textAlign: TextAlign.right),
                ],
              ],
            ),
            actions: [
              if (!mandatory)
                TextButton(
                  onPressed: () {
                    Navigator.of(dialogContext, rootNavigator: true).pop();
                  },
                  child: const Text('بعداً'),
                ),
              FilledButton(
                onPressed: () {
                  _openSoftwareUpdatePage(
                    dialogContext: dialogContext,
                    mandatory: mandatory,
                  );
                },
                child: const Text('بروزرسانی'),
              ),
            ],
          ),
        );
      },
    );
  }

  void _openSoftwareUpdatePage({
    required BuildContext dialogContext,
    required bool mandatory,
  }) {
    final rootNavigator = Navigator.of(dialogContext, rootNavigator: true);

    if (mandatory) {
      rootNavigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const SoftwareUpdateSettingsPage(),
        ),
      );

      return;
    }

    rootNavigator.pop();

    final rootContext = AppRouter.rootNavigatorKey.currentContext;

    if (rootContext == null || !rootContext.mounted) {
      return;
    }

    Navigator.of(rootContext, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => const SoftwareUpdateSettingsPage(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return const PharmaFlowApp();
  }
}

class PharmaFlowApp extends StatelessWidget {
  const PharmaFlowApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'PharmaFlow',
      debugShowCheckedModeBanner: false,
      routerConfig: AppRouter.router,
      builder: (context, child) {
        return AppTextSize(
          child: ManagerAppAuthGate(
            childBuilder: (authContext, user) {
              void showDenied(String message) {
                ScaffoldMessenger.maybeOf(
                  authContext,
                )?.showSnackBar(SnackBar(content: Text(message)));
              }

              Future<void> openForm(Widget page, bool replaceCurrent) async {
                final navigator = AppRouter.rootNavigatorKey.currentState;
                if (navigator == null) return;
                final route = MaterialPageRoute<void>(builder: (_) => page);
                if (replaceCurrent) {
                  await navigator.pushReplacement<void, void>(route);
                } else {
                  await navigator.push<void>(route);
                }
              }

              return Consumer(builder:(context,ref,_) {
              final prefs=ref.watch(edgePreferencesProvider);
              Future<void> navigate(String path,bool replace) async {
                if(replace && AppRouter.rootNavigatorKey.currentState?.canPop()==true) AppRouter.rootNavigatorKey.currentState!.pop();
                AppRouter.router.go(path);
              }
              return QuickActionsEdgePanel(
                preferences:prefs,
                onPositionChanged:(v)async{try{await ref.read(edgePreferencesProvider.notifier).update(ref.read(edgePreferencesProvider).copyWith(position:v));}catch(_){showDenied('ذخیره موقعیت پنل انجام نشد.');}},
                onSettings:()=>openForm(const EdgeSettingsPage(),false),
                extraActions:{
                  'orders':({required replaceCurrent})=>navigate('/orders',replaceCurrent),
                  'connect':({required replaceCurrent})=>navigate('/connect',replaceCurrent),
                  'price_list':({required replaceCurrent})=>navigate('/price-increases',replaceCurrent),
                  if(user.isManager)...{
                    'accounting':({required bool replaceCurrent})=>navigate('/accounting',replaceCurrent),
                    'reports':({required bool replaceCurrent})=>navigate('/reports',replaceCurrent),
                    'credit':({required bool replaceCurrent})=>openForm(const UnallocatedPaymentsReportPage(),replaceCurrent),
                    'cheque_list':({required bool replaceCurrent})=>openForm(const ChequeListPage(),replaceCurrent),
                    'cash_list':({required bool replaceCurrent})=>openForm(const CashPaymentListPage(),replaceCurrent),
                    'companies':({required bool replaceCurrent})=>openForm(const CompanyListPage(),replaceCurrent),
                    'banks':({required bool replaceCurrent})=>openForm(const BankAccountListPage(),replaceCurrent),
                    'invoices':({required bool replaceCurrent})=>openForm(const InvoicesPage(),replaceCurrent),
                    'catalog':({required bool replaceCurrent})=>openForm(const CatalogPage(),replaceCurrent),
                    'calendar':({required bool replaceCurrent})=>navigate('/jalali-calendar',replaceCurrent),
                    'sync':({required bool replaceCurrent})=>navigate('/sync-failures',replaceCurrent),
                    'settings':({required bool replaceCurrent})=>openForm(const SettingsPage(),replaceCurrent),
                  },
                },
                child: child ?? const SizedBox.shrink(),
                onAddSalesInvoice: ({required replaceCurrent}) =>
                    openForm(const SalesInvoicesPage(), replaceCurrent),
                onAddPriceIncrease: user.isManager
                    ? ({required replaceCurrent}) => openForm(
                        const ManagerPriceIncreasesPage(openCreate: true),
                        replaceCurrent,
                      )
                    : null,
                onAddCheque: ({required bool replaceCurrent}) async {
                  if (!user.permissions.canCreateCheques) {
                    showDenied('برای ثبت چک دسترسی ندارید.');
                    return;
                  }

                  final navigator = AppRouter.rootNavigatorKey.currentState;

                  if (navigator == null) {
                    return;
                  }

                  final route = MaterialPageRoute<void>(
                    settings: const RouteSettings(name: 'quick-action-cheque'),
                    builder: (_) => const ChequeFormPage(),
                  );

                  if (replaceCurrent) {
                    await navigator.pushReplacement<void, void>(route);
                  } else {
                    await navigator.push<void>(route);
                  }
                },
                onAddCashPayment: ({required bool replaceCurrent}) async {
                  if (!user.permissions.canCreateCashPayments) {
                    showDenied('برای ثبت واریزی دسترسی ندارید.');
                    return;
                  }

                  final navigator = AppRouter.rootNavigatorKey.currentState;

                  if (navigator == null) {
                    return;
                  }

                  final route = MaterialPageRoute<void>(
                    settings: const RouteSettings(
                      name: 'quick-action-cash-payment',
                    ),
                    builder: (_) => const CashPaymentFormPage(),
                  );

                  if (replaceCurrent) {
                    await navigator.pushReplacement<void, void>(route);
                  } else {
                    await navigator.push<void>(route);
                  }
                },
              );
              });
            },
          ),
        );
      },
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('fa'), Locale('en')],
      locale: const Locale('fa'),
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: AppTextStyles.fontFamily,
        scaffoldBackgroundColor: AppColors.scaffold,
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.primary,
          brightness: Brightness.light,
        ),
        appBarTheme: const AppBarTheme(
          centerTitle: true,
          backgroundColor: Colors.transparent,
          elevation: 0,
        ),
        dividerColor: AppColors.divider,
      ),
    );
  }
}
