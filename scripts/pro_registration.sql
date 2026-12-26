-- Earn Hourly registration. Job preferences, legacy certificates and existing
-- professional approvals are deliberately not migrated into new applications.
BEGIN;

CREATE TABLE IF NOT EXISTS pro_documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  mime text NOT NULL CHECK (mime IN ('image/jpeg','image/png','image/webp','application/pdf')),
  content bytea NOT NULL CHECK (octet_length(content) BETWEEN 1 AND 5242880),
  created_at timestamptz NOT NULL DEFAULT now(),
  attached boolean NOT NULL DEFAULT false,
  UNIQUE (owner_id, id)
);
CREATE INDEX IF NOT EXISTS pro_documents_drafts ON pro_documents(created_at) WHERE NOT attached;

CREATE TABLE IF NOT EXISTS pro_registrations (
  user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  revision uuid NOT NULL DEFAULT gen_random_uuid(),
  full_name text NOT NULL CHECK (char_length(trim(full_name)) BETWEEN 1 AND 100),
  location text NOT NULL CHECK (char_length(trim(location)) BETWEEN 1 AND 500),
  photo_url text,
  bio text NOT NULL,
  identity_type text NOT NULL CHECK (identity_type IN ('AADHAAR','PAN','DRIVING_LICENCE','VOTER_ID')),
  identity_document_id uuid,
  rejection_reason text,
  submitted_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (user_id, identity_document_id) REFERENCES pro_documents(owner_id, id),
  CHECK (identity_document_id IS NOT NULL OR identity_type='AADHAAR')
);

-- Existing installations have a generated check that requires a nonempty bio.
-- Replace it once, without rewriting saved introductions or revalidating on replay.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT FROM pg_constraint
    WHERE conrelid = 'pro_registrations'::regclass AND conname = 'pro_registrations_bio_max_length'
  ) THEN
    ALTER TABLE pro_registrations
      DROP CONSTRAINT IF EXISTS pro_registrations_bio_check,
      ALTER COLUMN bio SET DEFAULT '',
      ADD CONSTRAINT pro_registrations_bio_max_length CHECK (char_length(trim(bio)) <= 250);
  END IF;
END $$;

ALTER TABLE professional_skills ADD COLUMN IF NOT EXISTS document_ids uuid[] NOT NULL DEFAULT '{}';
ALTER TYPE professional_skills_status_enum ADD VALUE IF NOT EXISTS 'DOCUMENTS_REQUIRED';

-- Before job-level review an empty activation list meant all approved jobs.
-- Convert it exactly once. A new user can explicitly deactivate every job.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT FROM pg_attribute
    WHERE attrelid = 'professional_skills'::regclass AND attname = 'review_note' AND NOT attisdropped
  ) THEN
    ALTER TABLE professional_skills ADD COLUMN review_note text;
    UPDATE worker_profiles w SET "activeSkills" = COALESCE((
        SELECT string_agg(ps.name, ',' ORDER BY ps."createdAt", ps.name)
        FROM professional_skills ps
        JOIN talent_profiles tp ON tp.id = ps."talentProfileId"
        WHERE tp."userId" = w."userId" AND ps.status = 'APPROVED'
      ), '')
      WHERE w."verificationStatus" = 'VERIFIED' AND COALESCE(w."activeSkills", '') = ''
        AND EXISTS (SELECT FROM pro_registrations WHERE user_id = w."userId");
  END IF;
END $$;

REVOKE ALL ON pro_documents, pro_registrations FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT FROM pg_roles WHERE rolname='gixbee_app') THEN
    GRANT SELECT, INSERT, UPDATE, DELETE ON pro_documents, pro_registrations TO gixbee_app;
  END IF;
END $$;

COMMIT;
