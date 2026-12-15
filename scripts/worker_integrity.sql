-- The normal dispatch path uses Redis GEOSEARCH. When its index is cold,
-- restrict the SQL fallback to a nearby box before checking fresh live data.
CREATE INDEX IF NOT EXISTS "IDX_worker_profiles_active_coords"
  ON worker_profiles ("lastLat", "lastLng") WHERE "isActive";

-- Reconcile prior rejections. Never infer approval or bring a worker online.
BEGIN;
UPDATE users u SET "isVerified" = false, "approvalStatus" = 'REJECTED', "updatedAt" = now()
  FROM worker_profiles w
  WHERE w."userId" = u.id AND w."verificationStatus" = 'REJECTED'
    AND (u."isVerified" OR u."approvalStatus" = 'APPROVED');
UPDATE worker_profiles w SET "isActive" = false, "updatedAt" = now()
  FROM users u
  WHERE w."userId" = u.id AND w."isActive"
    AND (w."verificationStatus" <> 'VERIFIED' OR w."strikeCount" >= 3 OR u."approvalStatus" <> 'APPROVED');
COMMIT;
