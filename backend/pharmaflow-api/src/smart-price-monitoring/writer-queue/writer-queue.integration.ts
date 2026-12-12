import { WriterDeviceController, WriterDeviceService } from './writer-device.integration';
import { Controller, Get, Module, Injectable, NotFoundException, ForbiddenException, UseGuards, Header } from '@nestjs/common';
import { AuthModule } from '../../auth/auth.module';
import { AuthGuard } from '../../auth/auth.guard';
import { RolesGuard } from '../../auth/roles.guard';
import { Roles } from '../../auth/roles.decorator';
import { PrismaService } from '../../database/prisma/prisma.service';
import { PrismaModule } from '../../database/prisma/prisma.module';

// Read-only integration checkpoint. No public mutation routes.
@Injectable()
export class WriterQueueStatusService {
  constructor(private readonly prisma: PrismaService) {}
  async status() {
    if (process.env.WRITER_QUEUE_SANDBOX_ENABLED !== 'true') throw new NotFoundException();
    const db = await this.prisma.$queryRaw<{name:string}[]>`SELECT current_database() AS name`;
    if (db.length !== 1 || db[0].name !== 'pharmaflow_writer_queue_test') throw new ForbiddenException('UNSAFE_DATABASE_TARGET');
    const counts = await this.prisma.$queryRaw<{state:string; count:number}[]>`SELECT state, count(*)::int AS count FROM writer_queue_v1.job GROUP BY state ORDER BY state`;
    return { mode:'SANDBOX_ONLY', writesEnabled:false, counts };
  }
}
@Controller('api/v1/writer-queue')
@UseGuards(AuthGuard, RolesGuard)
@Roles('MANAGER')
export class WriterQueueStatusController {
  constructor(private readonly service: WriterQueueStatusService) {}
  @Get('status')
  @Header('Cache-Control','no-store')
  status() { return this.service.status(); }
}
@Module({imports:[AuthModule, PrismaModule],controllers:[WriterQueueStatusController, WriterDeviceController],providers:[WriterQueueStatusService, WriterDeviceService]})
export class WriterQueueIntegrationModule {}