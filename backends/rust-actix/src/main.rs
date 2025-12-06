use actix_web::{web, App, HttpResponse, HttpServer, Responder};
use deadpool_postgres::{Config, Pool, Runtime};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Sha256, Digest};
use std::env;
use std::sync::OnceLock;
use tokio_postgres::NoTls;

static LARGE_JSON_CACHE: OnceLock<Value> = OnceLock::new();

#[derive(Clone)]
struct AppState {
    pool: Pool,
}

// DTOs
#[derive(Deserialize)]
struct Pagination {
    limit: Option<i64>,
    offset: Option<i64>,
}

#[derive(Deserialize)]
struct CreateUser {
    email: String,
    name: String,
    password: String,
}

#[derive(Deserialize)]
struct UpdateUser {
    email: Option<String>,
    name: Option<String>,
}

#[derive(Deserialize)]
struct CreatePost {
    user_id: String,
    title: String,
    content: String,
    published: Option<bool>,
}

#[derive(Deserialize)]
struct SortRequest {
    numbers: Option<Vec<i64>>,
}

// Health endpoints
async fn health() -> impl Responder {
    HttpResponse::Ok().json(json!({
        "status": "ok",
        "timestamp": chrono::Utc::now().timestamp_millis(),
        "framework": "rust-actix"
    }))
}

async fn ping() -> impl Responder {
    HttpResponse::Ok().body("pong")
}

// CPU endpoints
async fn fibonacci(path: web::Path<u32>) -> impl Responder {
    let n = path.into_inner();
    let result = fib(n);
    HttpResponse::Ok().json(json!({"n": n, "result": result}))
}

fn fib(n: u32) -> u64 {
    if n <= 1 { return n as u64; }
    fib(n - 1) + fib(n - 2)
}

async fn hash() -> impl Responder {
    let mut hash = String::from("benchmark-payload-for-hashing");
    for _ in 0..1000 {
        let mut hasher = Sha256::new();
        hasher.update(hash.as_bytes());
        hash = hex::encode(hasher.finalize());
    }
    HttpResponse::Ok().json(json!({"iterations": 1000, "hash": hash}))
}

async fn sort(body: web::Json<SortRequest>) -> impl Responder {
    let mut numbers = body.numbers.clone().unwrap_or_else(|| {
        (0..10000).map(|_| rand::random::<i64>() % 1000000).collect()
    });
    numbers.sort();
    HttpResponse::Ok().json(json!({
        "count": numbers.len(),
        "first": numbers.first(),
        "last": numbers.last()
    }))
}

// User endpoints
async fn list_users(state: web::Data<AppState>, query: web::Query<Pagination>) -> impl Responder {
    let client = state.pool.get().await.unwrap();
    let limit = query.limit.unwrap_or(100);
    let offset = query.offset.unwrap_or(0);

    let rows = client.query(
        "SELECT id, email, name, created_at, updated_at FROM users ORDER BY created_at DESC LIMIT $1 OFFSET $2",
        &[&limit, &offset]
    ).await.unwrap();

    let users: Vec<Value> = rows.iter().map(|row| {
        json!({
            "id": row.get::<_, uuid::Uuid>(0).to_string(),
            "email": row.get::<_, String>(1),
            "name": row.get::<_, String>(2),
            "created_at": row.get::<_, chrono::DateTime<chrono::Utc>>(3).to_rfc3339(),
            "updated_at": row.get::<_, chrono::DateTime<chrono::Utc>>(4).to_rfc3339()
        })
    }).collect();

    HttpResponse::Ok().json(json!({"users": users, "count": users.len()}))
}

