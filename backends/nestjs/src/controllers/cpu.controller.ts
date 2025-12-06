import { Controller, Get, Post, Param, Body } from '@nestjs/common';
import { createHash } from 'crypto';

@Controller('cpu')
export class CpuController {
  @Get('fibonacci/:n')
  fibonacci(@Param('n') n: string) {
    const num = parseInt(n, 10);
    const result = this.fib(num);
    return { n: num, result };
  }

  @Get('hash')
  hash() {
    let hash = 'benchmark-payload-for-hashing';
    for (let i = 0; i < 1000; i++) {
      hash = createHash('sha256').update(hash).digest('hex');
    }
    return { iterations: 1000, hash };
  }

  @Post('sort')
  sort(@Body() body: { numbers: number[] }) {
    const numbers = body.numbers || this.generateNumbers(10000);
    const sorted = [...numbers].sort((a, b) => a - b);
    return { count: sorted.length, first: sorted[0], last: sorted[sorted.length - 1] };
  }

  private fib(n: number): number {
    if (n <= 1) return n;
    return this.fib(n - 1) + this.fib(n - 2);
  }

  private generateNumbers(count: number): number[] {
    return Array.from({ length: count }, () => Math.floor(Math.random() * 1000000));
  }
}
