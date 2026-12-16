import { Button, Row } from '@/components/ui';
import { useFriendChatVisit, useFriendGroup } from './api';
import { useGroupConversation } from './conversation-api';
import { GroupConversationPrompt } from './GroupConversationPrompt';
import { SocialingMissions } from './SocialingMissions';

export function GroupChatActions({ room, showStarters, draft, answer }: {
  room: string; showStarters: boolean; draft: (value: string) => void; answer: (id: string) => void;
}) {
  const conversation = useGroupConversation(room);
  const group = useFriendGroup();
  const active = group.data?.room === room ? group.data : undefined;
  useFriendChatVisit(room, active?.v113 === true, false);
  const prompt = conversation.data?.prompt;
  return <>
    {prompt ? <GroupConversationPrompt key={prompt.id} room={room} value={prompt} answer={answer} />
      : showStarters && <Row style={{ flexWrap: 'wrap' }}>
        <Button label="주말 일정 묻기" compact variant="ghost" onPress={() => draft('이번 주말에 시간 괜찮은 분 있나요?')} />
        <Button label="가볍게 인사하기" compact variant="ghost" onPress={() => draft('안녕하세요! 요즘 즐겨 하는 취미가 있으세요?')} />
      </Row>}
    {(active?.socialing?.experienceFlow || active?.socialing?.review) && <SocialingMissions key={room} room={room} />}
  </>;
}
