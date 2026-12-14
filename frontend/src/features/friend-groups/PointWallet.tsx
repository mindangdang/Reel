import { Badge, Card, ErrorText, Heading, NavRow, Row, Screen, Skeleton, T } from '@/components/ui';
import { sessionTime } from '@/features/experience-programs/contract';
import { useFriendWallet } from './api';

const reasonLabel: Record<string, string> = {
  welcome: '첫 그룹 참여', first: '그룹 첫 대화', restart: '그룹 대화 다시 시작',
  reply: '유효한 답장', exchange: '서로 답장한 대화', proposal: '그룹 활동 제안', vote: '활동 가능 시간 투표',
  confirmed: '활동 일정 확정', attended: '검증된 활동 참석', mission: '소셜링 소개 미션',
  v15_welcome: '친구 동반 가입 완료', v15_chat: '그룹 내 첫 상호 대화', v15_mission: '선택 미션 완료',
  v15_attended: '오프라인 만남 인증', v15_memory: '공동 추억 기록', v15_repeat: '재만남 인증',
  v15_deposit: '약속 크레딧 예치', v15_release: '예치 크레딧 반환', v15_rematch: '자발적 재매칭',
  interest: '그룹원에게 관심 보내기', pair: '2인 활동 제안', program: '특정 그룹원에게 프로그램 제안',
  recall: '공동 참석자에게 관심 보내기', return: '무효 요청 포인트 반환', revoke_reward: '검토 후 보상 조정',
};

export function PointLink({ balance }: { balance?: number }) {
  return <NavRow href="/friend-points" title={balance == null ? '내 크레딧' : '내 크레딧 · ' + balance + 'C'}
    subtitle="잔액과 획득·사용 내역" icon="award" />;
}

export default function PointWallet() {
  const wallet = useFriendWallet();
  return <Screen back pageWidth={720}>
    <Heading title="내 크레딧" />
    {wallet.isPending && <Skeleton />}
    <ErrorText error={wallet.error} retry={() => void wallet.refetch()} />
    {wallet.data && <>
      <Card>
        <T type="small">사용 가능한 크레딧</T>
        <T type="hero">{wallet.data.balance}C</T>
        {wallet.data.debt > 0 && <T type="small">조정된 {wallet.data.debt}P는 다음 지급분에서 차감돼요.</T>}
        <T type="small">친구 동반 가입, 첫 상호 대화, 선택 미션과 확인된 만남에 크레딧을 받을 수 있어요.</T>
      </Card>
      <Card>
        <Heading title="크레딧 사용" />
        <T>합의한 약속의 예치와 팀원이 모두 동의한 재매칭에 사용해요.</T>
        <T>서로 관심을 확인한 사람에게 2인 활동이나 프로그램을 무료로 제안할 수 있어요.</T>
      </Card>
      {wallet.data.reliability && wallet.data.reliability.evidence.length > 0 && <Card>
        <Heading title="내 약속 이행 기록" subtitle="최근 180일 · 나만 볼 수 있어요." />
        <T>확인된 참석 {wallet.data.reliability.verified}회 · 확인된 무단 불참 {wallet.data.reliability.verifiedFailures}회</T>
        {wallet.data.reliability.evidence.map((entry) => <NavRow key={entry.id}
          href={{ pathname: '/group-activity/[id]', params: { id: entry.id } }}
          title={entry.outcome === 'ATTENDED' ? '참석 확인' : '무단 불참 확인'} subtitle={sessionTime(entry.at)} icon="calendar" />)}
      </Card>}
      <Heading title="최근 획득·사용 내역" />
      {wallet.data.entries.length === 0 && <T>아직 포인트 내역이 없어요.</T>}
      {wallet.data.entries.map((item) => <Card key={item.id}>
        <Row style={{ justifyContent: 'space-between', flexWrap: 'wrap' }}>
          <T>{reasonLabel[item.reason] ?? '크레딧 내역'}</T>
          <Badge tone={item.delta > 0 ? 'success' : 'neutral'}>{item.delta > 0 ? '+' : ''}{item.delta}C</Badge>
        </Row>
        <T type="small">{sessionTime(item.at)}{item.synthetic ? ' · 모의' : ''}</T>
      </Card>)}
    </>}
  </Screen>;
}
