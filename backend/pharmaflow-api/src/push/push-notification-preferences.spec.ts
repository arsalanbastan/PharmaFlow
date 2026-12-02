import { notificationModeForEvent } from './push-worker.service';

describe('push notification preferences', () => {
  const base = {
    notificationsEnabled: true,
    orderNotificationMode: 'AUDIBLE',
    chequeNotificationMode: 'SILENT',
    cashPaymentNotificationMode: 'OFF',
  };

  it('honors the master notification switch', () => {
    expect(
      notificationModeForEvent(
        {
          ...base,
          notificationsEnabled: false,
        },
        'ORDER_CREATED',
      ),
    ).toBe('OFF');
  });

  it('returns the configured per-event mode', () => {
    expect(notificationModeForEvent(base, 'ORDER_CREATED')).toBe('AUDIBLE');
    expect(notificationModeForEvent(base, 'CHEQUE_CREATED')).toBe('SILENT');
    expect(notificationModeForEvent(base, 'CASH_PAYMENT_CREATED')).toBe('OFF');
  });

  it('honors distinct Connect modes and master switch', () => {
    const device = {...base, chatNotificationMode:'OFF', taskCreatedNotificationMode:'SILENT', taskReminderNotificationMode:'OFF', taskOverdueNotificationMode:'AUDIBLE', taskCompletionNotificationMode:'SILENT'};
    expect(notificationModeForEvent(device,'CONNECT_MESSAGE')).toBe('OFF');
    expect(notificationModeForEvent(device,'CONNECT_TASK_CREATED')).toBe('SILENT');
    expect(notificationModeForEvent(device,'CONNECT_TASK_REMINDER')).toBe('OFF');
    expect(notificationModeForEvent(device,'CONNECT_TASK_OVERDUE')).toBe('AUDIBLE');
    expect(notificationModeForEvent(device,'CONNECT_TASK_COMPLETED')).toBe('SILENT');
    expect(notificationModeForEvent(device,'CONNECT_TASK_APPROVED')).toBe('SILENT');
    expect(notificationModeForEvent({...device,notificationsEnabled:false},'CONNECT_TASK_CREATED')).toBe('OFF');
  });
  it('drops unsupported or invalid modes', () => {
    expect(notificationModeForEvent(base, 'UNKNOWN')).toBe('OFF');
    expect(
      notificationModeForEvent(
        {
          ...base,
          orderNotificationMode: 'INVALID',
        },
        'ORDER_CREATED',
      ),
    ).toBe('OFF');
  });
});
