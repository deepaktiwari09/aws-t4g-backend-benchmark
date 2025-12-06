FROM rust:1.83-alpine AS builder

WORKDIR /app

RUN apk add --no-cache musl-dev

COPY Cargo.toml Cargo.lock* ./
RUN mkdir src && echo "fn main() {}" > src/main.rs
RUN cargo build --release 2>/dev/null || true
RUN rm -rf src

COPY src ./src
RUN touch src/main.rs && cargo build --release

FROM alpine:3.20

WORKDIR /app

RUN apk add --no-cache libgcc

COPY --from=builder /app/target/release/benchmark-rust-actix ./server

EXPOSE 3000

CMD ["./server"]
