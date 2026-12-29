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

ALTER TABLE user_notifications
    ADD COLUMN IF NOT EXISTS audience text,
    ADD COLUMN IF NOT EXISTS application_id uuid;

-- A live interest is the application. A request, job post or notification
-- identifies a different record and must never be substituted for it.
CREATE OR REPLACE FUNCTION notification_application_id(data jsonb)
RETURNS uuid LANGUAGE sql STABLE PARALLEL SAFE AS $$
    SELECT CASE WHEN pg_input_is_valid(target, 'uuid') THEN target::uuid END
    FROM (SELECT CASE
              WHEN data->>'type' = 'hiring_progress'
                  THEN COALESCE(data->>'applicationId', data->>'interestId')
              WHEN data->>'type' IN ('hiring_status', 'board_application')
                  THEN data->>'applicationId'
          END AS target) link
    WHERE data->>'audience' = 'candidate'
$$;

INSERT INTO user_notifications (event_id, user_id, created_at, kind, title, body)
SELECT o.id, u.id, o."createdAt", COALESCE(o.payload->'data'->>'type', 'marketplace'),
       o.payload->>'title', o.payload->>'body'
FROM outbox_events o JOIN users u ON u.id::text = o.payload->>'userId'
WHERE o.type = 'marketplace.notify' AND o.payload->>'title' IS NOT NULL
    AND o.payload->>'body' IS NOT NULL
ON CONFLICT (event_id) DO NOTHING;

-- Only recover links from the original delivery for the same recipient.
-- If it has already expired, leave the notification without a target.
UPDATE user_notifications n
SET audience = o.payload->'data'->>'audience',
    application_id = notification_application_id(o.payload->'data')
FROM outbox_events o
WHERE o.id = n.event_id AND o.type = 'marketplace.notify'
    AND o.payload->>'userId' = n.user_id::text
    AND o.payload->'data'->>'type' = n.kind
    AND n.kind IN ('hiring_status', 'board_application', 'hiring_progress')
    AND n.application_id IS NULL
    AND o.payload->'data'->>'audience' IN ('candidate','employer')
    AND (n.audience IS NULL OR (n.audience = 'candidate'
         AND o.payload->'data'->>'audience' = 'candidate'
         AND notification_application_id(o.payload->'data') IS NOT NULL));
COMMIT;
