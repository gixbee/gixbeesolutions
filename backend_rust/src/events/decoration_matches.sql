-- Match the same active catalogue entry on occasion and net price before
-- paging vendors. Like DecorSearch, accept packages without legacy metadata.
(
  item->'addon' IS DISTINCT FROM 'true'::jsonb
  AND jsonb_typeof(item->'id') = 'string'
  AND jsonb_typeof(item->'price') = 'number'
  AND (
    (item->>'kind' = 'ITEM' AND $8::bigint = 0 AND $9::bigint IS NULL)
    OR (
      item->>'kind' = 'PACKAGE'
      AND (
        $6::text IS NULL OR item->>'packageCategory' IS NULL
        OR (item->>'packageCategory' = $6 AND
            CASE WHEN $6 = 'wedding' THEN item->>'community'
                 ELSE item->>'otherFunctionType' END = $7::text)
      )
      AND item->'price' >= to_jsonb($8::bigint)
      AND ($9 IS NULL OR item->'price' <= to_jsonb($9::bigint))
    )
  )
)
