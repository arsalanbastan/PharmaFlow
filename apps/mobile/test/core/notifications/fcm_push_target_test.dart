import '../../../lib/core/notifications/fcm_order_target.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const id = '22222222-2222-4222-8222-222222222222';

  test('parses ORDER_CREATED target', () {
    final target = FcmPushTarget.fromData(<String, dynamic>{
      'type': 'ORDER_CREATED',
      'orderId': id,
    });

    expect(target?.kind, FcmPushTargetKind.order);
    expect(target?.id, id);
  });

  test('parses CHEQUE_CREATED target', () {
    final target = FcmPushTarget.fromData(<String, dynamic>{
      'type': 'CHEQUE_CREATED',
      'chequeId': id,
    });

    expect(target?.kind, FcmPushTargetKind.cheque);
    expect(target?.id, id);
  });

  test('parses CASH_PAYMENT_CREATED target', () {
    final target = FcmPushTarget.fromData(<String, dynamic>{
      'type': 'CASH_PAYMENT_CREATED',
      'cashPaymentId': id,
    });

    expect(target?.kind, FcmPushTargetKind.cashPayment);
    expect(target?.id, id);
  });

  test('parses Connect message and all task events from data and native taps', () {
    for (final type in [FcmPushTarget.messageType, ...FcmPushTarget.taskTypes]) {
      final message = type == FcmPushTarget.messageType;
      final kind = message ? FcmPushTargetKind.message : FcmPushTargetKind.task;
      final key = message ? 'messageId' : 'taskId';
      expect(FcmPushTarget.fromData({'type':type,key:id})?.kind, kind);
      expect(FcmPushTarget.fromNative({'type':type,'id':id})?.id, id);
      expect(FcmPushTarget.fromData({'type':type,'orderId':id}), isNull);
      expect(FcmPushTarget.fromNative({'type':type,'id':'invalid'}), isNull);
    }
  });

  test('rejects wrong id key and invalid UUID', () {
    expect(
      FcmPushTarget.fromData(<String, dynamic>{
        'type': 'CHEQUE_CREATED',
        'orderId': id,
      }),
      isNull,
    );

    expect(
      FcmPushTarget.fromData(<String, dynamic>{
        'type': 'CASH_PAYMENT_CREATED',
        'cashPaymentId': 'bad-id',
      }),
      isNull,
    );
  });
}
