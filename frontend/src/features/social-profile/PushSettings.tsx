import AsyncStorage from '@react-native-async-storage/async-storage';
import { useEffect, useState } from 'react';
import { Badge, Button, Card, ErrorText, Heading, T, useColors } from '@/components/ui';
import { ExperiencePreferences } from '@/features/experiences/Preferences';
import { useApp, useCommand } from '@/lib/api';
import { supportsPush } from '@/lib/config';
import { detachPush, enablePush } from '@/lib/push';

// Device-local mirror of the account preview preference, used only to render
// the toggle; the server preference is authoritative at dispatch time.
const previewMirrorKey = (uid: string) => `dongne-push-preview:${uid}`;

export function PushSettings({ enabled, refreshSelf }: { enabled: boolean; refreshSelf: () => Promise<unknown> }) {
  const colors = useColors();
  const update = useCommand();
  const uid = useApp((state) => state.uid);
  const [pushBusy, setPushBusy] = useState(false);
  const [pushError, setPushError] = useState<unknown>();
  const [pushEnabled, setPushEnabled] = useState(false);
  const [preview, setPreview] = useState(false);
  useEffect(() => {
    if (!uid) return;
    void AsyncStorage.getItem(previewMirrorKey(uid)).then((value) => setPreview(value === '1')).catch(() => undefined);
  }, [uid]);
  async function register() {
    if (!uid) return;
    setPushBusy(true);
    setPushError(undefined);
    try { await enablePush(uid); setPushEnabled(true); await refreshSelf(); }
    catch (error) { setPushError(error); }
    finally { setPushBusy(false); }
  }
  function togglePreview() {
    if (!uid) return;
    const next = !preview;
    update.mutate({ action: 'push_preview_settings', body: { enabled: next } }, {
      onSuccess: () => {
        setPreview(next);
        void AsyncStorage.setItem(previewMirrorKey(uid), next ? '1' : '0').catch(() => undefined);
      },
    });
  }
  return <>
    <Heading title="알림 설정" />
    <Card>
      <T color={colors.textSecondary}>받은 초대와 그룹 메시지는 앱의 알림함에서 확인할 수 있어요.</T>
      <T color={colors.textSecondary}>푸시 수신을 끄면 새 희망 활동이 열릴 때 받는 알림도 꺼져요.</T>
      {!supportsPush && <T color={colors.textSecondary}>기기 푸시는 EAS 프로젝트가 연결된 모바일 빌드에서 등록할 수 있어요.</T>}
      {pushEnabled && <Badge icon="check">이 기기 등록됨</Badge>}
      <Badge tone="neutral">푸시 수신 {enabled ? '허용' : '꺼짐'}</Badge>
      {supportsPush && <Button label="이 기기 푸시 등록" icon="bell" busy={pushBusy} onPress={() => void register()} />}
      <Button label={enabled ? '푸시 알림 끄기' : '푸시 수신 허용'} variant="ghost" disabled={update.isPending}
        onPress={() => update.mutate({ action: 'notifications_settings', body: { enabled: !enabled } },
          { onSuccess: () => { if (enabled) { setPushEnabled(false); void detachPush().catch(() => undefined); } } })} />
      <T color={colors.textSecondary}>메시지 미리보기를 켜면 잠금 화면 알림에 메시지 내용이 보여요. 끄면 보낸 사람만 표시돼요.</T>
      <Badge tone="neutral">메시지 미리보기 {preview ? '켜짐' : '꺼짐'}</Badge>
      <Button label={preview ? '메시지 미리보기 끄기' : '메시지 미리보기 켜기'} variant="ghost" disabled={update.isPending}
        onPress={togglePreview} />
      <ErrorText error={pushError} />
    </Card>
    <ExperiencePreferences />
    <ErrorText error={update.error} />
  </>;
}
