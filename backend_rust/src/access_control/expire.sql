-- Work in bounded batches on any number of API replicas. Record the true end
-- instant, even after downtime. Another restriction may have covered that instant.
WITH due AS (
    SELECT id FROM user_access_restrictions
    WHERE ended_at IS NULL AND expires_at<=now()
    ORDER BY expires_at LIMIT 500 FOR UPDATE SKIP LOCKED
), expired AS (
    UPDATE user_access_restrictions r SET ended_at=r.expires_at
    FROM due WHERE r.id=due.id RETURNING r.*
), logged AS (
    INSERT INTO user_access_audit
        (restriction_id,user_id,scope,admin_id,action,previous_status,new_status,
         reason,remarks,restriction_type,starts_at,expires_at,created_at)
    SELECT r.id,r.user_id,r.scope,'system','expire','blocked',
           CASE WHEN EXISTS (
               SELECT FROM user_access_restrictions other
               WHERE other.user_id=r.user_id AND other.scope=r.scope
                 AND other.starts_at<=r.expires_at
                 AND (other.ended_at IS NULL OR other.ended_at>r.expires_at)
                 AND (other.expires_at IS NULL OR other.expires_at>r.expires_at)
           ) THEN 'blocked' ELSE 'enabled' END,
           r.reason,NULL,r.restriction_type,r.starts_at,r.expires_at,r.expires_at
    FROM expired r
    RETURNING user_id
)
SELECT DISTINCT user_id FROM logged;
