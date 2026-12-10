import { WriterQueueStatusService } from './writer-queue.integration';
import { PrismaService } from '../../database/prisma/prisma.service';
import { NotFoundException, ForbiddenException } from '@nestjs/common';

describe('Writer queue Nest integration', () => {
  const previous = process.env.WRITER_QUEUE_SANDBOX_ENABLED;
  afterEach(() => { if(previous === undefined) delete process.env.WRITER_QUEUE_SANDBOX_ENABLED; else process.env.WRITER_QUEUE_SANDBOX_ENABLED=previous; });
  function setup(name:string) {
    const query = jest.fn().mockResolvedValueOnce([{name}]).mockResolvedValueOnce([{state:'APPLIED',count:1}]);
    return {query, service:new WriterQueueStatusService({$queryRaw:query} as unknown as PrismaService)};
  }
  it('disabled by default without SQL', async()=>{delete process.env.WRITER_QUEUE_SANDBOX_ENABLED;const {query,service}=setup('pharmaflow_writer_queue_test');await expect(service.status()).rejects.toBeInstanceOf(NotFoundException);expect(query).not.toHaveBeenCalled();});
  it('rejects non-test database before queue query',async()=>{process.env.WRITER_QUEUE_SANDBOX_ENABLED='true';const {query,service}=setup('pharmaflow');await expect(service.status()).rejects.toBeInstanceOf(ForbiddenException);expect(query).toHaveBeenCalledTimes(1);});
  it('returns read-only counts for dedicated test database',async()=>{process.env.WRITER_QUEUE_SANDBOX_ENABLED='true';const {query,service}=setup('pharmaflow_writer_queue_test');await expect(service.status()).resolves.toEqual({mode:'SANDBOX_ONLY',writesEnabled:false,counts:[{state:'APPLIED',count:1}]});expect(query).toHaveBeenCalledTimes(2);});
});