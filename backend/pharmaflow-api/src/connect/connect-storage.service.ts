import { Injectable, ServiceUnavailableException } from '@nestjs/common';
import { GetObjectCommand, PutObjectCommand, S3Client } from '@aws-sdk/client-s3';

@Injectable()
export class ConnectStorageService {
  private env(name: string) {
    const value = process.env[name]?.trim();
    if (!value) throw new ServiceUnavailableException('Chat storage is not configured');
    return value;
  }
  private client() {
    return new S3Client({ region: 'default', endpoint: this.env('DOCUMENT_STORAGE_S3_ENDPOINT'),
      credentials: { accessKeyId: this.env('DOCUMENT_STORAGE_S3_ACCESS_KEY'), secretAccessKey: this.env('DOCUMENT_STORAGE_S3_SECRET_KEY') }, maxAttempts: 2 });
  }
  async put(key: string, bytes: Buffer) {
    const client = this.client();
    try {
      await client.send(new PutObjectCommand({ Bucket: this.env('DOCUMENT_STORAGE_S3_BUCKET'), Key: key,
        Body: bytes, ContentType: 'application/octet-stream' }));
    } catch { throw new ServiceUnavailableException('Chat file upload failed'); }
    finally { client.destroy(); }
  }
  async get(key: string, expectedSize: number) {
    const client = this.client();
    try {
      const result = await client.send(new GetObjectCommand({ Bucket: this.env('DOCUMENT_STORAGE_S3_BUCKET'), Key: key }));
      if (!result.Body || result.ContentLength !== expectedSize || expectedSize > 5242880) throw new Error('Invalid object');
      const bytes = await result.Body.transformToByteArray();
      if (bytes.length !== expectedSize) throw new Error('Invalid object size');
      return Buffer.from(bytes);
    } catch { throw new ServiceUnavailableException('Chat file download failed'); }
    finally { client.destroy(); }
  }
}
