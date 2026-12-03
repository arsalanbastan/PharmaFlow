import 'dart:async';
import 'package:flutter/foundation.dart';
import 'staff_web_push_bridge.dart';

typedef StaffWebPushRequest = Future<dynamic> Function(String method, String path, {Object? body, Map<String, String>? query});

class StaffWebPushController extends ChangeNotifier {
  StaffWebPushController({
    required this.userId,
    required this.sessionExpiry,
    required this.request,
    required this.onEvent,
    StaffWebPushBridge? bridge,
  }) : _bridge = bridge ?? createStaffWebPushBridge();

  static const appPackage = 'com.example.pharmaflow.staff.web';
  static const modes = ['AUDIBLE', 'SILENT', 'OFF'];
  final String userId;
  final Future<int?> Function() sessionExpiry;
  final StaffWebPushRequest request;
  final StaffWebPushEvent onEvent;
  final StaffWebPushBridge _bridge;

  String mode = 'OFF';
  bool supported = true;
  bool initialized = false;
  bool busy = false;
  String? error;
  final Map<String, String> diagnostics = {};
  String? _stage;
  static const diagnosticLabels = <String,String>{
    'BROWSER':'سازگاری مرورگر',
    'PERMISSION':'مجوز اعلان',
    'SDK_LOAD':'بارگذاری Firebase SDK',
    'SDK_SUPPORT':'سازگاری Firebase SDK',
    'FIREBASE_INIT':'راه‌اندازی Firebase',
    'SW_REGISTER':'ثبت Service Worker',
    'SW_ACTIVE':'فعال شدن Service Worker',
    'FCM_TOKEN':'دریافت توکن Firebase',
    'SESSION':'اعتبار نشست کاربری',
    'API_REGISTER':'ثبت دستگاه در فارمافلو',
    'API_PREFERENCES':'ذخیره تنظیمات اعلان',
    'BIND':'اتصال اعلان به حساب',
  };
  void _diagnostic(String stage, String status, [String code = '']) {
    if (!diagnosticLabels.containsKey(stage) ||
        !const ['RUNNING','PASS','FAIL'].contains(status)) return;
    if (status == 'RUNNING' || status == 'FAIL') _stage = stage;
    diagnostics[stage] = code.isEmpty ? status : '$status ($code)';
    _notify();
  }
  String? _installationId;
  bool _stopped = false;
  bool _disposed = false;
  Future<void>? _operation;

  void _notify() { if (!_disposed) notifyListeners(); }

  Future<void> _run(Future<void> Function() work) {
    if (_stopped || _disposed || busy) return Future<void>.value();
    busy = true;
    error = null;
    _notify();
    final future = (() async {
      try {
        await work();
      } catch (exception) {
        if (!_stopped) {
          final stage = _stage;
          if (stage != null && !diagnostics.values.any((v) => v.startsWith('FAIL'))) {
            _diagnostic(stage, 'FAIL', exception is TimeoutException ? 'Timeout' : 'RequestFailed');
          }
          error = 'تنظیم اعلان انجام نشد. نتیجه عیب‌یابی زیر را بررسی کنید.';
        }
      } finally {
        busy = false;
        _notify();
      }
    })();
    _operation = future;
    return future;
  }

