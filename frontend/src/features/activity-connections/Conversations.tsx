import { router, useLocalSearchParams } from 'expo-router';
import { useEffect, useState, type ReactNode } from 'react';
import { Pressable, StyleSheet, View } from 'react-native';
import { Avatar } from '@/components/photos';
import { Badge, Button, Card, Choice, Empty, ErrorText, Field, Heading, Icon, NavRow, Row, Screen, Skeleton, T, useColors } from '@/components/ui';
import { sessionTime } from '@/features/experience-programs/contract';
import { useFriendGroup } from '@/features/friend-groups/api';
import { idSchema } from '@/infrastructure/supabase/contracts';
import { useData } from '@/lib/api';
import { observeInterestReceived } from '@/lib/product-observation';
import {
  conversationHref, conversationScope, matchedActivityHref, useActivityConnectionWrite,
  useActivityConversation, useContactSettings, useIntroductions, usePrivateChats,
} from './api';
import { SafetyForm } from './SafetyForm';

const states = {
  PENDING: '응답 대기', ACCEPTED: '1대1 매칭 완료', DECLINED: '거절됨', WITHDRAWN: '철회 또는 대화 종료', EXPIRED: '그룹 종료',
};
const wrap = { flexWrap: 'wrap', gap: 8 } as const;

export function Conversations({ jointRequests }: { jointRequests?: ReactNode }) {
  const params = useLocalSearchParams<{ section?: string; request?: string }>();
  const requests = params.section === 'requests';
  const showJoint = params.request === 'joint';
  return <Screen pageWidth={700}>
    <Heading title={requests ? '요청' : '채팅'} action={<Button compact variant="secondary"
      label={requests ? '대화 목록' : '요청'} onPress={() => router.setParams({ section: requests ? 'chats' : 'requests' })} />} />
    {requests ? <>
      <Row style={wrap}>
        <Choice label="호감 메시지" active={!showJoint} onPress={() => router.setParams({ request: 'interest' })} compact />
        <Choice label="공동 참여 요청" active={showJoint} onPress={() => router.setParams({ request: 'joint' })} compact />
      </Row>
      {showJoint ? jointRequests : <IntroductionRequests />}
    </> : <SocialChats />}
  </Screen>;
}

function IntroductionRequests() {
  const inbox = useIntroductions();
  const items = inbox.isError ? undefined : inbox.data;
  return <>
    {inbox.isPending && <Skeleton count={1} />}
    <ErrorText error={inbox.error} retry={() => void inbox.refetch()} />
    {items?.length === 0 && <Empty title="주고받은 호감 메시지가 없어요" icon="message-circle" />}
    {items?.map((item) => <IntroductionCard key={item.id} item={item} />)}
  </>;
}

