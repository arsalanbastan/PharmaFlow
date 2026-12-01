import { Body, Controller, Delete, Get, Param, ParseUUIDPipe, Post, Put, Query, UseGuards } from '@nestjs/common';
import { AuthGuard } from '../auth/auth.guard';
import { RolesGuard } from '../auth/roles.guard';
import { Roles } from '../auth/roles.decorator';
import { CurrentUser } from '../auth/current-user.decorator';
import type { AuthPrincipal } from '../auth/auth.types';
import { ConnectService } from './connect.service';
import { DirectDto, GroupDto, MessageDto } from './connect.dto';

@Controller('api/v1/connect')
@UseGuards(AuthGuard, RolesGuard)
@Roles('MANAGER', 'STAFF')
export class ConnectController {
  constructor(private readonly service: ConnectService) {}
  @Get('users') directory(@CurrentUser() actor: AuthPrincipal) { return this.service.directory(actor); }
  @Get('conversations') list(@CurrentUser() actor: AuthPrincipal) { return this.service.list(actor); }
  @Post('direct') direct(@CurrentUser() actor: AuthPrincipal, @Body() dto: DirectDto) { return this.service.direct(actor, dto.userId); }
  @Roles('MANAGER') @Post('groups/initialize') initialize(@CurrentUser() actor: AuthPrincipal) { return this.service.initializeGroups(actor); }
  @Roles('MANAGER') @Post('groups') create(@CurrentUser() actor: AuthPrincipal, @Body() dto: GroupDto) { return this.service.createGroup(actor, dto); }
  @Roles('MANAGER') @Put('groups/:id') update(@CurrentUser() actor: AuthPrincipal, @Param('id', ParseUUIDPipe) id: string, @Body() dto: GroupDto) { return this.service.updateGroup(actor, id, dto); }
  @Roles('MANAGER') @Delete('groups/:id') archive(@CurrentUser() actor: AuthPrincipal, @Param('id', ParseUUIDPipe) id: string) { return this.service.archiveGroup(actor, id); }
  @Get('conversations/:id/messages') messages(@CurrentUser() actor: AuthPrincipal, @Param('id', ParseUUIDPipe) id: string, @Query('before', new ParseUUIDPipe({ optional: true })) before?: string) { return this.service.messages(actor, id, before); }
  @Post('conversations/:id/messages') send(@CurrentUser() actor: AuthPrincipal, @Param('id', ParseUUIDPipe) id: string, @Body() dto: MessageDto) { return this.service.send(actor, id, dto); }
}
