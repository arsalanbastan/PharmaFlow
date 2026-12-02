import { Controller, Get, Header, Query, ParseUUIDPipe, UseGuards } from '@nestjs/common';
import { AuthGuard } from '../auth/auth.guard';
import { RolesGuard } from '../auth/roles.guard';
import { Roles } from '../auth/roles.decorator';
import { CurrentUser } from '../auth/current-user.decorator';
import type { AuthPrincipal } from '../auth/auth.types';
import { ConnectTaskReportService } from './connect-task-report.service';
@Controller('api/v1/connect/task-report')
@UseGuards(AuthGuard,RolesGuard)
@Roles('MANAGER')
export class ConnectTaskReportController {
 constructor(private readonly service:ConnectTaskReportService){}
 @Header('Cache-Control','no-store') @Get()
 report(@CurrentUser() actor:AuthPrincipal,@Query('from') from:string,@Query('to') to:string,@Query('userId',new ParseUUIDPipe({optional:true})) userId?:string){
   return this.service.report(actor,from,to,userId);
 }
}
