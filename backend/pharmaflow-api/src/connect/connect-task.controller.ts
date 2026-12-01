import { Body, Controller, Get, Header, Param, ParseUUIDPipe, Post, Query, UseGuards } from '@nestjs/common';
import { AuthGuard } from '../auth/auth.guard';
import { RolesGuard } from '../auth/roles.guard';
import { Roles } from '../auth/roles.decorator';
import { CurrentUser } from '../auth/current-user.decorator';
import type { AuthPrincipal } from '../auth/auth.types';
import { ConnectTaskService } from './connect-task.service';
import { CompleteConnectTaskDto, CreateConnectTaskDto } from './connect-task.dto';

@Controller('api/v1/connect/tasks')
@UseGuards(AuthGuard,RolesGuard)
@Roles('MANAGER','STAFF')
export class ConnectTaskController {
  constructor(private readonly service:ConnectTaskService) {}
  @Header('Cache-Control','no-store') @Get()
  list(@CurrentUser() actor:AuthPrincipal,@Query('before',new ParseUUIDPipe({optional:true})) before?:string) {return this.service.list(actor,before);}
  @Roles('MANAGER') @Header('Cache-Control','no-store') @Post()
  create(@CurrentUser() actor:AuthPrincipal,@Body() dto:CreateConnectTaskDto) {return this.service.create(actor,dto);}
  @Header('Cache-Control','no-store') @Post(':id/complete')
  complete(@CurrentUser() actor:AuthPrincipal,@Param('id',ParseUUIDPipe) id:string,@Body() dto:CompleteConnectTaskDto) {return this.service.complete(actor,id,dto.note);}
  @Roles('MANAGER') @Header('Cache-Control','no-store') @Post(':id/approve')
  approve(@CurrentUser() actor:AuthPrincipal,@Param('id',ParseUUIDPipe) id:string) {return this.service.approve(actor,id);}
  @Roles('MANAGER') @Header('Cache-Control','no-store') @Post(':id/cancel')
  cancel(@CurrentUser() actor:AuthPrincipal,@Param('id',ParseUUIDPipe) id:string) {return this.service.cancel(actor,id);}
}
