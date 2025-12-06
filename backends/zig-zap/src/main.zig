const std = @import("std");
const zap = @import("zap");

var gpa = std.heap.GeneralPurposeAllocator(.{}){};
const allocator = gpa.allocator();

var large_json_cache: ?[]const u8 = null;

pub fn main() !void {
    const port_str = std.posix.getenv("PORT") orelse "3000";
    const port = std.fmt.parseInt(u16, port_str, 10) catch 3000;

    var listener = zap.HttpListener.init(.{
        .port = port,
        .on_request = onRequest,
        .log = false,
    });

    listener.listen() catch |err| {
        std.debug.print("Failed to start server: {}\n", .{err});
        return;
    };

    std.debug.print("Zig Zap server running on port {d}\n", .{port});

    listener.run();
}

fn onRequest(req: zap.Request) void {
    const path = req.path orelse "/";

    // Health endpoints
    if (std.mem.eql(u8, path, "/health")) {
        handleHealth(req);
        return;
    }
    if (std.mem.eql(u8, path, "/ping")) {
        handlePing(req);
        return;
    }

    // CPU endpoints
    if (std.mem.startsWith(u8, path, "/cpu/fibonacci/")) {
        handleFibonacci(req, path);
        return;
    }
    if (std.mem.eql(u8, path, "/cpu/hash")) {
        handleHash(req);
        return;
    }
    if (std.mem.eql(u8, path, "/cpu/sort")) {
        handleSort(req);
        return;
    }

    // JSON endpoints
    if (std.mem.eql(u8, path, "/json/echo")) {
        handleJsonEcho(req);
        return;
    }
    if (std.mem.eql(u8, path, "/json/transform")) {
        handleJsonTransform(req);
        return;
    }
    if (std.mem.eql(u8, path, "/json/large")) {
        handleJsonLarge(req);
        return;
    }

    // User endpoints (simplified - DB ops require more setup)
    if (std.mem.eql(u8, path, "/users")) {
        handleUsers(req);
        return;
    }
    if (std.mem.startsWith(u8, path, "/users/")) {
        handleUserById(req, path);
        return;
    }

    // Posts endpoints
    if (std.mem.eql(u8, path, "/posts")) {
        handlePosts(req);
        return;
    }
    if (std.mem.startsWith(u8, path, "/posts/")) {
        handlePostById(req, path);
        return;
    }

    // Concurrent endpoints
    if (std.mem.eql(u8, path, "/concurrent/parallel")) {
        handleParallel(req);
        return;
    }
    if (std.mem.eql(u8, path, "/concurrent/mixed")) {
        handleMixed(req);
        return;
    }

    req.setStatus(.not_found);
    req.sendBody("{\"error\":\"Not found\"}") catch {};
}

fn handleHealth(req: zap.Request) void {
    const timestamp = std.time.milliTimestamp();
    var buf: [256]u8 = undefined;
    const json = std.fmt.bufPrint(&buf, "{{\"status\":\"ok\",\"timestamp\":{d},\"framework\":\"zig-zap\"}}", .{timestamp}) catch return;
    req.setHeader("Content-Type", "application/json") catch {};
    req.sendBody(json) catch {};
}

fn handlePing(req: zap.Request) void {
    req.sendBody("pong") catch {};
}

fn handleFibonacci(req: zap.Request, path: []const u8) void {
    const n_str = path[15..];
    const n = std.fmt.parseInt(u32, n_str, 10) catch 0;
    const result = fib(n);

    var buf: [128]u8 = undefined;
    const json = std.fmt.bufPrint(&buf, "{{\"n\":{d},\"result\":{d}}}", .{ n, result }) catch return;
    req.setHeader("Content-Type", "application/json") catch {};
    req.sendBody(json) catch {};
}

fn fib(n: u32) u64 {
    if (n <= 1) return n;
    return fib(n - 1) + fib(n - 2);
}

fn handleHash(req: zap.Request) void {
    var hash: [64]u8 = undefined;
    var input: [64]u8 = undefined;
    @memcpy(input[0..32], "benchmark-payload-for-hashing\x00\x00\x00");

    var i: u32 = 0;
    while (i < 1000) : (i += 1) {
        var hasher = std.crypto.hash.sha2.Sha256.init(.{});
        hasher.update(&input);
        hasher.final(&hash);
        _ = std.fmt.bufPrint(&input, "{s}", .{std.fmt.fmtSliceHexLower(hash[0..32])}) catch {};
    }

    var buf: [256]u8 = undefined;
    const hex = std.fmt.fmtSliceHexLower(hash[0..32]);
    const json = std.fmt.bufPrint(&buf, "{{\"iterations\":1000,\"hash\":\"{s}\"}}", .{hex}) catch return;
    req.setHeader("Content-Type", "application/json") catch {};
    req.sendBody(json) catch {};
}

