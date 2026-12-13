import { Choice, Row } from '@/components/ui';
import type { Preferences } from './api';

type Privacy = Pick<Preferences, 'shareBasics' | 'sharePhoto' | 'receive'>;

export function PrivacyChoices({ current, change }: { current: Privacy; change: (next: Privacy) => void }) {
  const labels = { shareBasics: '나이·성별·지역·직업 공개', sharePhoto: '프로필 사진 공개', receive: '그룹원의 개인 요청 받기' };
  return <Row style={{ flexWrap: 'wrap' }}>
    {(Object.keys(labels) as (keyof Privacy)[]).map((key) =>
      <Choice key={key} label={labels[key]} active={current[key]} onPress={() => change({ ...current, [key]: !current[key] })} />)}
  </Row>;
}
