import { IsOptional, IsIn, MaxLength, Matches, ArrayMaxSize, ArrayUnique, IsArray, IsBoolean, IsString, IsUUID, Length, ValidateNested } from 'class-validator';
import { Type } from 'class-transformer';

export class DirectDto {
  @IsUUID() userId!: string;
}
export class MemberDto {
  @IsUUID() userId!: string;
  @IsBoolean() canSend!: boolean;
}
export class GroupDto {
  @IsString() @Length(1, 120) title!: string;
  @IsArray() @ArrayMaxSize(200) @ArrayUnique((m: MemberDto) => m?.userId)
  @ValidateNested({ each: true }) @Type(() => MemberDto)
  members!: MemberDto[];
}
export class MessageDto {
  @IsUUID('4') id!: string;
  @IsOptional() @IsUUID() replyToId?: string;
  @IsString() @Length(1, 10000) body!: string;
}

export class FileMessageDto {
  @IsUUID('4') id!: string;
  @IsOptional() @IsUUID() replyToId?: string;
  @IsString() @MaxLength(10000) body!: string;
  @IsString() @Length(1, 200) fileName!: string;
  @IsString() @Length(1, 100) @Matches(/^[a-z0-9.+-]+\/[a-z0-9.+-]+$/i) mimeType!: string;
  @IsString() @Length(4, 6990508) data!: string;
}

export class EditMessageDto {
  @IsString() @MaxLength(10000) body!: string;
}
export class ReactionDto {
  @IsIn(['👍','❤️','😂','😮','🙏','✅','']) emoji!: string;
}
export class ForwardDto {
  @IsUUID('4') id!: string;
  @IsUUID() destinationId!: string;
}

export class ReadMessagesDto {
  @IsArray() @ArrayMaxSize(50) @ArrayUnique() @IsUUID('4', {each:true}) messageIds!: string[];
}
