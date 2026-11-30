import {
  ArgumentsHost,
  Catch,
  ConflictException,
  ExceptionFilter,
} from '@nestjs/common';
import { Prisma } from '@prisma/client';
import type { Request } from 'express';

const CHEQUE_PATCH_ROUTE_REGEX = /^\/api\/v1\/cheques\/[^/]+$/;

@Catch(Prisma.PrismaClientKnownRequestError)
export class PrismaExceptionFilter
  implements ExceptionFilter
{
  catch(
    exception: Prisma.PrismaClientKnownRequestError,
    host: ArgumentsHost,
  ) {
    const ctx = host.switchToHttp();
    const response = ctx.getResponse();
    const request = ctx.getRequest<Request>();

    if (
      request.method === 'PATCH' &&
      CHEQUE_PATCH_ROUTE_REGEX.test(request.originalUrl)
    ) {
      console.error(
        JSON.stringify({
          responseStatus: exception.code === 'P2002' ? 409 : 500,
          exception: exception.name,
          file: 'src/common/filters/prisma-exception.filter.ts',
          method: 'catch',
          prismaErrorCode: exception.code,
        }),
      );
    }

    if (['P2004','P2010'].includes(exception.code) &&
        /Allocated (cheque|cash payment) (cannot be deleted|financial fields are protected)/i.test(exception.message + ' ' + JSON.stringify(exception.meta ?? {}))) {
      response.status(409).json({
        statusCode: 409,
        code: 'ACCOUNTING_PAYMENT_PROTECTED',
        message: 'این پرداخت به فاکتور تخصیص یافته است؛ تغییر مشخصات مالی یا حذف مستقیم مجاز نیست.',
      });
      return;
    }

    if (exception.code === 'P2002') {
      throw new ConflictException(
        'اطلاعات تکراری است',
      );
    }

    response.status(500).json({
      statusCode: 500,
      message: 'Database error',
    });
  }
}