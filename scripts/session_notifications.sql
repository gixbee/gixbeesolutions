-- A device registration belongs to one account. Ambiguous legacy registrations
-- are deliberately dropped and get bound by the next signed-in device sync.
BEGIN;
UPDATE users SET "fcmToken" = NULL
WHERE btrim("fcmToken") = '' OR "fcmToken" IN (
    SELECT "fcmToken" FROM users WHERE "fcmToken" IS NOT NULL
    GROUP BY "fcmToken" HAVING COUNT(*) > 1
);
CREATE UNIQUE INDEX IF NOT EXISTS users_device_registration
    ON users ("fcmToken") WHERE "fcmToken" IS NOT NULL;

-- Outbox rows expire after 30 days. Keep the user-facing copy independent of
-- retries, push availability, and outbox maintenance.
CREATE TABLE IF NOT EXISTS user_notifications (
    event_id uuid PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    created_at timestamptz NOT NULL,
    kind text NOT NULL,
    title text NOT NULL,
    body text NOT NULL
);
CREATE INDEX IF NOT EXISTS notifications_by_recipient
    ON user_notifications (user_id, created_at DESC, event_id DESC);

INSERT INTO user_notifications (event_id, user_id, created_at, kind, title, body)
SELECT o.id, u.id, o."createdAt", COALESCE(o.payload->'data'->>'type', 'marketplace'),
       o.payload->>'title', o.payload->>'body'
FROM outbox_events o JOIN users u ON u.id::text = o.payload->>'userId'
WHERE o.type = 'marketplace.notify' AND o.payload->>'title' IS NOT NULL
    AND o.payload->>'body' IS NOT NULL
ON CONFLICT (event_id) DO NOTHING;
COMMIT;
