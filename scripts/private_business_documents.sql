CREATE TABLE IF NOT EXISTS business_verification_uploads (
  id uuid PRIMARY KEY,
  "ownerId" uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  mime text NOT NULL,
  content bytea NOT NULL,
  "createdAt" timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS private_legacy_upload_names (
  name text PRIMARY KEY
);

INSERT INTO private_legacy_upload_names (name)
SELECT DISTINCT split_part(split_part("documentUrl", '/uploads/', 2), '?', 1)
FROM businesses
WHERE "documentUrl" LIKE '%/uploads/%'
  AND split_part(split_part("documentUrl", '/uploads/', 2), '?', 1) <> ''
ON CONFLICT DO NOTHING;
