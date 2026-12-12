import { WriterDeviceService } from './writer-device.integration';
import { PrismaService } from '../../database/prisma/prisma.service';
import { NotFoundException, UnauthorizedException, ForbiddenException, BadRequestException, ConflictException } from '@nestjs/common';

describe('Writer device sandbox API',()=>{
 const keys=['WRITER_QUEUE_SANDBOX_ENABLED','WRITER_SANDBOX_DEVICE_TOKEN','WRITER_SANDBOX_DEVICE_ID','NODE_ENV'];
 const old=Object.fromEntries(keys.map(k=>[k,process.env[k]]));
 const auth='Bearer '+'a'.repeat(64), id='885379ce-3464-4e17-850c-d175c32a52cc', lease='e7ef2c86-624e-4725-b00b-442a7ce57e99';
 beforeEach(()=>{process.env.WRITER_QUEUE_SANDBOX_ENABLED='true';process.env.WRITER_SANDBOX_DEVICE_TOKEN='a'.repeat(64);process.env.WRITER_SANDBOX_DEVICE_ID='sandbox-test';process.env.NODE_ENV='test';});
 afterEach(()=>{for(const k of keys){if(old[k]===undefined)delete process.env[k];else process.env[k]=old[k];}});
 function setup(name='pharmaflow_writer_queue_test'){const query=jest.fn().mockResolvedValueOnce([{name}]);return {query,service:new WriterDeviceService({$queryRaw:query} as unknown as PrismaService)};}
 it('disabled without feature flag',async()=>{delete process.env.WRITER_QUEUE_SANDBOX_ENABLED;const {service,query}=setup();await expect(service.claim(auth)).rejects.toBeInstanceOf(NotFoundException);expect(query).not.toHaveBeenCalled();});
 it('blocked in production',async()=>{process.env.NODE_ENV='production';const {service,query}=setup();await expect(service.claim(auth)).rejects.toBeInstanceOf(NotFoundException);expect(query).not.toHaveBeenCalled();});
 it('wrong token rejected',async()=>{const {service,query}=setup();await expect(service.claim('Bearer wrong')).rejects.toBeInstanceOf(UnauthorizedException);expect(query).not.toHaveBeenCalled();});
 it('wrong database blocked',async()=>{const {service,query}=setup('pharmaflow');await expect(service.claim(auth)).rejects.toBeInstanceOf(ForbiddenException);expect(query).toHaveBeenCalledTimes(1);});
 it('claim binds device from server configuration',async()=>{const {service,query}=setup();query.mockResolvedValueOnce([{id,lease,payload:{requestId:id},attempts:1}]);await expect(service.claim(auth)).resolves.toMatchObject({job:{id}});expect(query.mock.calls[1][1]).toBe('sandbox-test');});
 it('empty queue',async()=>{const {service,query}=setup();query.mockResolvedValueOnce([]);await expect(service.claim(auth)).resolves.toEqual({job:null});});
 it('rejects arbitrary completion fields',async()=>{const {service,query}=setup();await expect(service.complete(auth,{id,lease,result:'APPLIED',device:'other'})).rejects.toBeInstanceOf(BadRequestException);expect(query).not.toHaveBeenCalled();});
 it('valid completion',async()=>{const {service,query}=setup();query.mockResolvedValueOnce([{state:'APPLIED'}]);await expect(service.complete(auth,{id,lease,result:'ALREADY_APPLIED'})).resolves.toEqual({state:'APPLIED'});expect(query.mock.calls[1].slice(1)).toEqual([id,'sandbox-test',lease,'ALREADY_APPLIED']);});
 it('invalid lease is conflict',async()=>{const {service,query}=setup();query.mockRejectedValueOnce(new Error('INVALID_LEASE'));await expect(service.complete(auth,{id,lease,result:'APPLIED'})).rejects.toBeInstanceOf(ConflictException);});
});