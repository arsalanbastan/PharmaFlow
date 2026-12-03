import {
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  Max,
  MaxLength,
  Min,
  MinLength,
} from 'class-validator';

export class RegisterPushDeviceDto {
  @IsString()
  @MinLength(16)
  @MaxLength(4096)
  token!: string;

  @IsString()
  @MinLength(8)
  @MaxLength(200)
  installationId!: string;

  @IsIn(['android', 'web'])
  platform!: string;

  @IsIn(['com.example.pharmaflow', 'com.example.pharmaflow.dev', 'com.example.pharmaflow.staff', 'com.example.pharmaflow.staff.dev', 'com.example.pharmaflow.staff.web'])
  appPackage!: string;

  @IsOptional()
  @IsInt()
  @Min(0)
  @Max(1)
  notificationAggregationVersion?: number;
}