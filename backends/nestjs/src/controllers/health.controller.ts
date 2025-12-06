import { Controller, Get } from '@nestjs/common';

@Controller()
export class HealthController {
  @Get('health')
  health() {
    return { status: 'ok', timestamp: Date.now(), framework: 'nestjs' };
  }

  @Get('ping')
  ping() {
    return 'pong';
  }
}
