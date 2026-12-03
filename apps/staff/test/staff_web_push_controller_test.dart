import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:pharmaflow_staff/core/notifications/staff_web_push_bridge.dart';
import 'package:pharmaflow_staff/core/notifications/staff_web_push_controller.dart';

class FakeBridge implements StaffWebPushBridge {
  final List<String> events;
  FakeBridge(this.events);
  String initialMode = 'OFF';
  bool failPrepare = false;

  @override
  Future<String> initialize(String userId, int expiry, StaffWebPushEvent onEvent) async {
    events.add('initialize');
    return initialMode;
  }
  @override
  Future<StaffWebPushRegistration> prepare(String userId, String mode, bool interactive) async {
    events.add('prepare:$mode:$interactive');
    if (failPrepare) throw StateError('permission denied');
    return const StaffWebPushRegistration(token:'a-valid-push-registration-token', installationId:'installation-123456');
  }
  @override
  Future<void> bind(String userId, String installationId, int expiry, String mode) async {
    events.add('bind:$mode');
  }
  @override
  Future<String?> clear(String? userId, {required bool logout}) async {
    events.add('clear:$logout');
    return 'installation-123456';
  }
  @override
  Future<void> unsubscribe(String userId) async { events.add('unsubscribe'); }
  @override
  void dispose(String userId) { events.add('dispose'); }
}

void main() {
  const owner = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const register = '/push/devices/register';
  const preferences = '/push/devices/preferences';
  const unregister = '/push/devices/unregister';

  test('explicit opt-in registers the web package and saves only chat/task preferences before binding', () async {
    final events = <String>[];
    final bridge = FakeBridge(events);
    final requests = <Map<String,dynamic>>[];
    final controller = StaffWebPushController(
      userId:owner, sessionExpiry:() async => DateTime.now().millisecondsSinceEpoch+60000,
      bridge:bridge, onEvent:(_, _) {},
      request:(method,path,{body,query}) async {
        events.add(path);
        requests.add(Map<String,dynamic>.from(body as Map));
        return {'ok':true};
      },
    );
    addTearDown(controller.dispose);
    await controller.start();
    expect(events,['initialize']);
    await controller.setMode('SILENT');
    expect(events,['initialize','prepare:SILENT:true',register,preferences,'bind:SILENT']);
    expect(requests[0]['platform'],'web');
    expect(requests[0]['appPackage'],StaffWebPushController.appPackage);
    expect(requests[1]['chatNotificationMode'],'SILENT');
    expect(requests[1]['taskCreatedNotificationMode'],'SILENT');
    expect(requests[1]['chequeNotificationMode'],'OFF');
    expect(requests[1]['cashPaymentNotificationMode'],'OFF');
    expect(requests[1]['orderNotificationMode'],'OFF');
    expect(controller.mode,'SILENT');

    await controller.setMode('OFF');
    expect(events.sublist(events.length-3),['clear:false',unregister,'unsubscribe']);
    expect(controller.mode,'OFF');
  });

  test('restoring an already enabled browser does not request interactive permission', () async {
    final events = <String>[];
    final bridge = FakeBridge(events)..initialMode = 'AUDIBLE';
    final controller = StaffWebPushController(
      userId:owner,sessionExpiry:() async => DateTime.now().millisecondsSinceEpoch+60000,
      bridge:bridge,onEvent:(_, _) {},
      request:(method,path,{body,query}) async { events.add(path); return null; },
    );
    addTearDown(controller.dispose);
    await controller.start();
    expect(events,['initialize','prepare:AUDIBLE:false',register,preferences,'bind:AUDIBLE']);
    expect(controller.mode,'AUDIBLE');
  });

  test('expired session does not allow browser registration', () async {
    final events = <String>[];
    final controller = StaffWebPushController(
      userId:owner,sessionExpiry:() async => DateTime.now().millisecondsSinceEpoch-1,
      bridge:FakeBridge(events),onEvent:(_, _) {},
      request:(method,path,{body,query}) async { events.add(path); return null; },
    );
    addTearDown(controller.dispose);
    await controller.start();
    await controller.setMode('AUDIBLE');
    expect(events,['clear:true']);
    expect(controller.supported,isFalse);
  });

  test('failed permission does not leave an active binding', () async {
    final events = <String>[];
    final controller = StaffWebPushController(
      userId:owner,sessionExpiry:() async => DateTime.now().millisecondsSinceEpoch+60000,
      bridge:FakeBridge(events)..failPrepare=true,onEvent:(_, _) {},
      request:(method,path,{body,query}) async { events.add(path); return null; },
    );
    addTearDown(controller.dispose);
    await controller.start();
    await controller.setMode('AUDIBLE');
    expect(events,['initialize','prepare:AUDIBLE:true','clear:false',unregister,'unsubscribe']);
    expect(controller.mode,'OFF');
    expect(controller.error,isNotNull);
  });

  test('logout clears locally before waiting for in-flight registration and prevents late binding', () async {
    final events = <String>[];
    final begun = Completer<void>();
    final gate = Completer<void>();
    final controller = StaffWebPushController(
      userId:owner,sessionExpiry:() async => DateTime.now().millisecondsSinceEpoch+60000,
      bridge:FakeBridge(events),onEvent:(_, _) {},
      request:(method,path,{body,query}) async {
        events.add(path);
        if (path == register) { begun.complete(); await gate.future; }
        return null;
      },
    );
    addTearDown(controller.dispose);
    await controller.start();
    final enabling = controller.setMode('AUDIBLE');
    await begun.future;
    final stopping = controller.stop();
    expect(events,['initialize','prepare:AUDIBLE:true',register,'clear:true']);
    gate.complete();
    await enabling;
    await stopping;
    expect(events,['initialize','prepare:AUDIBLE:true',register,'clear:true',unregister,'unsubscribe']);
    expect(controller.mode,'OFF');
  });
}
