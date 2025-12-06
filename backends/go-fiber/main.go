package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"log"
	"math/rand"
	"os"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/gofiber/fiber/v2"
	"github.com/jackc/pgx/v5/pgxpool"
)

var db *pgxpool.Pool
var largeJsonCache map[string]interface{}

func main() {
	var err error
	dbURL := os.Getenv("DATABASE_URL")
	if dbURL == "" {
		dbURL = "postgres://bench:bench@localhost:5432/benchmark"
	}

	config, err := pgxpool.ParseConfig(dbURL)
	if err != nil {
		log.Fatal("Unable to parse config:", err)
	}
	config.MaxConns = 20
	config.MinConns = 5
	config.MaxConnIdleTime = 30 * time.Second

	db, err = pgxpool.NewWithConfig(context.Background(), config)
	if err != nil {
		log.Fatal("Unable to connect to database:", err)
	}
	defer db.Close()

	app := fiber.New(fiber.Config{
		DisableStartupMessage: true,
	})

	// Health endpoints
	app.Get("/health", healthHandler)
	app.Get("/ping", pingHandler)

	// CPU endpoints
	app.Get("/cpu/fibonacci/:n", fibonacciHandler)
	app.Get("/cpu/hash", hashHandler)
	app.Post("/cpu/sort", sortHandler)

	// User endpoints
	app.Get("/users", listUsersHandler)
	app.Get("/users/:id", getUserHandler)
	app.Post("/users", createUserHandler)
	app.Put("/users/:id", updateUserHandler)
	app.Delete("/users/:id", deleteUserHandler)

	// Post endpoints
	app.Get("/posts", listPostsHandler)
	app.Get("/posts/:id", getPostHandler)
	app.Post("/posts", createPostHandler)

	// JSON endpoints
	app.Post("/json/echo", jsonEchoHandler)
	app.Post("/json/transform", jsonTransformHandler)
	app.Get("/json/large", jsonLargeHandler)

	// Concurrent endpoints
	app.Get("/concurrent/parallel", parallelHandler)
	app.Get("/concurrent/mixed", mixedHandler)

	port := os.Getenv("PORT")
	if port == "" {
		port = "3000"
	}

	fmt.Printf("Go Fiber server running on port %s\n", port)
	log.Fatal(app.Listen(":" + port))
}

// Health handlers
func healthHandler(c *fiber.Ctx) error {
	return c.JSON(fiber.Map{
		"status":    "ok",
		"timestamp": time.Now().UnixMilli(),
		"framework": "go-fiber",
	})
}

func pingHandler(c *fiber.Ctx) error {
	return c.SendString("pong")
}

// CPU handlers
func fibonacciHandler(c *fiber.Ctx) error {
	n, _ := strconv.Atoi(c.Params("n"))
	result := fib(n)
	return c.JSON(fiber.Map{"n": n, "result": result})
}

func fib(n int) int {
	if n <= 1 {
		return n
	}
	return fib(n-1) + fib(n-2)
}

func hashHandler(c *fiber.Ctx) error {
	hash := "benchmark-payload-for-hashing"
	for i := 0; i < 1000; i++ {
		h := sha256.Sum256([]byte(hash))
		hash = hex.EncodeToString(h[:])
	}
	return c.JSON(fiber.Map{"iterations": 1000, "hash": hash})
}

func sortHandler(c *fiber.Ctx) error {
	var body struct {
		Numbers []int `json:"numbers"`
	}
	c.BodyParser(&body)

	numbers := body.Numbers
	if len(numbers) == 0 {
		numbers = make([]int, 10000)
		for i := range numbers {
			numbers[i] = rand.Intn(1000000)
		}
	}

	sorted := make([]int, len(numbers))
	copy(sorted, numbers)
	sort.Ints(sorted)

	return c.JSON(fiber.Map{
		"count": len(sorted),
		"first": sorted[0],
		"last":  sorted[len(sorted)-1],
	})
}

