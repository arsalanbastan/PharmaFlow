import { BadRequestException, ConflictException, ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { ConnectStorageService } from './connect-storage.service';
import { createHash } from 'node:crypto';
import { setTimeout as delay } from 'node:timers/promises';
import { Prisma } from '@prisma/client';
import { PrismaService } from '../database/prisma/prisma.service';
import type { AuthPrincipal } from '../auth/auth.types';
import { FileMessageDto, GroupDto, MessageDto, ForwardDto } from './connect.dto';

const publicUser = { id: true, displayName: true, role: true } as const;
const messageFields = { id: true, body: true, createdAt: true, editedAt: true, deletedAt: true, replyToId: true, forwarded: true, priceIncreaseId: true, sender: { select: publicUser }, reactions: { select: { userId: true, emoji: true } } } as const;
const attachmentFields = { fileName: true, fileSize: true, mimeType: true } as const;
const defaults = [
  ['GENERAL', 'گفتگوی عمومی داروخانه'],
  ['PRICE_INCREASES', 'افزایش قیمت‌ها'],
  ['NEAR_EXPIRY', 'تاریخ نزدیک‌ها'],
] as const;

@Injectable()
export class ConnectService {
  constructor(private readonly db: PrismaService, private readonly storage: ConnectStorageService) {}
  private manager(actor: AuthPrincipal) {
    if (actor.role !== 'MANAGER') throw new ForbiddenException();
  }
  private async tx<T>(fn: (tx: Prisma.TransactionClient) => Promise<T>): Promise<T> {
    for (let attempt = 0; ; attempt++) {
      try {
        return await this.db.$transaction(fn, { isolationLevel: Prisma.TransactionIsolationLevel.Serializable });
      } catch (e) {
        if (attempt < 2 && e instanceof Prisma.PrismaClientKnownRequestError && ['P2034', 'P2002'].includes(e.code)) continue;
        throw e;
      }
    }
  }
  private async membership(tx: Prisma.TransactionClient, actor: AuthPrincipal, id: string) {
    const member = await tx.connectMember.findUnique({
      where: { conversationId_userId: { conversationId: id, userId: actor.userId } },
      include: { conversation: true },
    });
    if (!member || member.conversation.archivedAt) throw new NotFoundException('Conversation not found');
    return member;
  }
  async resolveMessageConversation(actor: AuthPrincipal, messageId: string) {
    const message = await this.db.connectMessage.findFirst({
      where: { id: messageId, deletedAt: null, conversation: { archivedAt: null, members: { some: { userId: actor.userId } } } },
      select: { conversation: { select: { id: true, kind: true, title: true, members: { select: { user: { select: publicUser } } } } } },
    });
    if (!message) throw new NotFoundException('Conversation not found');
    return message.conversation;
  }
  async heartbeat(actor: AuthPrincipal) {
    const now = new Date();
    await this.db.appUser.updateMany({where:{id:actor.userId,isActive:true,
      OR:[{connectLastSeenAt:null},{connectLastSeenAt:{lt:new Date(now.getTime()-20000)}}]},
      data:{connectLastSeenAt:now}});
    return {ok:true};
  }
  directory(actor: AuthPrincipal) {
    return this.db.appUser.findMany({
      where: { isActive: true, id: { not: actor.userId }, role: { in: ['MANAGER', 'STAFF'] } },
      select: {...publicUser,connectLastSeenAt:true}, orderBy: [{ displayName: 'asc' }, { id: 'asc' }], take: 500,
    });
  }
  async list(actor: AuthPrincipal) {
    const rows = await this.db.connectConversation.findMany({
      where: { archivedAt: null, members: { some: { userId: actor.userId } } },
      select: { id: true, kind: true, title: true, systemKey: true, createdAt: true,
        members: { select: { user: { select: {...publicUser,connectLastSeenAt:true} }, canSend: true } },
        messages: { orderBy: [{ createdAt: 'desc' }, { id: 'desc' }], take: 1,
          select: { id: true, body: true, createdAt: true, deletedAt: true, editedAt: true, senderId: true, attachment: { select: attachmentFields } } } },
      orderBy: [{ createdAt: 'desc' }, { id: 'desc' }], take: 500,
    });
    const counts = await this.db.connectMessage.groupBy({by:['conversationId'], where:{
      conversationId:{in:rows.map(c=>c.id)}, conversation:{archivedAt:null,members:{some:{userId:actor.userId}}},
      senderId:{not:actor.userId},deletedAt:null,receipts:{none:{userId:actor.userId}}
    },_count:{_all:true}});
    const unread = new Map(counts.map(c=>[c.conversationId,c._count._all]));
    return rows.map(c=>({...c,unreadCount:unread.get(c.id) ?? 0,messages:c.messages.map(m=>m.deletedAt?{...m,attachment:null,body:''}:m)}));
  }
  direct(actor: AuthPrincipal, peer: string) {
    if (peer === actor.userId) throw new BadRequestException('Choose another user');
    return this.tx(async tx => {
      const target = await tx.appUser.findFirst({ where: { id: peer, isActive: true, role: { in: ['MANAGER', 'STAFF'] } }, select: { id: true } });
      if (!target) throw new NotFoundException('User not found');
      const ids = [actor.userId, peer].sort();
      const directKey = ids.join(':');
      const existing = await tx.connectConversation.findUnique({ where: { directKey }, select: { id: true } });
      if (existing) return existing;
      return tx.connectConversation.create({ data: { kind: 'DIRECT', directKey, createdById: actor.userId,
        members: { create: ids.map(userId => ({ userId })) } }, select: { id: true } });
    });
  }
  initializeGroups(actor: AuthPrincipal) {
    this.manager(actor);
    return this.tx(async tx => {
      const users = await tx.appUser.findMany({ where: { isActive: true, role: { in: ['MANAGER', 'STAFF'] } }, select: { id: true } });
      const result: { id: string; systemKey: string | null }[] = [];
      for (const [systemKey, title] of defaults) {
        const existing = await tx.connectConversation.findUnique({ where: { systemKey }, select: { id: true, systemKey: true } });
        if (existing) { result.push(existing); continue; }
        result.push(await tx.connectConversation.create({ data: { kind: 'GROUP', systemKey, title, createdById: actor.userId,
          members: { create: users.map(u => ({ userId: u.id })) } }, select: { id: true, systemKey: true } }));
      }
      return result;
    });
  }
  private async groupMembers(tx: Prisma.TransactionClient, actor: AuthPrincipal, dto: GroupDto) {
    if (!dto.title.trim()) throw new BadRequestException('Group title required');
    const members = new Map(dto.members.map(m => [m.userId, m.canSend]));
    members.set(actor.userId, true);
    const ids = [...members.keys()];
    const count = await tx.appUser.count({ where: { id: { in: ids }, isActive: true, role: { in: ['MANAGER', 'STAFF'] } } });
    if (count !== ids.length) throw new BadRequestException('Invalid or inactive group member');
    return ids.map(userId => ({ userId, canSend: members.get(userId)! }));
  }
  createGroup(actor: AuthPrincipal, dto: GroupDto) {
    this.manager(actor);
    return this.tx(async tx => {
      const members = await this.groupMembers(tx, actor, dto);
      return tx.connectConversation.create({ data: { kind: 'GROUP', title: dto.title.trim(), createdById: actor.userId,
        members: { create: members } }, select: { id: true } });
    });
  }
  updateGroup(actor: AuthPrincipal, id: string, dto: GroupDto) {
    this.manager(actor);
    return this.tx(async tx => {
      const group = await tx.connectConversation.findFirst({ where: { id, kind: 'GROUP', archivedAt: null }, select: { id: true } });
      if (!group) throw new NotFoundException('Group not found');
      const members = await this.groupMembers(tx, actor, dto);
      await tx.connectMember.deleteMany({ where: { conversationId: id, userId: { notIn: members.map(m => m.userId) } } });
      for (const m of members) await tx.connectMember.upsert({
        where: { conversationId_userId: { conversationId: id, userId: m.userId } },
        create: { conversationId: id, ...m }, update: { canSend: m.canSend },
      });
      return tx.connectConversation.update({ where: { id }, data: { title: dto.title.trim() }, select: { id: true } });
    });
  }
  archiveGroup(actor: AuthPrincipal, id: string) {
    this.manager(actor);
    return this.tx(async tx => {
      const group = await tx.connectConversation.findFirst({ where: { id, kind: 'GROUP', systemKey: null }, select: { archivedAt: true } });
      if (!group) throw new NotFoundException('Custom group not found');
      if (!group.archivedAt) await tx.connectConversation.update({ where: { id }, data: { archivedAt: new Date() } });
      return { id };
    });
  }
  messages(actor: AuthPrincipal, id: string, before?: string) {
    return this.tx(async tx => {
      await this.membership(tx, actor, id);
      const cursor = before ? await tx.connectMessage.findFirst({ where: { id: before, conversationId: id }, select: { id: true } }) : null;
      if (before && !cursor) throw new NotFoundException('Message not found');
      const rows = await tx.connectMessage.findMany({ where: { conversationId: id },
        ...(cursor ? { cursor: { id: cursor.id }, skip: 1 } : {}),
        orderBy: [{ createdAt: 'desc' }, { id: 'desc' }], take: 50,
        select: { ...messageFields, attachment: { select: attachmentFields }, receipts:{select:{userId:true}} } });
      const replyIds = [...new Set(rows.flatMap(m => m.replyToId ? [m.replyToId] : []))];
      const replies = replyIds.length ? await tx.connectMessage.findMany({where:{conversationId:id,id:{in:replyIds},deletedAt:null},select:{id:true,body:true,sender:{select:publicUser},attachment:{select:attachmentFields}}}) : [];
      const replyMap = new Map(replies.map(m => [m.id,m]));
      const members = await tx.connectMember.findMany({where:{conversationId:id,user:{isActive:true}},select:{userId:true}});
      return rows.map(({receipts,...m}) => {
        const peers=members.filter(u=>u.userId!==m.sender.id);
        const readers=new Set(receipts.map(r=>r.userId));
        const readCount=peers.filter(u=>readers.has(u.userId)).length;
        return {...(m.deletedAt?{...m,attachment:null,reactions:[],body:''}:m),
          replyTo: !m.deletedAt && m.replyToId ? replyMap.get(m.replyToId) ?? null : null,
          readCount:m.sender.id===actor.userId?readCount:undefined,
          recipientCount:m.sender.id===actor.userId?peers.length:undefined};
      });
    });
  }
  unreadCount(actor:AuthPrincipal) {
    return this.db.connectMessage.count({where:{senderId:{not:actor.userId},deletedAt:null,
      conversation:{archivedAt:null,members:{some:{userId:actor.userId}}},receipts:{none:{userId:actor.userId}}}})
      .then(count=>({count}));
  }
  markRead(actor:AuthPrincipal,id:string,messageIds:string[]) {
    return this.tx(async tx=>{
      await this.membership(tx,actor,id);
      const messages=await tx.connectMessage.findMany({where:{conversationId:id,id:{in:messageIds},senderId:{not:actor.userId},deletedAt:null},select:{id:true}});
      const result=await tx.connectReadReceipt.createMany({data:messages.map(m=>({messageId:m.id,userId:actor.userId})),skipDuplicates:true});
      if(result.count) await tx.connectConversation.update({where:{id},data:{revision:{increment:1}}});
      return {count:result.count};
    });
  }
  // Bounded long polling. Return only an invalidation token, never chat content.
  // Every subsequent message fetch goes through the normal membership guard.
  private async validateReply(tx: Prisma.TransactionClient, conversationId: string, replyToId?: string) {
    if (replyToId && !await tx.connectMessage.findFirst({ where: { id: replyToId, conversationId, deletedAt: null }, select: { id: true } })) throw new NotFoundException('Reply message not found');
  }
  async waitForChange(actor: AuthPrincipal, previous?: string, signal?: AbortSignal) {
    const until = Date.now() + 12000;
    for (;;) {
      const active = await this.db.appUser.findFirst({ where: { id: actor.userId, isActive: true, role: actor.role }, select: { id: true } });
      if (!active) throw new ForbiddenException();
      const conversations = await this.list(actor);
      const revisions = await this.db.connectConversation.findMany({ where: { id: { in: conversations.map(c => c.id) }, members: { some: { userId: actor.userId } } }, select: { id: true, revision: true }, orderBy: { id: 'asc' } });
      const token = createHash('sha256').update(JSON.stringify([revisions, conversations.map(c => [
        c.id, c.title, c.members.map(m => [m.user.id, m.canSend, m.user.displayName]).sort((a,b) => String(a[0]).localeCompare(String(b[0]))),
        c.messages[0]?.id ?? null, c.messages[0]?.editedAt ?? null, c.messages[0]?.deletedAt ?? null,
      ])])).digest('hex');
      if (token !== previous || Date.now() >= until || signal?.aborted) return { token };
      await delay(1000, undefined, { signal }).catch(e => { if (!signal?.aborted) throw e; });
    }
  }
  private async enqueueChatPush(tx: Prisma.TransactionClient, messageId: string) {
    await tx.pushOutbox.create({data:{eventType:'CONNECT_MESSAGE',aggregateType:'CONNECT_MESSAGE',aggregateId:messageId,targetRole:'CONNECT_MEMBERS',payload:{type:'CONNECT_MESSAGE'}}});
  }
  async sendFile(actor: AuthPrincipal, id: string, dto: FileMessageDto) {
    const fileName = dto.fileName.trim().replace(/[\\/\x00-\x1f\x7f]/g, '_');
    if (!fileName || !/^[A-Za-z0-9+/]+={0,2}$/.test(dto.data)) throw new BadRequestException('Invalid file');
    const bytes = Buffer.from(dto.data, 'base64');
    if (!bytes.length || bytes.length > 5242880 || bytes.toString('base64') !== dto.data) throw new BadRequestException('Invalid file size or encoding');
    const body = dto.body.trim();
    const mimeType = dto.mimeType.toLowerCase();
    const hash = createHash('sha256').update(bytes).digest('hex');
    // Content-addressed within a random message identifier; retries cannot overwrite a different file.
    const storageKey = ['connect', id, dto.id, hash].join('/');
    const check = async (tx: Prisma.TransactionClient) => {
      const member = await this.membership(tx, actor, id);
      if (!member.canSend) throw new ForbiddenException('Sending disabled');
      const existing = await tx.connectMessage.findUnique({ where: { id: dto.id }, include: { attachment: true } });
      if (existing && (existing.priceIncreaseId || existing.senderId !== actor.userId || existing.conversationId !== id ||
        existing.body !== body || existing.replyToId !== (dto.replyToId ?? null) || existing.deletedAt || existing.attachment?.storageKey !== storageKey ||
        existing.attachment?.fileName !== fileName || existing.attachment?.mimeType !== mimeType)) {
        throw new ConflictException('Message identifier conflict');
      }
      if (!existing) await this.validateReply(tx, id, dto.replyToId);
      return existing;
    };
    const existing = await this.tx(check);
    if (existing) return { id: existing.id };
    await this.storage.put(storageKey, bytes);
    return this.tx(async tx => {
      const replay = await check(tx);
      if (replay) return { id: replay.id };
      const created = await tx.connectMessage.create({ data: { id: dto.id, conversationId: id, senderId: actor.userId, body, replyToId: dto.replyToId,
        attachment: { create: { fileName, fileSize: bytes.length, mimeType, storageKey } } }, select: { id: true } });
      await this.enqueueChatPush(tx,created.id);
      return created;
    });
  }
  async downloadFile(actor: AuthPrincipal, id: string, messageId: string) {
    const attachment = await this.tx(async tx => {
      await this.membership(tx, actor, id);
      const item = await tx.connectAttachment.findFirst({ where: { messageId, message: { conversationId: id, deletedAt: null } } });
      if (!item) throw new NotFoundException('File not found');
      return item;
    });
    const bytes = await this.storage.get(attachment.storageKey, attachment.fileSize);
    await this.tx(async tx => { await this.membership(tx, actor, id); if (!await tx.connectMessage.findFirst({where:{id:messageId, conversationId:id, deletedAt:null}})) throw new NotFoundException(); });
    return { fileName: attachment.fileName, mimeType: attachment.mimeType, data: bytes.toString('base64') };
  }
  private async target(tx: Prisma.TransactionClient, actor: AuthPrincipal, id: string, messageId: string) {
    await this.membership(tx, actor, id);
    const message = await tx.connectMessage.findFirst({ where: { id: messageId, conversationId: id }, include: { attachment: true } });
    if (!message) throw new NotFoundException();
    return message;
  }
  edit(actor: AuthPrincipal, id: string, messageId: string, body: string) {
    return this.tx(async tx => {
      const m = await this.target(tx, actor, id, messageId);
      if (m.senderId !== actor.userId || m.deletedAt || m.priceIncreaseId) throw new ForbiddenException();
      const member = await this.membership(tx, actor, id);
      if (!member.canSend) throw new ForbiddenException();
      body = body.trim();
      if (!body && !m.attachment) throw new BadRequestException('Empty message');
      await tx.connectMessage.update({ where: { id: messageId }, data: { body, editedAt: new Date() } });
      await tx.connectConversation.update({where:{id},data:{revision:{increment:1}}});
      return {id:messageId};
    });
  }
  removeMessage(actor: AuthPrincipal, id: string, messageId: string) {
    return this.tx(async tx => {
      const m = await this.target(tx, actor, id, messageId);
      if (m.senderId !== actor.userId || m.priceIncreaseId) throw new ForbiddenException();
      if (!m.deletedAt) {
        await tx.connectMessage.update({where:{id:messageId},data:{body:'',deletedAt:new Date(),replyToId:null}});
        await tx.connectReaction.deleteMany({where:{messageId}});
        await tx.connectConversation.update({where:{id},data:{revision:{increment:1}}});
      }
      return {id:messageId};
    });
  }
  react(actor: AuthPrincipal, id: string, messageId: string, emoji: string) {
    return this.tx(async tx => {
      const m = await this.target(tx, actor, id, messageId);
      if (m.deletedAt) throw new NotFoundException();
      if (!(await this.membership(tx, actor, id)).canSend) throw new ForbiddenException();
      const key = {messageId,userId:actor.userId};
      if (!emoji) await tx.connectReaction.deleteMany({where:key});
      else await tx.connectReaction.upsert({where:{messageId_userId:key},create:{...key,emoji},update:{emoji}});
      await tx.connectConversation.update({where:{id},data:{revision:{increment:1}}});
      return {id:messageId};
    });
  }
  async forward(actor: AuthPrincipal, id: string, messageId: string, dto: ForwardDto) {
    const check = async (tx: Prisma.TransactionClient) => {
      const m = await this.target(tx, actor, id, messageId);
      if (m.deletedAt || m.priceIncreaseId) throw new BadRequestException('Only active regular messages can be forwarded');
      if (!(await this.membership(tx, actor, dto.destinationId)).canSend) throw new ForbiddenException();
      const storageKey = m.attachment ? ['connect', dto.destinationId, dto.id, createHash('sha256').update(m.attachment.storageKey).digest('hex')].join('/') : null;
      const existing = await tx.connectMessage.findUnique({where:{id:dto.id},include:{attachment:true}});
      if (existing && (existing.senderId!==actor.userId || existing.conversationId!==dto.destinationId || existing.body!==m.body || !existing.forwarded || existing.deletedAt || (existing.attachment?.storageKey ?? null)!==storageKey)) throw new ConflictException();
      return {m,storageKey,existing};
    };
    const initial = await this.tx(check);
    if (initial.existing) return {id:initial.existing.id};
    if (initial.m.attachment && initial.storageKey) {
      const bytes = await this.storage.get(initial.m.attachment.storageKey,initial.m.attachment.fileSize);
      await this.storage.put(initial.storageKey,bytes);
    }
    return this.tx(async tx => {
      const {m,storageKey,existing} = await check(tx);
      if (existing) return {id:existing.id};
      if (storageKey!==initial.storageKey || m.body!==initial.m.body) throw new ConflictException('Source changed');
      const created=await tx.connectMessage.create({data:{id:dto.id,conversationId:dto.destinationId,senderId:actor.userId,body:m.body,forwarded:true,
        ...(m.attachment && storageKey ? {attachment:{create:{fileName:m.attachment.fileName,fileSize:m.attachment.fileSize,mimeType:m.attachment.mimeType,storageKey}}} : {})},select:{id:true}});
      await this.enqueueChatPush(tx,created.id);
      return created;
    });
  }
  send(actor: AuthPrincipal, id: string, dto: MessageDto) {
    const body = dto.body.trim();
    if (!body) throw new BadRequestException('Empty message');
    return this.tx(async tx => {
      const member = await this.membership(tx, actor, id);
      if (!member.canSend) throw new ForbiddenException('Sending disabled');
      const existing = await tx.connectMessage.findUnique({ where: { id: dto.id } });
      if (existing) {
        if (existing.priceIncreaseId || await tx.connectAttachment.findUnique({ where: { messageId: dto.id } }) || existing.senderId !== actor.userId || existing.conversationId !== id || existing.body !== body || existing.replyToId !== (dto.replyToId ?? null) || existing.deletedAt) throw new ConflictException('Message identifier conflict');
        return existing;
      }
      await this.validateReply(tx, id, dto.replyToId);
      const created=await tx.connectMessage.create({ data: { id: dto.id, conversationId: id, senderId: actor.userId, body, replyToId: dto.replyToId } });
      await this.enqueueChatPush(tx,created.id);
      return created;
    });
  }
}
