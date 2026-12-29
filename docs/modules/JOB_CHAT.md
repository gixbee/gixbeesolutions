# Find a Job and Hire Employee chat

Both participants open the same text conversation from an accepted interest or submitted job-board application. The database records the candidate, employer, position, employer display name, acceptance and deletion time. The API verifies the source record, current business owner, direct-employer verification, consent, account and module access on every read. Employer operators do not inherit a chat. A rejected application is read-only. Withdrawal or an ownership change removes access.

## Retention

- Live interests use the recorded response time. A job-board application uses its submission time. A fresh submission after withdrawal gets a separate identity. Repeating a request, sending messages and reviewing a report preserve the first deadline.
- The database computes the cutoff at exactly 2,160 hours after acceptance. Display is in IST on both clients. Participant and moderation reads, inbox previews and sends stop at the deadline even if the maintenance worker is down.
- The matching scheduler runs on startup and every 30 seconds. Replicas lock disjoint batches. A delete trigger also protects covered messages on early account deletion. The ordinary messages table loses expired chat content. A separate table without application-role read access holds only records subject to a preservation requirement. There is no archive retrieval endpoint.
- An open report alone does not extend chat retention. Staff with the Chat reports permission can inspect pre-report messages on an open case before expiry. Reads and decisions are audited. Only a super admin can record or release a finite preservation order. Record the authority, reason and end time before deletion. Where the Intermediary Rules require preservation following removal or disablement, retain the applicable evidence for 180 days or any longer required period. Review expiring orders before the cutoff.
- Closed reports and their review history have a 180-day cleanup window subject to holds and longer statutory requirements. The statutory rule in `job_chat_statutory_until` is configured for one calendar year from processing for covered messages and reviews from 13 May 2027 IST. Confirm the scope, commencement, retention of related logs and provider backups with legal and operations before launch. Restore procedures must run the expiry sweep before exposing restored data.

## User controls

Applications, Invites and Application Progress show the same confirmation sheet for a pending employer request. Only Confirm & Share submits the candidate’s consent. The server checks the candidate, job, current request revision, block state and deadline. An application update invalidates a stale confirmation. A direct job-board application can still include the candidate’s explicit opt-in at submission.

The chat APIs never populate either account phone number. The composer and server require confirmation for text with ten or more ASCII digits. This warning covers common number formats. A user block stops direct messages between the pair across jobs, bookings and events, in both directions. Only the person who placed a block can remove it. A report can still be filed while blocked.

Use **Messages → Blocked users** to remove a block even if the original application or chat has expired. The list belongs to the signed-in user. Removing a block leaves any reciprocal block, job permissions and deletion deadline intact. Interview and offer details follow the chat access check. Application history records only fields relevant to the action.

## Rollout

1. Review the policy text and appoint a Grievance Officer. Set the Flutter build defines `GIXBEE_GRIEVANCE_OFFICER` and `GIXBEE_GRIEVANCE_EMAIL` to public contact details. Publish those details on the public site too. In-app privacy complaints go to Support. Assign staff to monitor both Support and Chat reports. Establish acknowledgement within 24 hours and resolution within seven days, with expedited handling for categories that have shorter deadlines.
2. Use a disposable PostgreSQL contract database to test migrations, application and chat contracts. Run the Flutter and admin tests from the project checks workflow. Verify encrypted transport and restricted database and backup access. Do not use live accounts to test abuse reports or retention.
3. Drain older API instances before migrating. The previous pair-only API cannot safely read job-scoped rows. Apply `job_chats.sql`, `job_chat_moderation.sql`, `job_chat_safety.sql` in order after the job-board and access-control migrations, then apply `runtime_database_role.sql`. Start the updated API and scheduler together. Ship the updated clients. Old clients cannot send job messages using a peer ID alone.
4. Check backlog and legacy classification without printing message text.

```sql
SELECT count(*) AS expired_messages
FROM messages m JOIN job_chats c ON c.id = m."jobChatId"
WHERE c.delete_at <= now();

SELECT ("jobChatId" IS NULL) AS needs_reconciliation, count(*)
FROM messages WHERE "jobChatQuarantined" GROUP BY 1;
```

Where several accepted jobs were possible, the migration hides the messages and uses the earliest applicable deadline for cleanup. Records with missing acceptance evidence, an ambiguous non-job context or no identifiable source remain hidden and require restricted review. Reconcile them against the original consent record or a documented booking or event. If that evidence is unavailable, have the data owner set a lawful disposition and record completion. Never derive acceptance from message time. Review the counts during rollout and resolve outstanding rows promptly.

## Legal references for review

- [MeitY Intermediary Guidelines and Digital Media Ethics Code Rules, Rule 3](https://www.meity.gov.in/static/uploads/2026/03/0b576f2071694b52e4cd6bb1b6dfab1e.pdf)
- [Digital Personal Data Protection Act commencement](https://www.meity.gov.in/static/uploads/2025/11/c56ceae6c383460ca69577428d36828b.pdf)
- [Digital Personal Data Protection Rules 2025, Rules 1, 6 and 8](https://www.meity.gov.in/static/uploads/2025/11/53450e6e5dc0bfa85ebd78686cadad39.pdf)
