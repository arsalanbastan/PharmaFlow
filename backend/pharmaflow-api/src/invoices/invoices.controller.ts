import {
  Body,
  Controller,
  Get,
  Param,
  Patch,
  Post,
  Query,
  UseGuards,
} from '@nestjs/common';

import { AuthGuard } from '../auth/auth.guard';
import { Roles } from '../auth/roles.decorator';
import { RolesGuard } from '../auth/roles.guard';
import { UpdateInvoicePaymentStatusDto } from './dto/update-invoice-payment-status.dto';
import { CreateInvoiceSettlementDto } from './dto/create-invoice-settlement.dto';
import { InvoicesService } from './invoices.service';

@Roles('MANAGER')
@UseGuards(AuthGuard, RolesGuard)
@Controller('api/v1/invoices')
export class InvoicesController {
  constructor(private readonly invoices: InvoicesService) {}

  @Get()
  findAll(
    @Query('q') q?: string,
    @Query('companyId') companyId?: string,
    @Query('dateFrom') dateFrom?: string,
    @Query('dateTo') dateTo?: string,
    @Query('page') page?: string,
    @Query('pageSize') pageSize?: string,
  ) {
    return this.invoices.findAll({
      q,
      companyId,
      dateFrom,
      dateTo,
      page,
      pageSize,
    });
  }

  @Get('accounting/unallocated-payments')
  unallocatedPayments() { return this.invoices.unallocatedPayments(); }

  @Get('accounting/unallocated-payments/:kind/:id')
  unallocatedPaymentDetails(@Param('kind') kind:string,@Param('id') id:string) {
    return this.invoices.unallocatedPaymentDetails(kind,id);
  }

  @Get('settlement/prepare')
  prepareSettlement(@Query('invoiceIds') invoiceIds?: string) {
    return this.invoices.prepareSettlement(invoiceIds ?? '');
  }

  @Post('settlement')
  createSettlement(@Body() dto: CreateInvoiceSettlementDto) {
    return this.invoices.createSettlement(dto);
  }

  @Patch(':id/payment-status')
  updatePaymentStatus(
    @Param('id') id: string,
    @Body() dto: UpdateInvoicePaymentStatusDto,
  ) {
    return this.invoices.updatePaymentStatus(id, dto.isPaid);
  }

  @Get('accounting/summary')
  accountingSummary(@Query('companyId') companyId?: string, @Query('year') year?: string) {
    return this.invoices.accountingSummary(companyId ?? '', year ?? '');
  }

  @Get('accounting/closed-cheque-commitments')
  closedChequeCommitments() {
    return this.invoices.closedChequeCommitments();
  }

  @Post('accounting/companies/:companyId/offsets')
  createOffset(@Param('companyId') companyId: string,
    @Body() body: { id: string; invoiceIds: string[]; amount: string; effectiveDate: string; reference: string; description: string }) {
    return this.invoices.createCompanyOffset(companyId, body);
  }

  @Get('accounting/companies/:companyId/receivables')
  listReceivables(@Param('companyId') companyId: string) {
    return this.invoices.listReceivableEntries(companyId);
  }

  @Post('accounting/companies/:companyId/receivables')
  createReceivable(@Param('companyId') companyId: string,
    @Body() body: { id: string; kind: string; amount: string; effectiveDate: string; reference: string; description: string }) {
    return this.invoices.createReceivableEntry(companyId, body);
  }

  @Get('accounting/companies/:companyId/opening-adjustments')
  listOpeningAdjustments(@Param('companyId') companyId: string) {
    return this.invoices.listOpeningAdjustments(companyId);
  }

  @Post('accounting/companies/:companyId/opening-adjustments')
  createOpeningAdjustment(@Param('companyId') companyId: string,
    @Body() body: {id:string;effectiveDate:string;amount:string;reason:string}) {
    return this.invoices.createOpeningAdjustment(companyId,body);
  }

  @Get('accounting/companies')
  accountingCompanies() {
    return this.invoices.accountingCompanies();
  }

  @Patch(':id/cheques/:chequeId/clearing')
  updateChequeClearing(@Param('id') id: string, @Param('chequeId') chequeId: string,
    @Body() body: { status: string; reason: string; expectedStatus: string | null }) {
    return this.invoices.updateChequeClearing(id, chequeId, body?.status, body?.reason, body?.expectedStatus ?? null);
  }

  @Patch(':id/allocations/:allocationId/release')
  releaseAllocation(@Param('id') id: string, @Param('allocationId') allocationId: string,
    @Body() body: {kind: string; expectedAmount: string; expectedUpdatedAt: string; reason: string}) {
    return this.invoices.releasePaymentAllocation(id, allocationId, body);
  }

  @Get(':id/settlement-history')
  settlementHistory(@Param('id') id: string) {
    return this.invoices.settlementHistory(id);
  }

  @Get(':id')
  findOne(@Param('id') id: string) {
    return this.invoices.findOne(id);
  }
}
