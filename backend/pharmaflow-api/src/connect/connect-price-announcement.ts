import { Prisma, PriceIncrease } from '@prisma/client';
import { randomUUID } from 'node:crypto';

// Existing group membership remains authoritative; never auto-add users.
export async function publishPriceAnnouncement(tx:Prisma.TransactionClient,item:PriceIncrease){
  const group=await tx.connectConversation.findUnique({where:{systemKey:'PRICE_INCREASES'},select:{id:true,archivedAt:true}});
  if(!group||group.archivedAt)return;
  const body=[
    item.canceledAt?'⛔ اطلاعیه افزایش قیمت لغو شد':'📢 اطلاعیه افزایش قیمت',
    item.productName,
    ...(item.productItems.length?['اقلام: '+item.productItems.join('، ')]:[]),
    'قیمت جدید: '+item.newPrice.toString()+' تومان',
    'تاریخ اجرا: '+item.effectiveDate,
    'منبع: '+item.source,
    ...(item.canceledAt?['این اطلاعیه قابل اعمال نیست.']:[])
  ].join('\n').slice(0,10000);
  const existing=await tx.connectMessage.findUnique({where:{priceIncreaseId:item.id},select:{id:true,conversationId:true,body:true}});
  if(existing){
    if(existing.body!==body){
      await tx.connectMessage.update({where:{id:existing.id},data:{body,editedAt:new Date()}});
      await tx.connectConversation.update({where:{id:existing.conversationId},data:{revision:{increment:1}}});
    }
    return;
  }
  if(item.canceledAt)return;
  // Do not publish on behalf of someone removed from the group.
  const member=await tx.connectMember.findUnique({where:{conversationId_userId:{conversationId:group.id,userId:item.createdByUserId}},select:{userId:true}});
  if(!member)return;
  const message=await tx.connectMessage.create({data:{id:randomUUID(),conversationId:group.id,senderId:item.createdByUserId,body,priceIncreaseId:item.id},select:{id:true}});
  await tx.pushOutbox.create({data:{eventType:'CONNECT_MESSAGE',aggregateType:'CONNECT_MESSAGE',aggregateId:message.id,targetRole:'CONNECT_MEMBERS',payload:{type:'CONNECT_MESSAGE'}}});
}
