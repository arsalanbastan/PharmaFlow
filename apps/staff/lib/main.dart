import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:connect_ui/connect_status.dart';

import 'package:display_settings_ui/text_size_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'core/auth/staff_auth_api_service.dart';
import 'core/auth/staff_auth_session.dart';
import 'core/auth/staff_auth_token_storage.dart';
import 'core/auth/staff_auth_user.dart';
import 'core/navigation/staff_back_navigation_scope.dart';
import 'core/update/staff_app_version.dart';
import 'core/update/staff_update_runner.dart';
import 'features/orders/presentation/staff_order_form_page.dart';
import 'features/orders/presentation/staff_orders_dashboard.dart';
import 'features/sales_invoices/staff_sales_page.dart';
import 'features/settings/staff_settings_page.dart';
import 'features/price_increases/staff_price_increases_page.dart';
import 'core/auth/staff_login_page.dart';
import 'features/connect/staff_connect_page.dart';

void main() {
  runApp(const PharmaFlowStaffApp());
}

class PharmaFlowStaffApp extends StatelessWidget {
  const PharmaFlowStaffApp({super.key});

  @override
  Widget build(BuildContext context) {
    final staffTheme = ThemeData(
      useMaterial3: true,
      colorSchemeSeed: const Color(0xFF176B5B),
    );

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'PharmaFlow Staff',
      theme: staffTheme.copyWith(
        textTheme: staffTheme.textTheme.apply(fontSizeFactor: 1.14),
      ),
      builder: (context, child) => AppTextSize(
        defaultFactor: kIsWeb ? 1.5 : 1,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const StaffAuthGate(),
    );
  }
}

class StaffAuthGate extends StatefulWidget {
  const StaffAuthGate({super.key});

  @override
  State<StaffAuthGate> createState() => _StaffAuthGateState();
}

class _StaffAuthGateState extends State<StaffAuthGate> {
  final _storage = StaffAuthTokenStorage();

  StaffAuthSession? _session;
  bool _loading = true;

  @override
  void initState() {
    super.initState();

    unawaited(_restore());
  }

  Future<void> _restore() async {
    StaffAuthSession? session;

    try {
      session = await _storage.load();
    } catch (_) {
      // A blocked/corrupted browser storage must not leave the app on a
      // permanent loading screen. The login page remains the safe fallback.
      session = null;
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _session = session;
      _loading = false;
    });

    if (session != null) {
      unawaited(_verifyInBackground());
    }
  }

  Future<void> _verifyInBackground() async {
    final service = StaffAuthApiService(storage: _storage);

    try {
      final user = await service.me();

      if (!mounted) {
        return;
      }

      final current = _session;

      if (current == null) {
        return;
      }

      final refreshed = StaffAuthSession(
        token: current.token,
        user: user,
        expiresAt: current.expiresAt,
      );

      await _storage.save(refreshed);

      if (!mounted) {
        return;
      }

      setState(() {
        _session = refreshed;
      });
    } on StaffAuthApiException catch (error) {
      if (error.statusCode == 401) {
        await _storage.clear();

        if (!mounted) {
          return;
        }

        setState(() {
          _session = null;
        });
      }
    } catch (_) {
      // Keep the locally stored session while offline.
      // The backend remains the source of truth for protected requests.
    } finally {
      service.close();
    }
  }

  void _onAuthenticated(StaffAuthSession session) {
    setState(() {
      _session = session;
    });
  }

  Future<void> _onUserUpdated(StaffAuthUser user) async {
    final current = _session;
    if (current == null) return;
    final updated = StaffAuthSession(
      token: current.token,
      user: user,
      expiresAt: current.expiresAt,
    );
    await _storage.save(updated);
    if (!mounted) return;
    setState(() => _session = updated);
  }

  Future<void> _logout() async {
    final service = StaffAuthApiService(storage: _storage);

    try {
      await service.logout();
    } catch (_) {
      await _storage.clear();
    } finally {
      service.close();
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _session = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: Center(child: CircularProgressIndicator())),
      );
    }

    final session = _session;

    if (session == null) {
      return StaffLoginPage(onAuthenticated: _onAuthenticated);
    }

    return StaffHomePage(
      key: ValueKey(session.user.userId),
      user: session.user,
      onLogout: _logout,
      onUserUpdated: _onUserUpdated,
    );
  }
}