// User handlers
func listUsersHandler(c *fiber.Ctx) error {
	limit, _ := strconv.Atoi(c.Query("limit", "100"))
	offset, _ := strconv.Atoi(c.Query("offset", "0"))

	rows, err := db.Query(context.Background(),
		`SELECT id, email, name, created_at, updated_at FROM users ORDER BY created_at DESC LIMIT $1 OFFSET $2`,
		limit, offset)
	if err != nil {
		return c.Status(500).JSON(fiber.Map{"error": err.Error()})
	}
	defer rows.Close()

	var users []fiber.Map
	for rows.Next() {
		var id, email, name string
		var createdAt, updatedAt time.Time
		rows.Scan(&id, &email, &name, &createdAt, &updatedAt)
		users = append(users, fiber.Map{
			"id": id, "email": email, "name": name,
			"created_at": createdAt, "updated_at": updatedAt,
		})
	}
	if users == nil {
		users = []fiber.Map{}
	}

	return c.JSON(fiber.Map{"users": users, "count": len(users)})
}

func getUserHandler(c *fiber.Ctx) error {
	id := c.Params("id")
	var email, name string
	var createdAt, updatedAt time.Time

	err := db.QueryRow(context.Background(),
		`SELECT email, name, created_at, updated_at FROM users WHERE id = $1`, id).
		Scan(&email, &name, &createdAt, &updatedAt)

	if err != nil {
		return c.Status(404).JSON(fiber.Map{"error": "User not found", "status": 404})
	}

	return c.JSON(fiber.Map{
		"id": id, "email": email, "name": name,
		"created_at": createdAt, "updated_at": updatedAt,
	})
}

func createUserHandler(c *fiber.Ctx) error {
	var body struct {
		Email    string `json:"email"`
		Name     string `json:"name"`
		Password string `json:"password"`
	}
	c.BodyParser(&body)

	hash := "$2a$10$" + hex.EncodeToString([]byte(body.Password))[:53]

	var id string
	var createdAt time.Time
	err := db.QueryRow(context.Background(),
		`INSERT INTO users (email, name, password_hash) VALUES ($1, $2, $3) RETURNING id, created_at`,
		body.Email, body.Name, hash).Scan(&id, &createdAt)

	if err != nil {
		return c.Status(500).JSON(fiber.Map{"error": err.Error()})
	}

	return c.JSON(fiber.Map{
		"id": id, "email": body.Email, "name": body.Name, "created_at": createdAt,
	})
}

func updateUserHandler(c *fiber.Ctx) error {
	id := c.Params("id")
	var body struct {
		Email string `json:"email"`
		Name  string `json:"name"`
	}
	c.BodyParser(&body)

	var updates []string
	var args []interface{}
	argIdx := 1

	if body.Email != "" {
		updates = append(updates, fmt.Sprintf("email = $%d", argIdx))
		args = append(args, body.Email)
		argIdx++
	}
	if body.Name != "" {
		updates = append(updates, fmt.Sprintf("name = $%d", argIdx))
		args = append(args, body.Name)
		argIdx++
	}

	if len(updates) == 0 {
		return c.Status(400).JSON(fiber.Map{"error": "No fields to update", "status": 400})
	}

	args = append(args, id)
	query := fmt.Sprintf("UPDATE users SET %s WHERE id = $%d RETURNING email, name, updated_at",
		strings.Join(updates, ", "), argIdx)

	var email, name string
	var updatedAt time.Time
	err := db.QueryRow(context.Background(), query, args...).Scan(&email, &name, &updatedAt)

	if err != nil {
		return c.Status(404).JSON(fiber.Map{"error": "User not found", "status": 404})
	}

	return c.JSON(fiber.Map{"id": id, "email": email, "name": name, "updated_at": updatedAt})
}

func deleteUserHandler(c *fiber.Ctx) error {
	id := c.Params("id")
	result, _ := db.Exec(context.Background(), "DELETE FROM users WHERE id = $1", id)
	return c.JSON(fiber.Map{"deleted": result.RowsAffected() > 0})
}

// Post handlers
func listPostsHandler(c *fiber.Ctx) error {
	limit, _ := strconv.Atoi(c.Query("limit", "100"))
	offset, _ := strconv.Atoi(c.Query("offset", "0"))

	rows, err := db.Query(context.Background(),
		`SELECT p.id, p.title, p.content, p.published, p.created_at,
		        u.id, u.name, u.email
		 FROM posts p JOIN users u ON p.user_id = u.id
		 ORDER BY p.created_at DESC LIMIT $1 OFFSET $2`, limit, offset)
	if err != nil {
		return c.Status(500).JSON(fiber.Map{"error": err.Error()})
	}
	defer rows.Close()

	var posts []fiber.Map
	for rows.Next() {
		var postID, title, content, userID, userName, userEmail string
		var published bool
		var createdAt time.Time
		rows.Scan(&postID, &title, &content, &published, &createdAt, &userID, &userName, &userEmail)
		posts = append(posts, fiber.Map{
			"id": postID, "title": title, "content": content, "published": published,
			"created_at": createdAt, "user_id": userID, "user_name": userName, "user_email": userEmail,
		})
	}
	if posts == nil {
		posts = []fiber.Map{}
	}

	return c.JSON(fiber.Map{"posts": posts, "count": len(posts)})
}

