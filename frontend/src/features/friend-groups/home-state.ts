import type { SocialingRound, SocialingUnit } from '@/features/socialing/contract';

type SocialingHomeInput = {
  unit?: SocialingUnit | null;
  round?: SocialingRound | null;
  now: number;
  teamComplete: boolean;
  friendInvitePending: boolean;
};

export function deriveSocialingHomeView({ unit, round, now, teamComplete, friendInvitePending }: SocialingHomeInput) {
  if (round?.outcome === 'REVIEW_REQUIRED') return round.rematch.available
    ? { state: 'rematch', title: '다음 추천을 받기 전에 확인해 주세요', action: '재탐색 조건 확인' }
    : { state: 'rematch-limited', title: '지금은 재탐색을 신청할 수 없어요', action: '재탐색 제한 확인' };
  const open = round?.enabled && round.eligible && round.round && !round.outcome
    && round.deadline && Date.parse(round.deadline) > now;
  if (open && round.submitted) return {
    state: 'submitted', title: round.partnerSubmitted ? '우리 팀이 선택을 제출했어요' : '친구의 선택을 기다려요', action: '추천 진행 상황 확인',
  };
  if (open && round.candidates.length > 0) return {
    state: 'review' as const, title: '이번 추천을 친구와 확인해 주세요', action: '친구와 추천 팀 고르기',
  };
  if (unit?.state === 'MATCHED' || round?.outcome === 'MATCHED') return {
    state: 'matched', title: '함께 만날 팀이 정해졌어요', action: '매칭 결과 보기',
  };
  if (round?.outcome === 'NO_RESPONSE') return {
    state: 'expired', title: '추천 응답 기간이 끝났어요', action: '다음 소셜링 확인',
  };
  if (round?.outcome === 'UNASSIGNED' && unit?.state === 'WAITING') return {
    state: 'free-wait', title: '비용 없이 다음 추천을 기다려요', action: '다음 추천 상태 확인',
  };
  if (unit?.state === 'WAITING') return {
    state: 'waiting' as const, title: '조건이 맞는 친구를 찾고 있어요', action: '매칭 진행 상황 확인',
  };
  if (unit?.state === 'ACCEPTED' && unit.confirmed && !unit.peerConfirmed) return {
    state: 'friend-conditions', title: '친구가 조건을 등록하기를 기다려요', action: '우리 팀 신청 확인',
  };
  if (unit?.state === 'ACCEPTED') return {
    state: 'conditions' as const, title: '우리 팀의 희망 활동과 일정을 골라 주세요', action: '내 조건 등록하기',
  };
  if (unit?.state === 'PENDING') return {
    state: 'invitation' as const, title: '우리 팀 초대 응답을 기다리고 있어요', action: '팀 초대 상태 확인',
  };
  if (teamComplete) return {
    state: 'ready' as const, title: '친구와 함께할 활동을 골라 보세요', action: '소셜링 시작하기',
  };
  if (friendInvitePending) return {
    state: 'friend-invitation' as const, title: '친구의 가입을 기다리고 있어요', action: '친구 초대 상태 확인',
  };
  return { state: 'connect' as const, title: '먼저 친구와 연결해 주세요', action: '친구 초대하기' };
}
