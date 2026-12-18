WITH restored AS (
    UPDATE user_access_restrictions
    SET ended_at=statement_timestamp()
    WHERE user_id=$1 AND scope=ANY($2) AND ended_at IS NULL
      AND (expires_at IS NULL OR expires_at>statement_timestamp())
    RETURNING *
)
INSERT INTO user_access_audit
    (restriction_id,user_id,scope,admin_id,action,previous_status,new_status,
     reason,remarks,restriction_type,starts_at,expires_at,created_at)
SELECT id,user_id,scope,$3,'restore','blocked','enabled',
       reason,$4,restriction_type,starts_at,expires_at,ended_at
FROM restored;
