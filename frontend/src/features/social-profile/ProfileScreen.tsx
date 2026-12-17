import { clearPendingFriendInvite } from './friend-invite';
import { router } from 'expo-router';
import { setStringAsync } from 'expo-clipboard';
import { useState, type ReactNode } from 'react';
import { StyleSheet, View } from 'react-native';
import { Busy, Button, useColors, ErrorText, NavRow, Row, Screen, T } from '@/components/ui';
import { useFriendWallet } from '@/features/friend-groups/api';
import { useMatchedFriends } from '@/features/activity-connections/api';
import { supabase, useApp, useData } from '@/lib/api';
import { interests, pilotOrigin } from '@/lib/config';
import { detachPush } from '@/lib/push';
import type { Self } from '@/lib/types';
import { useOwnSocialProfile } from './api';
import { ProfileHero } from './ProfileHero';

export default function ProfileScreen() {
  const uid = useApp((state) => state.uid);
  const result = useData('self');
  if (result.isPending) return <Screen><Busy /></Screen>;
  if (result.error || !result.data) return <Screen><ErrorText error={result.error} retry={() => void result.refetch()} /></Screen>;
  return uid && result.data.id === uid ? <ProfileContent key={uid} self={result.data} /> : <Screen><Busy /></Screen>;
}

function ProfileContent({ self }: { self: Self }) {
  const colors = useColors();
  const [error, setError] = useState<unknown>();
  const [busy, setBusy] = useState(false);
  const [copy, setCopy] = useState<'copied' | 'failed'>();
  const wallet = useFriendWallet();
  const [showInviteId, setShowInviteId] = useState(false);
  const friends = useMatchedFriends();
  const profile = useOwnSocialProfile().result;
  async function copyInviteId() {
    if (self.id !== useApp.getState().uid) return;
    setCopy(undefined);
    try {
      const copied = await setStringAsync(self.id, { android: { isSensitive: true } });
      if (self.id === useApp.getState().uid) setCopy(copied ? 'copied' : 'failed');
    } catch {
      if (self.id === useApp.getState().uid) setCopy('failed');
    }
  }
  async function signOut() {
    setBusy(true);
    setError(undefined);
    try {
      await detachPush();
      const { error: failure } = await supabase.auth.signOut({ scope: 'local' });
      if (failure) throw new Error('로그아웃을 완료하지 못했어요.');
      clearPendingFriendInvite();
    } catch (failure) { setError(failure); }
    finally { setBusy(false); }
  }
  const tags = interests.filter((interest) => self.interests.includes(interest.id));
  return <Screen header={false} tabbed>
    <ProfileHero self={self} />
    <Row style={{ alignItems: 'flex-start', borderColor: colors.border, borderTopWidth: StyleSheet.hairlineWidth, paddingTop: 13 }}>
      <ProfileStat label="참석한 만남" value={profile.data?.trust.meetings} />
      <ProfileStat label="사용 가능 크레딧" value={wallet.data?.balance} unit="C" />
      <ProfileStat label="실제 만난 친구" value={friends.data?.length} />
    </Row>
    {tags.length > 0 && <ProfileSection title="관심사">
      <Row style={{ flexWrap: 'wrap', gap: 6 }}>
        {tags.map((interest) => <View key={interest.id} style={[styles.tag, { backgroundColor: colors.surfaceSubtle }]}>
          <T type="small" style={{ fontWeight: '500' }}>{interest.label}</T>
        </View>)}
      </Row>
    </ProfileSection>}
    {self.bio ? <ProfileSection title="소개"><T>{self.bio}</T></ProfileSection> : null}
    <ProfileSection title="친구와 만남">
      <NavRow href="/settings?section=team" title="가입 친구·팀 연결 관리" subtitle="초대, 수락, 연결 해제" icon="users" />
      <NavRow href="/friends" title="실제 만난 친구" subtitle="개인 대화와 함께할 활동" icon="user-check" />
      <NavRow href="/activity-history" title="만남 기록" icon="clock" />
      <NavRow href="/my-applications" title="공개 활동 신청 내역" icon="calendar" />
      <NavRow href="/friend-points" title="크레딧 잔액 및 원장" icon="star" />
    </ProfileSection>
    <ProfileSection title="설정 및 지원">
      <NavRow href="/settings?section=privacy" title="개인정보 및 안전" icon="shield" />
      <NavRow href="/settings?section=push" title="알림 설정" icon="bell" />
      <NavRow href="/settings?section=deposits" title="보증금·환불 내역" icon="credit-card" />
      <NavRow href="/settings?section=support" title="고객지원" icon="help-circle" />
      <Button label={showInviteId ? '프로그램 초대 정보 접기' : '프로그램 초대 정보'} variant="ghost" compact
        onPress={() => setShowInviteId(!showInviteId)} />
      {showInviteId && <>
      <Button label="프로그램 초대용 ID 복사" icon="copy" variant="ghost" onPress={() => void copyInviteId()} />
      {copy === 'copied' && <T accessibilityLiveRegion="polite">프로그램 초대용 ID를 복사했어요.</T>}
      {copy === 'failed' && <T accessibilityLiveRegion="polite">클립보드에 복사하지 못했어요. 브라우저 권한을 확인해 주세요.</T>}
      </>}
      {(self.admin || self.contentOperator || self.supplierOperator) && Boolean(pilotOrigin) &&
        <NavRow href="/pilot-operations" title="운영자 인증 및 도구" icon="settings" />}
      {self.admin && !pilotOrigin && <>
        <NavRow href="/experience-operations" title="프로그램 운영" icon="settings" />
        <NavRow href="/market-admin" title="동네 수요와 운영 대기열" icon="settings" />
        <NavRow href="/moderation" title="신고·이의제기 검토" icon="shield" />
      </>}
      <ErrorText error={error} />
      <Row style={{ flexWrap: 'wrap' }}>
        <Button label="로그아웃" variant="ghost" busy={busy} onPress={() => void signOut()} />
        <Button label="회원 탈퇴 요청" variant="danger" onPress={() => router.push('/settings?section=delete')} />
      </Row>
    </ProfileSection>
  </Screen>;
}

function ProfileStat({ label, value, unit }: { label: string; value?: number; unit?: string }) {
  return <View style={{ flex: 1, alignItems: 'center', gap: 3 }}>
    <T accessibilityLabel={value == null ? '정보 없음' : String(value)} style={{ fontSize: 26, lineHeight: 30, fontWeight: '700',
      fontVariant: ['tabular-nums'] }}>{value == null ? '—' : String(value) + (unit ?? '')}</T>
    <T type="caption" style={{ fontSize: 13, lineHeight: 18, textAlign: 'center' }}>{label}</T>
  </View>;
}

function ProfileSection({ title, children }: { title: string; children: ReactNode }) {
  const colors = useColors();
  return <View style={[styles.section, { borderColor: colors.border }]}>
    <T type="h3" accessibilityRole="header">{title}</T>
    {children}
  </View>;
}

const styles = StyleSheet.create({
  tag: { minHeight: 36, justifyContent: 'center', paddingHorizontal: 13, borderRadius: 18 },
  section: { gap: 7, paddingTop: 15, borderTopWidth: StyleSheet.hairlineWidth },
});
