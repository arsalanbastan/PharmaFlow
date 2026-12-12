import { Body, Controller, Headers, Injectable, Post, NotFoundException, UnauthorizedException, ForbiddenException, BadRequestException, ConflictException, Header } from '@nestjs/common';
import { randomUUID, timingSafeEqual } from 'node:crypto';
import { PrismaService } from '../../database/prisma/prisma.service';

// Sandbox only. No enqueue route and no arbitrary SQL or payload accepted.
@Injectable()
export class WriterDeviceService {
  constructor(private readonly prisma: PrismaService) {}
  private authorize(auth: string | undefined): string {
    if (process.env.WRITER_QUEUE_SANDBOX_ENABLED !== 'true' || process.env.NODE_ENV === 'production') throw new NotFoundException();
    const token = process.env.WRITER_SANDBOX_DEVICE_TOKEN ?? '';
    const device = process.env.WRITER_SANDBOX_DEVICE_ID ?? '';
    if (!/^[a-f0-9]{64}$/.test(token) || !/^sandbox-[a-z0-9-]{1,80}$/.test(device)) throw new NotFoundException();
    const expected = Buffer.from('Bearer '+token), actual = Buffer.from(auth ?? '');
    if (actual.length !== expected.length || !timingSafeEqual(actual, expected)) throw new UnauthorizedException();
    return device;
  }
  private async guard() {
    const rows = await this.prisma.$queryRaw<{name:string}[]>`SELECT current_database() AS name`;
    if (rows.length !== 1 || rows[0].name !== 'pharmaflow_writer_queue_test') throw new ForbiddenException('UNSAFE_DATABASE_TARGET');
  }
  async claim(auth: string | undefined) {
    const device = this.authorize(auth); await this.guard();
    const lease = randomUUID();
    const rows = await this.prisma.$queryRaw<{id:string;lease:string;payload:unknown;attempts:number}[]>`SELECT id::text, lease::text, payload, attempts FROM writer_queue_v1.claim(${device},${lease}::uuid)`;
    return {job:rows[0] ?? null};
  }
  async complete(auth: string | undefined, body: unknown) {
    const device = this.authorize(auth);
    if (!body || typeof body !== 'object' || Array.isArray(body)) throw new BadRequestException();
    const b = body as Record<string,unknown>;
    const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
    if (Object.keys(b).sort().join(',') !== 'id,lease,result' || typeof b.id !== 'string' || !uuid.test(b.id) || typeof b.lease !== 'string' || !uuid.test(b.lease) || typeof b.result !== 'string' || !['APPLIED','ALREADY_APPLIED','BLOCKED','UNKNOWN'].includes(b.result)) throw new BadRequestException();
    await this.guard();
    try {
      const rows = await this.prisma.$queryRaw<{state:string}[]>`SELECT writer_queue_v1.complete(${b.id}::uuid,${device},${b.lease}::uuid,${b.result}) AS state`;
      return {state:rows[0].state};
    } catch(e) {
      if (e instanceof Error && e.message.includes('INVALID_LEASE')) throw new ConflictException('INVALID_LEASE');
      throw e;
    }
  }
}
@Controller('api/v1/writer-queue/device')
export class WriterDeviceController {
  constructor(private readonly service: WriterDeviceService) {}
  @Post('claim')
  @Header('Cache-Control','no-store')
  claim(@Headers('authorization') auth: string | undefined) { return this.service.claim(auth); }
  @Post('complete')
  @Header('Cache-Control','no-store')
  complete(@Headers('authorization') auth: string | undefined,@Body() body: unknown) { return this.service.complete(auth,body); }
}