function IntroductionCard({ item }: { item: NonNullable<ReturnType<typeof useIntroductions>['data']>[number] }) {
  const write = useActivityConnectionWrite();
  const [report, setReport] = useState(false);
  const [reason, setReason] = useState('');
  const [actions, setActions] = useState(false);
  const [confirmBlock, setConfirmBlock] = useState(false);
  useEffect(() => { if (item.incoming && item.state !== 'EXPIRED') observeInterestReceived(item.id); }, [item.id, item.incoming, item.state]);
  return <Card>
    <Row>
      <Avatar path={item.photo} name={item.nickname} size={48} />
      <View style={{ flex: 1, gap: 3 }}>
        <T type="h3">{item.nickname}</T>
        {item.activity ? <T type="small">{item.activity}</T> : null}
      </View>
    </Row>
    <Row style={wrap}><Badge>{states[item.state]}</Badge><T type="small">{item.incoming ? '받은 메시지' : '보낸 메시지'}</T></Row>
    <T selectable>{item.body}</T>
    {item.state === 'EXPIRED' && <T type="small">그룹이 종료되어 이 요청에 응답할 수 없어요.</T>}
    {item.state === 'ACCEPTED' && <NavRow href={conversationHref('private', item.id)} title="개인 대화 열기" icon="message-circle" />}
    <Row style={wrap}>
      {item.incoming && item.state === 'PENDING' && <>
        <Button label="대화 수락" compact busy={write.isPending} onPress={() => write.mutate({ action: 'accept', body: { id: item.id } })} />
        <Button label="거절" compact variant="secondary" disabled={write.isPending}
          onPress={() => write.mutate({ action: 'decline', body: { id: item.id } })} />
      </>}
      {!item.incoming && item.state === 'PENDING' && <Button label="메시지 철회" compact variant="secondary" busy={write.isPending}
        onPress={() => write.mutate({ action: 'withdraw', body: { id: item.id } })} />}
      {item.state !== 'EXPIRED' && <Button label={actions ? '메시지 옵션 닫기' : '메시지 옵션'} compact variant="ghost" onPress={() => setActions(!actions)} />}
    </Row>
    {item.state !== 'EXPIRED' && actions && <Row style={wrap}>
      {item.incoming && <Button label="메시지 신고" compact variant="ghost" onPress={() => { setReport(!report); setReason(''); }} />}
      <Button label={confirmBlock ? '상대 차단 확인' : '상대 차단'} compact variant={confirmBlock ? 'danger' : 'ghost'}
        busy={write.isPending} onPress={() => confirmBlock ? write.mutate({ action: 'block', body: { id: item.id } }) : setConfirmBlock(true)} />
    </Row>}
    {item.state !== 'EXPIRED' && actions && report && <ReportForm reason={reason} setReason={setReason} busy={write.isPending}
      cancel={() => setReport(false)} submit={() => write.mutate({
        action: 'report_introduction', body: { id: item.id, text: reason },
      }, { onSuccess: () => setReport(false) })} />}
    <ErrorText error={write.error} />
  </Card>;
}

function SocialChats() {
  const chats = usePrivateChats();
  const group = useFriendGroup();
  const room = !group.error && group.data?.state === 'ACTIVE' ? group.data.room : undefined;
  return <>
    {room && <ActiveGroupChat room={room} introRequired={group.data?.introRequired} />}
    {group.isPending && <Skeleton count={1} />}
    {chats.isPending && <Skeleton count={1} />}
    <ErrorText error={chats.error} retry={() => void chats.refetch()} />
    <ErrorText error={group.error} retry={() => void group.refetch()} />
    {!room && group.isSuccess && chats.data?.length === 0 && !chats.error && <Empty title="열린 대화가 없어요" icon="message-circle" />}
    {!chats.error && chats.data?.map((chat) => <ConversationRow key={chat.id} name={chat.nickname} preview={chat.lastMessage}
      at={chat.lastMessageAt} avatar={<Avatar path={chat.photo} name={chat.nickname} size={48} circle />}
      open={() => router.push(conversationHref('private', chat.id))} />)}
  </>;
}

function ActiveGroupChat({ room, introRequired }: { room: string; introRequired?: boolean }) {
  const group = useData('group', { id: room }, true, 15000);
  const item = group.data;
  const colors = useColors();
  return <>
    <ConversationRow name={item?.name ?? '현재 그룹 대화'} preview={introRequired ? '그룹 소개 확인' : item?.latestMessage}
      at={item?.latestAt} unread={introRequired ? undefined : item?.unread}
      avatar={<View style={[styles.groupIcon, { backgroundColor: colors.surfaceSubtle }]}><Icon name="users" size={22} /></View>}
      open={() => router.push({ pathname: '/group/[id]', params: { id: room } })} />
    <ErrorText error={group.error} retry={() => void group.refetch()} />
  </>;
}

