import { Controller, Get, Post, Put, Delete, Param, Body, Query } from '@nestjs/common';
import { DatabaseService } from '../services/database.service';

interface CreateUserDto {
  email: string;
  name: string;
  password: string;
}

interface UpdateUserDto {
  email?: string;
  name?: string;
}

@Controller('users')
export class UsersController {
  constructor(private readonly db: DatabaseService) {}

  @Get()
  async list(@Query('limit') limit = '100', @Query('offset') offset = '0') {
    const users = await this.db.query(
      'SELECT id, email, name, created_at, updated_at FROM users ORDER BY created_at DESC LIMIT $1 OFFSET $2',
      [parseInt(limit, 10), parseInt(offset, 10)],
    );
    return { users, count: users.length };
  }

  @Get(':id')
  async get(@Param('id') id: string) {
    const user = await this.db.queryOne(
      'SELECT id, email, name, created_at, updated_at FROM users WHERE id = $1',
      [id],
    );
    if (!user) {
      return { error: 'User not found', status: 404 };
    }
    return user;
  }

  @Post()
  async create(@Body() dto: CreateUserDto) {
    const hash = '$2a$10$' + Buffer.from(dto.password).toString('base64').slice(0, 53);
    const user = await this.db.queryOne(
      'INSERT INTO users (email, name, password_hash) VALUES ($1, $2, $3) RETURNING id, email, name, created_at',
      [dto.email, dto.name, hash],
    );
    return user;
  }

  @Put(':id')
  async update(@Param('id') id: string, @Body() dto: UpdateUserDto) {
    const fields: string[] = [];
    const values: any[] = [];
    let paramIndex = 1;

    if (dto.email) {
      fields.push(`email = $${paramIndex++}`);
      values.push(dto.email);
    }
    if (dto.name) {
      fields.push(`name = $${paramIndex++}`);
      values.push(dto.name);
    }

    if (fields.length === 0) {
      return { error: 'No fields to update', status: 400 };
    }

    values.push(id);
    const user = await this.db.queryOne(
      `UPDATE users SET ${fields.join(', ')} WHERE id = $${paramIndex} RETURNING id, email, name, updated_at`,
      values,
    );

    if (!user) {
      return { error: 'User not found', status: 404 };
    }
    return user;
  }

  @Delete(':id')
  async delete(@Param('id') id: string) {
    const count = await this.db.execute('DELETE FROM users WHERE id = $1', [id]);
    return { deleted: count > 0 };
  }
}
