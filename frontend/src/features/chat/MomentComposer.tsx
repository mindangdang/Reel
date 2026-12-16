import { Image } from 'expo-image';
import { useState } from 'react';
import { Platform, View } from 'react-native';
import { Button, Choice, Field, Row, T, useColors } from '@/components/ui';
import { MomentDialog } from './MomentDialog';
import { photoMissions } from './moment-contract';
import { useMomentDraft } from './useMomentDraft';

export function MomentComposer({ upload, initialMission, close }: {
  upload: ReturnType<typeof useMomentDraft>;
  initialMission?: string;
  close: () => void;
}) {
  const colors = useColors();
  const [mission, setMission] = useState<string | null>(initialMission ?? null);
  const [chooseMission, setChooseMission] = useState(initialMission === '');
  const [caption, setCaption] = useState(upload.draft?.caption ?? '');
  const [consent, setConsent] = useState(upload.draft?.consent ?? false);
  const draft = upload.draft;
  const locked = Boolean(draft?.attempts);
  const currentMission = photoMissions.find((item) => item.id === (draft?.missionId ?? mission));

  function dismiss() {
    if (!upload.busy) void upload.keep(caption);
    close();
  }

  return <MomentDialog title="모먼트 사진 공유" onClose={dismiss}>
    {!draft && chooseMission && <>
      <T type="small">사진으로 소개하고 싶은 주제를 골라 주세요. 미션은 건너뛸 수 있어요.</T>
      <View style={{ gap: 8 }}>{photoMissions.map((item) => <Choice key={item.id} label={item.title}
        active={mission === item.id} onPress={() => { setMission(item.id); setChooseMission(false); }} />)}</View>
      <Button label="미션 건너뛰기" variant="ghost" onPress={() => { setMission(null); setChooseMission(false); }} />
    </>}
    {!draft && !chooseMission && <>
      {currentMission && <T type="small">{currentMission.title}</T>}
      <Button label={mission ? '사진 미션 변경' : '사진 미션 선택'} variant="ghost" compact
        onPress={() => setChooseMission(true)} />
      <Button label="앨범에서 사진 선택" icon="image" variant="secondary" disabled={!upload.ready} busy={upload.busy}
        onPress={() => void upload.pick('library', mission, caption)} />
      {Platform.OS !== 'web' && <Button label="카메라로 사진 찍기" icon="camera" variant="ghost" disabled={upload.busy || !upload.ready}
        onPress={() => void upload.pick('camera', mission, caption)} />}
    </>}
    {draft && currentMission && <T type="small">{currentMission.title}</T>}
    {upload.preview && <Image source={upload.preview} accessibilityLabel="전송할 사진 미리보기" accessible
      cachePolicy="none" contentFit="contain" style={{ width: '100%', height: 200, borderRadius: 12, backgroundColor: colors.surfaceSubtle }} />}
    {draft && <>
      {draft.prepared && !locked && <>
        <Field label="모먼트 캡션" placeholder="사진에 이야기를 덧붙여도 좋아요" multiline value={caption}
          onChangeText={(value) => setCaption(Array.from(value).slice(0, 300).join(''))} editable={!upload.busy} />
        <T type="small">사진과 캡션은 이 그룹 구성원만 볼 수 있어요. 함께 찍힌 사람이 있다면 공유 전에 동의를 확인해 주세요.</T>
        <Choice label="이 그룹에 사진을 공유하는 데 동의해요" active={consent} onPress={() => setConsent(!consent)} />
        <Button label="사진 보내기" icon="send" disabled={!consent} busy={upload.busy} onPress={() => void upload.send(caption, consent)} />
      </>}
      {locked && draft.caption && <T>{draft.caption}</T>}
      {upload.busy && <T accessibilityLiveRegion="polite" type="small">
        {draft.state === 'UPLOADING' ? '사진 전송 중 · ' + upload.progress + '%'
          : draft.state === 'VERIFYING' ? '게시 여부를 확인하는 중이에요.' : '사진을 준비하는 중이에요.'}
      </T>}
      {!upload.busy && locked && <T type="small">전송이 중단됐어요. 같은 사진이 이미 공유됐는지 확인할 수 있어요.</T>}
      {!upload.busy && <Row style={{ flexWrap: 'wrap' }}>
        {locked && <>
          <Button label="전송 다시 확인" compact variant="ghost" onPress={() => void upload.check()} />
          <Button label="다시 시도" compact variant="secondary" onPress={() => void upload.send(draft.caption, draft.consent)} />
        </>}
        {!draft.prepared && <Button label="사진 준비 다시 시도" compact variant="secondary" onPress={() => void upload.retryPreparation()} />}
        <Button label={locked ? '전송 취소' : '사진 선택 취소'} compact variant="ghost" onPress={() => {
          setConsent(false);
          void upload.discard();
        }} />
      </Row>}
    </>}
    {upload.error && <T color={colors.dangerForeground} accessibilityRole="alert">{upload.error}</T>}
  </MomentDialog>;
}
