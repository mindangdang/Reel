import { expect, test } from '@jest/globals';
import { deriveSocialingHomeView } from '@/features/friend-groups/home-state';

test('home prioritizes the current matching state over team readiness', () => {
  expect(deriveSocialingHomeView({
    hasCandidates: true, state: 'WAITING', teamComplete: true, friendInvitePending: false,
  })).toEqual({
    state: 'review', title: '이번 추천을 친구와 확인해 주세요', action: '친구와 추천 팀 고르기',
  });
  expect(deriveSocialingHomeView({
    hasCandidates: false, state: 'WAITING', teamComplete: true, friendInvitePending: false,
  })).toMatchObject({ state: 'waiting', action: '매칭 진행 상황 확인' });
  expect(deriveSocialingHomeView({
    hasCandidates: false, state: 'ACCEPTED', teamComplete: true, friendInvitePending: false,
  })).toMatchObject({ state: 'conditions', action: '내 조건 등록하기' });
});

test('home distinguishes a pending friend invite, a ready team and an unlinked friend state', () => {
  expect(deriveSocialingHomeView({
    hasCandidates: false, state: undefined, teamComplete: false, friendInvitePending: true,
  })).toMatchObject({ state: 'friend-invitation', action: '친구 초대 상태 확인' });
  expect(deriveSocialingHomeView({
    hasCandidates: false, state: undefined, teamComplete: true, friendInvitePending: false,
  })).toMatchObject({ state: 'ready', action: '소셜링 시작하기' });
  expect(deriveSocialingHomeView({
    hasCandidates: false, state: undefined, teamComplete: false, friendInvitePending: false,
  })).toMatchObject({ state: 'connect', action: '친구 초대하기' });
});
