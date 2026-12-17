import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { z } from 'zod';
import { rpcCall } from '@/infrastructure/supabase/rpc';
import { Badge, Button, Card, ErrorText, Heading, T, useColors } from '@/components/ui';
import { ExperiencePreferences } from '@/features/experiences/Preferences';
import { useApp, useCommand } from '@/lib/api';
import { supportsPush } from '@/lib/config';
import { enablePush, usePushRegistration } from '@/lib/push';

export function PushSettings({ enabled, refreshSelf }: { enabled: boolean; refreshSelf: () => Promise<unknown> }) {
  const colors = useColors();
  const update = useCommand();
  const uid = useApp((state) => state.uid);
  const [pushBusy, setPushBusy] = useState(false);
  const [pushError, setPushError] = useState<unknown>();
  const device = usePushRegistration();
  const pushEnabled = Boolean(uid && device.uid === uid && device.validUntil);
  const preview = useQuery({
    queryKey: [uid, 'push-preview'], enabled: Boolean(uid), refetchInterval: 30_000,
    queryFn: () => rpcCall('push_preview_preference', {}, z.boolean()),
  });
  async function register() {
    if (!uid) return;
    setPushBusy(true);
    setPushError(undefined);
    try { await enablePush(uid); }
    catch (error) { setPushError(error); }
    finally { setPushBusy(false); await refreshSelf(); }
  }
  return <>
    <Heading title="알림 설정" />
    <Card>
      <T color={colors.textSecondary}>받은 초대와 그룹 메시지는 앱의 알림함에서 확인할 수 있어요.</T>
      <T color={colors.textSecondary}>푸시 수신을 끄면 새 희망 활동이 열릴 때 받는 알림도 꺼져요.</T>
      {!supportsPush && <T color={colors.textSecondary}>기기 푸시는 EAS 프로젝트가 연결된 모바일 빌드에서 등록할 수 있어요.</T>}
      {enabled && pushEnabled && <Badge icon="check">이 기기 등록됨</Badge>}
      <Badge tone="neutral">푸시 수신 {enabled ? '허용' : '꺼짐'}</Badge>
      {supportsPush && <Button label="이 기기 푸시 등록" icon="bell" busy={pushBusy} onPress={() => void register()} />}
      <Button label={enabled ? '푸시 알림 끄기' : '푸시 수신 허용'} variant="ghost" disabled={update.isPending}
        onPress={() => update.mutate({ action: 'notifications_settings', body: { enabled: !enabled } })} />
      <T color={colors.textSecondary}>메시지 미리보기를 켜면 iPhone의 대화 알림에 메시지 내용이 표시될 수 있어요.</T>
      {preview.data !== undefined && <>
        <Badge tone="neutral">메시지 미리보기 {preview.data ? '켜짐' : '꺼짐'}</Badge>
        <Button label={preview.data ? '메시지 미리보기 끄기' : '메시지 미리보기 켜기'}
          variant="ghost" disabled={update.isPending}
          onPress={() => update.mutate({ action: 'push_preview_settings', body: { enabled: !preview.data } })} />
      </>}
      <ErrorText error={preview.error} retry={() => void preview.refetch()} />
      <ErrorText error={pushError} />
    </Card>
    <ExperiencePreferences />
    <ErrorText error={update.error} />
  </>;
}
