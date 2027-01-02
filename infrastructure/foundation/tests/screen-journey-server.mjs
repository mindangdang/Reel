// S4-A follow-up: checkpoint + fixture server for the 4-person
// screen-operation journey (run-screen-journey.sh, Owner Mac).
//
// Four simulators run ScreenJourneyTests with roles A/B/C/D. Each
// device POSTs /arrive/<stage>/<role> and polls GET /<stage>; the
// stage opens (200) only after every role arrived AND the stage's
// fixture hook + independent server-state assertions passed. A
// hook failure keeps the stage closed, so devices fail on their
// checkpoint timeout instead of faking a pass. GET /value/<name>
// hands fixture-created values (invite links) to a device.
//
// Fixture boundary (never screen-verified, marked FIXTURE_ONLY in
// the matrix): invite-link creation (the URL is not visible on
// screen, only in the share sheet), PASS/face verification state
// (no provider UI), fake-provider payment approval events, meeting
// clock shifts, lifecycle worker runs, mutual-interest seeding.
// Everything else is driven by screen operations and asserted here
// over HTTP/SQL, never from screen text alone.
//
// Local synthetic stack only. Importing sprint1-http.mjs installs
// the invitation secret digest and relaxes rate limits like the
// other HTTP suites; run against a disposable reset stack.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createServer} from 'node:http';
import {readFileSync} from 'node:fs';
import {admin, base, key, ok, rawRequest, request, rpc, sql} from './sprint1-http.mjs';
import {shiftMeeting} from './sprint2-fixtures.mjs';
import {FakePaymentProvider} from '../payment-provider.ts';

import {JourneyBarrier, ROLES, STAGES} from './screen-journey-barrier.mjs';

export {JourneyBarrier, ROLES, STAGES};

async function login(account) {
  const res = await rawRequest('/auth/v1/token?grant_type=password', null,
    {email: account.email, password: account.password});
  assert.ok(res.ok, 'checkpoint login HTTP ' + res.status);
  const session = await res.json();
  assert.ok(session.user?.id, 'checkpoint auth identity missing');
  return {token: session.access_token, refresh: session.refresh_token,
    authUserId: session.user.id};
}

