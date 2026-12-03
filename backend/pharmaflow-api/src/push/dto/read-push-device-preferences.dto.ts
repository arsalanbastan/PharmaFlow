import { IsIn, IsString, MaxLength, MinLength } from 'class-validator';

export class ReadPushDevicePreferencesDto {
  @IsString()
  @MinLength(8)
  @MaxLength(200)
  installationId!: string;

  @IsIn(['com.example.pharmaflow', 'com.example.pharmaflow.dev', 'com.example.pharmaflow.staff.web'])
  appPackage!: string;
}
