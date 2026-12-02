import { Body, Controller, Get, Header, Param, ParseUUIDPipe, Post, Put, Query, UseGuards } from '@nestjs/common';
import { AuthGuard } from '../auth/auth.guard';
import { RolesGuard } from '../auth/roles.guard';
import { Roles } from '../auth/roles.decorator';
import { CurrentUser } from '../auth/current-user.decorator';
import type { AuthPrincipal } from '../auth/auth.types';
import { ConnectTaskService } from './connect-task.service';
import { CompleteConnectTaskDto, CreateConnectTaskDto, EditConnectTaskDto } from './connect-task.dto';

@Controller('api/v1/connect/tasks')
@UseGuards(AuthGuard,RolesGuard)
@Roles('MANAGER','STAFF')
export class ConnectTaskController {
  constructor(private readonly service:ConnectTaskService) {}
  @Header('Cache-Control','no-store') @Get()
  list(@CurrentUser() actor:AuthPrincipal,@Query('before',new ParseUUIDPipe({optional:true})) before?:string) {return this.service.list(actor,before);}
  @Header('Cache-Control','no-store') @Get(':id')
  detail(@CurrentUser() actor:AuthPrincipal,@Param('id',ParseUUIDPipe) id:string) {return this.service.detail(actor,id);}
  @Roles('MANAGER') @Header('Cache-Control','no-store') @Post()
  create(@CurrentUser() actor:AuthPrincipal,@Body() dto:CreateConnectTaskDto) {return this.service.create(actor,dto);}
  @Roles('MANAGER') @Header('Cache-Control','no-store') @Put(':id')
  edit(@CurrentUser() actor:AuthPrincipal,@Param('id',ParseUUIDPipe) id:string,@Body() dto:EditConnectTaskDto) {return this.service.edit(actor,id,dto);}
  @Header('Cache-Control','no-store') @Get(':id/evidence/:userId')
  evidence(@CurrentUser() actor:AuthPrincipal,@Param('id',ParseUUIDPipe) id:string,@Param('userId',ParseUUIDPipe) userId:string) {return this.service.downloadEvidence(actor,id,userId);}
  @Header('Cache-Control','no-store') @Post(':id/complete')
  complete(@CurrentUser() actor:AuthPrincipal,@Param('id',ParseUUIDPipe) id:string,@Body() dto:CompleteConnectTaskDto) {return this.service.complete(actor,id,dto.note,dto.revision,dto.evidence);}
  @Roles('MANAGER') @Header('Cache-Control','no-store') @Post(':id/approve')
  approve(@CurrentUser() actor:AuthPrincipal,@Param('id',ParseUUIDPipe) id:string) {return this.service.approve(actor,id);}
  @Roles('MANAGER') @Header('Cache-Control','no-store') @Post(':id/cancel')
  cancel(@CurrentUser() actor:AuthPrincipal,@Param('id',ParseUUIDPipe) id:string) {return this.service.cancel(actor,id);}
}
