-- Rental-only listing details. Verification files remain in private storage.
ALTER TABLE businesses ADD COLUMN IF NOT EXISTS rental_profile jsonb NOT NULL DEFAULT '{}'::jsonb;
