import { Controller, Get, Post, Param, Body, Query } from '@nestjs/common';
import { DatabaseService } from '../services/database.service';

interface CreatePostDto {
  user_id: string;
  title: string;
  content: string;
  published?: boolean;
}

@Controller('posts')
export class PostsController {
  constructor(private readonly db: DatabaseService) {}

  @Get()
  async list(@Query('limit') limit = '100', @Query('offset') offset = '0') {
    const posts = await this.db.query(
      `SELECT p.id, p.title, p.content, p.published, p.created_at,
              u.id as user_id, u.name as user_name, u.email as user_email
       FROM posts p
       JOIN users u ON p.user_id = u.id
       ORDER BY p.created_at DESC
       LIMIT $1 OFFSET $2`,
      [parseInt(limit, 10), parseInt(offset, 10)],
    );
    return { posts, count: posts.length };
  }

  @Get(':id')
  async get(@Param('id') id: string) {
    const post = await this.db.queryOne(
      `SELECT p.id, p.title, p.content, p.published, p.created_at,
              u.id as user_id, u.name as user_name
       FROM posts p
       JOIN users u ON p.user_id = u.id
       WHERE p.id = $1`,
      [id],
    );

    if (!post) {
      return { error: 'Post not found', status: 404 };
    }

    const comments = await this.db.query(
      `SELECT c.id, c.content, c.created_at,
              u.id as user_id, u.name as user_name
       FROM comments c
       JOIN users u ON c.user_id = u.id
       WHERE c.post_id = $1
       ORDER BY c.created_at DESC`,
      [id],
    );

    return { ...post, comments };
  }

  @Post()
  async create(@Body() dto: CreatePostDto) {
    const post = await this.db.queryOne(
      `INSERT INTO posts (user_id, title, content, published)
       VALUES ($1, $2, $3, $4)
       RETURNING id, title, content, published, created_at`,
      [dto.user_id, dto.title, dto.content, dto.published ?? false],
    );
    return post;
  }
}
