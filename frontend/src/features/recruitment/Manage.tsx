import { useLocalSearchParams } from 'expo-router';
import { useState } from 'react';
import { Badge, Button, Card, Empty, ErrorText, Heading, NavRow, Row, Screen, Skeleton, T, useColors } from '@/components/ui';
import { lifestyleLabel } from '@/features/social-profile/lifestyle';
import { idSchema } from '@/infrastructure/supabase/contracts';
import { useRecruitment, useRecruitmentWrite } from './api';
import { statusLabels, type Application } from './contract';

function Review({ item }: { item: Application }) {
  const colors = useColors();
  const review = useRecruitmentWrite('review');
  const refresh = useRecruitmentWrite('refresh');
  const person = item.applicant;
  return <Card>
    <T type="h3" accessibilityRole="header">{person?.nickname ?? '가입 신청'}</T>
    <Badge>{item.status === 'DECLINED' ? '검토 완료' : statusLabels[item.status]}</Badge>
    {person && <>
      <T>{person.region} · {person.age}세</T>
      {Boolean(person.bio) && <T>{person.bio}</T>}
      {person.commonInterests.length > 0 && <T type="small">공통 관심사 · {person.commonInterests.join(' · ')}</T>}
      {item.lifestyle.length > 0 && <Row style={{ flexWrap: 'wrap' }}>
        {item.lifestyle.map((field) => <Badge key={field.key} tone={field.common ? 'strong' : 'neutral'}>
          {lifestyleLabel(field.key, field.value) ?? field.value}
        </Badge>)}
      </Row>}
      {item.wishlist.length > 0 && <T type="small">공개 위시리스트 · {item.wishlist.map((saved) => saved.title).join(' · ')}</T>}
      {item.intents.length > 0 && <T type="small">관련 만남 의도 · {item.intents.map(({ title }) => title).join(' · ')}</T>}
      {item.trust && <T type="small">확인된 만남 {item.trust.meetings}회 · 다시 만난 기록 {item.trust.repeats}회</T>}
      <NavRow href={{ pathname: '/profile/[id]', params: { id: person.id } }} title="공개 프로필 보기" icon="user" />
    </>}
    {item.message ? <T type="small">{item.message}</T> : null}
    {item.status === 'PENDING' && <>
      <T type="small" color={colors.textSecondary} accessibilityLiveRegion="polite">
        {item.qualification === 'eligible' ? '현재 가입 조건을 충족해요.' :
          item.qualification === 'checking' ? '이동시간을 확인하고 있어요.' : '현재 가입 조건을 충족하지 못해요.'}
      </T>
      {item.qualification === 'checking' && <Button label="이동시간 다시 확인" variant="secondary" compact busy={refresh.isPending}
        onPress={() => refresh.mutate({ groupId: item.groupId, applicationId: item.id })} />}
      <Row style={{ flexWrap: 'wrap' }}>
        <Button label="신청 승인" compact busy={review.isPending} disabled={item.qualification !== 'eligible'}
          onPress={() => review.mutate({ applicationId: item.id, decision: 'approve' })} />
        <Button label="신청 거절" compact variant="secondary" disabled={review.isPending}
          onPress={() => review.mutate({ applicationId: item.id, decision: 'decline' })} />
      </Row>
    </>}
    <ErrorText error={review.error ?? refresh.error} />
  </Card>;
}

function RecruitmentClose({ id, status }: { id: string; status: 'OPEN' | 'PAUSED' | 'CLOSED' }) {
  const settings = useRecruitmentWrite('settings');
  const [confirmClose, setConfirmClose] = useState(false);
  return <Card>
    <T type="h3" accessibilityRole="header">기존 모집 마무리</T>
    <T accessibilityLiveRegion="polite">{status === 'OPEN' ? '모집이 열려 있어요. 새 신청은 종료됐으니, 모집을 일시중지하거나 종료할 수 있어요.' :
      status === 'PAUSED' ? '모집이 일시중지 상태예요. 종료하면 검토 중인 신청도 함께 마무리돼요.' : '모집이 종료됐어요.'}</T>
    {status !== 'CLOSED' && <Row style={{ flexWrap: 'wrap' }}>
      {status === 'OPEN' && <Button label="모집 일시중지" variant="secondary" busy={settings.isPending}
        onPress={() => settings.mutate({ groupId: id, status: 'PAUSED' })} />}
      <Button label={confirmClose ? '모집 종료 확인' : '모집 종료'} variant="secondary" busy={settings.isPending}
        onPress={() => confirmClose ? settings.mutate({ groupId: id, status: 'CLOSED' },
          { onSuccess: () => setConfirmClose(false) }) : setConfirmClose(true)} />
      {confirmClose && <Button label="종료하지 않기" variant="ghost" disabled={settings.isPending}
        onPress={() => setConfirmClose(false)} />}
    </Row>}
    <ErrorText error={settings.error} />
  </Card>;
}

export default function Manage() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const validId = idSchema.safeParse(id).success;
  const manage = useRecruitment('manage', { groupId: id }, validId);
  const consent = useRecruitmentWrite('consent');
  const data = manage.data;
  return <Screen back pageWidth={720}>
    <Heading title="가입 신청 검토" />
    {!validId ? <Empty title="그룹을 열 수 없어요" icon="users" /> :
      manage.isPending ? <Skeleton /> :
        manage.error ? <ErrorText error={manage.error} retry={() => void manage.refetch()} /> : data && <>
          {data.consent && <Card>
            <T type="h3" accessibilityRole="header">그룹 공개 동의</T>
            <T accessibilityLiveRegion="polite">그룹 공개에 동의했어요.</T>
            <Button label="모집 공개 동의 철회" variant="secondary" busy={consent.isPending}
              onPress={() => consent.mutate({ groupId: id, agreed: false })} />
            <ErrorText error={consent.error} />
          </Card>}
          {data.canManage && <RecruitmentClose id={id} status={data.status} />}
          {data.canManage ? <>
            <Heading title="받은 가입 신청" />
            {data.applications.length ? data.applications.map((item) => <Review key={item.id} item={item} />) :
              <Empty title="받은 가입 신청이 없어요" icon="clipboard" />}
          </> : !data.consent && <Empty title="확인할 내용이 없어요" icon="clipboard" />}
        </>}
  </Screen>;
}
