import { BadRequestException, Body, Controller, Header, Res, Delete, Get, Param, ParseUUIDPipe, Post, Put, Query, UseGuards } from '@nestjs/common';
import type { Response } from 'express';
import { AuthGuard } from '../auth/auth.guard';
import { RolesGuard } from '../auth/roles.guard';
import { Roles } from '../auth/roles.decorator';
import { CurrentUser } from '../auth/current-user.decorator';
import type { AuthPrincipal } from '../auth/auth.types';
import { ConnectService } from './connect.service';
import { DirectDto, FileMessageDto, GroupDto, MessageDto, EditMessageDto, ReactionDto, ForwardDto, ReadMessagesDto } from './connect.dto';

@Controller('api/v1/connect')
@UseGuards(AuthGuard, RolesGuard)
@Roles('MANAGER', 'STAFF')
export class ConnectController {
  constructor(private readonly service: ConnectService) {}
  @Header('Cache-Control', 'no-store') @Get('messages/:messageId/conversation')
  resolveMessage(@CurrentUser() actor: AuthPrincipal, @Param('messageId', ParseUUIDPipe) messageId: string) { return this.service.resolveMessageConversation(actor, messageId); }
  @Header('Cache-Control', 'no-store') @Get('users') directory(@CurrentUser() actor: AuthPrincipal) { return this.service.directory(actor); }
  @Header('Cache-Control', 'no-store') @Get('conversations') list(@CurrentUser() actor: AuthPrincipal) { return this.service.list(actor); }
  @Header('Cache-Control', 'no-store') @Post('heartbeat')
  heartbeat(@CurrentUser() actor: AuthPrincipal) { return this.service.heartbeat(actor); }
  @Header('Cache-Control', 'no-store') @Get('unread-count')
  unread(@CurrentUser() actor:AuthPrincipal) { return this.service.unreadCount(actor); }
  @Header('Cache-Control', 'no-store') @Post('conversations/:id/read')
  read(@CurrentUser() actor:AuthPrincipal,@Param('id',ParseUUIDPipe) id:string,@Body() dto:ReadMessagesDto) { return this.service.markRead(actor,id,dto.messageIds); }
  @Header('Cache-Control', 'no-store') @Get('changes')
  async changes(@CurrentUser() actor: AuthPrincipal, @Query('since') since: string | undefined, @Res({ passthrough: true }) response: Response) {
    if (since !== undefined && (typeof since !== 'string' || !/^[a-f0-9]{64}$/.test(since))) throw new BadRequestException('Invalid change token');
    const abort = new AbortController();
    const closed = () => abort.abort();
    response.once('close', closed);
    try { return await this.service.waitForChange(actor, since, abort.signal); }
    finally { response.off('close', closed); }
  }
  @Header('Cache-Control', 'no-store') @Post('direct') direct(@CurrentUser() actor: AuthPrincipal, @Body() dto: DirectDto) { return this.service.direct(actor, dto.userId); }
  @Roles('MANAGER') @Header('Cache-Control', 'no-store') @Post('groups/initialize') initialize(@CurrentUser() actor: AuthPrincipal) { return this.service.initializeGroups(actor); }
  @Roles('MANAGER') @Header('Cache-Control', 'no-store') @Post('groups') create(@CurrentUser() actor: AuthPrincipal, @Body() dto: GroupDto) { return this.service.createGroup(actor, dto); }
  @Roles('MANAGER') @Header('Cache-Control', 'no-store') @Put('groups/:id') update(@CurrentUser() actor: AuthPrincipal, @Param('id', ParseUUIDPipe) id: string, @Body() dto: GroupDto) { return this.service.updateGroup(actor, id, dto); }
  @Roles('MANAGER') @Header('Cache-Control', 'no-store') @Delete('groups/:id') archive(@CurrentUser() actor: AuthPrincipal, @Param('id', ParseUUIDPipe) id: string) { return this.service.archiveGroup(actor, id); }
  @Header('Cache-Control', 'no-store') @Get('conversations/:id/messages') messages(@CurrentUser() actor: AuthPrincipal, @Param('id', ParseUUIDPipe) id: string, @Query('before', new ParseUUIDPipe({ optional: true })) before?: string) { return this.service.messages(actor, id, before); }
  @Header('Cache-Control', 'no-store') @Post('conversations/:id/files')
  sendFile(@CurrentUser() actor: AuthPrincipal, @Param('id', ParseUUIDPipe) id: string, @Body() dto: FileMessageDto) { return this.service.sendFile(actor, id, dto); }
  @Header('Cache-Control', 'no-store') @Get('conversations/:id/files/:messageId')
  downloadFile(@CurrentUser() actor: AuthPrincipal, @Param('id', ParseUUIDPipe) id: string, @Param('messageId', ParseUUIDPipe) messageId: string) { return this.service.downloadFile(actor, id, messageId); }
  @Header('Cache-Control', 'no-store') @Put('conversations/:id/messages/:messageId')
  edit(@CurrentUser() actor: AuthPrincipal, @Param('id', ParseUUIDPipe) id: string, @Param('messageId', ParseUUIDPipe) messageId: string, @Body() dto: EditMessageDto) { return this.service.edit(actor,id,messageId,dto.body); }
  @Header('Cache-Control', 'no-store') @Delete('conversations/:id/messages/:messageId')
  remove(@CurrentUser() actor: AuthPrincipal, @Param('id', ParseUUIDPipe) id: string, @Param('messageId', ParseUUIDPipe) messageId: string) { return this.service.removeMessage(actor,id,messageId); }
  @Header('Cache-Control', 'no-store') @Put('conversations/:id/messages/:messageId/reaction')
  react(@CurrentUser() actor: AuthPrincipal, @Param('id', ParseUUIDPipe) id: string, @Param('messageId', ParseUUIDPipe) messageId: string, @Body() dto: ReactionDto) { return this.service.react(actor,id,messageId,dto.emoji); }
  @Header('Cache-Control', 'no-store') @Post('conversations/:id/messages/:messageId/forward')
  forward(@CurrentUser() actor: AuthPrincipal, @Param('id', ParseUUIDPipe) id: string, @Param('messageId', ParseUUIDPipe) messageId: string, @Body() dto: ForwardDto) { return this.service.forward(actor,id,messageId,dto); }
  @Header('Cache-Control', 'no-store') @Post('conversations/:id/messages') send(@CurrentUser() actor: AuthPrincipal, @Param('id', ParseUUIDPipe) id: string, @Body() dto: MessageDto) { return this.service.send(actor, id, dto); }
}
