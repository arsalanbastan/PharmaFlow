import { ArrayMaxSize, ArrayUnique, IsArray, IsBoolean, IsString, IsUUID, Length, ValidateNested } from 'class-validator';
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
  @IsString() @Length(1, 10000) body!: string;
}
