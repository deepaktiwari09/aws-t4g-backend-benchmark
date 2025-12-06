import { Elysia, t } from 'elysia';
import postgres from 'postgres';

const sql = postgres(process.env.DATABASE_URL || 'postgres://bench:bench@localhost:5432/benchmark', {
  max: 20,
  idle_timeout: 30,
  connect_timeout: 5,
});

// Fibonacci computation
function fib(n: number): number {
  if (n <= 1) return n;
  return fib(n - 1) + fib(n - 2);
}

// Generate large JSON
let largeJsonCache: any = null;
function generateLargeJson() {
  if (largeJsonCache) return largeJsonCache;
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
        level1: { level2: { level3: { value: `deep-value-${i}` } } },
      },
    });
  }
  largeJsonCache = { total: items.length, items };
  return largeJsonCache;
}

// Transform object recursively
function transformObject(obj: any): any {
  if (Array.isArray(obj)) {
    return obj.map(item => transformObject(item));
  }
  if (obj !== null && typeof obj === 'object') {
    const transformed: any = {};
    for (const key of Object.keys(obj)) {
      transformed[key.toUpperCase()] = transformObject(obj[key]);
    }
    return transformed;
  }
  if (typeof obj === 'string') return obj.split('').reverse().join('');
  if (typeof obj === 'number') return obj * 2;
  return obj;
}

const app = new Elysia()
  // Health endpoints
  .get('/health', () => ({ status: 'ok', timestamp: Date.now(), framework: 'elysiajs' }))
  .get('/ping', () => 'pong')

  // CPU endpoints
  .get('/cpu/fibonacci/:n', ({ params }) => {
    const n = parseInt(params.n, 10);
    return { n, result: fib(n) };
  })
  .get('/cpu/hash', () => {
    let hash = 'benchmark-payload-for-hashing';
    const hasher = new Bun.CryptoHasher('sha256');
    for (let i = 0; i < 1000; i++) {
      hasher.update(hash);
      hash = hasher.digest('hex');
    }
    return { iterations: 1000, hash };
  })
  .post('/cpu/sort', ({ body }) => {
    const numbers = (body as any).numbers || Array.from({ length: 10000 }, () => Math.floor(Math.random() * 1000000));
    const sorted = [...numbers].sort((a: number, b: number) => a - b);
    return { count: sorted.length, first: sorted[0], last: sorted[sorted.length - 1] };
  })

  // User endpoints
  .get('/users', async ({ query }) => {
    const limit = parseInt(query.limit || '100', 10);
    const offset = parseInt(query.offset || '0', 10);
    const users = await sql`
      SELECT id, email, name, created_at, updated_at
      FROM users ORDER BY created_at DESC LIMIT ${limit} OFFSET ${offset}
    `;
    return { users, count: users.length };
  })
  .get('/users/:id', async ({ params }) => {
    const [user] = await sql`
      SELECT id, email, name, created_at, updated_at FROM users WHERE id = ${params.id}
    `;
    if (!user) return { error: 'User not found', status: 404 };
    return user;
  })
  .post('/users', async ({ body }) => {
    const { email, name, password } = body as any;
    const hash = '$2a$10$' + Buffer.from(password).toString('base64').slice(0, 53);
    const [user] = await sql`
      INSERT INTO users (email, name, password_hash)
      VALUES (${email}, ${name}, ${hash})
      RETURNING id, email, name, created_at
    `;
    return user;
  })
  .put('/users/:id', async ({ params, body }) => {
    const { email, name } = body as any;
    const updates: string[] = [];
    if (email) updates.push(`email = '${email}'`);
    if (name) updates.push(`name = '${name}'`);
    if (updates.length === 0) return { error: 'No fields to update', status: 400 };

    const [user] = await sql`
      UPDATE users SET ${sql.unsafe(updates.join(', '))}
      WHERE id = ${params.id}
      RETURNING id, email, name, updated_at
    `;
    if (!user) return { error: 'User not found', status: 404 };
    return user;
  })
  .delete('/users/:id', async ({ params }) => {
    const result = await sql`DELETE FROM users WHERE id = ${params.id}`;
    return { deleted: result.count > 0 };
  })

  // Post endpoints
  .get('/posts', async ({ query }) => {
    const limit = parseInt(query.limit || '100', 10);
    const offset = parseInt(query.offset || '0', 10);
    const posts = await sql`
      SELECT p.id, p.title, p.content, p.published, p.created_at,
             u.id as user_id, u.name as user_name, u.email as user_email
      FROM posts p JOIN users u ON p.user_id = u.id
      ORDER BY p.created_at DESC LIMIT ${limit} OFFSET ${offset}
    `;
    return { posts, count: posts.length };
  })
  .get('/posts/:id', async ({ params }) => {
    const [post] = await sql`
      SELECT p.id, p.title, p.content, p.published, p.created_at,
             u.id as user_id, u.name as user_name
      FROM posts p JOIN users u ON p.user_id = u.id WHERE p.id = ${params.id}
    `;
    if (!post) return { error: 'Post not found', status: 404 };

    const comments = await sql`
      SELECT c.id, c.content, c.created_at, u.id as user_id, u.name as user_name
      FROM comments c JOIN users u ON c.user_id = u.id
      WHERE c.post_id = ${params.id} ORDER BY c.created_at DESC
    `;
    return { ...post, comments };
  })
  .post('/posts', async ({ body }) => {
    const { user_id, title, content, published = false } = body as any;
    const [post] = await sql`
      INSERT INTO posts (user_id, title, content, published)
      VALUES (${user_id}, ${title}, ${content}, ${published})
      RETURNING id, title, content, published, created_at
    `;
    return post;
  })

  // JSON endpoints
  .post('/json/echo', ({ body }) => body)
  .post('/json/transform', ({ body }) => transformObject(body))
  .get('/json/large', () => generateLargeJson())

  // Concurrent endpoints
  .get('/concurrent/parallel', async () => {
    const [users, posts, comments, userCount, postCount] = await Promise.all([
      sql`SELECT id, name FROM users ORDER BY RANDOM() LIMIT 10`,
      sql`SELECT id, title FROM posts ORDER BY RANDOM() LIMIT 10`,
      sql`SELECT id, content FROM comments ORDER BY RANDOM() LIMIT 10`,
      sql`SELECT COUNT(*) as count FROM users`,
      sql`SELECT COUNT(*) as count FROM posts`,
    ]);
    return {
      users, posts, comments,
      counts: { users: parseInt(userCount[0].count), posts: parseInt(postCount[0].count) },
    };
  })
  .get('/concurrent/mixed', async () => {
    const dbPromise = sql`SELECT id, name, email FROM users ORDER BY RANDOM() LIMIT 5`;

    let fibResult = 0;
    for (let i = 0; i < 30; i++) fibResult += fib(20);

    const users = await dbPromise;
    const hasher = new Bun.CryptoHasher('sha256');
    const usersWithHash = users.map(user => ({
      ...user,
      emailHash: hasher.update(user.email).digest('hex'),
    }));

    return { users: usersWithHash, computation: { fibonacci: fibResult, iterations: 30 } };
  })

  .listen(parseInt(process.env.PORT || '3000', 10));

console.log(`ElysiaJS server running on port ${app.server?.port}`);
