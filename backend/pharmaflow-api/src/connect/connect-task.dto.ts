import { ArrayMaxSize, ArrayMinSize, ArrayUnique, IsArray, IsBoolean, IsIn, IsISO8601, IsInt, Min, Max, ValidateNested, IsOptional, IsString, IsUUID, Length, MaxLength } from 'class-validator';

import { Type } from 'class-transformer';

export class TaskFieldsDto {
  @IsString() @Length(1,160) title!: string;
  @IsString() @MaxLength(10000) description!: string;
  @IsISO8601({strict:true,strictSeparator:true}) dueAt!: string;
  @IsIn(['NORMAL','IMPORTANT','URGENT']) priority!: string;
  @IsIn(['ANY','ALL']) completionMode!: string;
  @IsBoolean() requiresApproval!: boolean;
  @IsOptional() @IsBoolean() requiresEvidence?: boolean;
  @IsOptional() @IsIn([15,60,1440]) reminderMinutes?: number;
  @IsArray() @ArrayMinSize(1) @ArrayMaxSize(200) @ArrayUnique() @IsUUID('4',{each:true}) userIds!: string[];
}
export class CreateConnectTaskDto extends TaskFieldsDto {
  @IsUUID('4') id!: string;
}
export class EditConnectTaskDto extends TaskFieldsDto {
  @IsInt() @Min(0) @Max(2147483646) revision!: number;
}
export class TaskEvidenceDto {
  @IsString() @Length(1,200) fileName!: string;
  @IsString() @Length(4,6990508) data!: string;
}
export class CompleteConnectTaskDto {
  @IsOptional() @IsInt() @Min(0) @Max(2147483646) revision?: number;
  @IsOptional() @ValidateNested() @Type(()=>TaskEvidenceDto) evidence?: TaskEvidenceDto;
  @IsOptional() @IsString() @MaxLength(2000) note?: string;
}

export class CreateConnectRecurrenceDto extends CreateConnectTaskDto {
  @IsIn(['DAILY','WEEKLY','MONTHLY']) frequency!: string;
  @IsArray() @ArrayMaxSize(7) @ArrayUnique() @IsInt({each:true}) @Min(0,{each:true}) @Max(6,{each:true}) weekdays!: number[];
  @IsOptional() @IsInt() @Min(1) @Max(31) monthDay?: number;
  @IsOptional() @IsISO8601({strict:true,strictSeparator:true}) endAt?: string;
  @IsOptional() @IsInt() @Min(1) @Max(10000) maxOccurrences?: number;
}
