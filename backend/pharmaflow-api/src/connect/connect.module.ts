import { ConnectTaskReportController } from './connect-task-report.controller';
import { ConnectTaskReportService } from './connect-task-report.service';
import { ConnectRecurrenceController } from './connect-recurrence.controller';
import { ConnectRecurrenceService } from './connect-recurrence.service';
import { ConnectTaskController } from './connect-task.controller';
import { ConnectTaskService } from './connect-task.service';
import { ConnectStorageService } from './connect-storage.service';
import { Module } from '@nestjs/common';
import { AuthModule } from '../auth/auth.module';
import { ConnectController } from './connect.controller';
import { ConnectService } from './connect.service';

@Module({ imports: [AuthModule], controllers: [ConnectController, ConnectTaskController, ConnectRecurrenceController, ConnectTaskReportController], providers: [ConnectService, ConnectStorageService, ConnectTaskService, ConnectRecurrenceService, ConnectTaskReportService] })
export class ConnectModule {}
