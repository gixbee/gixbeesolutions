#!/bin/bash
set -euo pipefail
ROOT=/root/gixbeesolutions
ARCHIVE=/tmp/gixbee-milesweb.tgz
exec 9>/root/.gixbee-release.lock
flock -n 9 || { echo "Another release is already in progress." >&2; exit 1; }

rm -rf /root/gixbeesolutions_new
mkdir -p /root/gixbeesolutions_new
tar -xzf "$ARCHIVE" -C /root/gixbeesolutions_new

mkdir -p /root/gixbeesolutions_new/deploy
if [[ -f "$ROOT/deploy/.env" ]]; then cp -p "$ROOT/deploy/.env" /root/gixbeesolutions_new/deploy/.env;
elif [[ -f "$ROOT/backend/.env" ]]; then cp -p "$ROOT/backend/.env" /root/gixbeesolutions_new/deploy/.env; fi
if [[ -f "$ROOT/deploy/firebase-service-account.json" ]]; then cp -p "$ROOT/deploy/firebase-service-account.json" /root/gixbeesolutions_new/deploy/firebase-service-account.json;
elif [[ -f "$ROOT/backend/firebase-service-account.json" ]]; then cp -p "$ROOT/backend/firebase-service-account.json" /root/gixbeesolutions_new/deploy/firebase-service-account.json; fi
if [[ -f "$ROOT/.env" ]]; then cp -p "$ROOT/.env" /root/gixbeesolutions_new/.env; fi

