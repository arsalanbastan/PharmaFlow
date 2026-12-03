import 'dart:convert';
import 'dart:js_interop';

import 'staff_web_push_types.dart';

@JS('PFStaffPush.initialize')
external JSPromise<JSString> _initialize(JSString userId, JSNumber expiry, JSFunction callback);
@JS('PFStaffPush.prepare')
external JSPromise<JSString> _prepare(JSString userId, JSString mode, JSBoolean interactive);
@JS('PFStaffPush.bind')
external JSPromise<JSBoolean> _bind(JSString userId, JSString installationId, JSNumber expiry, JSString mode);
@JS('PFStaffPush.clear')
external JSPromise<JSString> _clear(JSString? userId, JSBoolean logout);
@JS('PFStaffPush.unsubscribe')
external JSPromise<JSBoolean> _unsubscribe(JSString userId);
@JS('PFStaffPush.dispose')
external void _dispose(JSString userId);

StaffWebPushBridge createStaffWebPushBridge() => _BrowserBridge();

class _BrowserBridge implements StaffWebPushBridge {
  @override
  Future<String> initialize(String userId, int expiry, StaffWebPushEvent onEvent) async {
    final callback = ((JSString message) {
      try {
        final value = jsonDecode(message.toDart);
        if (value is Map<String, dynamic> &&
            value['kind'] is String && value['data'] is Map<String, dynamic>) {
          onEvent(value['kind'] as String, value['data'] as Map<String, dynamic>);
        }
      } catch (_) {}
    }).toJS;
    return (await _initialize(userId.toJS, expiry.toJS, callback).toDart).toDart;
  }

  @override
  Future<StaffWebPushRegistration> prepare(String userId, String mode, bool interactive) async {
    final result = await _prepare(userId.toJS, mode.toJS, interactive.toJS).toDart;
    final value = jsonDecode(result.toDart);
    if (value is! Map<String, dynamic> || value['token'] is! String ||
        value['installationId'] is! String ||
        (value['token'] as String).length < 16 || (value['installationId'] as String).length < 8) {
      throw const FormatException('Invalid browser registration.');
    }
    return StaffWebPushRegistration(token: value['token'] as String, installationId: value['installationId'] as String);
  }

  @override
  Future<void> bind(String userId, String installationId, int expiry, String mode) async {
    final result = await _bind(userId.toJS, installationId.toJS, expiry.toJS, mode.toJS).toDart;
    if (!result.toDart) throw StateError('Browser account binding failed.');
  }

  @override
  Future<String?> clear(String? userId, {required bool logout}) async {
    final result = (await _clear(userId?.toJS, logout.toJS).toDart).toDart;
    return result.isEmpty ? null : result;
  }

  @override
  Future<void> unsubscribe(String userId) async {
    await _unsubscribe(userId.toJS).toDart;
  }

  @override
  void dispose(String userId) {
    try { _dispose(userId.toJS); } catch (_) {}
  }
}
