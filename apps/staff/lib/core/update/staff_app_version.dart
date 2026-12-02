import 'package:flutter/services.dart';

class StaffAppVersion {
  const StaffAppVersion({required this.versionName, required this.versionCode});

  final String versionName;
  final int versionCode;

  static const _channel = MethodChannel('pharmaflow.staff/update');

  static Future<StaffAppVersion> read() async {
    final payload = await _channel.invokeMapMethod<String, dynamic>(
      'getAppVersion',
    );
    final name = payload?['versionName'];
    final code = payload?['versionCode'];
    if (name is! String || name.trim().isEmpty || code is! int || code <= 0) {
      throw const FormatException('Invalid installed Android app version.');
    }
    return StaffAppVersion(versionName: name.trim(), versionCode: code);
  }
}
