import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow_staff/core/update/staff_app_version.dart';
import 'package:pharmaflow_staff/core/update/staff_android_update_manifest.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pharmaflow.staff/update');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('uses installed Android build, not a hardcoded release', () async {
    const manifest = StaffAndroidUpdateManifest(
      enabled: true, platform: 'android', latestVersionCode: 12,
      minimumSupportedVersionCode: 1,
    );
    for (final build in [10, 11, 12, 13]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getAppVersion');
        return {'versionName': '1.0.7', 'versionCode': build};
      });
      final installed = await StaffAppVersion.read();
      expect(installed.versionCode, build);
      expect(manifest.updateAvailableFor(installed.versionCode), build < 12);
      expect(manifest.isMandatoryFor(installed.versionCode), isFalse);
    }
  });

  test('invalid native build fails rather than falling back to an old code', () async {
    messenger.setMockMethodCallHandler(channel, (_) async =>
        {'versionName': '1.0.7', 'versionCode': 0});
    await expectLater(StaffAppVersion.read(), throwsFormatException);
  });

  test('disabled manifest never offers an update', () {
    const manifest = StaffAndroidUpdateManifest(
      enabled: false,
      platform: 'android',
    );

    expect(manifest.updateAvailableFor(1), isFalse);
  });

  test('higher versionCode offers update', () {
    const manifest = StaffAndroidUpdateManifest(
      enabled: true,
      platform: 'android',
      latestVersionName: '0.0.2',
      latestVersionCode: 2,
      minimumSupportedVersionCode: 1,
      mandatory: false,
      apkUrl: 'https://example.com/app.apk',
      sha256:
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      fileSize: 100,
    );

    expect(manifest.updateAvailableFor(1), isTrue);

    expect(manifest.isMandatoryFor(1), isFalse);
  });

  test('minimum supported version makes update mandatory', () {
    const manifest = StaffAndroidUpdateManifest(
      enabled: true,
      platform: 'android',
      latestVersionName: '0.0.3',
      latestVersionCode: 3,
      minimumSupportedVersionCode: 2,
      mandatory: false,
      apkUrl: 'https://example.com/app.apk',
      sha256:
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      fileSize: 100,
    );

    expect(manifest.isMandatoryFor(1), isTrue);
  });
}
