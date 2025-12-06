import { Controller, Get, Post, Body } from '@nestjs/common';

@Controller('json')
export class JsonController {
  private largeData: any = null;

  @Post('echo')
  echo(@Body() body: any) {
    return body;
  }

  @Post('transform')
  transform(@Body() body: any) {
    return this.transformObject(body);
  }

  @Get('large')
  large() {
    if (!this.largeData) {
      this.largeData = this.generateLargeJson();
    }
    return this.largeData;
  }

  private transformObject(obj: any): any {
    if (Array.isArray(obj)) {
      return obj.map((item) => this.transformObject(item));
    }
    if (obj !== null && typeof obj === 'object') {
      const transformed: any = {};
      for (const key of Object.keys(obj)) {
        const newKey = key.toUpperCase();
        transformed[newKey] = this.transformObject(obj[key]);
      }
      return transformed;
    }
    if (typeof obj === 'string') {
      return obj.split('').reverse().join('');
    }
    if (typeof obj === 'number') {
      return obj * 2;
    }
    return obj;
  }

  private generateLargeJson(): any {
    const items = [];
    for (let i = 0; i < 1000; i++) {
      items.push({
        id: i,
        name: `Item ${i}`,
        description: `This is a detailed description for item number ${i}. It contains enough text to make the response size meaningful for benchmarking purposes.`,
        metadata: {
          created: new Date().toISOString(),
          tags: [`tag-${i}`, `category-${i % 10}`, 'benchmark'],
          metrics: {
            views: Math.floor(Math.random() * 10000),
            likes: Math.floor(Math.random() * 1000),
            shares: Math.floor(Math.random() * 100),
          },
        },
        nested: {
          level1: {
            level2: {
              level3: {
                value: `deep-value-${i}`,
              },
            },
          },
        },
      });
    }
    return { total: items.length, items };
  }
}