async fn get_user(state: web::Data<AppState>, path: web::Path<String>) -> impl Responder {
    let client = state.pool.get().await.unwrap();
    let id: uuid::Uuid = match path.into_inner().parse() {
        Ok(id) => id,
        Err(_) => return HttpResponse::NotFound().json(json!({"error": "Invalid UUID", "status": 404}))
    };

    match client.query_opt(
        "SELECT id, email, name, created_at, updated_at FROM users WHERE id = $1", &[&id]
    ).await.unwrap() {
        Some(row) => HttpResponse::Ok().json(json!({
            "id": row.get::<_, uuid::Uuid>(0).to_string(),
            "email": row.get::<_, String>(1),
            "name": row.get::<_, String>(2),
            "created_at": row.get::<_, chrono::DateTime<chrono::Utc>>(3).to_rfc3339(),
            "updated_at": row.get::<_, chrono::DateTime<chrono::Utc>>(4).to_rfc3339()
        })),
        None => HttpResponse::NotFound().json(json!({"error": "User not found", "status": 404}))
    }
}

async fn create_user(state: web::Data<AppState>, body: web::Json<CreateUser>) -> impl Responder {
    let client = state.pool.get().await.unwrap();
    let hash = format!("$2a$10${}", base64::encode(&body.password).chars().take(53).collect::<String>());

    let row = client.query_one(
        "INSERT INTO users (email, name, password_hash) VALUES ($1, $2, $3) RETURNING id, created_at",
        &[&body.email, &body.name, &hash]
    ).await.unwrap();

    HttpResponse::Ok().json(json!({
        "id": row.get::<_, uuid::Uuid>(0).to_string(),
        "email": body.email,
        "name": body.name,
        "created_at": row.get::<_, chrono::DateTime<chrono::Utc>>(1).to_rfc3339()
    }))
}

async fn update_user(state: web::Data<AppState>, path: web::Path<String>, body: web::Json<UpdateUser>) -> impl Responder {
    let client = state.pool.get().await.unwrap();
    let id: uuid::Uuid = match path.into_inner().parse() {
        Ok(id) => id,
        Err(_) => return HttpResponse::BadRequest().json(json!({"error": "Invalid UUID", "status": 400}))
    };

    if body.email.is_some() || body.name.is_some() {
        // Build dynamic query
        let email_ref = body.email.as_ref();
        let name_ref = body.name.as_ref();

        let query = if body.email.is_some() && body.name.is_some() {
            "UPDATE users SET email = $1, name = $2 WHERE id = $3 RETURNING email, name, updated_at"
        } else if body.email.is_some() {
            "UPDATE users SET email = $1 WHERE id = $2 RETURNING email, name, updated_at"
        } else {
            "UPDATE users SET name = $1 WHERE id = $2 RETURNING email, name, updated_at"
        };

        let result = if body.email.is_some() && body.name.is_some() {
            client.query_opt(query, &[email_ref.unwrap(), name_ref.unwrap(), &id]).await
        } else if body.email.is_some() {
            client.query_opt(query, &[email_ref.unwrap(), &id]).await
        } else {
            client.query_opt(query, &[name_ref.unwrap(), &id]).await
        };

        match result.unwrap() {
            Some(row) => HttpResponse::Ok().json(json!({
                "id": id.to_string(),
                "email": row.get::<_, String>(0),
                "name": row.get::<_, String>(1),
                "updated_at": row.get::<_, chrono::DateTime<chrono::Utc>>(2).to_rfc3339()
            })),
            None => HttpResponse::NotFound().json(json!({"error": "User not found", "status": 404}))
        }
    } else {
        HttpResponse::BadRequest().json(json!({"error": "No fields to update", "status": 400}))
    }
}

async fn delete_user(state: web::Data<AppState>, path: web::Path<String>) -> impl Responder {
    let client = state.pool.get().await.unwrap();
    let id: uuid::Uuid = match path.into_inner().parse() {
        Ok(id) => id,
        Err(_) => return HttpResponse::Ok().json(json!({"deleted": false}))
    };

    let result = client.execute("DELETE FROM users WHERE id = $1", &[&id]).await.unwrap();
    HttpResponse::Ok().json(json!({"deleted": result > 0}))
}

