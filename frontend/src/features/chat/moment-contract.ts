import { z } from 'zod';
import { idSchema } from '@/infrastructure/supabase/contracts';

export const emojis = ['❤️', '👍', '😊', '🙌'] as const;
export const emojiNames: Record<typeof emojis[number], string> = { '❤️': '하트', '👍': '좋아요', '😊': '미소', '🙌': '만세' };
export const reactionSchema = z.object({ userId: idSchema, name: z.string(), emoji: z.enum(emojis) });
export const momentSchema = z.object({
  id: idSchema,
  caption: z.string().nullable(),
  missionId: z.string().nullable(),
  reactions: z.array(reactionSchema),
});
export const publicationSchema = z.object({
  state: z.enum(['MISSING', 'PENDING', 'PUBLISHED', 'DELETED']),
  messageId: idSchema.nullable(),
});

export const photoMissions = [
  { id: 'right-now', title: '지금 하고 있는 일', question: '오늘 이 일을 하면서 가장 좋았던 점은 뭐예요?' },
  { id: 'favorite-place', title: '요즘 자주 가는 장소', question: '이곳에 자주 가는 이유가 궁금해요.' },
  { id: 'favorite-food', title: '좋아하는 음식', question: '이 메뉴를 처음 먹는다면 뭘 같이 시키면 좋을까요?' },
  { id: 'recent-activity', title: '최근에 즐긴 활동', question: '처음 해 보는 사람에게 어떤 팁을 주고 싶어요?' },
  { id: 'weekend', title: '이번 주말에 하고 싶은 일', question: '이번 주말엔 어떤 분위기에서 시간을 보내고 싶어요?' },
  { id: 'my-taste', title: '취향을 보여주는 사진', question: '언제부터 이런 취향을 좋아했어요?' },
  { id: 'first-meeting', title: '첫 만남에서 기대하는 경험', question: '첫 만남에서 다 같이 해 보면 좋을 게 있을까요?' },
] as const;

const captionQuestions: [RegExp, string][] = [
  [/카페|커피|공부|과제/, '이런 분위기에서 자주 시간을 보내요?'],
  [/산책|공원|강변/, '다음에 같이 걸어 보고 싶은 길이 있어요?'],
  [/운동|러닝|축구|등산/, '처음 시작할 때 어떤 점이 재미있었어요?'],
  [/음식|점심|저녁|맛집/, '이 음식은 어디에서 처음 먹어 봤어요?'],
  [/영화|책|드라마|전시/, '어떤 점이 가장 기억에 남았어요?'],
];

export function momentQuestions(moment: z.infer<typeof momentSchema>) {
  const mission = photoMissions.find((item) => item.id === moment.missionId);
  const byCaption = captionQuestions.find(([pattern]) => pattern.test(moment.caption ?? ''))?.[1];
  return [mission?.question, byCaption, '이 사진에 담긴 순간에 대해 더 들려줄래요?']
    .filter((item): item is string => Boolean(item));
}