# HTTPS production overlay only when TLS + runtime DB secrets are ready.
# Otherwise keep HTTP :3000 so MilesWeb stays deployable before cutover.
ROOT_ENV_CANDIDATE=/root/gixbeesolutions_new/.env
use_tls=0
if [[ -f "$ROOT_ENV_CANDIDATE" ]] \
  && grep -qE '^GIXBEE_API_HOST=[^[:space:]]+' "$ROOT_ENV_CANDIDATE" \
  && grep -qE '^GIXBEE_ADMIN_HOST=[^[:space:]]+' "$ROOT_ENV_CANDIDATE" \
  && grep -qE '^GIXBEE_TLS_CERT_DIR=[^[:space:]]+' "$ROOT_ENV_CANDIDATE" \
  && grep -qE '^GIXBEE_APP_DATABASE_URL=[^[:space:]]+' "$ROOT_ENV_CANDIDATE" \
  && grep -qE '^GIXBEE_APP_DB_PASSWORD=[^[:space:]]+' "$ROOT_ENV_CANDIDATE" \
  && grep -qE '^GIXBEE_DB_ADMIN_PASSWORD=[^[:space:]]+' "$ROOT_ENV_CANDIDATE"; then
  cert_dir=$(sed -n 's/^GIXBEE_TLS_CERT_DIR=//p' "$ROOT_ENV_CANDIDATE" | head -1 | tr -d '\r')
  if [[ "$cert_dir" == /* && -s "$cert_dir/fullchain.pem" && -s "$cert_dir/privkey.pem" ]] \
    && openssl x509 -in "$cert_dir/fullchain.pem" -checkend 0 -noout; then
    cert_key=$(openssl x509 -in "$cert_dir/fullchain.pem" -pubkey -noout)
    private_key=$(openssl pkey -in "$cert_dir/privkey.pem" -pubout)
    api_host=$(sed -n 's/^GIXBEE_API_HOST=//p' "$ROOT_ENV_CANDIDATE" | head -1 | tr -d '\r')
    admin_host=$(sed -n 's/^GIXBEE_ADMIN_HOST=//p' "$ROOT_ENV_CANDIDATE" | head -1 | tr -d '\r')
    if [[ "$cert_key" == "$private_key" && "$api_host" != "$admin_host" \
      && "$api_host" =~ ^[A-Za-z0-9.-]+$ && "$admin_host" =~ ^[A-Za-z0-9.-]+$ ]]; then
      if openssl verify -purpose sslserver -verify_hostname "$api_host" \
           -untrusted "$cert_dir/fullchain.pem" "$cert_dir/fullchain.pem" >/dev/null 2>&1 \
        && openssl verify -purpose sslserver -verify_hostname "$admin_host" \
           -untrusted "$cert_dir/fullchain.pem" "$cert_dir/fullchain.pem" >/dev/null 2>&1; then
        use_tls=1
      fi
    fi
  fi
fi

release_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
backup_root="${ROOT}.bak.${release_id}"
rollback_dir=/root/gixbee-release-backups
install -d -m 0700 "$rollback_dir"
umask 077

declare -a previous_names=() previous_tags=()
previous_tls=0
for service in backend_rust admin api_balancer; do
  container=$(docker ps --filter label=com.docker.compose.project=gixbeesolutions \
    --filter "label=com.docker.compose.service=$service" --format '{{.ID}}' | sed -n '1p')
  [[ -n "$container" ]] || continue
  if [[ "$service" == api_balancer ]]; then
    if docker port "$container" 443/tcp >/dev/null 2>&1; then previous_tls=1; fi
    continue
  fi
  image_name=$(docker inspect --format '{{.Config.Image}}' "$container")
  image_id=$(docker inspect --format '{{.Image}}' "$container")
  backup_tag="gixbee-rollback/$service:$release_id"
  # Containers can keep a deleted image digest after prune; fall back to the
  # named tag or commit the running container so rollback still has a snapshot.
  if docker image inspect "$image_id" >/dev/null 2>&1; then
    docker image tag "$image_id" "$backup_tag"
  elif docker image inspect "$image_name" >/dev/null 2>&1; then
    docker image tag "$image_name" "$backup_tag"
  else
    docker commit "$container" "$backup_tag" >/dev/null
  fi
  previous_names+=("$image_name")
  previous_tags+=("$backup_tag")
done

snapshot="$rollback_dir/${release_id}.dump"

rollback_release() {
  local release_error=$?
  trap - ERR
  set +e
  for index in "${!previous_names[@]}"; do
    docker image tag "${previous_tags[$index]}" "${previous_names[$index]}"
  done
  if [[ -d "$backup_root" ]]; then
    if [[ -d "$ROOT" ]]; then mv "$ROOT" "${ROOT}.failed.${release_id}"; fi
    if mv "$backup_root" "$ROOT"; then
      cd "$ROOT" || exit "$release_error"
      previous=(docker compose --project-name gixbeesolutions -f docker-compose.yml)
      if [[ "$previous_tls" -eq 1 ]]; then
        previous+=(--env-file "$ROOT/.env" -f docker-compose.production.yml)
      fi
      if "${previous[@]}" up -d --no-build --wait --wait-timeout 180 \
          --scale backend_rust=2 backend_rust admin api_balancer; then
        echo "Previous application release restored." >&2
      else
        echo "Previous release failed its health check; inspect Docker services." >&2
      fi
    fi
  fi
  if [[ -f "$snapshot" ]]; then
    echo "Database backup: $snapshot. Review migration effects before restoring it." >&2
  fi
  exit "$release_error"
}

trap rollback_release ERR

if [[ "$use_tls" -eq 1 ]]; then
  echo "Deploy mode: HTTPS production overlay"
  staged=(docker compose --project-name gixbeesolutions --env-file "$ROOT_ENV_CANDIDATE"
    -f /root/gixbeesolutions_new/docker-compose.yml -f /root/gixbeesolutions_new/docker-compose.production.yml)
  "${staged[@]}" config --quiet
  docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 \
    -f - < /root/gixbeesolutions_new/scripts/runtime_database_role.sql
  "${staged[@]}" build backend_rust admin
  "${staged[@]}" run --rm --no-deps -T backend_rust /app/gixbee-backend --check-config
  docker exec gixbee_postgres pg_dump -U postgres -d gixbee_db -Fc > "$snapshot.tmp"
  docker exec -i gixbee_postgres pg_restore --list < "$snapshot.tmp" >/dev/null
  mv "$snapshot.tmp" "$snapshot"
else
  echo "Deploy mode: HTTP base compose (TLS/DB role env not ready)"
  docker compose -f /root/gixbeesolutions_new/docker-compose.yml config --quiet
fi

if [[ -d "$ROOT" ]]; then mv "$ROOT" "$backup_root"; fi
mv /root/gixbeesolutions_new "$ROOT"
cd "$ROOT"
if [[ "$use_tls" -eq 1 ]]; then
  compose=(docker compose --project-name gixbeesolutions --env-file "$ROOT/.env"
    -f docker-compose.yml -f docker-compose.production.yml)
else
  compose=(docker compose --project-name gixbeesolutions -f docker-compose.yml)
fi

sed -i 's/\r$//' scripts/milesweb_sync_and_deploy.sh scripts/azure_hiring_migrations.sql scripts/cache_versions.sql scripts/master_data_audit.sql scripts/azure_hall_migrations.sql scripts/availability_intervals.sql scripts/azure_event_quote_milestones.sql scripts/azure_event_delivery_payments.sql scripts/event_catalogue_service_types.sql scripts/v147_gaps.sql 2>/dev/null || true
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/azure_hiring_migrations.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/cache_versions.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/master_data_audit.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/azure_hall_migrations.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/availability_intervals.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/azure_event_quote_milestones.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/azure_event_delivery_payments.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/event_catalogue_service_types.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/v147_gaps.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/platform_payment_plans.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/account_profile_setup.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/hiring_no_response_credit.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/booking_offer_recipients.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/outbox_leases.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/arch_fixes_v1.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/booking_delivery_guards.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/booking_maintenance.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/hiring_checkout_expiry.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/address_locations.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/instant_booking_requests.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/session_notifications.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/worker_integrity.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/business_ownership_transfers.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/instant_skill_mapping.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/earn_hourly_directory.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/pro_registration.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/advertisements.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/job_seeker_directory.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/instant_job_dispatch.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/job_profile_availability.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/job_board_applications.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/hiring_offer_restrictions.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/user_journeys.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/user_access_control.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/shop_subscriptions.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/shop_coupon_coins.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/service_subscriptions.sql
for migration in job_chats job_chat_moderation job_chat_safety rental_booking_terms rental_calendar rental_business_details; do
  docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < "scripts/$migration.sql"
done
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/business_verification_categories.sql
docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/business_verification.sql
if [[ -f scripts/private_business_documents.sql ]]; then
  docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/private_business_documents.sql
fi
if [[ "$use_tls" -eq 1 ]]; then
  docker exec -i gixbee_postgres psql -U postgres -d gixbee_db -v ON_ERROR_STOP=1 -f - < scripts/runtime_database_role.sql
fi
echo SCHEMA_OK

if [[ "$use_tls" -ne 1 ]]; then
  "${compose[@]}" build backend_rust admin
fi
"${compose[@]}" up -d --wait --wait-timeout 180 --scale backend_rust=2 backend_rust admin api_balancer

if [[ "$use_tls" -eq 1 ]]; then
  api_host=$(sed -n 's/^GIXBEE_API_HOST=//p' "$ROOT/.env" | head -1 | tr -d '\r')
  admin_host=$(sed -n 's/^GIXBEE_ADMIN_HOST=//p' "$ROOT/.env" | head -1 | tr -d '\r')
  check_https() {
    local host="$1" path="$2" status attempt
    for attempt in 1 2 3 4 5; do
      if status=$(curl --silent --show-error --max-time 10 \
        --resolve "$host:443:127.0.0.1" --output /dev/null --write-out '%{http_code}' "https://$host$path") &&
        [[ "$status" == 200 ]]; then
        return 0
      fi
      if [[ "$attempt" != 5 ]]; then sleep 2; fi
    done
    echo "HTTPS check failed for $host$path (HTTP $status)" >&2
    return 1
  }
  check_https "$api_host" /readyz
  check_https "$admin_host" /
  check_https "$api_host" '/socket.io/?EIO=4&transport=polling'
else
  for attempt in 1 2 3 4 5; do
    if curl --silent --show-error --max-time 10 --output /dev/null --write-out '%{http_code}' \
      http://127.0.0.1:3000/readyz | grep -q '^200$'; then
      break
    fi
    if [[ "$attempt" == 5 ]]; then
      echo "HTTP /readyz check failed on :3000" >&2
      exit 1
    fi
    sleep 2
  done
fi
"${compose[@]}" ps
trap - ERR
echo DEPLOY_OK