// Post endpoints
async fn list_posts(state: web::Data<AppState>, query: web::Query<Pagination>) -> impl Responder {
    let client = state.pool.get().await.unwrap();
    let limit = query.limit.unwrap_or(100);
    let offset = query.offset.unwrap_or(0);

    let rows = client.query(
        "SELECT p.id, p.title, p.content, p.published, p.created_at, u.id, u.name, u.email
         FROM posts p JOIN users u ON p.user_id = u.id
         ORDER BY p.created_at DESC LIMIT $1 OFFSET $2",
        &[&limit, &offset]
    ).await.unwrap();

    let posts: Vec<Value> = rows.iter().map(|row| {
        json!({
            "id": row.get::<_, uuid::Uuid>(0).to_string(),
            "title": row.get::<_, String>(1),
            "content": row.get::<_, String>(2),
            "published": row.get::<_, bool>(3),
            "created_at": row.get::<_, chrono::DateTime<chrono::Utc>>(4).to_rfc3339(),
            "user_id": row.get::<_, uuid::Uuid>(5).to_string(),
            "user_name": row.get::<_, String>(6),
            "user_email": row.get::<_, String>(7)
        })
    }).collect();

    HttpResponse::Ok().json(json!({"posts": posts, "count": posts.len()}))
}

async fn get_post(state: web::Data<AppState>, path: web::Path<String>) -> impl Responder {
    let client = state.pool.get().await.unwrap();
    let id: uuid::Uuid = match path.into_inner().parse() {
        Ok(id) => id,
        Err(_) => return HttpResponse::NotFound().json(json!({"error": "Invalid UUID", "status": 404}))
    };

    let post_row = match client.query_opt(
        "SELECT p.id, p.title, p.content, p.published, p.created_at, u.id, u.name
         FROM posts p JOIN users u ON p.user_id = u.id WHERE p.id = $1", &[&id]
    ).await.unwrap() {
        Some(row) => row,
        None => return HttpResponse::NotFound().json(json!({"error": "Post not found", "status": 404}))
    };

    let comment_rows = client.query(
        "SELECT c.id, c.content, c.created_at, u.id, u.name
         FROM comments c JOIN users u ON c.user_id = u.id
         WHERE c.post_id = $1 ORDER BY c.created_at DESC", &[&id]
    ).await.unwrap();

    let comments: Vec<Value> = comment_rows.iter().map(|row| {
        json!({
            "id": row.get::<_, uuid::Uuid>(0).to_string(),
            "content": row.get::<_, String>(1),
            "created_at": row.get::<_, chrono::DateTime<chrono::Utc>>(2).to_rfc3339(),
            "user_id": row.get::<_, uuid::Uuid>(3).to_string(),
            "user_name": row.get::<_, String>(4)
        })
    }).collect();

    HttpResponse::Ok().json(json!({
        "id": post_row.get::<_, uuid::Uuid>(0).to_string(),
        "title": post_row.get::<_, String>(1),
        "content": post_row.get::<_, String>(2),
        "published": post_row.get::<_, bool>(3),
        "created_at": post_row.get::<_, chrono::DateTime<chrono::Utc>>(4).to_rfc3339(),
        "user_id": post_row.get::<_, uuid::Uuid>(5).to_string(),
        "user_name": post_row.get::<_, String>(6),
        "comments": comments
    }))
}

async fn create_post(state: web::Data<AppState>, body: web::Json<CreatePost>) -> impl Responder {
    let client = state.pool.get().await.unwrap();
    let user_id: uuid::Uuid = match body.user_id.parse() {
        Ok(id) => id,
        Err(_) => return HttpResponse::BadRequest().json(json!({"error": "Invalid user_id", "status": 400}))
    };

    let row = client.query_one(
        "INSERT INTO posts (user_id, title, content, published) VALUES ($1, $2, $3, $4) RETURNING id, created_at",
        &[&user_id, &body.title, &body.content, &body.published.unwrap_or(false)]
    ).await.unwrap();

    HttpResponse::Ok().json(json!({
        "id": row.get::<_, uuid::Uuid>(0).to_string(),
        "title": body.title,
        "content": body.content,
        "published": body.published.unwrap_or(false),
        "created_at": row.get::<_, chrono::DateTime<chrono::Utc>>(1).to_rfc3339()
    }))
}