func getPostHandler(c *fiber.Ctx) error {
	id := c.Params("id")

	var postID, title, content, userID, userName string
	var published bool
	var createdAt time.Time

	err := db.QueryRow(context.Background(),
		`SELECT p.id, p.title, p.content, p.published, p.created_at, u.id, u.name
		 FROM posts p JOIN users u ON p.user_id = u.id WHERE p.id = $1`, id).
		Scan(&postID, &title, &content, &published, &createdAt, &userID, &userName)

	if err != nil {
		return c.Status(404).JSON(fiber.Map{"error": "Post not found", "status": 404})
	}

	rows, _ := db.Query(context.Background(),
		`SELECT c.id, c.content, c.created_at, u.id, u.name
		 FROM comments c JOIN users u ON c.user_id = u.id
		 WHERE c.post_id = $1 ORDER BY c.created_at DESC`, id)
	defer rows.Close()

	var comments []fiber.Map
	for rows.Next() {
		var cID, cContent, cUserID, cUserName string
		var cCreatedAt time.Time
		rows.Scan(&cID, &cContent, &cCreatedAt, &cUserID, &cUserName)
		comments = append(comments, fiber.Map{
			"id": cID, "content": cContent, "created_at": cCreatedAt,
			"user_id": cUserID, "user_name": cUserName,
		})
	}
	if comments == nil {
		comments = []fiber.Map{}
	}

	return c.JSON(fiber.Map{
		"id": postID, "title": title, "content": content, "published": published,
		"created_at": createdAt, "user_id": userID, "user_name": userName, "comments": comments,
	})
}

func createPostHandler(c *fiber.Ctx) error {
	var body struct {
		UserID    string `json:"user_id"`
		Title     string `json:"title"`
		Content   string `json:"content"`
		Published bool   `json:"published"`
	}
	c.BodyParser(&body)

	var id string
	var createdAt time.Time
	err := db.QueryRow(context.Background(),
		`INSERT INTO posts (user_id, title, content, published)
		 VALUES ($1, $2, $3, $4) RETURNING id, created_at`,
		body.UserID, body.Title, body.Content, body.Published).Scan(&id, &createdAt)

	if err != nil {
		return c.Status(500).JSON(fiber.Map{"error": err.Error()})
	}

	return c.JSON(fiber.Map{
		"id": id, "title": body.Title, "content": body.Content,
		"published": body.Published, "created_at": createdAt,
	})
}

// JSON handlers
func jsonEchoHandler(c *fiber.Ctx) error {
	return c.Send(c.Body())
}

func jsonTransformHandler(c *fiber.Ctx) error {
	var body interface{}
	c.BodyParser(&body)
	return c.JSON(transformObject(body))
}

func transformObject(obj interface{}) interface{} {
	switch v := obj.(type) {
	case []interface{}:
		result := make([]interface{}, len(v))
		for i, item := range v {
			result[i] = transformObject(item)
		}
		return result
	case map[string]interface{}:
		result := make(map[string]interface{})
		for key, value := range v {
			result[strings.ToUpper(key)] = transformObject(value)
		}
		return result
	case string:
		runes := []rune(v)
		for i, j := 0, len(runes)-1; i < j; i, j = i+1, j-1 {
			runes[i], runes[j] = runes[j], runes[i]
		}
		return string(runes)
	case float64:
		return v * 2
	default:
		return v
	}
}

func jsonLargeHandler(c *fiber.Ctx) error {
	if largeJsonCache == nil {
		largeJsonCache = generateLargeJson()
	}
	return c.JSON(largeJsonCache)
}

