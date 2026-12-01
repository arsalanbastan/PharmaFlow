import { ConnectStorageService } from './connect-storage.service';
import { Module } from '@nestjs/common';
import { AuthModule } from '../auth/auth.module';
import { ConnectController } from './connect.controller';
import { ConnectService } from './connect.service';

@Module({ imports: [AuthModule], controllers: [ConnectController], providers: [ConnectService, ConnectStorageService] })
export class ConnectModule {}
