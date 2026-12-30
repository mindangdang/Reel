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
import {admin, base, key, ok, rpc, sql} from './sprint1-http.mjs';
import {shiftMeeting} from './sprint2-fixtures.mjs';
import {FakePaymentProvider} from '../payment-provider.ts';

import {JourneyBarrier, ROLES, STAGES} from './screen-journey-barrier.mjs';

export {JourneyBarrier, ROLES, STAGES};

async function login(account) {
  const res = await fetch(base + '/auth/v1/token?grant_type=password', {
    method: 'POST', redirect: 'error',
    headers: {'content-type': 'application/json'},
    body: JSON.stringify({email: account.email, password: account.password}),
  });
  assert.ok(res.ok, 'checkpoint login HTTP ' + res.status);
  const session = await res.json();
  return {...account, token: session.access_token};
}

export function makeHooks(accounts) {
  const provider = new FakePaymentProvider();
  const state = {};
  const actor = async role => login(accounts[role]);
  const write = async (role, name, body) =>
    ok(await rpc(await actor(role), name, {...body, p_idempotency_key: key()}), name);
  const call = async (role, name, body = {}) =>
    ok(await rpc(await actor(role), name, body), name);
  const appId = () => state.appId ??= sql(
    `select id from reel_private.application
     order by created_at desc limit 1`);
  const approveIntents = async (statusName, anchor) => {
    for (const role of ROLES) {
      const status = await call(role, statusName, anchor);
      assert.ok(status.myIntent, role + ' intent must exist (screen-created)');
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
    const out = execFileSync('node', ['lifecycle-worker-run.mjs', '--once'], {
      encoding: 'utf8', timeout: 60000,
      env: {...process.env, SUPABASE_URL: base, SUPABASE_SERVICE_ROLE_KEY: admin},
    });
    const heartbeat = JSON.parse(out.trim().split('\n').at(-1));
    assert.equal(heartbeat.event, 'lifecycle_heartbeat');
    assert.deepEqual(heartbeat.failures, []);
  };

  return {
    // Screen registration done; PASS/face state is provider fixture.
    async registered() {
      const genders = {A: 'female', B: 'male', C: 'female', D: 'female'};
      for (const role of ROLES) {
        const intent = await call(role, 'registration_intent_get');
        assert.equal(intent.capability.registrationComplete, true,
          role + ' registration must complete on screen');
        sql(`update reel_private.user_account
             set pass_status='verified', face_status='verified',
                 verified_age=25, verified_gender=$2
             where id=(select id from reel_private.user_account
                       where auth_user_id=(select id from auth.users
                                           where email=$1))`,
          [accounts[role].email, genders[role]]);
      }
    },
    // Invite URL is share-sheet-only on screen: fixture creates the
    // link, B/D paste + accept on screen, A/C choose on screen.
    async 'invite-links'(barrier) {
      for (const [from, name] of [['A', 'invite-ab'], ['C', 'invite-cd']]) {
        const account = await actor(from);
        const res = await fetch(base + '/functions/v1/invitation', {
          method: 'POST', redirect: 'error',
          headers: {apikey: accounts[from].publicKey,
            authorization: 'Bearer ' + account.token,
            'content-type': 'application/json'},
          body: JSON.stringify({action: 'create_link', idempotencyKey: key()}),
        });
        const link = await ok(res, 'create invite link');
        barrier.values.set(name, link.linkUrl);
      }
    },
    async 'team-formed'() {
      assert.equal(sql(`select count(*) from reel_private.team`), '2', 'two active teams after screen invite flow');
    },
    async 'plan-published'() {
      assert.equal(sql(`select count(*) from reel_private.plan
        where status='published'`), '2',
        'both plans published by screen create+approve');
    },
    async applied() {
      assert.ok(appId(), 'application created on screen must exist');
      assert.equal(sql(`select status from reel_private.application
        where id=$1::uuid`, [appId()]), 'consent_pending');
    },
    async consented() {
      const status = await call('A', 'payment_status', {p_application_id: appId()});
      assert.equal(status.status, 'payment_pending');
    },
    // Screen taps created intents; approval is provider fixture.
    async 'pay-intents'() {
      await approveIntents('payment_status', {p_application_id: appId()});
    },
    async 'meeting-confirmed'() {
      const meeting = await call('A', 'meeting_status', {p_application_id: appId()});
      assert.equal(meeting.status, 'confirmed');
    },
    async 'venue-set'() {
      assert.ok(sql(`select v.label from reel_private.meeting_venue v
        join reel_private.meeting m on m.id=v.meeting_id
        where m.application_id=$1::uuid and v.status='confirmed'`,
        [appId()]), 'venue set on screen');
    },
    async 'question-answered'() {
      assert.equal(sql(`select count(*) from reel_private.meeting_question
        where application_id=$1::uuid and status='answered'`,
        [appId()]), '1', 'screen question answered');
    },
    // Clock fixture: chat opens 6h before start.
    async 'chat-open'() {
      shiftMeeting(sql, appId(), 2 * 3600000, 5 * 3600000);
    },
    async 'chat-sent'() {
      assert.ok(Number(sql(`select count(*) from reel_private.meeting_chat_message
        where application_id=$1::uuid`, [appId()])) >= 4,
        'four screen chat messages');
    },
    // Clock fixture: inside the ±30m check-in window.
    async 'attendance-window'() {
      shiftMeeting(sql, appId(), -10 * 60000, 170 * 60000);
    },
    async attended() {
      assert.equal(sql(`select count(*) from reel_private.meeting_participant
        where application_id=$1::uuid and attended_at is not null`,
        [appId()]), '4', 'four screen check-ins');
      // Interest gate needs attended+30m: backdate (clock fixture).
      sql(`update reel_private.meeting_participant
           set attended_at=now()-interval '31 minutes'
           where application_id=$1::uuid`, [appId()]);
    },
    // Mutual interest seeded; after request/accept stay on screen.
    async 'interest-seeded'() {
      const anchor = {p_application_id: appId()};
      await write('A', 'meeting_interest_send', {...anchor, p_recipient_slot: 'b'});
      await write('D', 'meeting_interest_send', {...anchor, p_recipient_slot: 'a'});
    },
    async 'after-accepted'() {
      assert.equal(sql(`select count(*) from reel_private.friendship
        where status='active'`), '1', 'after accepted on screen');
    },
    // Clock + worker fixture: meeting ends, retention voting opens.
    async 'retention-open'() {
      shiftMeeting(sql, appId(), -3 * 3600000, -3600000);
      runWorker();
      state.groupId = sql(`select g.id from reel_private.meeting_group g
        join reel_private.meeting m on m.id=g.origin_meeting_id
        where m.application_id=$1::uuid`, [appId()]);
      assert.ok(state.groupId, 'group exists after meeting end');
    },
    async 'group-retained'() {
      const group = await call('A', 'group_get', {p_group_id: state.groupId});
      assert.equal(group.status, 'retained');
    },
    async 'waiver-confirmed'() {
      state.waiverProposal = sql(`select id from reel_private.reunion_proposal
        where group_id=$1::uuid order by created_at desc limit 1`,
        [state.groupId]);
      const status = await call('A', 'reunion_payment_status',
        {p_proposal_id: state.waiverProposal});
      assert.equal(status.status, 'confirmed');
      assert.equal(status.myObligation.status, 'waived');
    },
    async 'paid-consented'() {
      state.paidProposal = sql(`select id from reel_private.reunion_proposal
        where group_id=$1::uuid order by created_at desc limit 1`,
        [state.groupId]);
      assert.notEqual(state.paidProposal, state.waiverProposal);
      const status = await call('A', 'reunion_payment_status',
        {p_proposal_id: state.paidProposal});
      assert.equal(status.status, 'payment_pending');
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
      const group = await call('B', 'group_get', {p_group_id: state.groupId});
      assert.equal(group.status, 'dissolved');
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
