import { IsBoolean, IsIn, IsOptional } from 'class-validator';

import { ReadPushDevicePreferencesDto } from './read-push-device-preferences.dto';

const NOTIFICATION_MODES = ['AUDIBLE', 'SILENT', 'OFF'] as const;

export class UpdatePushDevicePreferencesDto extends ReadPushDevicePreferencesDto {
  @IsBoolean()
  notificationsEnabled!: boolean;

  @IsIn(NOTIFICATION_MODES)
  orderNotificationMode!: string;

  @IsIn(NOTIFICATION_MODES)
  chequeNotificationMode!: string;

  @IsIn(NOTIFICATION_MODES)
  cashPaymentNotificationMode!: string;
  @IsOptional()
  @IsIn(NOTIFICATION_MODES)
  chatNotificationMode?: string;

  @IsOptional()
  @IsIn(NOTIFICATION_MODES)
  taskCreatedNotificationMode?: string;

  @IsOptional()
  @IsIn(NOTIFICATION_MODES)
  taskReminderNotificationMode?: string;

  @IsOptional()
  @IsIn(NOTIFICATION_MODES)
  taskOverdueNotificationMode?: string;

  @IsOptional()
  @IsIn(NOTIFICATION_MODES)
  taskCompletionNotificationMode?: string;
}
