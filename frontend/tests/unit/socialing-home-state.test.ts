import { expect, test } from '@jest/globals';
import { deriveGroupHomeAction, deriveSocialingHomeView } from '@/features/friend-groups/home-state';
import { roundSchema, type SocialingUnit } from '@/features/socialing/contract';

const id = '11111111-1111-4111-9111-111111111111';
const start = Date.parse('2027-01-01T09:00:00Z');
const deadline = '2027-01-02T09:00:00Z';
const base = { now: start, teamComplete: true, friendInvitePending: false };
const waiting: SocialingUnit = {
  id, paired: true, linkInvite: false, owner: true, version: 1, activity: 'boardgame', district: '마포구', purpose: 'friend',
  expiresAt: deadline, confirmed: true, peerConfirmed: true, state: 'WAITING', rematching: false, v15: true,
};
const round = roundSchema.parse({
  enabled: true, eligible: true, unit: id, round: id, deadline, availableAt: null, outcome: null,
  activities: ['boardgame'], candidates: [{ id, intro: '', activity: 'boardgame', district: '마포구', purpose: 'friend', budget: 15000,
    commonActivities: ['boardgame'], activities: [], windows: [], otherTeams: true, profiles: [] }],
  submitted: false, partnerSubmitted: false, selected: [], partnerSelected: [], myRematch: false, partnerRematch: false,
  rematch: { available: true, cost: 1, waitHours: 24 },
});

test('home shows only a live, eligible recommendation and distinguishes submission', () => {
  const active = { ...base, unit: waiting, round };
  expect(deriveSocialingHomeView(active)).toMatchObject({ state: 'review', action: '친구와 추천 팀 고르기' });
  expect(deriveSocialingHomeView({ ...active, now: Date.parse(deadline) }).state).toBe('waiting');
  expect(deriveSocialingHomeView({ ...active, round: { ...round, eligible: false } }).state).toBe('waiting');
  expect(deriveSocialingHomeView({ ...active, round: { ...round, submitted: true } }).state).toBe('submitted');
  expect(deriveSocialingHomeView({ ...active, round: { ...round, outcome: 'NO_RESPONSE' } }).state).toBe('expired');
  expect(deriveSocialingHomeView({ ...active, round: { ...round, outcome: 'UNASSIGNED' } }).state).toBe('free-wait');
  expect(deriveSocialingHomeView({ ...active, round: { ...round, outcome: 'MATCHED' } }).state).toBe('matched');
  expect(deriveSocialingHomeView({ ...active, round: { ...round, outcome: 'REVIEW_REQUIRED' } }).state).toBe('rematch');
  expect(deriveSocialingHomeView({ ...active, round: { ...round, outcome: 'REVIEW_REQUIRED',
    rematch: { ...round.rematch, available: false } } }).state).toBe('rematch-limited');
});

test('home distinguishes my conditions, my friend’s conditions, and team onboarding', () => {
  const unit = { ...waiting, state: 'ACCEPTED' as const, peerConfirmed: false };
  expect(deriveSocialingHomeView({ ...base, unit }).state).toBe('friend-conditions');
  expect(deriveSocialingHomeView({ ...base, unit: { ...unit, confirmed: false } }).state).toBe('conditions');
  expect(deriveSocialingHomeView(base).state).toBe('ready');
  expect(deriveSocialingHomeView({ ...base, teamComplete: false }).state).toBe('connect');
  expect(deriveSocialingHomeView({ ...base, teamComplete: false, friendInvitePending: true }).state).toBe('friend-invitation');
});

const past = { id: 'past', live: false, confirmed: true };
const planned = { id: 'planned', live: true, confirmed: false };
const upcoming = { id: 'upcoming', live: true, confirmed: true };

test('active coordination and a continuation deadline outrank past meetings', () => {
  expect(deriveGroupHomeAction({ appointments: [past], coordinating: true, firstConversation: false }))
    .toEqual({ kind: 'coordinate' });
  expect(deriveGroupHomeAction({ appointments: [past], coordinating: true, deadline: true, firstConversation: false }))
    .toEqual({ kind: 'deadline' });
});

test('check-in and outstanding individual deposits outrank refunds and already confirmed meetings', () => {
  const appointments = [{ ...past, settlement: true }, { ...planned, canDeposit: true }, upcoming];
  expect(deriveGroupHomeAction({ appointments, coordinating: false, firstConversation: false }))
    .toEqual({ kind: 'deposit', id: 'planned' });
  expect(deriveGroupHomeAction({ appointments: [...appointments, { ...upcoming, id: 'today', canCheckIn: true }],
    coordinating: true, deadline: true, firstConversation: false })).toEqual({ kind: 'check-in', id: 'today' });
});

test('with the pending appointment removed, home shows the remaining appointment or the available receipt', () => {
  expect(deriveGroupHomeAction({ appointments: [past, upcoming], coordinating: false, firstConversation: false }))
    .toEqual({ kind: 'upcoming', id: 'upcoming' });
  expect(deriveGroupHomeAction({ appointments: [{ ...past, settlement: true }], coordinating: false, firstConversation: false }))
    .toEqual({ kind: 'settlement', id: 'past' });
  expect(deriveGroupHomeAction({ appointments: [past], coordinating: false, firstConversation: false }))
    .toEqual({ kind: 'completed', id: 'past' });
});
