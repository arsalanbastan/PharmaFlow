import { IsIn, IsString, MaxLength, MinLength } from 'class-validator';

export class UnregisterPushDeviceDto {
  @IsString()
  @MinLength(8)
  @MaxLength(200)
  installationId!: string;

  @IsIn(['com.example.pharmaflow', 'com.example.pharmaflow.dev', 'com.example.pharmaflow.staff', 'com.example.pharmaflow.staff.dev', 'com.example.pharmaflow.staff.web'])
  appPackage!: string;
}
