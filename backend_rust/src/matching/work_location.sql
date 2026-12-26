-- Shared by ranking, invitation insertion and live-offer checks. The caller
-- supplies the opening's mode_applicable, modes, place_id and normalized place_text.
LEFT JOIN talent_profiles t ON t."userId" = p."userId"
CROSS JOIN LATERAL (
  SELECT hiring_profile_modes(p, t) AS modes
) candidate_modes
CROSS JOIN LATERAL (
  -- Hidden historical REMOTE choices must never bypass physical location checks.
  SELECT opening.mode_applicable AND 'REMOTE' = ANY(opening.modes)
         AND 'REMOTE' = ANY(candidate_modes.modes) AS remote
) shared_mode
JOIN LATERAL (
  SELECT min(place.priority) AS priority
  -- Some older profiles have details but only a primary catalogue place.
  -- Never borrow the mirrored talent location from a different job.
  FROM jsonb_array_elements(CASE
    WHEN jsonb_typeof(p."seekerDetails"->'locations') = 'array'
         AND p."seekerDetails"->'locations' <> '[]'::jsonb THEN p."seekerDetails"->'locations'
    WHEN p."seekerDetails" IS NOT NULL AND p."locationId" IS NOT NULL THEN
      jsonb_build_array(jsonb_build_object('id',p."locationId",'label',p."preferredLocation"))
    ELSE '[]'::jsonb END)
    WITH ORDINALITY AS place(item, priority)
  JOIN hiring_locations cand ON cand.id = place.item->>'id'
  LEFT JOIN hiring_locations req ON req.id = opening.place_id
  WHERE NOT shared_mode.remote AND (
        (opening.place_id IS NULL AND (
         opening.place_text = '' OR POSITION(opening.place_text IN LOWER(place.item->>'label')) > 0
     ))
     OR req.id = cand.id
     OR (p."seekerDetails"->>'travelRadiusKm' IS NULL AND req."districtId" IS NOT NULL AND req."districtId" = cand."districtId")
     OR (req.lat IS NOT NULL AND req.lng IS NOT NULL
         AND cand.lat IS NOT NULL AND cand.lng IS NOT NULL
         AND sin(radians(req.lat)) * sin(radians(cand.lat))
             + cos(radians(req.lat)) * cos(radians(cand.lat)) * cos(radians(req.lng - cand.lng))
             >= cos(least(pi(), COALESCE((p."seekerDetails"->>'travelRadiusKm')::integer, 25) / 6371.0)))
  )
) ranked ON (NOT opening.mode_applicable OR opening.modes && candidate_modes.modes)
  AND (
    shared_mode.remote
    OR (p."seekerDetails" IS NOT NULL AND ranked.priority IS NOT NULL)
    OR (p."seekerDetails" IS NULL AND ((
      opening.place_id IS NOT NULL AND (
        p."locationId" = opening.place_id OR t."locationId" = opening.place_id
        OR EXISTS (
          SELECT 1 FROM hiring_locations req
          JOIN hiring_locations cand ON cand.id = COALESCE(p."locationId", t."locationId")
          WHERE req.id = opening.place_id AND req."districtId" IS NOT NULL AND req."districtId" = cand."districtId"
        )
        OR EXISTS (
          SELECT 1 FROM hiring_locations req
          JOIN hiring_locations cand ON cand.id = COALESCE(p."locationId", t."locationId")
          WHERE req.id = opening.place_id AND req.lat IS NOT NULL AND req.lng IS NOT NULL
            AND cand.lat IS NOT NULL AND cand.lng IS NOT NULL
            AND sin(radians(req.lat)) * sin(radians(cand.lat))
                + cos(radians(req.lat)) * cos(radians(cand.lat)) * cos(radians(req.lng - cand.lng))
                >= cos(least(pi(), COALESCE(t."travelRadiusKm", 25) / 6371.0))
        )
        OR (
          COALESCE(NULLIF(p."locationId", ''), NULLIF(t."locationId", '')) IS NULL
          AND t.lat IS NOT NULL AND t.lng IS NOT NULL
          AND EXISTS (
            SELECT 1 FROM hiring_locations req
            WHERE req.id = opening.place_id AND req.lat IS NOT NULL AND req.lng IS NOT NULL
              AND sin(radians(req.lat)) * sin(radians(t.lat))
                  + cos(radians(req.lat)) * cos(radians(t.lat)) * cos(radians(req.lng - t.lng))
                  >= cos(least(pi(), COALESCE(t."travelRadiusKm", 25) / 6371.0))
          )
        )
      )
    )
    OR (
      opening.place_id IS NULL AND (
        opening.place_text = ''
        OR POSITION(opening.place_text IN LOWER(COALESCE(p."preferredLocation",''))) > 0
        OR POSITION(opening.place_text IN LOWER(COALESCE(t."addressText",''))) > 0
      )
    )))
  )
