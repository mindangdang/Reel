import { useState } from 'react';
import { Choice, ErrorText, Field, Row, Skeleton, T } from '@/components/ui';
import { useIntentCatalog } from '@/features/meeting-intents/api';
import { matchingActivities } from '@/features/meeting-intents/contract';
import { useApp } from '@/lib/api';

export function ActivitySearch({ activity, searchText = '', choose, suggestions = 5 }: {
  activity?: string; searchText?: string; choose: (activity: string) => void; suggestions?: number;
}) {
  const uid = useApp((state) => state.uid);
  const catalog = useIntentCatalog(uid ?? undefined);
  const [input, setInput] = useState(searchText);
  const query = input.trim();
  const entries = catalog.data ? matchingActivities(catalog.data, query).slice(0, query ? 10 : suggestions) : [];
  return <>
    <Field label="활동 검색" value={input} onChangeText={setInput} placeholder="산책, 카페, 독서…" maxLength={50} />
    <ErrorText error={catalog.error} retry={() => void catalog.refetch()} />
    {catalog.isPending && <Skeleton />}
    <Row style={{ flexWrap: 'wrap' }}>
      {entries.map((entry) => <Choice key={entry.id} label={entry.label} active={activity === entry.id}
        onPress={() => choose(entry.id)} />)}
    </Row>
    {query && catalog.data && !entries.length ? <T type="small">일치하는 활동이 없어요. 다른 이름으로 검색해 보세요.</T> : null}
  </>;
}
