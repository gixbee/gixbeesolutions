-- Only for the private database selected by setup-database.cjs.
\set ON_ERROR_STOP on
SELECT current_database() ~ '^gixbee_contract_[a-z0-9_]+$'
  AND inet_server_addr() = '127.0.0.1'::inet AS local_contract_db \gset
\if :local_contract_db
\else
  DO $$ BEGIN RAISE EXCEPTION 'Expected a local contract database'; END $$;
\endif

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
\ir ../../scripts/azure_bootstrap_schema.sql
\ir ../../scripts/azure_pro_tables.sql
\ir ../../scripts/azure_seed_masters.sql
\ir ../../scripts/azure_remaining_schema.sql
\ir ../../scripts/azure_admin_staff.sql
\ir ../../scripts/azure_system_logs.sql
\ir ../../scripts/marketplace_migrate_events_rentals.sql
\ir ../../scripts/marketplace_migrate_remainder.sql
\ir ../../scripts/hiring_business_profile.sql
\ir ../../scripts/hiring_needs_changes.sql
\ir ../../scripts/matching_engine.sql
\ir ../../scripts/rental_item_listing_controls.sql

-- Upgrades in the same order as milesweb_sync_and_deploy.sh.
\ir ../../scripts/azure_hiring_migrations.sql
\ir ../../scripts/cache_versions.sql
\ir ../../scripts/master_data_audit.sql
\ir ../../scripts/azure_hall_migrations.sql
\ir ../../scripts/availability_intervals.sql
\ir ../../scripts/azure_event_quote_milestones.sql
\ir ../../scripts/azure_event_delivery_payments.sql
\ir ../../scripts/event_catalogue_service_types.sql
\ir ../../scripts/v147_gaps.sql
\ir ../../scripts/platform_payment_plans.sql
\ir ../../scripts/account_profile_setup.sql
\ir ../../scripts/hiring_no_response_credit.sql
\ir ../../scripts/booking_offer_recipients.sql
\ir ../../scripts/outbox_leases.sql
\ir ../../scripts/arch_fixes_v1.sql
\ir ../../scripts/booking_delivery_guards.sql
\ir ../../scripts/booking_maintenance.sql
\ir ../../scripts/hiring_checkout_expiry.sql
\ir ../../scripts/address_locations.sql
\ir ../../scripts/instant_booking_requests.sql
\ir ../../scripts/session_notifications.sql
\ir ../../scripts/worker_integrity.sql
\ir ../../scripts/private_business_documents.sql
\ir ../../scripts/business_ownership_transfers.sql
\ir ../../scripts/instant_skill_mapping.sql
\ir ../../scripts/earn_hourly_directory.sql
\ir ../../scripts/pro_registration.sql
\ir ../../scripts/advertisements.sql
\ir ../../scripts/job_seeker_directory.sql
\ir ../../scripts/instant_job_dispatch.sql
\ir ../../scripts/job_profile_availability.sql
\ir ../../scripts/job_board_applications.sql
\ir ../../scripts/hiring_offer_restrictions.sql
\ir ../../scripts/user_journeys.sql
\ir ../../scripts/user_access_control.sql
\ir ../../scripts/shop_subscriptions.sql
\ir ../../scripts/shop_coupon_coins.sql
\ir ../../scripts/service_subscriptions.sql
\ir ../../scripts/job_chats.sql
\ir ../../scripts/job_chat_moderation.sql
\ir ../../scripts/job_chat_safety.sql
\ir ../../scripts/rental_booking_terms.sql
\ir ../../scripts/rental_calendar.sql
\ir ../../scripts/rental_business_details.sql
\ir ../../scripts/business_verification_categories.sql
\ir ../../scripts/business_verification.sql
