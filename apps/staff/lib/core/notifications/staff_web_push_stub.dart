import 'staff_web_push_types.dart';

StaffWebPushBridge createStaffWebPushBridge() => _UnsupportedBridge();

class _UnsupportedBridge implements StaffWebPushBridge {
  @override
  Future<String> initialize(String userId, int expiry, StaffWebPushEvent onEvent) async => 'UNSUPPORTED';
  @override
  Future<StaffWebPushRegistration> prepare(String userId, String mode, bool interactive) async =>
      throw UnsupportedError('Browser notifications are available only on WebStaff.');
  @override
  Future<void> bind(String userId, String installationId, int expiry, String mode) async {}
  @override
  Future<String?> clear(String? userId, {required bool logout}) async => null;
  @override
  Future<void> unsubscribe(String userId) async {}
  @override
  void dispose(String userId) {}
}
