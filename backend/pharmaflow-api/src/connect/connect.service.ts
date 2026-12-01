import { BadRequestException, ConflictException, ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { createHash } from 'node:crypto';
import { setTimeout as delay } from 'node:timers/promises';
import { Prisma } from '@prisma/client';
import { PrismaService } from '../database/prisma/prisma.service';
import type { AuthPrincipal } from '../auth/auth.types';
import { GroupDto, MessageDto } from './connect.dto';

const publicUser = { id: true, displayName: true, role: true } as const;
const defaults = [
  ['GENERAL', 'گفتگوی عمومی داروخانه'],
  ['PRICE_INCREASES', 'افزایش قیمت‌ها'],
  ['NEAR_EXPIRY', 'تاریخ نزدیک‌ها'],
] as const;

@Injectable()
export class ConnectService {
  constructor(private readonly db: PrismaService) {}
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
  directory(actor: AuthPrincipal) {
    return this.db.appUser.findMany({
      where: { isActive: true, id: { not: actor.userId }, role: { in: ['MANAGER', 'STAFF'] } },
      select: publicUser, orderBy: [{ displayName: 'asc' }, { id: 'asc' }], take: 500,
    });
  }
  list(actor: AuthPrincipal) {
    return this.db.connectConversation.findMany({
      where: { archivedAt: null, members: { some: { userId: actor.userId } } },
      select: { id: true, kind: true, title: true, systemKey: true, createdAt: true,
        members: { select: { user: { select: publicUser }, canSend: true } },
        messages: { orderBy: [{ createdAt: 'desc' }, { id: 'desc' }], take: 1,
          select: { id: true, body: true, createdAt: true, senderId: true } } },
      orderBy: [{ createdAt: 'desc' }, { id: 'desc' }], take: 500,
    });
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
      return tx.connectMessage.findMany({ where: { conversationId: id },
        ...(cursor ? { cursor: { id: cursor.id }, skip: 1 } : {}),
        orderBy: [{ createdAt: 'desc' }, { id: 'desc' }], take: 50,
        select: { id: true, body: true, createdAt: true, sender: { select: publicUser } } });
    });
  }
  // Bounded long polling. Return only an invalidation token, never chat content.
  // Every subsequent message fetch goes through the normal membership guard.
  async waitForChange(actor: AuthPrincipal, previous?: string, signal?: AbortSignal) {
    const until = Date.now() + 12000;
    for (;;) {
      const active = await this.db.appUser.findFirst({ where: { id: actor.userId, isActive: true, role: actor.role }, select: { id: true } });
      if (!active) throw new ForbiddenException();
      const conversations = await this.list(actor);
      const token = createHash('sha256').update(JSON.stringify(conversations.map(c => [
        c.id, c.title, c.members.map(m => [m.user.id, m.canSend, m.user.displayName]).sort((a,b) => String(a[0]).localeCompare(String(b[0]))),
        c.messages[0]?.id ?? null,
      ]))).digest('hex');
      if (token !== previous || Date.now() >= until || signal?.aborted) return { token };
      await delay(1000, undefined, { signal }).catch(e => { if (!signal?.aborted) throw e; });
    }
  }
  send(actor: AuthPrincipal, id: string, dto: MessageDto) {
    const body = dto.body.trim();
    if (!body) throw new BadRequestException('Empty message');
    return this.tx(async tx => {
      const member = await this.membership(tx, actor, id);
      if (!member.canSend) throw new ForbiddenException('Sending disabled');
      const existing = await tx.connectMessage.findUnique({ where: { id: dto.id } });
      if (existing) {
        if (existing.senderId !== actor.userId || existing.conversationId !== id || existing.body !== body) throw new ConflictException('Message identifier conflict');
        return existing;
      }
      return tx.connectMessage.create({ data: { id: dto.id, conversationId: id, senderId: actor.userId, body } });
    });
  }
}
