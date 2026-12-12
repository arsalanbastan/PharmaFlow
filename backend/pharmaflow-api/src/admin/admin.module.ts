import { SmartPricePreviewController } from './smart-price-preview.controller';
import { Module } from '@nestjs/common';

import { AuditModule } from '../audit/audit.module';
import { PrismaModule } from '../database/prisma/prisma.module';
import { AdminController } from './admin.controller';
import { AdminService } from './admin.service';

@Module({
  imports: [PrismaModule, AuditModule],
  controllers: [AdminController, SmartPricePreviewController],
  providers: [AdminService],
})
export class AdminModule {}
