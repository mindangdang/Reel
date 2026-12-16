import { expect, jest, test } from '@jest/globals';
import { render, userEvent } from '@testing-library/react-native';
import { RoundReview } from '@/features/socialing/RoundReview';
import { seoulTime, type SocialingRound } from '@/features/socialing/contract';

let mockBalance = 100;
jest.mock('@/features/socialing/api', () => ({ useRoundResponse: () => ({ isPending: false }) }));
jest.mock('@/features/friend-groups/api', () => ({ useFriendWallet: () => ({ data: { balance: mockBalance } }) }));
jest.mock('@/components/photos', () => ({ Avatar: () => null }));

const now = Date.parse('2026-12-13T01:00:00Z');
const first = { start: '2026-12-14T10:00:00Z', end: '2026-12-14T12:00:00Z' };
const second = { start: '2026-12-15T07:00:00Z', end: '2026-12-15T09:00:00Z' };
const card = {
  id: '7c7e462f-3698-4744-ac00-72319bcb0e59', activity: '보드게임', district: '마포구',
  purpose: 'friend', intro: '', budget: 15000, commonActivities: ['보드게임'], activities: ['카페'],
  windows: [first], otherTeams: false, profiles: [{ name: '하늘', age: 28, region: '서울' }],
} satisfies SocialingRound['candidates'][number];

const round: SocialingRound = {
  enabled: true, eligible: true, unit: 'b8623057-4580-4fc8-8cf2-c18db32e4881',
  round: 'd7986969-f40a-4caf-a62d-b4a0d250d4ba', deadline: '2026-12-14T02:00:00Z', availableAt: null, outcome: null,
  activities: ['보드게임'], candidates: [card], submitted: false, partnerSubmitted: false, selected: [], partnerSelected: [],
  myRematch: false, partnerRematch: false, assignment: null, rematch: { available: true, cost: 20, waitHours: 24 },
};

test('one shared window still exposes purpose and the other team’s activities', async () => {
  const view = await render(<RoundReview data={round} now={now} />);
  expect(view.queryByText('만남 목적 · 친목')).toBeNull();
  await userEvent.setup().press(view.getByRole('button', { name: '상세 조건 보기' }));
  expect(view.getByText('만남 목적 · 친목')).toBeTruthy();
  expect(view.getByText('상대 팀의 희망 활동 · 카페')).toBeTruthy();
  await userEvent.setup().press(view.getByRole('button', { name: '상세 조건 접기' }));
  expect(view.queryByText('만남 목적 · 친목')).toBeNull();
});

test('details preserve additional windows and a long introduction without inventing activities', async () => {
  const intro = '함께 보드게임을 하고 새로운 이야기를 나누고 싶어요. '.repeat(4).trim();
  const candidates = [{ ...card, intro, activities: [], windows: [first, second] }];
  const view = await render(<RoundReview data={{ ...round, candidates }} now={now} />);
  await userEvent.setup().press(view.getByRole('button', { name: '상세 조건 보기' }));
  expect(view.getByText(intro)).toBeTruthy();
  expect(view.getByText(seoulTime(second.start) + '–' + seoulTime(second.end, false))).toBeTruthy();
  expect(view.queryByText(/상대 팀의 희망 활동/)).toBeNull();
});

test('a saved selection stays marked submitted until the user edits it', async () => {
  const view = await render(<RoundReview data={{ ...round, submitted: true, selected: [card.id] }} now={now} />);
  expect(view.getByText(/내 선택 제출 완료/)).toBeTruthy();
  expect(view.getByRole('button', { name: '내 선택 제출', disabled: true })).toBeTruthy();
  await userEvent.setup().press(view.getByRole('button', { name: '후보 1 하늘 선택' }));
  expect(view.getByText(/내 선택에 제출하지 않은 변경이 있어요/)).toBeTruthy();
  expect(view.getByRole('button', { name: '이번 후보 모두 거절', disabled: false })).toBeTruthy();
});

test('candidate choices are unavailable once the server deadline has elapsed', async () => {
  const view = await render(<RoundReview data={round} now={Date.parse(round.deadline!)} />);
  expect(view.getByText('추천 결과를 확인하고 있어요')).toBeTruthy();
  expect(view.queryByRole('button', { name: '후보 1 하늘 선택' })).toBeNull();
});

test('only the paid reconsideration review shows the viewer’s balance', async () => {
  const view = await render(<RoundReview data={{ ...round, outcome: 'UNASSIGNED' }} now={now} />);
  expect(view.queryByText(/내 사용 가능 크레딧/)).toBeNull();

  await view.rerender(<RoundReview data={{ ...round, outcome: 'REVIEW_REQUIRED' }} now={now} />);
  expect(view.getByText('내 사용 가능 크레딧 · 100C')).toBeTruthy();
  expect(view.getByRole('button', { name: '새 추천에 동의' })).toBeTruthy();

  const rematch = { ...round.rematch, available: false, limitUntil: '2026-12-15T07:00:00+00:00' };
  await view.rerender(<RoundReview data={{ ...round, outcome: 'REVIEW_REQUIRED', rematch }} now={now} />);
  expect(view.queryByText(/내 사용 가능 크레딧/)).toBeNull();
  expect(view.queryByRole('button', { name: '새 추천에 동의' })).toBeNull();
  expect(view.getByText(seoulTime(rematch.limitUntil) + ' 이후 다시 요청할 수 있어요.')).toBeTruthy();
});

test('low balance prevents fresh paid consent while preserving withdrawal', async () => {
  mockBalance = 10;
  try {
    const data = { ...round, outcome: 'REVIEW_REQUIRED' as const };
    const view = await render(<RoundReview data={data} now={now} />);
    expect(view.getByRole('button', { name: '새 추천에 동의', disabled: true })).toBeTruthy();
    await view.rerender(<RoundReview data={{ ...data, myRematch: true }} now={now} />);
    expect(view.getByRole('button', { name: '재탐색 동의 철회', disabled: false })).toBeTruthy();
  } finally {
    mockBalance = 100;
  }
});
