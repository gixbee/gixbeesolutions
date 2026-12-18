-- Deliberate projection. Neither OTP, identity document nor precise worker
-- coordinates are visible to an administrator.
SELECT jsonb_build_object(
    'id', b.id, 'type', b.type, 'status', b.status, 'version', b."dispatchVersion",
    'customer', jsonb_build_object('id', cu.id, 'name', cu.name,
        'phoneNumber', CASE WHEN $2 THEN cu."phoneNumber" END),
    'operatorId', b."operatorId",
    'operator', CASE WHEN op.id IS NOT NULL THEN jsonb_build_object('id', op.id, 'name', op.name) END,
    'skill', b.skill, 'subSkillIds', b."subSkillIds",
    'subSkills', ARRAY(SELECT m.label FROM unnest(b."subSkillIds") WITH ORDINALITY AS choices(id, rank)
                        JOIN master_entries m ON m.id = choices.id AND m.type='PRO_SUB_SKILL'
                        ORDER BY rank),
    'description', b.description, 'serviceLocation', b."serviceLocation",
    'serviceLat', b."serviceLat", 'serviceLng', b."serviceLng",
    'onSiteContact', CASE WHEN $2 AND jsonb_typeof(b."onSiteContact") = 'object' THEN
        jsonb_build_object('name', b."onSiteContact"->>'name', 'relation', b."onSiteContact"->>'relation',
                           'phone', b."onSiteContact"->>'phone') END,
    'preferredLanguages', ARRAY(SELECT trim(lang) FROM unnest(string_to_array(b."preferredLanguages",',')) lang
                                WHERE trim(lang) <> ''),
    'amount', b.amount, 'totalAmount', b."totalAmount", 'paymentMethod', b."paymentMethod",
    'isPaid', b."isPaid", 'billingHours', b."billingHours", 'workedMinutes', b."workedMinutes",
    'petrolAmount', b."petrolAmount", 'createdAt', b."createdAt", 'scheduledAt', b."scheduledAt",
    'acceptedAt', b."acceptedAt" AT TIME ZONE 'UTC', 'arrivedAt', log.arrived,
    'startedAt', b."startedAt" AT TIME ZONE 'UTC', 'completedAt', b."completedAt" AT TIME ZONE 'UTC',
    'disputedAt', b."disputedAt", 'disputeResolvedAt', b."disputeResolvedAt",
    'cancellationReason', b."cancellationReason", 'history', log.events
) AS detail, b."operatorId", b.skill, b.status::text AS stage, b."cancelRequestedAt" IS NOT NULL AS pending,
   b."isPaid" OR b."startedAt" IS NOT NULL OR b."workerPaidConfirmed" OR b."customerPaidConfirmed" AS locked
FROM bookings b
JOIN users cu ON cu.id = b."customerId"
LEFT JOIN users op ON op.id = b."operatorId"
CROSS JOIN LATERAL (
    SELECT max(h.created_at) FILTER (WHERE h.action = 'ARRIVED') AS arrived,
           coalesce(jsonb_agg(jsonb_build_object(
               'action', h.action, 'fromStatus', h.from_status, 'toStatus', h.to_status,
               'workerName', w.name, 'previousWorkerName', prev.name,
               'actor', h.actor, 'reason', h.reason, 'createdAt', h.created_at
           ) ORDER BY h.version DESC), '[]'::jsonb) AS events
    FROM booking_dispatch_history h
    LEFT JOIN users w ON w.id = h.worker_id
    LEFT JOIN users prev ON prev.id = h.previous_worker_id
    WHERE h.booking_id = b.id
) log
WHERE b.id=$1 AND b.type='INSTANT'
