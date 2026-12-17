, selected AS MATERIALIZED (
    SELECT b.id FROM matching m JOIN businesses b ON b.id = m.id
    WHERE b.status IN ('PENDING','NEEDS_CHANGES') AND ($9::text IS NULL OR b.status::text = $9)
      AND ($10::uuid[] IS NULL OR b.id = ANY($10))
    ORDER BY b.id FOR UPDATE OF b
), removed AS (
    DELETE FROM business_verification_assignments a USING selected s
    WHERE $11::uuid IS NULL AND a.business_id = s.id
      AND ($7 IS NULL OR a.team_id = $7)
    RETURNING a.business_id
), assigned AS (
    INSERT INTO business_verification_assignments (business_id, team_id, assigned_by)
    SELECT id, $11, $12 FROM selected WHERE $11 IS NOT NULL
    ON CONFLICT (business_id) DO UPDATE SET team_id = excluded.team_id,
        assigned_by = excluded.assigned_by, assigned_at = now()
    WHERE NOT $8 AND ($7 IS NULL OR business_verification_assignments.team_id = $7)
    RETURNING business_id
)
SELECT jsonb_build_object('assigned', (SELECT count(*) FROM removed) + (SELECT count(*) FROM assigned))
