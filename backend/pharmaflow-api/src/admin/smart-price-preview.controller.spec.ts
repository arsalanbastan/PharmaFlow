import { SmartPricePreviewController } from './smart-price-preview.controller';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

describe('SmartPricePreviewController', () => {
  const keys = ['NODE_ENV','SMART_PRICE_PREVIEW_ENABLED','SMART_PRICE_PREVIEW_FILE'];
  const original = Object.fromEntries(keys.map(k => [k, process.env[k]]));
  let dir: string;
  beforeEach(() => { dir = mkdtempSync(join(tmpdir(), 'smart-price-preview-')); process.env.NODE_ENV='development'; process.env.SMART_PRICE_PREVIEW_ENABLED='true'; process.env.SMART_PRICE_PREVIEW_FILE=join(dir,'preview.html'); writeFileSync(process.env.SMART_PRICE_PREVIEW_FILE,'<html>preview</html>'); });
  afterEach(() => { rmSync(dir,{recursive:true,force:true}); for(const k of keys) { if(original[k]===undefined) delete process.env[k]; else process.env[k]=original[k]; } });
  it('disabled by default',()=>{delete process.env.SMART_PRICE_PREVIEW_ENABLED; expect(()=>new SmartPricePreviewController().preview()).toThrow();});
  it('blocked in production',()=>{process.env.NODE_ENV='production'; expect(()=>new SmartPricePreviewController().preview()).toThrow();});
  it('serves local preview',()=>{expect(new SmartPricePreviewController().preview()).toBe('<html>preview</html>');});
  it('rejects relative file paths',()=>{process.env.SMART_PRICE_PREVIEW_FILE='preview.html'; expect(()=>new SmartPricePreviewController().preview()).toThrow();});
});
