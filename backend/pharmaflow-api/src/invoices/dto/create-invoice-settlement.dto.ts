import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  IsArray,
  IsDateString,
  IsIn,
  IsNumber,
  IsOptional,
  IsString,
  IsUUID,
  MaxLength,
  Matches,
  Min,
  ValidateNested,
} from 'class-validator';

class InvoiceSettlementChequeDto {
  @Type(() => Number)
  @IsNumber({ maxDecimalPlaces: 4 })
  @Min(0.0001)
  amount: number;

  @IsUUID()
  bankAccountId: string;

  @IsString()
  @MaxLength(100)
  chequeNumber: string;

  @IsOptional()
  @IsString()
  @Matches(/^[0-9]{16}$/)
  sayadId?: string;

  @IsDateString()
  chequeDate: string;

  @IsOptional()
  @IsDateString()
  dueDate?: string;

  @IsOptional()
  @IsString()
  @MaxLength(1000)
  description?: string;
}

class InvoiceSettlementCashDto {
  @Type(() => Number)
  @IsNumber({ maxDecimalPlaces: 4 })
  @Min(0.0001)
  amount: number;

  @IsUUID()
  bankAccountId: string;

  @IsDateString()
  paymentDate: string;

  @IsIn(['BANK_DEPOSIT', 'POS_PAYMENT'])
  paymentMethod: string;

  @IsOptional()
  @IsString()
  @MaxLength(100)
  trackingNumber?: string;

  @IsOptional()
  @IsString()
  @MaxLength(1000)
  description?: string;
}

class ManualInvoiceAllocationDto {
  @IsUUID('4')
  invoiceId: string;

  @Type(() => Number)
  @IsNumber({ maxDecimalPlaces: 4 })
  @Min(0)
  amount: number;
}

class ExistingPaymentAllocationDto {
  @IsUUID('4')
  paymentId: string;

  @IsIn(['CHEQUE', 'CASH'])
  kind: 'CHEQUE' | 'CASH';

  @Type(() => Number)
  @IsNumber({ maxDecimalPlaces: 4 })
  @Min(0.0001)
  amount: number;
}

export class CreateInvoiceSettlementDto {
  @IsOptional()
  @IsArray()
  @ArrayMaxSize(200)
  @ValidateNested({ each: true })
  @Type(() => ExistingPaymentAllocationDto)
  existingPayments?: ExistingPaymentAllocationDto[];

  @IsOptional()
  @IsUUID('4')
  requestId?: string;

  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(200)
  @IsUUID('4', { each: true })
  invoiceIds: string[];

  @IsOptional()
  @IsIn(['OLDEST_DUE_FIRST', 'PROPORTIONAL', 'MANUAL'])
  allocationOrder?: 'OLDEST_DUE_FIRST' | 'PROPORTIONAL' | 'MANUAL';

  @IsOptional()
  @IsArray()
  @ArrayMaxSize(200)
  @ValidateNested({ each: true })
  @Type(() => ManualInvoiceAllocationDto)
  manualAllocations?: ManualInvoiceAllocationDto[];

  @IsOptional()
  @ValidateNested()
  @Type(() => InvoiceSettlementChequeDto)
  cheque?: InvoiceSettlementChequeDto;

  @IsOptional()
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(100)
  @ValidateNested({ each: true })
  @Type(() => InvoiceSettlementChequeDto)
  cheques?: InvoiceSettlementChequeDto[];

  @IsOptional()
  @ValidateNested()
  @Type(() => InvoiceSettlementCashDto)
  cash?: InvoiceSettlementCashDto;

  @IsOptional()
  @Type(() => Number)
  @IsNumber({ maxDecimalPlaces: 4 })
  @Min(0)
  discountAmount?: number;

  @IsOptional()
  @IsString()
  @MaxLength(1000)
  discountDescription?: string;

  @IsOptional()
  @IsString()
  @MaxLength(1000)
  notes?: string;
}
