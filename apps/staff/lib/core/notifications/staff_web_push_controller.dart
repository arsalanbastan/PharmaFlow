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
      } catch (_) {
        if (!_stopped) {
          error = 'تنظیم اعلان انجام نشد. مجوز اعلان مرورگر و اتصال اینترنت را بررسی و دوباره تلاش کنید.';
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
      final expiry = await sessionExpiry();
      if (_stopped) return;
      if (expiry == null || expiry <= DateTime.now().millisecondsSinceEpoch) {
        await _bridge.clear(userId, logout: true).timeout(const Duration(seconds: 8));
        supported = false;
        return;
      }
      final saved = await _bridge.initialize(userId, expiry, (kind, data) {
        if (!_stopped && !_disposed && data['userId'] == userId) onEvent(kind, data);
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