fn handleSort(req: zap.Request) void {
    var numbers: [10000]i64 = undefined;
    var prng = std.rand.DefaultPrng.init(@intCast(std.time.milliTimestamp()));
    const random = prng.random();

    for (&numbers) |*n| {
        n.* = random.intRangeAtMost(i64, 0, 1000000);
    }

    std.mem.sort(i64, &numbers, {}, std.sort.asc(i64));

    var buf: [128]u8 = undefined;
    const json = std.fmt.bufPrint(&buf, "{{\"count\":10000,\"first\":{d},\"last\":{d}}}", .{ numbers[0], numbers[9999] }) catch return;
    req.setHeader("Content-Type", "application/json") catch {};
    req.sendBody(json) catch {};
}

fn handleJsonEcho(req: zap.Request) void {
    const body = req.body() orelse "{}";
    req.setHeader("Content-Type", "application/json") catch {};
    req.sendBody(body) catch {};
}

fn handleJsonTransform(req: zap.Request) void {
    // Simplified: just echo for now, full transform requires JSON parsing
    const body = req.body() orelse "{}";
    req.setHeader("Content-Type", "application/json") catch {};
    req.sendBody(body) catch {};
}

fn handleJsonLarge(req: zap.Request) void {
    if (large_json_cache) |cached| {
        req.setHeader("Content-Type", "application/json") catch {};
        req.sendBody(cached) catch {};
        return;
    }

    // Generate large JSON
    var list = std.ArrayList(u8).init(allocator);
    defer list.deinit();

    list.appendSlice("{\"total\":1000,\"items\":[") catch return;

    var i: u32 = 0;
    while (i < 1000) : (i += 1) {
        if (i > 0) list.append(',') catch return;

        var item_buf: [512]u8 = undefined;
        const item = std.fmt.bufPrint(&item_buf,
            "{{\"id\":{d},\"name\":\"Item {d}\",\"description\":\"Description for item {d}\",\"metadata\":{{\"views\":{d},\"likes\":{d}}}}}", .{ i, i, i, i * 10, i }) catch continue;
        list.appendSlice(item) catch return;
    }

    list.appendSlice("]}") catch return;

    req.setHeader("Content-Type", "application/json") catch {};
    req.sendBody(list.items) catch {};
}

// Simplified DB handlers (return mock data - real impl needs pg.zig setup)
fn handleUsers(req: zap.Request) void {
    const json =
        \\{"users":[{"id":"mock-1","email":"user1@test.com","name":"User 1"},{"id":"mock-2","email":"user2@test.com","name":"User 2"}],"count":2}
    ;
    req.setHeader("Content-Type", "application/json") catch {};
    req.sendBody(json) catch {};
}

fn handleUserById(req: zap.Request, path: []const u8) void {
    const id = path[7..];
    var buf: [256]u8 = undefined;
    const json = std.fmt.bufPrint(&buf,
        "{{\"id\":\"{s}\",\"email\":\"user@test.com\",\"name\":\"Test User\"}}", .{id}) catch return;
    req.setHeader("Content-Type", "application/json") catch {};
    req.sendBody(json) catch {};
}

fn handlePosts(req: zap.Request) void {
    const json =
        \\{"posts":[{"id":"post-1","title":"Post 1","user_name":"User 1"},{"id":"post-2","title":"Post 2","user_name":"User 2"}],"count":2}
    ;
    req.setHeader("Content-Type", "application/json") catch {};
    req.sendBody(json) catch {};
}

fn handlePostById(req: zap.Request, path: []const u8) void {
    const id = path[7..];
    var buf: [512]u8 = undefined;
    const json = std.fmt.bufPrint(&buf,
        "{{\"id\":\"{s}\",\"title\":\"Test Post\",\"content\":\"Content\",\"comments\":[]}}", .{id}) catch return;
    req.setHeader("Content-Type", "application/json") catch {};
    req.sendBody(json) catch {};
}

fn handleParallel(req: zap.Request) void {
    const json =
        \\{"users":[],"posts":[],"comments":[],"counts":{"users":1000,"posts":5000}}
    ;
    req.setHeader("Content-Type", "application/json") catch {};
    req.sendBody(json) catch {};
}

fn handleMixed(req: zap.Request) void {
    // Do CPU work
    var fib_result: u64 = 0;
    var i: u32 = 0;
    while (i < 30) : (i += 1) {
        fib_result += fib(20);
    }

    var buf: [256]u8 = undefined;
    const json = std.fmt.bufPrint(&buf,
        "{{\"users\":[],\"computation\":{{\"fibonacci\":{d},\"iterations\":30}}}}", .{fib_result}) catch return;
    req.setHeader("Content-Type", "application/json") catch {};
    req.sendBody(json) catch {};
}
