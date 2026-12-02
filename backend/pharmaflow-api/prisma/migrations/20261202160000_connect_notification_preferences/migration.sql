ALTER TABLE "push_devices"
ADD COLUMN "chatNotificationMode" TEXT NOT NULL DEFAULT 'AUDIBLE',
ADD COLUMN "taskCreatedNotificationMode" TEXT NOT NULL DEFAULT 'AUDIBLE',
ADD COLUMN "taskReminderNotificationMode" TEXT NOT NULL DEFAULT 'AUDIBLE',
ADD COLUMN "taskOverdueNotificationMode" TEXT NOT NULL DEFAULT 'AUDIBLE',
ADD COLUMN "taskCompletionNotificationMode" TEXT NOT NULL DEFAULT 'AUDIBLE';
