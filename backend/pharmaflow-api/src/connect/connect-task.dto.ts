import { ArrayMaxSize, ArrayMinSize, ArrayUnique, IsArray, IsBoolean, IsIn, IsISO8601, IsOptional, IsString, IsUUID, Length, MaxLength } from 'class-validator';

export class CreateConnectTaskDto {
  @IsUUID('4') id!: string;
  @IsString() @Length(1,160) title!: string;
  @IsString() @MaxLength(10000) description!: string;
  @IsISO8601({strict:true,strictSeparator:true}) dueAt!: string;
  @IsIn(['NORMAL','IMPORTANT','URGENT']) priority!: string;
  @IsIn(['ANY','ALL']) completionMode!: string;
  @IsBoolean() requiresApproval!: boolean;
  @IsOptional() @IsIn([15,60,1440]) reminderMinutes?: number;
  @IsArray() @ArrayMinSize(1) @ArrayMaxSize(200) @ArrayUnique() @IsUUID('4',{each:true}) userIds!: string[];
}
export class CompleteConnectTaskDto {
  @IsOptional() @IsString() @MaxLength(2000) note?: string;
}
