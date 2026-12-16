import { Badge, Card, Empty, ErrorText, NavRow, Skeleton, T } from '@/components/ui';
import { experienceHref, sessionTime } from '@/features/experience-programs/contract';
import { useProgramNotices } from './api';

const programStatus = {
  OFFERED: '참가 초대', APPROVAL_PENDING: '승인 대기', WAITING_TERMS: '참가 동의 필요',
  PAYMENT_PENDING: '개별 결제 대기', CONFIRMED: '참가 확정',
};

export function ProgramNotices() {
  const notices = useProgramNotices();
  if (notices.isPending) return <Skeleton count={1} />;
  if (notices.error) return <ErrorText error={notices.error} retry={() => void notices.refetch()} />;
  if (!notices.data.length) return <Empty title="참가 중인 프로그램 공지가 없어요" icon="calendar" />;
  return notices.data.map((notice) => <Card key={notice.id}>
    <Badge>{programStatus[notice.state]}</Badge>
    <NavRow href={experienceHref(notice.id)} title={notice.title} icon="calendar" subtitle={sessionTime(notice.nextStartsAt)} />
    {notice.needsReconfirmation && <T>일정이나 참가 조건이 바뀌었어요. 프로그램에서 다시 확인해 주세요.</T>}
    {notice.announcement ? <T selectable>{notice.announcement}</T> : null}
    {notice.requirements ? <T type="small">준비물 · {notice.requirements}</T> : null}
  </Card>);
}
