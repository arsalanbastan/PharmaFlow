typedef StaffWebPushEvent = void Function(String kind, Map<String, dynamic> data);

class StaffWebPushRegistration {
  const StaffWebPushRegistration({required this.token, required this.installationId});
  final String token;
  final String installationId;
}

abstract interface class StaffWebPushBridge {
  Future<String> initialize(String userId, int expiry, StaffWebPushEvent onEvent);
  Future<StaffWebPushRegistration> prepare(String userId, String mode, bool interactive);
  Future<void> bind(String userId, String installationId, int expiry, String mode);
  Future<String?> clear(String? userId, {required bool logout});
  Future<void> unsubscribe(String userId);
  void dispose(String userId);
}