  Future<void> start() => _run(() async {
    try {
      _diagnostic('SESSION','RUNNING');
      final expiry = await sessionExpiry();
      if (_stopped) return;
      if (expiry == null || expiry <= DateTime.now().millisecondsSinceEpoch) {
        await _bridge.clear(userId, logout: true).timeout(const Duration(seconds: 8));
        supported = false;
        return;
      }
      final saved = await _bridge.initialize(userId, expiry, (kind, data) {
        if (_stopped || _disposed || data['userId'] != userId) return;
        if (kind == 'diagnostic') {
          final stage = data['stage'], status = data['status'], code = data['code'];
          if (stage is String && status is String) {
            final safeCode = code is String && RegExp(r'^[A-Za-z0-9/_-]{0,100}
      }).timeout(const Duration(seconds: 10));
      if (_stopped) return;
      supported = saved != 'UNSUPPORTED';
      mode = modes.contains(saved) ? saved : 'OFF';
      if (supported && mode != 'OFF') await _applyMode(mode, interactive: false);
    } finally {
      initialized = true;
    }
  });

  // Called directly from a settings button so Notification.requestPermission
  // can run within the user's browser activation gesture.
  Future<void> setMode(String requested) {
    if (!initialized || !supported || !modes.contains(requested)) return Future<void>.value();
    return _run(() => _applyMode(requested, interactive: true));
  }

  Future<void> _unregister(String? id) async {
    if (id == null) return;
    await request('POST', '/push/devices/unregister', body: {
      'installationId': id, 'appPackage': appPackage,
    });
  }

  Future<void> _clearAndRevoke({required bool logout}) async {
    String? id = _installationId;
    try {
      id = await _bridge.clear(userId, logout: logout).timeout(const Duration(seconds: 8)) ?? id;
    } finally {
      mode = 'OFF';
      try {
        await _unregister(id);
      } finally {
        try { await _bridge.unsubscribe(userId).timeout(const Duration(seconds: 8)); } catch (_) {}
      }
    }
  }

  Future<void> _applyMode(String requested, {required bool interactive}) async {
    if (requested == 'OFF') {
      await _clearAndRevoke(logout: false);
      return;
    }
    diagnostics.clear();
    _diagnostic('BROWSER','RUNNING');
    try {
      final registration = await _bridge.prepare(userId, requested, interactive)
          .timeout(const Duration(seconds: 45));
      if (_stopped) return;
      final expiry = await sessionExpiry();
      if (_stopped) return;
      if (expiry == null || expiry <= DateTime.now().millisecondsSinceEpoch) {
        throw StateError('Expired or changed session.');
      }
      _diagnostic('SESSION','PASS');
      _installationId = registration.installationId;
      _diagnostic('API_REGISTER','RUNNING');
      await request('POST', '/push/devices/register', body: {
        'token': registration.token, 'installationId': registration.installationId,
        'platform': 'web', 'appPackage': appPackage,
      });
      if (_stopped) return;
      _diagnostic('API_REGISTER','PASS');
      _diagnostic('API_PREFERENCES','RUNNING');
      await request('PATCH', '/push/devices/preferences', body: {
        'installationId': registration.installationId, 'appPackage': appPackage,
        'notificationsEnabled': true,
        'orderNotificationMode': 'OFF', 'chequeNotificationMode': 'OFF', 'cashPaymentNotificationMode': 'OFF',
        'chatNotificationMode': requested, 'taskCreatedNotificationMode': requested,
        'taskReminderNotificationMode': requested, 'taskOverdueNotificationMode': requested,
        'taskCompletionNotificationMode': requested,
      });
      if (_stopped) return;
      _diagnostic('API_PREFERENCES','PASS');
      _diagnostic('BIND','RUNNING');
      await _bridge.bind(userId, registration.installationId, expiry, requested)
          .timeout(const Duration(seconds: 8));
      if (!_stopped) { mode = requested; _diagnostic('BIND','PASS'); }
    } catch (_) {
      if (!_stopped) {
        try { await _clearAndRevoke(logout: false); } catch (_) {}
      }
      rethrow;
    }
  }

  Future<void> stop() async {
    _stopped = true;
    // Clear the account binding before waiting for any network operation.
    String? id = _installationId;
    try { id = await _bridge.clear(userId, logout: true).timeout(const Duration(seconds: 8)) ?? id; } catch (_) {}
    final operation = _operation;
    if (operation != null) await operation;
    try { await _unregister(_installationId ?? id); } catch (_) {}
    try { await _bridge.unsubscribe(userId).timeout(const Duration(seconds: 8)); } catch (_) {}
    mode = 'OFF';
    _notify();
  }

  @override
  void dispose() {
    _stopped = true;
    _disposed = true;
    // A normal page refresh must not disable background notification delivery.
    _bridge.dispose(userId);
    super.dispose();
  }
}
).hasMatch(code) ? code : '';
            _diagnostic(stage,status,safeCode);
          }
          return;
        }
        onEvent(kind, data);
      }).timeout(const Duration(seconds: 10));
      if (_stopped) return;
      supported = saved != 'UNSUPPORTED';
      mode = modes.contains(saved) ? saved : 'OFF';
      if (supported && mode != 'OFF') await _applyMode(mode, interactive: false);
    } finally {
      initialized = true;
    }
  });

  // Called directly from a settings button so Notification.requestPermission
  // can run within the user's browser activation gesture.
  Future<void> setMode(String requested) {
    if (!initialized || !supported || !modes.contains(requested)) return Future<void>.value();
    return _run(() => _applyMode(requested, interactive: true));
  }

  Future<void> _unregister(String? id) async {
    if (id == null) return;
    await request('POST', '/push/devices/unregister', body: {
      'installationId': id, 'appPackage': appPackage,
    });
  }

  Future<void> _clearAndRevoke({required bool logout}) async {
    String? id = _installationId;
    try {
      id = await _bridge.clear(userId, logout: logout).timeout(const Duration(seconds: 8)) ?? id;
    } finally {
      mode = 'OFF';
      try {
        await _unregister(id);
      } finally {
        try { await _bridge.unsubscribe(userId).timeout(const Duration(seconds: 8)); } catch (_) {}
      }
    }
  }

  Future<void> _applyMode(String requested, {required bool interactive}) async {
    if (requested == 'OFF') {
      await _clearAndRevoke(logout: false);
      return;
    }
    try {
      final registration = await _bridge.prepare(userId, requested, interactive)
          .timeout(const Duration(seconds: 45));
      if (_stopped) return;
      final expiry = await sessionExpiry();
      if (_stopped) return;
      if (expiry == null || expiry <= DateTime.now().millisecondsSinceEpoch) {
        throw StateError('Expired or changed session.');
      }
      _installationId = registration.installationId;
      await request('POST', '/push/devices/register', body: {
        'token': registration.token, 'installationId': registration.installationId,
        'platform': 'web', 'appPackage': appPackage,
      });
      if (_stopped) return;
      await request('PATCH', '/push/devices/preferences', body: {
        'installationId': registration.installationId, 'appPackage': appPackage,
        'notificationsEnabled': true,
        'orderNotificationMode': 'OFF', 'chequeNotificationMode': 'OFF', 'cashPaymentNotificationMode': 'OFF',
        'chatNotificationMode': requested, 'taskCreatedNotificationMode': requested,
        'taskReminderNotificationMode': requested, 'taskOverdueNotificationMode': requested,
        'taskCompletionNotificationMode': requested,
      });
      if (_stopped) return;
      await _bridge.bind(userId, registration.installationId, expiry, requested)
          .timeout(const Duration(seconds: 8));
      if (!_stopped) mode = requested;
    } catch (_) {
      if (!_stopped) {
        try { await _clearAndRevoke(logout: false); } catch (_) {}
      }
      rethrow;
    }
  }

  Future<void> stop() async {
    _stopped = true;
    // Clear the account binding before waiting for any network operation.
    String? id = _installationId;
    try { id = await _bridge.clear(userId, logout: true).timeout(const Duration(seconds: 8)) ?? id; } catch (_) {}
    final operation = _operation;
    if (operation != null) await operation;
    try { await _unregister(_installationId ?? id); } catch (_) {}
    try { await _bridge.unsubscribe(userId).timeout(const Duration(seconds: 8)); } catch (_) {}
    mode = 'OFF';
    _notify();
  }

  @override
  void dispose() {
    _stopped = true;
    _disposed = true;
    // A normal page refresh must not disable background notification delivery.
    _bridge.dispose(userId);
    super.dispose();
  }
}