function ConversationRow({ name, preview, at, unread, avatar, open }: {
  name: string; preview?: string | null; at?: string | null; unread?: number; avatar: ReactNode; open: () => void;
}) {
  const colors = useColors();
  const count = unread ?? 0;
  return <Pressable accessibilityRole="button" accessibilityLabel={name + ' 대화 열기' + (count ? ` · 읽지 않은 메시지 ${count}개` : '')}
    style={({ pressed }) => [styles.chatRow, { borderColor: colors.border, opacity: pressed ? 0.68 : 1 }]} onPress={open}>
    {avatar}
    <View style={{ flex: 1, gap: 3 }}>
      <T type="h3" numberOfLines={1}>{name}</T>
      <T type="small" numberOfLines={1}>{preview ?? '아직 보낸 메시지가 없어요.'}</T>
    </View>
    <View style={{ alignItems: 'flex-end', gap: 4 }}>
      {at ? <T type="caption">{sessionTime(at)}</T> : null}
      {count > 0 && <Badge tone="attention">{count}</Badge>}
    </View>
  </Pressable>;
}

const styles = StyleSheet.create({
  chatRow: { minHeight: 64, alignItems: 'center', flexDirection: 'row', gap: 10, borderBottomWidth: StyleSheet.hairlineWidth },
  groupIcon: { width: 48, height: 48, borderRadius: 24, alignItems: 'center', justifyContent: 'center' },
});

export function ContactSettings() {
  const setting = useContactSettings();
  const write = useActivityConnectionWrite();
  return <>
    <Heading title="활동 호감 메시지 수신" />
    <T type="small">참가자 공개에 동의한 활동에서 받을 수 있어요. 하루 최대 3개까지 무료로 보내고 받을 수 있어요.</T>
    <Button label={setting.data ? '호감 메시지 수신 끄기' : '호감 메시지 수신 켜기'} variant="secondary"
      disabled={setting.data === undefined} busy={write.isPending}
      onPress={() => write.mutate({ action: 'set_settings', body: { enabled: !setting.data } })} />
    <ErrorText error={setting.error ?? write.error} />
  </>;
}

