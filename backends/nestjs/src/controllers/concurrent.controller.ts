import { Controller, Get } from '@nestjs/common';
import { DatabaseService } from '../services/database.service';
import { createHash } from 'crypto';

@Controller('concurrent')
export class ConcurrentController {
  constructor(private readonly db: DatabaseService) {}

  @Get('parallel')
  async parallel() {
    const [users, posts, comments, userCount, postCount] = await Promise.all([
      this.db.query('SELECT id, name FROM users ORDER BY RANDOM() LIMIT 10'),
      this.db.query('SELECT id, title FROM posts ORDER BY RANDOM() LIMIT 10'),
      this.db.query('SELECT id, content FROM comments ORDER BY RANDOM() LIMIT 10'),
      this.db.queryOne<{ count: string }>('SELECT COUNT(*) as count FROM users'),
      this.db.queryOne<{ count: string }>('SELECT COUNT(*) as count FROM posts'),
    ]);

    return {
      users,
      posts,
      comments,
      counts: {
        users: parseInt(userCount?.count || '0', 10),
        posts: parseInt(postCount?.count || '0', 10),
      },
    };
  }

  @Get('mixed')
  async mixed() {
    const dbPromise = this.db.query(
      'SELECT id, name, email FROM users ORDER BY RANDOM() LIMIT 5',
    );

    const cpuResult = this.heavyComputation();
    const users = await dbPromise;

    const hashPromises = users.map((user: any) =>
      Promise.resolve(createHash('sha256').update(user.email).digest('hex')),
    );
    const hashes = await Promise.all(hashPromises);

    return {
      users: users.map((user: any, i: number) => ({
        ...user,
        emailHash: hashes[i],
      })),
      computation: cpuResult,
    };
  }

  private heavyComputation(): { fibonacci: number; iterations: number } {
    let result = 0;
    for (let i = 0; i < 30; i++) {
      result += this.fib(20);
    }
    return { fibonacci: result, iterations: 30 };
  }

  private fib(n: number): number {
    if (n <= 1) return n;
    return this.fib(n - 1) + this.fib(n - 2);
  }
}
