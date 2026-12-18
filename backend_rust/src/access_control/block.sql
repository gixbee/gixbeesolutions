WITH added AS (
    INSERT INTO user_access_restrictions
        (user_id,scope,admin_id,remarks,reason,restriction_type,starts_at,expires_at)
    SELECT $1,scope,$3,$4,$5,$6,statement_timestamp(),
           statement_timestamp() + make_interval(mins => $7)
    FROM unnest($2::text[]) AS s(scope)
    RETURNING *
)
INSERT INTO user_access_audit
    (restriction_id,user_id,scope,admin_id,action,previous_status,new_status,
     reason,remarks,restriction_type,starts_at,expires_at,created_at)
SELECT a.id,a.user_id,a.scope,a.admin_id,'block',
       CASE WHEN EXISTS (
           SELECT FROM user_access_restrictions old
           WHERE old.user_id=a.user_id AND old.scope=a.scope AND old.ended_at IS NULL
             AND (old.expires_at IS NULL OR old.expires_at>a.starts_at)
       ) THEN 'blocked' ELSE 'enabled' END,
       'blocked',a.reason,a.remarks,a.restriction_type,a.starts_at,a.expires_at,a.starts_at
FROM added a;