export function makeHooks(accounts) {
  const provider = new FakePaymentProvider();
  const state = {actors: {}, accountIds: {}};
  const actor = async role => state.actors[role] ??= await login(accounts[role]);
  const write = async (role, name, body) =>
    ok(await rpc(await actor(role), name, {...body, p_idempotency_key: key()}), name);
  const call = async (role, name, body = {}) =>
    ok(await rpc(await actor(role), name, body), name);
  const appId = () => state.appId;
  const approveIntents = async (statusName, anchor) => {
    // Verify all four screen-created intents before sending any provider event.
    const statuses = await Promise.all(ROLES.map(role => call(role, statusName, anchor)));
    for (const status of statuses) {
      assert.equal(status.myIntent?.status, 'created');
      assert.ok(status.myObligation?.obligationId);
      assert.equal(status.amountKrw, 10000);
      assert.equal(status.currency, 'KRW');
    }
    assert.equal(new Set(statuses.map(s => s.myIntent.intentId)).size, ROLES.length);
    assert.equal(new Set(statuses.map(s => s.myObligation.obligationId)).size, ROLES.length);
    for (const status of statuses) {
      const {providerRef} = await provider.createIntent({
        obligationId: status.myObligation.obligationId,
        idempotencyKey: status.myIntent.intentId,
        amountKrw: status.amountKrw, currency: status.currency,
      });
      provider.bindIntent(providerRef, status.myIntent.intentId);
      const event = provider.paymentEvent(providerRef);
      const body = {p_provider: event.provider, p_event_id: event.eventId,
        p_event_type: event.eventType, p_payload: event.payload};
      const service = async () => {
        const res = await fetch(base + '/rest/v1/rpc/payment_provider_event_ingest', {
          method: 'POST', redirect: 'error',
          headers: {apikey: admin, authorization: 'Bearer ' + admin,
            'content-type': 'application/json'},
          body: JSON.stringify(body),
        });
        return ok(res, 'provider approval');
      };
      assert.equal((await service()).duplicate, false);
      assert.equal((await service()).duplicate, true, 'duplicate ingest is idempotent');
    }
  };
  const runWorker = () => {
    const out = execFileSync(process.execPath, ['lifecycle-worker-run.mjs', '--once'], {
      encoding: 'utf8', timeout: 60000,
      env: {PATH: process.env.PATH, SUPABASE_URL: base, SUPABASE_SERVICE_ROLE_KEY: admin},
    });
    const heartbeat = JSON.parse(out.trim().split('\n').at(-1));
    assert.equal(heartbeat.event, 'lifecycle_heartbeat');
    assert.deepEqual(heartbeat.failures, []);
    assert.equal(heartbeat.meeting.failed, 0);
    assert.equal(heartbeat.group.failed, 0);
    assert.equal(heartbeat.refund.errors, 0);
  };

  return {
    // Screen registration done; PASS/face state is provider fixture.
    async registered() {
      const genders = {A: 'female', B: 'male', C: 'female', D: 'female'};
      for (const role of ROLES) {
        const intent = await call(role, 'registration_intent_get');
        assert.equal(intent.capability.registrationComplete, true,
          role + ' registration must complete on screen');
        const account = await actor(role);
        state.accountIds[role] = sql(`update reel_private.user_account
             set pass_status='verified', face_status='verified',
                 verified_age=25, verified_gender=$2
             where id=(select account_id from reel_private.auth_identity
                       where auth_user_id=$1::uuid)
               and registration_complete returning id`,
          [account.authUserId, genders[role]]);
        assert.ok(state.accountIds[role], role + ' registration identity missing');
      }
    },
    // Invite URL is share-sheet-only on screen: fixture creates the
    // link, B/D paste + accept on screen, A/C choose on screen.
    async 'invite-links'(barrier) {
      for (const [from, name] of [['A', 'invite-ab'], ['C', 'invite-cd']]) {
        const link = await ok(await request(await actor(from), '/functions/v1/invitation',
          {action: 'create_link', idempotencyKey: key()}), 'create invite link');
        assert.ok(link.linkUrl?.split('#invite_token=')[1], 'invite token missing');
        barrier.values.set(name, link.linkUrl);
      }
    },
    async 'team-formed'() {
      state.teams = [['A', 'B'], ['C', 'D']].map(([inviter, accepter]) => {
        const teamId = sql(`select id from reel_private.team
          where inviter=$1::uuid and accepter=$2::uuid and state='active'`,
          [state.accountIds[inviter], state.accountIds[accepter]]);
        assert.ok(teamId, inviter + accepter + ' active team missing');
        return teamId;
      });
    },
    async 'plan-published'() {
      assert.equal(sql(`select count(distinct team_id) from reel_private.plan
        where team_id in ($1::uuid, $2::uuid) and status='published'`, state.teams), '2',
        'both teams published a plan by screen create+approve');
    },
    async applied() {
      state.appId = sql(`select id from reel_private.application
        where applicant_team_id=$1::uuid and target_team_id=$2::uuid
          and applicant_account_id=$3::uuid and status='applied'`,
        [...state.teams, state.accountIds.A]);
      assert.ok(appId(), 'application created on screen must exist');
      assert.equal(sql(`select count(*) from reel_private.application_consent
        where application_id=$1::uuid and account_id=$2::uuid and decision='consent'`,
        [appId(), state.accountIds.A]), '1', 'applicant consent recorded');
    },
    async consented() {
      const status = await call('A', 'payment_status', {p_application_id: appId()});
      assert.equal(status.applicationStatus, 'payment_pending');
      assert.equal(sql(`select count(distinct account_id) from reel_private.application_consent
        where application_id=$1::uuid and decision='consent'`, [appId()]), '4');
    },
    // Screen taps created intents; approval is provider fixture.
    async 'pay-intents'() {
      await approveIntents('payment_status', {p_application_id: appId()});
    },
    async 'meeting-confirmed'() {
      const meeting = await call('A', 'meeting_status', {p_application_id: appId()});
      assert.equal(meeting.status, 'confirmed');
      assert.equal(meeting.participants.length, ROLES.length);
      const payment = await call('A', 'payment_status', {p_application_id: appId()});
      assert.equal(payment.paidCount, 4);
      state.meetingId = meeting.meetingId;
      assert.ok(state.meetingId, 'confirmed meeting missing');
    },
    async 'venue-set'() {
      assert.ok(sql(`select label from reel_private.meeting_venue
        where meeting_id=$1::uuid and status='active'`, [state.meetingId]),
        'venue set on screen');
    },
    async 'question-answered'() {
      assert.equal(sql(`select count(*) from reel_private.meeting_question
        where meeting_id=$1::uuid and status='answered'`,
        [state.meetingId]), '1', 'screen question answered');
    },
    // Clock fixture: chat opens 6h before start.
    async 'chat-open'() {
      shiftMeeting(sql, appId(), 2 * 3600000, 5 * 3600000);
      const meeting = await call('A', 'meeting_status', {p_application_id: appId()});
      assert.equal(meeting.chatState, 'open');
    },
    async 'chat-sent'() {
      assert.equal(sql(`select count(distinct sender_id) from reel_private.meeting_chat_message
        where meeting_id=$1::uuid and status='sent'`, [state.meetingId]), '4',
        'all four participants sent a screen chat message');
    },
    // Clock fixture: inside the ±30m check-in window.
    async 'attendance-window'() {
      shiftMeeting(sql, appId(), -10 * 60000, 170 * 60000);
      assert.equal(sql(`select count(*) from reel_private.meeting
        where id=$1::uuid and now() between starts_at - interval '30 minutes'
          and starts_at + interval '30 minutes'`, [state.meetingId]), '1');
    },
    async attended() {
      assert.equal(sql(`select count(*) from reel_private.meeting_participant
        where meeting_id=$1::uuid and attended_at is not null`,
        [state.meetingId]), '4', 'four screen check-ins');
      assert.equal(sql(`select count(distinct reporter_id) from reel_private.attendance_evidence
        where meeting_id=$1::uuid and kind='gps_checkin' and result='within_radius'`,
        [state.meetingId]), '4', 'all four participants checked in by GPS');
      assert.equal(sql(`select count(distinct (reporter_id, account_id))
        from reel_private.attendance_evidence
        where meeting_id=$1::uuid and kind='counterpart_confirmation' and result='attended'`,
        [state.meetingId]), '8', 'both opponents confirmed by each participant');
      // Interest gate needs attended+30m: backdate (clock fixture).
      sql(`update reel_private.meeting_participant
           set attended_at=now()-interval '31 minutes'
           where meeting_id=$1::uuid`, [state.meetingId]);
    },
    // Mutual interest seeded; after request/accept stay on screen.
    async 'interest-seeded'() {
      const anchor = {p_application_id: appId()};
      await write('A', 'meeting_interest_send', {...anchor, p_recipient_slot: 'b'});
      const result = await write('D', 'meeting_interest_send', {...anchor, p_recipient_slot: 'a'});
      assert.equal(result.mutual, true);
    },
    async 'after-accepted'() {
      const friendshipId = sql(`select id from reel_private.friendship
        where source_meeting_id=$1::uuid and status='active'
          and account_low=least($2::uuid, $3::uuid)
          and account_high=greatest($2::uuid, $3::uuid)`,
        [state.meetingId, state.accountIds.A, state.accountIds.D]);
      assert.ok(friendshipId, 'after accepted on screen');
      for (const role of ['A', 'D']) {
        const detail = await call(role, 'friendship_detail', {p_friendship_id: friendshipId});
        assert.equal(detail.friendship.status, 'active');
      }
    },
    // Clock + worker fixture: meeting ends, retention voting opens.
    async 'retention-open'() {
      shiftMeeting(sql, appId(), -3 * 3600000, -3600000);
      runWorker();
      for (const role of ROLES) {
        const payment = await call(role, 'payment_status', {p_application_id: appId()});
        assert.equal(payment.myObligation.status, 'refunded', role);
      }
      const group = await call('A', 'group_for_application', {p_application_id: appId()});
      assert.equal(group.status, 'retention_voting');
      assert.equal(group.retentionMeetingId, state.meetingId);
      state.groupId = group.groupId;
      assert.ok(state.groupId, 'group exists after meeting end');
    },
    async 'group-retained'() {
      for (const role of ROLES) {
        const group = await call(role, 'group_get', {p_group_id: state.groupId});
        assert.equal(group.status, 'retained', role);
        assert.equal(group.myVote, 'retain', role);
      }
    },
    async 'waiver-confirmed'() {
      state.waiverProposal = sql(`select id from reel_private.reunion_proposal
        where group_id=$1::uuid and waiver_requested and status='confirmed'`,
        [state.groupId]);
      assert.ok(state.waiverProposal, 'waived proposal missing');
      for (const role of ROLES) {
        const status = await call(role, 'reunion_payment_status',
          {p_proposal_id: state.waiverProposal});
        assert.equal(status.status, 'confirmed', role);
        assert.equal(status.myObligation.status, 'waived', role);
        assert.equal(status.amountKrw, 0, role);
        assert.equal(status.myIntent, null, role);
      }
    },
    async 'paid-consented'() {
      state.paidProposal = sql(`select id from reel_private.reunion_proposal
        where group_id=$1::uuid and not waiver_requested`,
        [state.groupId]);
      assert.ok(state.paidProposal, 'paid proposal missing');
      assert.notEqual(state.paidProposal, state.waiverProposal);
      const status = await call('A', 'reunion_payment_status',
        {p_proposal_id: state.paidProposal});
      assert.equal(status.status, 'payment_pending',
        'paid reunion must acquire a reservation outside the waived reunion slot');
      // Financial inbox row for the reunion must exist (tap is screen).
      const inbox = await call('A', 'formation_inbox_list', {p_limit: 100});
      const row = inbox.events.find(e => e.eventType === 'payment.needed'
        && e.destinationId === state.paidProposal);
      assert.equal(row?.destinationKind, 'reunion');
    },
    async 'reunion-pay-intents'() {
      await approveIntents('reunion_payment_status',
        {p_proposal_id: state.paidProposal});
    },
    async 'reunion-confirmed'() {
      const status = await call('A', 'reunion_payment_status',
        {p_proposal_id: state.paidProposal});
      assert.equal(status.status, 'confirmed');
      assert.equal(status.paidCount, 4);
    },
    async 'group-left'() {
      const group = await call('A', 'group_get', {p_group_id: state.groupId});
      assert.equal(group.status, 'dissolved');
      assert.equal(group.members.find(member => member.ref === 'me')?.left, true);
    },
    // #149 regression: confirmed reunion + own financial record stay
    // reachable for every member after dissolution.
    async reentered() {
      for (const role of ROLES) {
        const status = await call(role, 'reunion_payment_status',
          {p_proposal_id: state.paidProposal});
        assert.equal(status.status, 'confirmed', role);
        assert.equal(status.myObligation.status, 'paid', role);
        const meeting = await call(role, 'meeting_status',
          {p_application_id: state.paidProposal});
        assert.equal(meeting.status, 'confirmed', role);
      }
      console.log('PASS screen-journey server checkpoints: all stages');
    },
  };
}