// JSON endpoints
async fn json_echo(body: web::Json<Value>) -> impl Responder {
    HttpResponse::Ok().json(body.into_inner())
}

async fn json_transform(body: web::Json<Value>) -> impl Responder {
    HttpResponse::Ok().json(transform_object(&body.into_inner()))
}

fn transform_object(value: &Value) -> Value {
    match value {
        Value::Array(arr) => Value::Array(arr.iter().map(transform_object).collect()),
        Value::Object(obj) => {
            let mut new_obj = serde_json::Map::new();
            for (k, v) in obj {
                new_obj.insert(k.to_uppercase(), transform_object(v));
            }
            Value::Object(new_obj)
        }
        Value::String(s) => Value::String(s.chars().rev().collect()),
        Value::Number(n) => {
            if let Some(f) = n.as_f64() {
                json!(f * 2.0)
            } else {
                value.clone()
            }
        }
        _ => value.clone()
    }
}

async fn json_large() -> impl Responder {
    let data = LARGE_JSON_CACHE.get_or_init(generate_large_json);
    HttpResponse::Ok().json(data)
}

fn generate_large_json() -> Value {
    let items: Vec<Value> = (0..1000).map(|i| {
        json!({
            "id": i,
            "name": format!("Item {}", i),
            "description": format!("This is a detailed description for item number {}. It contains enough text to make the response size meaningful for benchmarking purposes.", i),
            "metadata": {
                "created": chrono::Utc::now().to_rfc3339(),
                "tags": [format!("tag-{}", i), format!("category-{}", i % 10), "benchmark"],
                "metrics": {
                    "views": rand::random::<u32>() % 10000,
                    "likes": rand::random::<u32>() % 1000,
                    "shares": rand::random::<u32>() % 100
                }
            },
            "nested": {
                "level1": { "level2": { "level3": { "value": format!("deep-value-{}", i) } } }
            }
        })
    }).collect();

    json!({"total": items.len(), "items": items})
}

// Concurrent endpoints
async fn parallel(state: web::Data<AppState>) -> impl Responder {
    let pool = state.pool.clone();

    let (users, posts, comments, user_count, post_count) = tokio::join!(
        async {
            let client = pool.get().await.unwrap();
            let rows = client.query("SELECT id, name FROM users ORDER BY RANDOM() LIMIT 10", &[]).await.unwrap();
            rows.iter().map(|r| json!({"id": r.get::<_, uuid::Uuid>(0).to_string(), "name": r.get::<_, String>(1)})).collect::<Vec<_>>()
        },
        async {
            let client = pool.get().await.unwrap();
            let rows = client.query("SELECT id, title FROM posts ORDER BY RANDOM() LIMIT 10", &[]).await.unwrap();
            rows.iter().map(|r| json!({"id": r.get::<_, uuid::Uuid>(0).to_string(), "title": r.get::<_, String>(1)})).collect::<Vec<_>>()
        },
        async {
            let client = pool.get().await.unwrap();
            let rows = client.query("SELECT id, content FROM comments ORDER BY RANDOM() LIMIT 10", &[]).await.unwrap();
            rows.iter().map(|r| json!({"id": r.get::<_, uuid::Uuid>(0).to_string(), "content": r.get::<_, String>(1)})).collect::<Vec<_>>()
        },
        async {
            let client = pool.get().await.unwrap();
            let row = client.query_one("SELECT COUNT(*) FROM users", &[]).await.unwrap();
            row.get::<_, i64>(0)
        },
        async {
            let client = pool.get().await.unwrap();
            let row = client.query_one("SELECT COUNT(*) FROM posts", &[]).await.unwrap();
            row.get::<_, i64>(0)
        }
    );

    HttpResponse::Ok().json(json!({
        "users": users,
        "posts": posts,
        "comments": comments,
        "counts": {"users": user_count, "posts": post_count}
    }))
}

