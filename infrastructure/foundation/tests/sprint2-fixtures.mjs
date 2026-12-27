// Only synthetic clock changes and read-only ledger assertions use SQL.
import assert from 'node:assert/strict';

const uuid = value => {
  assert.match(value, /^[0-9a-f-]{36}$/);
  return `'${value}'::uuid`;
};
export function shiftMeeting(sql, appId, startsOffsetMs, endsOffsetMs) {
  const s = new Date(Date.now() + startsOffsetMs).toISOString();
  const e = new Date(Date.now() + endsOffsetMs).toISOString();
  sql(`begin; update reel_private.application
       set meeting_starts_at = '${s}', meeting_ends_at = '${e}',
           consent_deadline = least(consent_deadline,
                                    '${s}'::timestamptz)
       where id = ${uuid(appId)};
  update reel_private.application_reservation
       set starts_at = '${s}', ends_at = '${e}',
           acquired_at = '${s}'::timestamptz
             - interval '2 days',
           payment_deadline = '${s}'::timestamptz
             - interval '2 days' + interval '1 hour'
       where application_id = ${uuid(appId)}
         and status in ('tentative', 'confirmed');
  update reel_private.participant_reservation
       set starts_at = '${s}', ends_at = '${e}'
       where application_id = ${uuid(appId)}
         and status in ('tentative', 'confirmed');
  update reel_private.meeting
       set starts_at = '${s}', ends_at = '${e}',
           chat_opens_at = greatest(confirmed_at,
             '${s}'::timestamptz - interval '6 hours'),
           chat_closes_at = '${e}'
       where application_id = ${uuid(appId)}; commit`);
}

export function assertRefundLines(sql, appId) {
  assert.equal(sql(`select count(*) from reel_private.settlement_line l
    join reel_private.settlement_case c on c.id = l.settlement_case_id
    join reel_private.payment_obligation o on o.id = l.obligation_id
    where c.application_id = ${uuid(appId)} and l.kind = 'refund'
      and o.status = 'refunded' and l.amount_krw = 10000`), '4');
}
