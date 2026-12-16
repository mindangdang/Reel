import type { SocialingUnit } from '@/features/socialing/contract';

type SocialingHomeInput = {
  hasCandidates: boolean;
  state?: SocialingUnit['state'];
  teamComplete: boolean;
  friendInvitePending: boolean;
};

export function deriveSocialingHomeView(input: SocialingHomeInput) {
  if (input.hasCandidates) return {
    state: 'review' as const, title: '이번 추천을 친구와 확인해 주세요', action: '친구와 추천 팀 고르기',
  };
  if (input.state === 'WAITING') return {
    state: 'waiting' as const, title: '조건이 맞는 친구를 찾고 있어요', action: '매칭 진행 상황 확인',
  };
  if (input.state === 'ACCEPTED') return {
    state: 'conditions' as const, title: '우리 팀의 희망 활동과 일정을 골라 주세요', action: '내 조건 등록하기',
  };
  if (input.state === 'PENDING') return {
    state: 'invitation' as const, title: '우리 팀 초대 응답을 기다리고 있어요', action: '팀 초대 상태 확인',
  };
  if (input.teamComplete) return {
    state: 'ready' as const, title: '친구와 함께할 활동을 골라 보세요', action: '소셜링 시작하기',
  };
  if (input.friendInvitePending) return {
    state: 'friend-invitation' as const, title: '친구의 가입을 기다리고 있어요', action: '친구 초대 상태 확인',
  };
  return { state: 'connect' as const, title: '먼저 친구와 연결해 주세요', action: '친구 초대하기' };
}
