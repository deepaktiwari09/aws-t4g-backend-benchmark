import { Module } from '@nestjs/common';
import { HealthController } from './controllers/health.controller';
import { CpuController } from './controllers/cpu.controller';
import { UsersController } from './controllers/users.controller';
import { PostsController } from './controllers/posts.controller';
import { JsonController } from './controllers/json.controller';
import { ConcurrentController } from './controllers/concurrent.controller';
import { DatabaseService } from './services/database.service';

@Module({
  controllers: [
    HealthController,
    CpuController,
    UsersController,
    PostsController,
    JsonController,
    ConcurrentController,
  ],
  providers: [DatabaseService],
})
export class AppModule {}