func generateLargeJson() map[string]interface{} {
	items := make([]map[string]interface{}, 1000)
	for i := 0; i < 1000; i++ {
		items[i] = map[string]interface{}{
			"id":          i,
			"name":        fmt.Sprintf("Item %d", i),
			"description": fmt.Sprintf("This is a detailed description for item number %d. It contains enough text to make the response size meaningful for benchmarking purposes.", i),
			"metadata": map[string]interface{}{
				"created": time.Now().Format(time.RFC3339),
				"tags":    []string{fmt.Sprintf("tag-%d", i), fmt.Sprintf("category-%d", i%10), "benchmark"},
				"metrics": map[string]interface{}{
					"views":  rand.Intn(10000),
					"likes":  rand.Intn(1000),
					"shares": rand.Intn(100),
				},
			},
			"nested": map[string]interface{}{
				"level1": map[string]interface{}{
					"level2": map[string]interface{}{
						"level3": map[string]interface{}{
							"value": fmt.Sprintf("deep-value-%d", i),
						},
					},
				},
			},
		}
	}
	return map[string]interface{}{"total": len(items), "items": items}
}

// Concurrent handlers
func parallelHandler(c *fiber.Ctx) error {
	ctx := context.Background()

	type result struct {
		data interface{}
		err  error
	}

	usersCh := make(chan result)
	postsCh := make(chan result)
	commentsCh := make(chan result)
	userCountCh := make(chan result)
	postCountCh := make(chan result)

	go func() {
		rows, err := db.Query(ctx, "SELECT id, name FROM users ORDER BY RANDOM() LIMIT 10")
		if err != nil {
			usersCh <- result{nil, err}
			return
		}
		defer rows.Close()
		var users []fiber.Map
		for rows.Next() {
			var id, name string
			rows.Scan(&id, &name)
			users = append(users, fiber.Map{"id": id, "name": name})
		}
		usersCh <- result{users, nil}
	}()

	go func() {
		rows, err := db.Query(ctx, "SELECT id, title FROM posts ORDER BY RANDOM() LIMIT 10")
		if err != nil {
			postsCh <- result{nil, err}
			return
		}
		defer rows.Close()
		var posts []fiber.Map
		for rows.Next() {
			var id, title string
			rows.Scan(&id, &title)
			posts = append(posts, fiber.Map{"id": id, "title": title})
		}
		postsCh <- result{posts, nil}
	}()

	go func() {
		rows, err := db.Query(ctx, "SELECT id, content FROM comments ORDER BY RANDOM() LIMIT 10")
		if err != nil {
			commentsCh <- result{nil, err}
			return
		}
		defer rows.Close()
		var comments []fiber.Map
		for rows.Next() {
			var id, content string
			rows.Scan(&id, &content)
			comments = append(comments, fiber.Map{"id": id, "content": content})
		}
		commentsCh <- result{comments, nil}
	}()

	go func() {
		var count int
		db.QueryRow(ctx, "SELECT COUNT(*) FROM users").Scan(&count)
		userCountCh <- result{count, nil}
	}()

	go func() {
		var count int
		db.QueryRow(ctx, "SELECT COUNT(*) FROM posts").Scan(&count)
		postCountCh <- result{count, nil}
	}()

	users := <-usersCh
	posts := <-postsCh
	comments := <-commentsCh
	userCount := <-userCountCh
	postCount := <-postCountCh

	return c.JSON(fiber.Map{
		"users":    users.data,
		"posts":    posts.data,
		"comments": comments.data,
		"counts": fiber.Map{
			"users": userCount.data,
			"posts": postCount.data,
		},
	})
}

func mixedHandler(c *fiber.Ctx) error {
	ctx := context.Background()

	usersCh := make(chan []fiber.Map)
	go func() {
		rows, _ := db.Query(ctx, "SELECT id, name, email FROM users ORDER BY RANDOM() LIMIT 5")
		defer rows.Close()
		var users []fiber.Map
		for rows.Next() {
			var id, name, email string
			rows.Scan(&id, &name, &email)
			users = append(users, fiber.Map{"id": id, "name": name, "email": email})
		}
		usersCh <- users
	}()

	var fibResult int
	for i := 0; i < 30; i++ {
		fibResult += fib(20)
	}

	users := <-usersCh
	for i := range users {
		email := users[i]["email"].(string)
		h := sha256.Sum256([]byte(email))
		users[i]["emailHash"] = hex.EncodeToString(h[:])
	}

	return c.JSON(fiber.Map{
		"users":       users,
		"computation": fiber.Map{"fibonacci": fibResult, "iterations": 30},
	})
}
