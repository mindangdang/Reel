import { z } from 'zod';
import { idSchema } from '@/infrastructure/supabase/contracts';

export const activities = {
  boardgame: '보드게임', doubles: '배드민턴·테니스 복식', bowling: '볼링', escape: '방탈출',
  food: '맛집 탐방', running: '러닝', hiking: '등산', exhibit: '전시 관람', cafe: '카페',
  study: '독서·스터디', career: '직무 교류', social: '가벼운 친목',
} as const;
export const purposes = { friend: '친목', hobby: '취미', exercise: '운동', study: '공부', dating: '연애' } as const;
export const relationshipIntentLabels = {
  1: '100% 친목',
  2: '친목 위주, 좋은 인연도 환영',
  3: '친목과 설렘 반반',
  4: '은근한 만남',
  5: '무조건 연애',
} as const;
export type RelationshipIntent = keyof typeof relationshipIntentLabels;

export const districts = [
  '종로구', '중구', '용산구', '성동구', '광진구', '동대문구', '중랑구', '성북구', '강북구', '도봉구',
  '노원구', '은평구', '서대문구', '마포구', '양천구', '강서구', '구로구', '금천구', '영등포구', '동작구',
  '관악구', '서초구', '강남구', '송파구', '강동구',
] as const;
export const formats = {
  '2+2': '파트너 두 팀',
  '2+1+1': '파트너 한 팀과 개인 두 명',
  '1+1+1+1': '개인 네 명',
} as const;
type ActivityKey = keyof typeof activities;

export const inviteToken = z.string().regex(/^[a-f0-9]{64}$/);
const savedConditions = z.object({
  activities: z.array(z.string()), openToNew: z.boolean(),
  windows: z.array(z.object({ start: z.string(), end: z.string() })),
  formats: z.array(z.enum(['2+2', '2+1+1', '1+1+1+1'])),
  genders: z.array(z.string()), budget: z.number(), consent: z.boolean(),
  relationshipIntent: z.union([z.literal(1), z.literal(2), z.literal(3), z.literal(4), z.literal(5)]).nullable(),
});
export const unitSchema = z.object({
  id: z.uuid(), paired: z.boolean(), linkInvite: z.boolean(), owner: z.boolean(), version: z.number(),
  activity: z.enum(Object.keys(activities) as [ActivityKey, ...ActivityKey[]]),
  district: z.enum(districts), purpose: z.enum(Object.keys(purposes) as [keyof typeof purposes, ...(keyof typeof purposes)[]]),
  expiresAt: z.string(), confirmed: z.boolean(), peerConfirmed: z.boolean(),
  myConditions: savedConditions.nullish(), teamCanMatch: z.boolean().optional(),
  teamFriend: z.uuid().nullish(),
  state: z.enum(['PENDING', 'ACCEPTED', 'WAITING', 'MATCHED', 'DECLINED', 'CANCELLED', 'EXPIRED']),
  token: inviteToken.nullish(), rematching: z.boolean().default(false), v15: z.boolean().default(false),
});
export type SocialingUnit = z.infer<typeof unitSchema>;
export const matchReview = z.object({
  unit: z.uuid(), match: z.uuid(), choice: z.enum(['ACCEPT', 'REMATCH']).nullable(), partnerChoice: z.enum(['ACCEPT', 'REMATCH']).nullable(),
  canAccept: z.boolean(), canRematch: z.boolean(), rematchAvailable: z.boolean(), teamsAccepted: z.number().int().min(0).max(2),
  opponents: z.array(z.uuid()),
  profiles: z.array(z.object({
    id: z.uuid(), name: z.string(), photo: z.string().nullable(), age: z.number().nullable(),
    gender: z.string().nullable(), region: z.string().nullable(), intent: z.number().int().min(1).max(5).nullable(),
  })),
  deposit: z.object({
    amount: z.number(), deadline: z.string(), mine: z.enum(['UNPAID', 'HELD', 'REFUNDED']),
    funded: z.number(), mock: z.boolean(),
  }).nullable().default(null),
});
export const socialingMatch = z.object({
  activity: z.string(), district: z.string(), minutes: z.number(), quorum: z.number(), composition: z.enum(['2+2', '2+1+1', '1+1+1+1']),
  match: idSchema.nullable().default(null), experienceFlow: z.boolean().default(false),
  windows: z.array(z.object({ start: z.string(), end: z.string() })), budget: z.number(), review: matchReview.nullable().default(null),
});
type Slot = { start: string; end: string };
export type Conditions = Pick<SocialingUnit, 'activity' | 'district' | 'purpose'>;
export type MatchConsent = {
  activities?: string[]; openToNew?: boolean; windows: Slot[]; formats: (keyof typeof formats)[]; genders: string[]; budget: number; consent: boolean; relationshipIntent: RelationshipIntent;
};

export function seoulDays(now: number) {
  return Array.from({ length: 14 }, (_, index) =>
    new Date(now + (index + 1) * 86_400_000 + 9 * 3_600_000).toISOString().slice(0, 10));
}

export function seoulWindow(date: string, hour: number, endHour = hour + 3): Slot {
  const start = Date.parse(date + 'T' + String(hour).padStart(2, '0') + ':00:00+09:00');
  return { start: new Date(start).toISOString(), end: new Date(start + (endHour - hour) * 3_600_000).toISOString() };
}

export const seoulTime = (value: string, date = true) => new Intl.DateTimeFormat('ko-KR', {
  timeZone: 'Asia/Seoul', ...(date ? { month: 'numeric', day: 'numeric', weekday: 'short' } : {}),
  hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
}).format(new Date(value));

const roundCandidate = z.object({
  id: z.uuid(), intro: z.string(), activity: z.string(), district: z.enum(districts), purpose: z.enum(Object.keys(purposes) as [keyof typeof purposes, ...(keyof typeof purposes)[]]),
  budget: z.number(), commonActivities: z.array(z.string()), activities: z.array(z.string()),
  windows: z.array(z.object({ start: z.string(), end: z.string() })), otherTeams: z.boolean(),
  profiles: z.array(z.object({ name: z.string(), age: z.number(), region: z.string() })),
});
export const roundSchema = z.object({
  enabled: z.boolean(), eligible: z.boolean(), unit: z.uuid().nullable(), round: z.uuid().nullable(),
  deadline: z.string().nullable(), availableAt: z.string().nullable(),
  outcome: z.enum(['MATCHED', 'UNASSIGNED', 'WITHDRAWN', 'REMATCH', 'UNAVAILABLE', 'NO_RESPONSE', 'REVIEW_REQUIRED']).nullable(),
  activities: z.array(z.string()), candidates: z.array(roundCandidate).max(3),
  submitted: z.boolean(), partnerSubmitted: z.boolean(), selected: z.array(z.uuid()), partnerSelected: z.array(z.uuid()),
  myRematch: z.boolean(), partnerRematch: z.boolean(),
  assignment: z.object({ match: z.uuid(), teammate: z.uuid() }).nullable().default(null),
  rematch: z.object({ available: z.boolean(), cost: z.number(), waitHours: z.number(), limitUntil: z.iso.datetime({ offset: true }).nullish() }),
});
export type SocialingRound = z.infer<typeof roundSchema>;
