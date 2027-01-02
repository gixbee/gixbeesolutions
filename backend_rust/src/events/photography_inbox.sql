-- Projection for the signed-in studio owner only. Never expose customer
-- contact details, another studio's quotes, files or payment references.
CASE WHEN b.status='VERIFIED' AND p.services ? 'PHOTOGRAPHY' AND 'PHOTOGRAPHY'=ANY($4)
THEN jsonb_build_object(
    'photographyDeclined',EXISTS (SELECT FROM event_photography_declines d
        WHERE d."planId"=p.id AND d."businessId"=$2),
    'customerName', CASE WHEN p."targetBusinessId"=$2 OR EXISTS (
        SELECT FROM event_quotes q WHERE q."planId"=p.id AND q."businessId"=$2
        AND q."serviceType"='PHOTOGRAPHY' AND q.status IN ('CONFIRMED','COMPLETED','CANCEL_REQUESTED'))
        THEN (SELECT u.name FROM users u WHERE u.id=p."customerId") END,
    'lastQuote', (SELECT jsonb_build_object(
        'id', q.id, 'status', q.status, 'amount', q.amount, 'expiresAt', q."expiresAt",
        'createdAt', q."createdAt", 'updatedAt', q."updatedAt", 'customerPaidAt', q."customerPaidAt",
        'refundPending', q.status='CANCELLED' AND q."cancellationRefund">0 AND q."vendorRefundSentAt" IS NULL,
        'refundAmount', q."cancellationRefund", 'vendorRefundSentAt', q."vendorRefundSentAt",
        'vendorReceivedAt', q."vendorReceivedAt", 'cancellationRequestedBy', q."cancellationRequestedBy",
        'advanceAmount', stats.advance, 'paymentCount', stats.payments,
        'paidAmount', CASE WHEN stats.payments > 0 THEN stats.paid
                           WHEN q."vendorReceivedAt" IS NOT NULL AND q."customerPaidAt" IS NOT NULL THEN q.amount
                           ELSE 0 END,
        'deliveryCount', stats.deliveries, 'deliveredCount', stats.delivered,
        'milestones', COALESCE(stats.stages,'[]'::jsonb))
      FROM event_quotes q CROSS JOIN LATERAL (
        SELECT max(m.amount) FILTER (WHERE kind='PAYMENT' AND m."position"=1) AS advance,
            count(*) FILTER (WHERE kind='PAYMENT') AS payments,
            COALESCE(sum(m.amount) FILTER (WHERE kind='PAYMENT' AND m."completedAt" IS NOT NULL),0) AS paid,
            count(*) FILTER (WHERE kind='DELIVERY') AS deliveries,
            count(*) FILTER (WHERE kind='DELIVERY' AND m."completedAt" IS NOT NULL) AS delivered,
            jsonb_agg(jsonb_build_object(
                'id',m.id,'label',m.label,'kind',m.kind,'position',m."position",'amount',m.amount,
                'dueAt',m."dueAt",'completedAt',m."completedAt",
                'customerAcknowledgedAt',m."customerAcknowledgedAt",
                'vendorAcknowledgedAt',m."vendorAcknowledgedAt",
                'reportStatus',(SELECT r.status FROM event_payment_reports r
                    WHERE r."milestoneId"=m.id ORDER BY r.version DESC LIMIT 1),
                'deliveryStatus',(SELECT r.status FROM event_delivery_revisions r
                    WHERE r."milestoneId"=m.id ORDER BY r.version DESC LIMIT 1))
                ORDER BY m.kind DESC,m."position") AS stages
        FROM event_quote_milestones m WHERE m."quoteId"=q.id
      ) stats
      WHERE q."planId"=p.id AND q."businessId"=$2 AND q."serviceType"='PHOTOGRAPHY'
      ORDER BY q.revision DESC, q."updatedAt" DESC LIMIT 1)
) ELSE '{}'::jsonb END
