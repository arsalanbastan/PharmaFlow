import { Controller, Get, Header, NotFoundException } from '@nestjs/common';
import { readFileSync } from 'node:fs';
import { isAbsolute } from 'node:path';

@Controller('admin/smart-price')
export class SmartPricePreviewController {
  @Get(['corrections', 'prices'])
  @Header('Content-Type', 'text/html; charset=utf-8')
  @Header('Cache-Control', 'no-store')
  @Header('X-Content-Type-Options', 'nosniff')
  preview(): string {
    if (process.env.NODE_ENV !== 'development' || process.env.SMART_PRICE_PREVIEW_ENABLED !== 'true') throw new NotFoundException();
    const file = process.env.SMART_PRICE_PREVIEW_FILE;
    if (!file || !isAbsolute(file)) throw new NotFoundException();
    try { return readFileSync(file, 'utf8'); } catch { throw new NotFoundException(); }
  }
}
