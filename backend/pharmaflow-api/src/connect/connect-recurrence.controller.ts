import { Body, Controller, Get, Header, Param, ParseUUIDPipe, Post, Query, UseGuards } from '@nestjs/common';
import { AuthGuard } from '../auth/auth.guard';
import { RolesGuard } from '../auth/roles.guard';
import { Roles } from '../auth/roles.decorator';
import { CurrentUser } from '../auth/current-user.decorator';
import type { AuthPrincipal } from '../auth/auth.types';
import { ConnectRecurrenceService } from './connect-recurrence.service';
import { CreateConnectRecurrenceDto } from './connect-task.dto';
@Controller('api/v1/connect/recurrences')
@UseGuards(AuthGuard,RolesGuard)
@Roles('MANAGER')
export class ConnectRecurrenceController {
 constructor(private readonly service:ConnectRecurrenceService){}
 @Header('Cache-Control','no-store') @Get()
 list(@CurrentUser() actor:AuthPrincipal,@Query('before',new ParseUUIDPipe({optional:true})) before?:string){return this.service.list(actor,before);}
 @Header('Cache-Control','no-store') @Post()
 create(@CurrentUser() actor:AuthPrincipal,@Body() dto:CreateConnectRecurrenceDto){return this.service.create(actor,dto);}
 @Header('Cache-Control','no-store') @Post(':id/stop')
 stop(@CurrentUser() actor:AuthPrincipal,@Param('id',ParseUUIDPipe) id:string){return this.service.stop(actor,id);}
}
