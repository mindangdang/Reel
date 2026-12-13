import { router, useLocalSearchParams } from 'expo-router';
import { useState } from 'react';
import { Button, Card, Choice, ErrorText, Field, Heading, Row, Screen, T } from '@/components/ui';
import { useCommand } from '@/lib/api';

const categories = ['불쾌한 언행', '안전 문제', '기타'];

export default function Report() {
  const { userId, groupId, messageId, context } = useLocalSearchParams<{
    userId?: string; groupId?: string; messageId?: string; context?: string;
  }>();
  const socialing = context === 'socialing' && Boolean(userId);
  const [category, setCategory] = useState('');
  const [reason, setReason] = useState('');
  const update = useCommand();

  return <Screen back>
    <Heading title={messageId ? '메시지 신고' : groupId ? '그룹 신고' : '사용자 신고'} subtitle="신고는 운영자가 검토해요." />
    <Card>
      {update.isSuccess ? <><T>신고를 접수했어요.</T><Button label="닫기" onPress={() => router.canGoBack() ? router.back() : router.replace('/')} /></> :
        <>{socialing && <Row style={{ flexWrap: 'wrap' }}>
          {categories.map((item) => <Choice key={item} label={item} active={item === category} onPress={() => setCategory(item)} />)}
        </Row>}
          <Field label="신고 사유" value={reason} onChangeText={setReason} maxLength={socialing ? 480 : 500} multiline />
          <ErrorText error={update.error} />
          <Button label="신고 제출" icon="flag" disabled={!reason.trim() || (socialing && !category)} busy={update.isPending}
            onPress={() => update.mutate({ action: 'report', body: {
              userId, groupId, messageId, reason: socialing ? '[' + category + '] ' + reason.trim() : reason,
            } })} /></>}
    </Card>
  </Screen>;
}
