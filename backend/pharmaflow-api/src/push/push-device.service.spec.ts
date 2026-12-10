import { ForbiddenException } from '@nestjs/common';

import { PushDeviceService } from './push-device.service';

describe('PushDeviceService', () => {
  const manager = {
    userId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    username: 'manager',
    displayName: 'Manager',
    role: 'MANAGER' as const,
    permissions: {
      managerAppAccess: true,
      canCreateOrders: true,
      canCreateCheques: true,
      canCreateCashPayments: true,
      canViewFinancialReports: true,
    },
  };

  const staff = {
    ...manager,
    role: 'STAFF' as const,
    permissions: {
      managerAppAccess: false,
      canCreateOrders: true,
      canCreateCheques: false,
      canCreateCashPayments: false,
      canViewFinancialReports: false,
    },
  };

  const existingDevice = {
    id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
    userId: manager.userId,
    fcmToken: 'old-token-1234567890',
    installationId: 'install-12345678',
    platform: 'android',
    appPackage: 'com.example.pharmaflow.dev',
    isEnabled: true,
    createdAt: new Date('2026-08-18T10:00:00.000Z'),
    updatedAt: new Date('2026-08-18T10:00:00.000Z'),
    lastSeenAt: new Date('2026-08-18T10:00:00.000Z'),
    revokedAt: null,
    notificationAggregationVersion: 0,
  };

  const tx = {
    pushDevice: {
      findFirst: jest.fn(),
      deleteMany: jest.fn(),
      update: jest.fn(),
      create: jest.fn(),
    },
    pushDelivery: {
      updateMany: jest.fn(),
    },
  };

  const prisma = {
    pushDevice: {
      findFirst: jest.fn(),
      updateMany: jest.fn(),
    },
    pushDelivery: {
      findFirst: jest.fn(),
      updateMany: jest.fn(),
    },
    $transaction: jest.fn(
      async (callback: (transaction: typeof tx) => Promise<unknown>) =>
        callback(tx),
    ),
  };

  let service: PushDeviceService;

  beforeEach(() => {
    jest.clearAllMocks();
    service = new PushDeviceService(prisma as never);
  });

  it('registers a MANAGER installation and never returns the FCM token', async () => {
    tx.pushDevice.findFirst.mockResolvedValue(existingDevice);
    tx.pushDevice.deleteMany.mockResolvedValue({ count: 0 });
    tx.pushDevice.update.mockResolvedValue({
      ...existingDevice,
      fcmToken: 'new-token-1234567890',
      lastSeenAt: new Date('2026-08-18T11:00:00.000Z'),
    });

    const result = await service.register(manager, {
      token: ' new-token-1234567890 ',
      installationId: existingDevice.installationId,
      platform: 'android',
      appPackage: existingDevice.appPackage,
      notificationAggregationVersion: 1,
    });

    expect(tx.pushDevice.update).toHaveBeenCalledWith(
      expect.objectContaining({
        where: {
          id: existingDevice.id,
        },
        data: expect.objectContaining({
          fcmToken: 'new-token-1234567890',
          isEnabled: true,
          revokedAt: null,
          notificationAggregationVersion: 1,
        }),
      }),
    );

    expect(result).not.toHaveProperty('fcmToken');
    expect(result.id).toBe(existingDevice.id);
  });

  it('rejects STAFF registration before touching the database', async () => {
    await expect(
      service.register(staff, {
        token: 'new-token-1234567890',
        installationId: 'install-12345678',
        platform: 'android',
        appPackage: 'com.example.pharmaflow.dev',
      }),
    ).rejects.toBeInstanceOf(ForbiddenException);

    expect(prisma.$transaction).not.toHaveBeenCalled();
  });

  it.each(['com.example.pharmaflow.staff','com.example.pharmaflow.staff.dev'])('allows STAFF to register and revoke own %s device', async (appPackage) => {
    tx.pushDevice.findFirst.mockResolvedValue(null);
    tx.pushDevice.deleteMany.mockResolvedValue({count:0});
    tx.pushDevice.create.mockResolvedValue({...existingDevice,appPackage});
    await expect(service.register(staff,{token:'new-token-1234567890',installationId:'install-12345678',platform:'android',appPackage})).resolves.toMatchObject({appPackage});
    prisma.pushDevice.updateMany.mockResolvedValue({count:1});
    await expect(service.unregister(staff,{installationId:'install-12345678',appPackage})).resolves.toEqual({ok:true});
    expect(prisma.pushDevice.updateMany).toHaveBeenCalledWith(expect.objectContaining({where:expect.objectContaining({userId:staff.userId,appPackage})}));
  });
  it('registers a web device for Staff without enabling financial notifications', async () => {
    const appPackage = 'com.example.pharmaflow.staff.web';
    tx.pushDevice.findFirst.mockResolvedValue(null);
    tx.pushDevice.deleteMany.mockResolvedValue({count: 0});
    tx.pushDevice.create.mockResolvedValue({...existingDevice, appPackage, platform: 'web'});
    await expect(service.register(staff, {token:'new-token-1234567890', installationId:'install-12345678', platform:'web', appPackage})).resolves.toMatchObject({platform:'web', appPackage});
    expect(tx.pushDevice.deleteMany).toHaveBeenCalledWith({where:{appPackage,OR:[{fcmToken:'new-token-1234567890'},{installationId:'install-12345678'}]}});
    expect(tx.pushDevice.create).toHaveBeenCalledWith({data:expect.objectContaining({orderNotificationMode:'OFF',chequeNotificationMode:'OFF',cashPaymentNotificationMode:'OFF',notificationAggregationVersion:0})});
  });

  it('rejects a web platform with an Android package and the reverse', async () => {
    const common = {token:'new-token-1234567890',installationId:'install-12345678'};
    await expect(service.register(staff,{...common,platform:'web',appPackage:'com.example.pharmaflow.staff'})).rejects.toBeInstanceOf(ForbiddenException);
    await expect(service.register(staff,{...common,platform:'android',appPackage:'com.example.pharmaflow.staff.web'})).rejects.toBeInstanceOf(ForbiddenException);
    expect(prisma.$transaction).not.toHaveBeenCalled();
  });

  it('allows Staff preferences only for their own web device and keeps financial modes disabled', async () => {
    const appPackage = 'com.example.pharmaflow.staff.web';
    const installationId = 'install-12345678';
    const ownDevice = {...existingDevice, appPackage, platform:'web'};
    prisma.pushDevice.findFirst.mockResolvedValue(ownDevice);
    const update = jest.fn().mockResolvedValue({...ownDevice, notificationsEnabled:true, orderNotificationMode:'OFF', chequeNotificationMode:'OFF', cashPaymentNotificationMode:'OFF', chatNotificationMode:'SILENT'});
    (prisma.pushDevice as any).update = update;
    await expect(service.getPreferences(staff,{appPackage,installationId})).resolves.toBeDefined();
    expect(prisma.pushDevice.findFirst).toHaveBeenCalledWith({where:expect.objectContaining({userId:staff.userId,appPackage,installationId,isEnabled:true,revokedAt:null})});
    await service.updatePreferences(staff,{
      appPackage,installationId,notificationsEnabled:true,
      orderNotificationMode:'AUDIBLE',chequeNotificationMode:'AUDIBLE',cashPaymentNotificationMode:'AUDIBLE',
      chatNotificationMode:'SILENT',
    });
    expect(update).toHaveBeenCalledWith({where:{id:ownDevice.id},data:expect.objectContaining({
      orderNotificationMode:'OFF',chequeNotificationMode:'OFF',cashPaymentNotificationMode:'OFF',chatNotificationMode:'SILENT',
    })});
    await expect(service.getPreferences(staff,{appPackage:'com.example.pharmaflow',installationId})).rejects.toBeInstanceOf(ForbiddenException);
  });

  it('rejects STAFF revocation of a Manager package', async () => {
    await expect(service.unregister(staff,{installationId:'install-12345678',appPackage:'com.example.pharmaflow.dev'})).rejects.toBeInstanceOf(ForbiddenException);
    expect(prisma.pushDevice.updateMany).not.toHaveBeenCalled();
  });

  it('acknowledges only sent notifications up to the tapped delivery', async () => {
    const deliveryId =
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd';

    prisma.pushDelivery.findFirst.mockResolvedValue({
      id: deliveryId,
      deviceId: existingDevice.id,
      deliverySequence: 7n,
      outbox: {
        eventType: 'ORDER_CREATED',
      },
    });

    tx.pushDelivery.updateMany.mockResolvedValue({ count: 1 });

    await expect(
      service.acknowledgeNotification(manager, {
        deliveryId,
      }),
    ).resolves.toEqual({ ok: true });

    expect(tx.pushDelivery.updateMany).toHaveBeenNthCalledWith(1, {
      where: {
        id: deliveryId,
        acknowledgedAt: null,
      },
      data: {
        acknowledgedAt: expect.any(Date),
      },
    });

    expect(tx.pushDelivery.updateMany).toHaveBeenNthCalledWith(2, {
      where: {
        deviceId: existingDevice.id,
        status: 'SENT',
        acknowledgedAt: null,
        deliverySequence: {
          lte: 7n,
        },
        outbox: {
          eventType: 'ORDER_CREATED',
        },
      },
      data: {
        acknowledgedAt: expect.any(Date),
      },
    });
  });

  it('acknowledges all sent notifications for the current installation', async () => {
    prisma.pushDevice.findFirst.mockResolvedValue(existingDevice);
    prisma.pushDelivery.updateMany.mockResolvedValue({ count: 3 });

    await expect(
      service.acknowledgeAllNotifications(manager, {
        installationId: existingDevice.installationId,
        appPackage: existingDevice.appPackage,
      }),
    ).resolves.toEqual({
      ok: true,
      acknowledgedCount: 3,
    });

    expect(prisma.pushDelivery.updateMany).toHaveBeenCalledWith({
      where: {
        deviceId: existingDevice.id,
        status: 'SENT',
        acknowledgedAt: null,
      },
      data: {
        acknowledgedAt: expect.any(Date),
      },
    });
  });

  it('revokes only the current MANAGER installation on unregister', async () => {
    prisma.pushDevice.updateMany.mockResolvedValue({ count: 1 });

    await expect(
      service.unregister(manager, {
        installationId: 'install-12345678',
        appPackage: 'com.example.pharmaflow.dev',
      }),
    ).resolves.toEqual({ ok: true });

    expect(prisma.pushDevice.updateMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: {
          userId: manager.userId,
          installationId: 'install-12345678',
          appPackage: 'com.example.pharmaflow.dev',
          isEnabled: true,
        },
        data: expect.objectContaining({
          isEnabled: false,
          revokedAt: expect.any(Date),
          lastSeenAt: expect.any(Date),
        }),
      }),
    );
  });
});