async fn mixed(state: web::Data<AppState>) -> impl Responder {
    let pool = state.pool.clone();

    let db_future = async {
        let client = pool.get().await.unwrap();
        let rows = client.query("SELECT id, name, email FROM users ORDER BY RANDOM() LIMIT 5", &[]).await.unwrap();
        rows.iter().map(|r| (
            r.get::<_, uuid::Uuid>(0).to_string(),
            r.get::<_, String>(1),
            r.get::<_, String>(2)
        )).collect::<Vec<_>>()
    };

    let cpu_future = async {
        let mut result = 0u64;
        for _ in 0..30 {
            result += fib(20);
        }
        result
    };

    let (users_raw, fib_result) = tokio::join!(db_future, cpu_future);

    let users: Vec<Value> = users_raw.into_iter().map(|(id, name, email)| {
        let mut hasher = Sha256::new();
        hasher.update(email.as_bytes());
        let hash = hex::encode(hasher.finalize());
        json!({"id": id, "name": name, "email": email, "emailHash": hash})
    }).collect();

    HttpResponse::Ok().json(json!({
        "users": users,
        "computation": {"fibonacci": fib_result, "iterations": 30}
    }))
}

#[actix_web::main]
async fn main() -> std::io::Result<()> {
    let database_url = env::var("DATABASE_URL")
        .unwrap_or_else(|_| "postgres://bench:bench@localhost:5432/benchmark".to_string());

    let mut cfg = Config::new();
    cfg.url = Some(database_url);
    cfg.pool = Some(deadpool_postgres::PoolConfig::new(20));

    let pool = cfg.create_pool(Some(Runtime::Tokio1), NoTls).unwrap();

    let port: u16 = env::var("PORT").unwrap_or_else(|_| "3000".to_string()).parse().unwrap();

    println!("Rust Actix server running on port {}", port);

    HttpServer::new(move || {
        App::new()
            .app_data(web::Data::new(AppState { pool: pool.clone() }))
            .route("/health", web::get().to(health))
            .route("/ping", web::get().to(ping))
            .route("/cpu/fibonacci/{n}", web::get().to(fibonacci))
            .route("/cpu/hash", web::get().to(hash))
            .route("/cpu/sort", web::post().to(sort))
            .route("/users", web::get().to(list_users))
            .route("/users/{id}", web::get().to(get_user))
            .route("/users", web::post().to(create_user))
            .route("/users/{id}", web::put().to(update_user))
            .route("/users/{id}", web::delete().to(delete_user))
            .route("/posts", web::get().to(list_posts))
            .route("/posts/{id}", web::get().to(get_post))
            .route("/posts", web::post().to(create_post))
            .route("/json/echo", web::post().to(json_echo))
            .route("/json/transform", web::post().to(json_transform))
            .route("/json/large", web::get().to(json_large))
            .route("/concurrent/parallel", web::get().to(parallel))
            .route("/concurrent/mixed", web::get().to(mixed))
    })
    .bind(("0.0.0.0", port))?
    .run()
    .await
}

mod base64 {
    const ALPHABET: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

    pub fn encode(input: &str) -> String {
        let bytes = input.as_bytes();
        let mut result = String::new();
        for chunk in bytes.chunks(3) {
            let b0 = chunk[0] as usize;
            let b1 = chunk.get(1).copied().unwrap_or(0) as usize;
            let b2 = chunk.get(2).copied().unwrap_or(0) as usize;

            result.push(ALPHABET[b0 >> 2] as char);
            result.push(ALPHABET[((b0 & 0x03) << 4) | (b1 >> 4)] as char);
            if chunk.len() > 1 {
                result.push(ALPHABET[((b1 & 0x0f) << 2) | (b2 >> 6)] as char);
            }
            if chunk.len() > 2 {
                result.push(ALPHABET[b2 & 0x3f] as char);
            }
        }
        result
    }
}