export function ActivityConversation({ pairForm }: {
  pairForm?: (room: string, peer: string, close: () => void) => ReactNode;
}) {
  const params = useLocalSearchParams<{ id: string; scope?: string }>();
  const scope = conversationScope.safeParse(params.scope).data;
  const id = idSchema.safeParse(params.id).data;
  const read = useActivityConversation(scope ?? 'private', id ?? '', Boolean(scope && id));
  const write = useActivityConnectionWrite();
  const [text, setText] = useState('');
  const [report, setReport] = useState<string>();
  const [reason, setReason] = useState('');
  const [pairOpen, setPairOpen] = useState(false);
  const [safetyOpen, setSafetyOpen] = useState(false);
  const [confirmation, setConfirmation] = useState<'block' | 'withdraw'>();
  const data = read.error ? undefined : read.data;
  const match = scope === 'private' ? data?.context : undefined;
  const title = scope === 'private' ? data?.context?.nickname ?? '개인 대화' : scope === 'pod' ? '내 소그룹 대화' : '참여 전 활동 대화';
  const context = { scope, context: id };
  return <Screen back pageWidth={700}>
    <Heading title={title} subtitle={scope === 'private' ? data?.context?.activity ?? undefined : scope === 'pod' ? '함께 활동할 소그룹 구성원과 이야기할 수 있어요.' : '준비물이나 활동 분위기를 물어보세요.'} />
    {scope && scope !== 'private' && scope !== 'pod' && <T type="small">이 대화에 글을 써도 활동 참가 상태는 그대로예요. 닉네임과 참가 상태가 표시됩니다.</T>}
    {!scope || !id ? <Empty title="열 수 없는 대화예요" /> : read.isPending && <Skeleton />}
    <ErrorText error={read.error ?? write.error} retry={read.error ? () => void read.refetch() : undefined} />
    {match && <Card>
      {match.jointAllowed && <NavRow href={matchedActivityHref(match.peer, match.id, 'private_chat')} title="공동 참여할 활동 찾기" icon="calendar" />}
      {match.pairAllowed && pairForm && <Button label={pairOpen ? '2인 활동 작성 접기' : '2인 활동 제안'} variant="secondary" compact
        onPress={() => setPairOpen(!pairOpen)} />}
      <Button label={safetyOpen ? '대화 옵션 닫기' : '대화 옵션'} variant="ghost" compact
        onPress={() => { setSafetyOpen(!safetyOpen); setConfirmation(undefined); }} />
      {safetyOpen && <>
        <NavRow href={{ pathname: '/report', params: { userId: match.peer } }} title="상대 신고" icon="shield" />
        <Row style={wrap}>
          <Button label={confirmation === 'block' ? '상대 차단 확인' : '상대 차단'} compact
            variant={confirmation === 'block' ? 'danger' : 'ghost'} busy={write.isPending}
            onPress={() => confirmation === 'block'
              ? write.mutate({ action: 'block', body: { id: match.id } }, { onSuccess: () => router.dismissTo('/social?section=chats') })
              : setConfirmation('block')} />
          <Button label={confirmation === 'withdraw' ? '대화 종료 확인' : '대화 종료'} compact
            variant={confirmation === 'withdraw' ? 'danger' : 'ghost'} busy={write.isPending}
            onPress={() => confirmation === 'withdraw'
              ? write.mutate({ action: 'withdraw', body: { id: match.id } }, { onSuccess: () => router.dismissTo('/social?section=chats') })
              : setConfirmation('withdraw')} />
        </Row>
      </>}
    </Card>}
    {match?.pairAllowed && pairOpen && pairForm?.(match.context, match.peer, () => setPairOpen(false))}
    {data && <>
      {data.posts.length === 0 && <Empty title="아직 대화가 없어요" icon="message-circle" />}
      {data.posts.map((message) => <Card key={message.id}>
        <Row style={wrap}>
          <T type="h3">{message.mine ? '나' : message.nickname}</T>
          {message.role ? <Badge>{message.role}</Badge> : null}
          <T type="small">{sessionTime(message.createdAt)}</T>
        </Row>
        <T selectable>{message.text}</T>
        {!message.mine && <Row style={wrap}>
          <Button label="이 글 신고" compact variant="ghost" onPress={() => { setReason(''); setReport(message.id); }} />
          <Button label="작성자 차단" compact variant="ghost" busy={write.isPending}
            onPress={() => write.mutate({ action: 'block_post', body: { ...context, id: message.id } })} />
        </Row>}
        {report === message.id && (scope === 'pod'
          ? <SafetyForm busy={write.isPending} allowMove allowBlock cancel={() => setReport(undefined)}
            submit={(details) => write.mutate({ action: 'report_post', body: { ...context, id: message.id, ...details } },
              { onSuccess: () => setReport(undefined) })} />
          : <ReportForm reason={reason} setReason={setReason} busy={write.isPending}
            cancel={() => setReport(undefined)} submit={() => write.mutate({
              action: 'report_post', body: { ...context, id: message.id, text: reason },
            }, { onSuccess: () => setReport(undefined) })} />)}
      </Card>)}
      <Card>
        <Field label="메시지" value={text} onChangeText={setText} maxLength={400} multiline />
        <Button label="보내기" icon="send" busy={write.isPending} disabled={!text.trim()}
          onPress={() => write.mutate({ action: 'post', body: { ...context, text } }, { onSuccess: () => setText('') })} />
      </Card>
    </>}
  </Screen>;
}

function ReportForm({ reason, setReason, busy, cancel, submit }: {
  reason: string; setReason: (value: string) => void; busy: boolean; cancel: () => void; submit: () => void;
}) {
  return <>
    <Field label="신고 사유" value={reason} onChangeText={setReason} maxLength={400} multiline />
    <Row style={wrap}>
      <Button label="신고 접수" variant="danger" compact busy={busy} disabled={!reason.trim()} onPress={submit} />
      <Button label="취소" variant="ghost" compact onPress={cancel} />
    </Row>
  </>;
}
