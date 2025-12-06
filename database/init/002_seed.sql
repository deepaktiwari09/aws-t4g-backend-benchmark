-- AWS t4g.nano Backend Benchmark - Seed Data
-- Generates: 1000 users, 5000 posts, 20000 comments

-- Insert 1000 users
INSERT INTO users (email, name, password_hash)
SELECT
    'user' || i || '@benchmark.test',
    'User ' || i,
    '$2a$10$' || md5(random()::text) || md5(random()::text)
FROM generate_series(1, 1000) AS i;

-- Insert 5000 posts (5 posts per user on average)
INSERT INTO posts (user_id, title, content, published)
SELECT
    u.id,
    'Post Title ' || i || ' - ' || substr(md5(random()::text), 1, 20),
    'This is the content of post number ' || i || '. ' ||
    repeat('Lorem ipsum dolor sit amet, consectetur adipiscing elit. ', (random() * 10 + 1)::int),
    random() > 0.3
FROM
    generate_series(1, 5000) AS i,
    (SELECT id, row_number() OVER () AS rn FROM users) AS u
WHERE u.rn = ((i - 1) % 1000) + 1;

-- Insert 20000 comments (4 comments per post on average)
INSERT INTO comments (post_id, user_id, content)
SELECT
    p.id,
    u.id,
    'Comment ' || i || ': ' ||
    CASE (random() * 5)::int
        WHEN 0 THEN 'Great post! I really enjoyed reading this.'
        WHEN 1 THEN 'Interesting perspective on this topic.'
        WHEN 2 THEN 'I have a different opinion on this matter.'
        WHEN 3 THEN 'Thanks for sharing this information.'
        WHEN 4 THEN 'Could you elaborate more on this point?'
        ELSE 'Nice work!'
    END
FROM
    generate_series(1, 20000) AS i,
    (SELECT id, row_number() OVER () AS rn FROM posts) AS p,
    (SELECT id, row_number() OVER () AS rn FROM users) AS u
WHERE
    p.rn = ((i - 1) % 5000) + 1
    AND u.rn = ((i * 7) % 1000) + 1;

-- Analyze tables for query optimization
ANALYZE users;
ANALYZE posts;
ANALYZE comments;

-- Output counts for verification
DO $$
DECLARE
    user_count INTEGER;
    post_count INTEGER;
    comment_count INTEGER;
BEGIN
    SELECT COUNT(*) INTO user_count FROM users;
    SELECT COUNT(*) INTO post_count FROM posts;
    SELECT COUNT(*) INTO comment_count FROM comments;
    RAISE NOTICE 'Seed complete: % users, % posts, % comments', user_count, post_count, comment_count;
END $$;