export function serve(barrier, port = 0) {
  const server = createServer(async (req, res) => {
    const parts = req.url.split('/').filter(Boolean);
    try {
      if (req.method === 'POST' && parts[0] === 'arrive' && parts.length === 3) {
        const open = await barrier.arrive(parts[1], parts[2]);
        res.writeHead(open ? 200 : 202).end();
      } else if (req.method === 'GET' && parts[0] === 'value' && parts.length === 2) {
        const value = barrier.values.get(parts[1]);
        if (value == null) res.writeHead(404).end();
        else res.writeHead(200, {'content-type': 'text/plain'}).end(value);
      } else if (req.method === 'GET' && parts.length === 1) {
        const failure = barrier.failure(parts[0]);
        if (failure) res.writeHead(500, {'content-type': 'text/plain'}).end(failure);
        else res.writeHead(barrier.isOpen(parts[0]) ? 200 : 404).end();
      } else {
        res.writeHead(404).end();
      }
    } catch (error) {
      res.writeHead(400, {'content-type': 'text/plain'})
        .end(String(error?.message ?? error));
    }
  });
  return new Promise(resolve => server.listen(port, '127.0.0.1',
    () => resolve(server)));
}

if (import.meta.url === 'file://' + process.argv[1]) {
  const accounts = JSON.parse(readFileSync(process.argv[2], 'utf8'));
  const barrier = new JourneyBarrier(makeHooks(accounts));
  const server = await serve(barrier);
  console.log('REEL_JOURNEY_PORT=' + server.address().port);
}