class StaffHomePage extends StatefulWidget {
  const StaffHomePage({
    super.key,
    required this.user,
    required this.onLogout,
    required this.onUserUpdated,
  });

  final StaffAuthUser user;
  final Future<void> Function() onLogout;
  final Future<void> Function(StaffAuthUser user) onUserUpdated;

  @override
  State<StaffHomePage> createState() => _StaffHomePageState();
}

class _StaffHomePageState extends State<StaffHomePage> {
  final _dashboardKey = GlobalKey<StaffOrdersDashboardState>();
  final _salesPageKey = GlobalKey<StaffSalesPageState>();
  final _updateRunner = StaffUpdateRunner();
  final _connectClient = http.Client();
  Future<dynamic> _connectStatus(String method,String path,{Object? body,Map<String,String>? query}) async {
    final session=await StaffAuthTokenStorage().load();
    if(session==null || session.user.userId!=widget.user.userId) throw StateError('Invalid session');
    const base=String.fromEnvironment('PHARMAFLOW_API_BASE_URL',defaultValue:'https://naughty-haslett-zvtszb2yr.liara.run/api/v1');
    final req=http.Request(method,Uri.parse('$base$path').replace(queryParameters:query));
    req.headers.addAll({'Authorization':'Bearer ${session.token}','Content-Type':'application/json'});
    if(body!=null) req.body=jsonEncode(body);
    final res=await _connectClient.send(req).then(http.Response.fromStream).timeout(const Duration(seconds:15));
    if(res.statusCode<200 || res.statusCode>=300) throw StateError('Request failed');
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  StreamSubscription<String>? _pushTokens;
  StreamSubscription<RemoteMessage>? _pushOpened;
  StreamSubscription<RemoteMessage>? _pushForeground;
  String? _installationId;
  bool _pushReady = false;
  Future<void> _pushQueue = Future<void>.value();

  Future<void> _registerPushToken(String token) {
    final work = _pushQueue.then((_) async {
      if (!mounted || _loggingOut || !_pushReady || token.trim().isEmpty || _installationId == null) return;
      await _connectStatus('POST','/push/devices/register',body:{
        'token':token,'installationId':_installationId,'platform':'android',
        'appPackage':'com.example.pharmaflow.staff',
      });
    });
    _pushQueue = work.catchError((Object _) {});
    return _pushQueue;
  }

  final Set<String> _openPushMessages = {};
  void _openChatNotification(RemoteMessage message) {
    if (!mounted || _loggingOut || message.data['type']!='CONNECT_MESSAGE') return;
    final id = message.data['messageId'];
    if (id is! String || !RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}

  Future<void> _startPush() async {
    if(kIsWeb || defaultTargetPlatform!=TargetPlatform.android) return;
    try {
      if(Firebase.apps.isEmpty) await Firebase.initializeApp();
      if(!mounted || _loggingOut) return;
      final prefs=await SharedPreferences.getInstance();
      var id=prefs.getString('staff_push_installation_id');
      if(id==null || id.length<8) {
        final random=Random.secure();
        id=List.generate(24,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
        await prefs.setString('staff_push_installation_id',id);
      }
      if(!mounted || _loggingOut) return;
      _installationId=id;
      final messaging=FirebaseMessaging.instance;
      final permission=await messaging.requestPermission(alert:true,badge:true,sound:true);
      if(!mounted || _loggingOut) return;
      if(permission.authorizationStatus!=AuthorizationStatus.authorized && permission.authorizationStatus!=AuthorizationStatus.provisional) return;
      _pushReady=true;
      _pushTokens=messaging.onTokenRefresh.listen((token)=>unawaited(_registerPushToken(token)));
      _pushOpened=FirebaseMessaging.onMessageOpenedApp.listen(_openChatNotification);
      _pushForeground=FirebaseMessaging.onMessage.listen((message){
        if(!mounted || _loggingOut || message.data['type']!='CONNECT_MESSAGE') return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:const Text('پیام جدید در گفتگوها'),action:SnackBarAction(label:'گفتگوها',onPressed:()=>_openChatNotification(message))));
      });
      final token=await messaging.getToken();
      if(token!=null) await _registerPushToken(token);
      final initial=await messaging.getInitialMessage();
      if(initial!=null) _openChatNotification(initial);
    } catch (_) {
      // Chat and the rest of Staff remain usable without Firebase credentials.
    }
  }

  Future<void> _stopPush() async {
    _pushReady=false;
    await _pushTokens?.cancel();
    await _pushOpened?.cancel();
    await _pushForeground?.cancel();
    await _pushQueue;
    if(_installationId!=null) {
      try {
        await _connectStatus('POST','/push/devices/unregister',body:{
          'installationId':_installationId,'appPackage':'com.example.pharmaflow.staff',
        });
      } catch (_) {}
    }
    if(!kIsWeb && defaultTargetPlatform==TargetPlatform.android && Firebase.apps.isNotEmpty) {
      try { await FirebaseMessaging.instance.deleteToken(); } catch (_) {}
    }
  }

  bool _checking = false;
  bool _downloading = false;
  bool _loggingOut = false;
  double? _progress;
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) { if(mounted) unawaited(_startPush()); });
    if (_updateRunner.isSupported) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_checkForUpdate(silent: true));
      });
    }
  }

  @override
  void dispose() {
    _pushReady=false;
    unawaited(_pushTokens?.cancel());
    unawaited(_pushOpened?.cancel());
    unawaited(_pushForeground?.cancel());
    _connectClient.close();
    _updateRunner.close();
    super.dispose();
  }

  void _selectPage(int index) {
    if (_selectedIndex == index) {
      if (index == 0) {
        unawaited(
          _dashboardKey.currentState?.refresh() ?? Future<void>.value(),
        );
      } else if (index == 2) {
        unawaited(
          _salesPageKey.currentState?.openCreate() ?? Future<void>.value(),
        );
      }
      return;
    }

    setState(() {
      _selectedIndex = index;
    });
    if (index == 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selectedIndex == 2) {
          unawaited(
            _salesPageKey.currentState?.openCreate() ?? Future<void>.value(),
          );
        }
      });
    }
  }

  void _onOrderCreated() {
    unawaited(
      _dashboardKey.currentState?.refresh(silent: true) ?? Future<void>.value(),
    );
  }

  Future<void> _openSettings() async {
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => StaffSettingsPage(
          user: widget.user,
          onUserUpdated: (user) {
            unawaited(widget.onUserUpdated(user));
          },
        ),
      ),
    );
  }

  Future<void> _logout() async {
    if (_loggingOut) {
      return;
    }

    setState(() {
      _loggingOut = true;
    });

    try {
      await _stopPush();
      await widget.onLogout();
    } finally {
      if (mounted) {
        setState(() {
          _loggingOut = false;
        });
      }
    }
  }

  Future<void> _checkForUpdate({required bool silent}) async {
    if (!_updateRunner.isSupported || _checking || _downloading) {
      return;
    }

    setState(() {
      _checking = true;
    });

    try {
      final manifest = await _updateRunner.check();

      if (!mounted) {
        return;
      }

      if (!manifest.updateAvailableFor(StaffAppVersion.versionCode)) {
        if (!silent) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('نسخه نصب‌شده آخرین نسخه موجود است.')),
          );
        }

        return;
      }

      final versionName = manifest.latestVersionName ?? 'نسخه جدید';

      final mandatory = manifest.isMandatoryFor(StaffAppVersion.versionCode);

      final accepted = await showDialog<bool>(
        context: context,
        barrierDismissible: !mandatory,
        builder: (dialogContext) {
          return PopScope(
            canPop: !mandatory,
            child: AlertDialog(
              title: const Text('بروزرسانی PharmaFlow Staff'),
              content: Text(
                'نسخه $versionName آماده نصب است.'
                '${manifest.releaseNotes == null ? '' : '\n\n${manifest.releaseNotes}'}',
              ),
              actions: [
                if (!mandatory)
                  TextButton(
                    onPressed: () {
                      Navigator.of(dialogContext).pop(false);
                    },
                    child: const Text('بعداً'),
                  ),
                FilledButton(
                  onPressed: () {
                    Navigator.of(dialogContext).pop(true);
                  },
                  child: const Text('دانلود و نصب'),
                ),
              ],
            ),
          );
        },
      );

      if (accepted != true || !mounted) {
        return;
      }

      setState(() {
        _downloading = true;
        _progress = 0;
      });

      await _updateRunner.downloadAndInstall(
        manifest: manifest,
        onProgress: (value) {
          if (!mounted) {
            return;
          }

          setState(() {
            _progress = value;
          });
        },
      );
    } catch (error) {
      if (!mounted || silent) {
        return;
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('خطا در بروزرسانی: $error')));
    } finally {
      if (mounted) {
        setState(() {
          _checking = false;
          _downloading = false;
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      SafeArea(
        bottom: false,
        child: StaffOrdersDashboard(
          key: _dashboardKey,
          user: widget.user,
          onSettings: _openSettings,
          accountActions: PopupMenuButton<bool>(
            tooltip: 'گزینه‌های حساب',
            icon: const Icon(Icons.more_vert, color: Color(0xFF1B8A4B)),
            onSelected: (checkUpdate) {
              if (checkUpdate) {
                unawaited(_checkForUpdate(silent: false));
              } else {
                unawaited(_logout());
              }
            },
            itemBuilder: (context) => [
              if (_updateRunner.isSupported)
                PopupMenuItem(
                  value: true,
                  enabled: !_checking && !_downloading,
                  child: Text(_checking ? 'در حال بررسی' : 'به‌روزرسانی'),
                ),
              PopupMenuItem(
                value: false,
                enabled: !_loggingOut,
                child: Text(_loggingOut ? 'در حال خروج' : 'خروج'),
              ),
            ],
          ),
        ),
      ),
      StaffOrderFormPage(embedded: true, onOrderCreated: _onOrderCreated),
      StaffSalesPage(key: _salesPageKey, onReturnHome: () => _selectPage(0)),
      StaffPriceIncreasesPage(canConfirm: widget.user.isStaff),
      _selectedIndex == 4 ? StaffConnectPage(key: ValueKey(widget.user.userId), user: widget.user) : const SizedBox.shrink(),
    ];

    return Directionality(
      textDirection: TextDirection.rtl,
      child: StaffBackNavigationScope(
        isHome: _selectedIndex == 0,
        onReturnHome: () => _selectPage(0),
        child: Scaffold(
          appBar: _selectedIndex == 0 || _selectedIndex == 2
              ? null
              : AppBar(
                  centerTitle: true,
                  title: Text(
                    _selectedIndex == 1 ? 'ثبت درخواست جدید' : _selectedIndex == 4 ? 'گفتگوها' : 'افزایش قیمت‌ها',
                  ),
                ),
          body: IndexedStack(index: _selectedIndex, children: pages),
          bottomNavigationBar: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_downloading)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 4, 18, 0),
                    child: Column(
                      children: [
                        LinearProgressIndicator(value: _progress),
                        const SizedBox(height: 4),
                        Text(
                          _progress == null
                              ? 'در حال دانلود بروزرسانی...'
                              : 'دانلود ${(100 * _progress!).round()}٪',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ConnectStatus(key:ValueKey(widget.user.userId),request:_connectStatus,
                  builder:(context,count)=>_StaffBottomMenu(selectedIndex:_selectedIndex,onSelect:_selectPage,unreadCount:count)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StaffBottomMenu extends StatelessWidget {
  const _StaffBottomMenu({required this.selectedIndex, required this.onSelect, this.unreadCount=0});
  final int unreadCount;

  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const ValueKey('staff-persistent-bottom-menu'),
      elevation: 5,
      margin: const EdgeInsets.fromLTRB(10, 6, 10, 8),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        child: Row(
          children: [
            _StaffMenuButton(
              icon: Icons.home_outlined,
              selectedIcon: Icons.home,
              label: 'خانه',
              selected: selectedIndex == 0,
              onTap: () => onSelect(0),
            ),
            _StaffMenuButton(
              icon: Icons.add_shopping_cart_outlined,
              selectedIcon: Icons.add_shopping_cart,
              label: 'ثبت درخواست',
              selected: selectedIndex == 1,
              onTap: () => onSelect(1),
            ),
            _StaffMenuButton(
              icon: Icons.receipt_long_outlined,
              selectedIcon: Icons.receipt_long,
              label: 'فاکتور فروش',
              selected: selectedIndex == 2,
              onTap: () => onSelect(2),
            ),
            _StaffMenuButton(
              icon: Icons.trending_up_outlined,
              selectedIcon: Icons.trending_up,
              label: 'افزایش قیمت‌ها',
              selected: selectedIndex == 3,
              onTap: () => onSelect(3),
            ),
            _StaffMenuButton(icon: Icons.chat_bubble_outline, selectedIcon: Icons.chat_bubble, label: 'گفتگوها', unreadCount:unreadCount, selected: selectedIndex == 4, onTap: () => onSelect(4)),
          ],
        ),
      ),
    );
  }
}

class _StaffMenuButton extends StatelessWidget {
  const _StaffMenuButton({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.unreadCount=0,
  });
  final int unreadCount;

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? colors.primaryContainer.withValues(alpha: 0.72)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Badge(isLabelVisible:unreadCount>0,label:Text(unreadCount>99?'99+':'$unreadCount'),child:Icon(
                selected ? selectedIcon : icon,
                size: 23,
                color: onTap == null
                    ? colors.onSurface.withValues(alpha: 0.35)
                    : selected
                    ? colors.primary
                    : colors.onSurfaceVariant,
              )),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: onTap == null
                      ? colors.onSurface.withValues(alpha: 0.35)
                      : selected
                      ? colors.primary
                      : colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
,caseSensitive:false).hasMatch(id)) return;
    if (!_openPushMessages.add(id)) return;
    unawaited(Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (_) => StaffConnectPage(user: widget.user, initialMessageId: id),
    )).whenComplete(() { _openPushMessages.remove(id); }));
  }

  Future<void> _startPush() async {
    if(kIsWeb || defaultTargetPlatform!=TargetPlatform.android) return;
    try {
      if(Firebase.apps.isEmpty) await Firebase.initializeApp();
      if(!mounted || _loggingOut) return;
      final prefs=await SharedPreferences.getInstance();
      var id=prefs.getString('staff_push_installation_id');
      if(id==null || id.length<8) {
        final random=Random.secure();
        id=List.generate(24,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
        await prefs.setString('staff_push_installation_id',id);
      }
      if(!mounted || _loggingOut) return;
      _installationId=id;
      final messaging=FirebaseMessaging.instance;
      final permission=await messaging.requestPermission(alert:true,badge:true,sound:true);
      if(!mounted || _loggingOut) return;
      if(permission.authorizationStatus!=AuthorizationStatus.authorized && permission.authorizationStatus!=AuthorizationStatus.provisional) return;
      _pushReady=true;
      _pushTokens=messaging.onTokenRefresh.listen((token)=>unawaited(_registerPushToken(token)));
      _pushOpened=FirebaseMessaging.onMessageOpenedApp.listen(_openChatNotification);
      _pushForeground=FirebaseMessaging.onMessage.listen((message){
        if(!mounted || _loggingOut || message.data['type']!='CONNECT_MESSAGE' || _selectedIndex==4) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:const Text('پیام جدید در گفتگوها'),action:SnackBarAction(label:'گفتگوها',onPressed:()=>_openChatNotification(message))));
      });
      final token=await messaging.getToken();
      if(token!=null) await _registerPushToken(token);
      final initial=await messaging.getInitialMessage();
      if(initial!=null) _openChatNotification(initial);
    } catch (_) {
      // Chat and the rest of Staff remain usable without Firebase credentials.
    }
  }

  Future<void> _stopPush() async {
    _pushReady=false;
    await _pushTokens?.cancel();
    await _pushOpened?.cancel();
    await _pushForeground?.cancel();
    await _pushQueue;
    if(_installationId!=null) {
      try {
        await _connectStatus('POST','/push/devices/unregister',body:{
          'installationId':_installationId,'appPackage':'com.example.pharmaflow.staff',
        });
      } catch (_) {}
    }
    if(!kIsWeb && defaultTargetPlatform==TargetPlatform.android && Firebase.apps.isNotEmpty) {
      try { await FirebaseMessaging.instance.deleteToken(); } catch (_) {}
    }
  }

  bool _checking = false;
  bool _downloading = false;
  bool _loggingOut = false;
  double? _progress;
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) { if(mounted) unawaited(_startPush()); });
    if (_updateRunner.isSupported) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_checkForUpdate(silent: true));
      });
    }
  }

  @override
  void dispose() {
    _pushReady=false;
    unawaited(_pushTokens?.cancel());
    unawaited(_pushOpened?.cancel());
    unawaited(_pushForeground?.cancel());
    _connectClient.close();
    _updateRunner.close();
    super.dispose();
  }

  void _selectPage(int index) {
    if (_selectedIndex == index) {
      if (index == 0) {
        unawaited(
          _dashboardKey.currentState?.refresh() ?? Future<void>.value(),
        );
      } else if (index == 2) {
        unawaited(
          _salesPageKey.currentState?.openCreate() ?? Future<void>.value(),
        );
      }
      return;
    }

    setState(() {
      _selectedIndex = index;
    });
    if (index == 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selectedIndex == 2) {
          unawaited(
            _salesPageKey.currentState?.openCreate() ?? Future<void>.value(),
          );
        }
      });
    }
  }

  void _onOrderCreated() {
    unawaited(
      _dashboardKey.currentState?.refresh(silent: true) ?? Future<void>.value(),
    );
  }

  Future<void> _openSettings() async {
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => StaffSettingsPage(
          user: widget.user,
          onUserUpdated: (user) {
            unawaited(widget.onUserUpdated(user));
          },
        ),
      ),
    );
  }

  Future<void> _logout() async {
    if (_loggingOut) {
      return;
    }

    setState(() {
      _loggingOut = true;
    });

    try {
      await _stopPush();
      await widget.onLogout();
    } finally {
      if (mounted) {
        setState(() {
          _loggingOut = false;
        });
      }
    }
  }

  Future<void> _checkForUpdate({required bool silent}) async {
    if (!_updateRunner.isSupported || _checking || _downloading) {
      return;
    }

    setState(() {
      _checking = true;
    });

    try {
      final manifest = await _updateRunner.check();

      if (!mounted) {
        return;
      }

      if (!manifest.updateAvailableFor(StaffAppVersion.versionCode)) {
        if (!silent) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('نسخه نصب‌شده آخرین نسخه موجود است.')),
          );
        }

        return;
      }

      final versionName = manifest.latestVersionName ?? 'نسخه جدید';

      final mandatory = manifest.isMandatoryFor(StaffAppVersion.versionCode);

      final accepted = await showDialog<bool>(
        context: context,
        barrierDismissible: !mandatory,
        builder: (dialogContext) {
          return PopScope(
            canPop: !mandatory,
            child: AlertDialog(
              title: const Text('بروزرسانی PharmaFlow Staff'),
              content: Text(
                'نسخه $versionName آماده نصب است.'
                '${manifest.releaseNotes == null ? '' : '\n\n${manifest.releaseNotes}'}',
              ),
              actions: [
                if (!mandatory)
                  TextButton(
                    onPressed: () {
                      Navigator.of(dialogContext).pop(false);
                    },
                    child: const Text('بعداً'),
                  ),
                FilledButton(
                  onPressed: () {
                    Navigator.of(dialogContext).pop(true);
                  },
                  child: const Text('دانلود و نصب'),
                ),
              ],
            ),
          );
        },
      );

      if (accepted != true || !mounted) {
        return;
      }

      setState(() {
        _downloading = true;
        _progress = 0;
      });

      await _updateRunner.downloadAndInstall(
        manifest: manifest,
        onProgress: (value) {
          if (!mounted) {
            return;
          }

          setState(() {
            _progress = value;
          });
        },
      );
    } catch (error) {
      if (!mounted || silent) {
        return;
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('خطا در بروزرسانی: $error')));
    } finally {
      if (mounted) {
        setState(() {
          _checking = false;
          _downloading = false;
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      SafeArea(
        bottom: false,
        child: StaffOrdersDashboard(
          key: _dashboardKey,
          user: widget.user,
          onSettings: _openSettings,
          accountActions: PopupMenuButton<bool>(
            tooltip: 'گزینه‌های حساب',
            icon: const Icon(Icons.more_vert, color: Color(0xFF1B8A4B)),
            onSelected: (checkUpdate) {
              if (checkUpdate) {
                unawaited(_checkForUpdate(silent: false));
              } else {
                unawaited(_logout());
              }
            },
            itemBuilder: (context) => [
              if (_updateRunner.isSupported)
                PopupMenuItem(
                  value: true,
                  enabled: !_checking && !_downloading,
                  child: Text(_checking ? 'در حال بررسی' : 'به‌روزرسانی'),
                ),
              PopupMenuItem(
                value: false,
                enabled: !_loggingOut,
                child: Text(_loggingOut ? 'در حال خروج' : 'خروج'),
              ),
            ],
          ),
        ),
      ),
      StaffOrderFormPage(embedded: true, onOrderCreated: _onOrderCreated),
      StaffSalesPage(key: _salesPageKey, onReturnHome: () => _selectPage(0)),
      StaffPriceIncreasesPage(canConfirm: widget.user.isStaff),
      _selectedIndex == 4 ? StaffConnectPage(key: ValueKey(widget.user.userId), user: widget.user) : const SizedBox.shrink(),
    ];

    return Directionality(
      textDirection: TextDirection.rtl,
      child: StaffBackNavigationScope(
        isHome: _selectedIndex == 0,
        onReturnHome: () => _selectPage(0),
        child: Scaffold(
          appBar: _selectedIndex == 0 || _selectedIndex == 2
              ? null
              : AppBar(
                  centerTitle: true,
                  title: Text(
                    _selectedIndex == 1 ? 'ثبت درخواست جدید' : _selectedIndex == 4 ? 'گفتگوها' : 'افزایش قیمت‌ها',
                  ),
                ),
          body: IndexedStack(index: _selectedIndex, children: pages),
          bottomNavigationBar: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_downloading)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 4, 18, 0),
                    child: Column(
                      children: [
                        LinearProgressIndicator(value: _progress),
                        const SizedBox(height: 4),
                        Text(
                          _progress == null
                              ? 'در حال دانلود بروزرسانی...'
                              : 'دانلود ${(100 * _progress!).round()}٪',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ConnectStatus(key:ValueKey(widget.user.userId),request:_connectStatus,
                  builder:(context,count)=>_StaffBottomMenu(selectedIndex:_selectedIndex,onSelect:_selectPage,unreadCount:count)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StaffBottomMenu extends StatelessWidget {
  const _StaffBottomMenu({required this.selectedIndex, required this.onSelect, this.unreadCount=0});
  final int unreadCount;

  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const ValueKey('staff-persistent-bottom-menu'),
      elevation: 5,
      margin: const EdgeInsets.fromLTRB(10, 6, 10, 8),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        child: Row(
          children: [
            _StaffMenuButton(
              icon: Icons.home_outlined,
              selectedIcon: Icons.home,
              label: 'خانه',
              selected: selectedIndex == 0,
              onTap: () => onSelect(0),
            ),
            _StaffMenuButton(
              icon: Icons.add_shopping_cart_outlined,
              selectedIcon: Icons.add_shopping_cart,
              label: 'ثبت درخواست',
              selected: selectedIndex == 1,
              onTap: () => onSelect(1),
            ),
            _StaffMenuButton(
              icon: Icons.receipt_long_outlined,
              selectedIcon: Icons.receipt_long,
              label: 'فاکتور فروش',
              selected: selectedIndex == 2,
              onTap: () => onSelect(2),
            ),
            _StaffMenuButton(
              icon: Icons.trending_up_outlined,
              selectedIcon: Icons.trending_up,
              label: 'افزایش قیمت‌ها',
              selected: selectedIndex == 3,
              onTap: () => onSelect(3),
            ),
            _StaffMenuButton(icon: Icons.chat_bubble_outline, selectedIcon: Icons.chat_bubble, label: 'گفتگوها', unreadCount:unreadCount, selected: selectedIndex == 4, onTap: () => onSelect(4)),
          ],
        ),
      ),
    );
  }
}

class _StaffMenuButton extends StatelessWidget {
  const _StaffMenuButton({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.unreadCount=0,
  });
  final int unreadCount;

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? colors.primaryContainer.withValues(alpha: 0.72)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Badge(isLabelVisible:unreadCount>0,label:Text(unreadCount>99?'99+':'$unreadCount'),child:Icon(
                selected ? selectedIcon : icon,
                size: 23,
                color: onTap == null
                    ? colors.onSurface.withValues(alpha: 0.35)
                    : selected
                    ? colors.primary
                    : colors.onSurfaceVariant,
              )),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: onTap == null
                      ? colors.onSurface.withValues(alpha: 0.35)
                      : selected
                      ? colors.primary
                      : colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
