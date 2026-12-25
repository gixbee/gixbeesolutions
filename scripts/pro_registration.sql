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
  bio text NOT NULL CHECK (char_length(trim(bio)) BETWEEN 1 AND 250),
  identity_type text NOT NULL CHECK (identity_type IN ('AADHAAR','PAN','DRIVING_LICENCE','VOTER_ID')),
  identity_document_id uuid,
  rejection_reason text,
  submitted_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (user_id, identity_document_id) REFERENCES pro_documents(owner_id, id),
  CHECK (identity_document_id IS NOT NULL OR identity_type='AADHAAR')
);

ALTER TABLE professional_skills ADD COLUMN IF NOT EXISTS document_ids uuid[] NOT NULL DEFAULT '{}';

REVOKE ALL ON pro_documents, pro_registrations FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT FROM pg_roles WHERE rolname='gixbee_app') THEN
    GRANT SELECT, INSERT, UPDATE, DELETE ON pro_documents, pro_registrations TO gixbee_app;
  END IF;
END $$;

COMMIT;
