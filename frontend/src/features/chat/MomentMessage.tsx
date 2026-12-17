import { Image } from 'expo-image';
import { useEffect, useState, useSyncExternalStore } from 'react';
import { Pressable, View } from 'react-native';
import { Button, Choice, Icon, Row, T, useColors } from '@/components/ui';
import type { LocalImage } from '@/lib/moment-upload-types';
import type { Moment } from '@/lib/types';
import { fetchMomentImage, MomentRequestError, refreshMomentRoom, removeMoment } from './moment-api';
import { emojiNames, emojis, photoMissions } from './moment-contract';
import { type createMomentReactionState, visibleReactions } from './moment-reaction-state';
import { MomentDialog } from './MomentDialog';

type ReactionState = ReturnType<typeof createMomentReactionState>;

export function MomentMessage({ moment, uid, room, own, canChat, visible, onReply, onReport, reactions, revision, onRemove }: {
  moment: Moment; uid: string; room: string; own: boolean; canChat: boolean; visible: boolean;
  onReply: () => void; onReport: () => void; reactions: ReactionState; revision: number; onRemove: () => void;
}) {
  const [expanded, setExpanded] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const [removed, setRemoved] = useState(false);
  const [deleteBusy, setDeleteBusy] = useState(false);
  const [deleteError, setDeleteError] = useState(false);
  const [mediaRetry, setMediaRetry] = useState(0);
  const reactionState = useSyncExternalStore(reactions.subscribe, reactions.getSnapshot, reactions.getSnapshot);
  const shownReactions = visibleReactions(reactionState, uid);
  const mission = photoMissions.find((item) => item.id === moment.missionId);
  const id = moment.id;

  useEffect(() => {
    reactions.seed(moment.reactions);
  }, [moment.reactions, reactions]);

  useEffect(() => {
    if (!visible && !expanded) return;
    void reactions.refresh(revision > 0);
    const timer = setInterval(() => void reactions.refresh(), 10_000);
    return () => clearInterval(timer);
  }, [reactions, visible, expanded, revision]);

  const readImage = visible || expanded;
  const { media, mediaError } = useMomentImage({ readImage, removed, uid, room, id, mediaRetry });

  async function remove() {
    if (deleteBusy) return;
    setDeleteBusy(true);
    setDeleteError(false);
    try {
      await removeMoment({ uid, room, id }, 'delete');
      setRemoved(true);
      setExpanded(false);
      setDeleting(false);
      onRemove();
      refreshMomentRoom(uid, room);
    } catch { setDeleteError(true); }
    finally { setDeleteBusy(false); }
  }

  if (removed || mediaError === 'unavailable') return <T type="small">열 수 없는 모먼트예요.</T>;
  const reactionControls = <ReactionControls canChat={canChat} shownReactions={shownReactions}
    uid={uid} reactions={reactions} failed={reactionState.failed} />;
  const retry = () => setMediaRetry(mediaRetry + 1);

  return <>
    <MomentCard media={media} mediaError={mediaError} mission={mission} caption={moment.caption}
      expanded={expanded} reactionControls={reactionControls} retry={retry}
      expand={() => setExpanded(true)} />
    <Row style={{ flexWrap: 'wrap', gap: 5 }}>
      {canChat && <Button label="답장" variant="ghost" compact onPress={onReply} />}
      {own ? <Button label="사진 삭제" variant="ghost" compact onPress={() => setDeleting(true)} />
        : <Button label="신고" variant="ghost" compact onPress={onReport} />}
    </Row>
    {expanded && <MomentDialog title="공유한 사진" onClose={() => setExpanded(false)}>
      {media ? <Image source={media} accessible accessibilityLabel="그룹에서 공유한 사진" cachePolicy="none"
        style={{ width: '100%', height: 280 }} contentFit="contain" accessibilityIgnoresInvertColors />
        : <T accessibilityLiveRegion="polite">{mediaError ? '사진을 불러오지 못했어요.' : '사진을 불러오는 중이에요.'}</T>}
      {mediaError === 'retry' && <Button label="사진 다시 불러오기" variant="ghost" onPress={retry} />}
      {Boolean(moment.caption) && <T>{moment.caption}</T>}
      {reactionControls}
      {canChat && <Button label="이 사진에 답장" icon="message-circle" onPress={() => {
        setExpanded(false);
        onReply();
      }} />}
    </MomentDialog>}
    {deleting && <DeleteDialog deleteError={deleteError} deleteBusy={deleteBusy}
      close={() => setDeleting(false)} remove={() => void remove()} />}
  </>;
}

function useMomentImage({ readImage, removed, uid, room, id, mediaRetry }: {
  readImage: boolean; removed: boolean; uid: string; room: string; id: string; mediaRetry: number;
}) {
  const [photo, setPhoto] = useState<{ revision: number; uri?: string; error?: 'unavailable' | 'retry' }>();
  const media = readImage && photo?.revision === mediaRetry ? photo.uri : undefined;
  const mediaError = readImage && photo?.revision === mediaRetry ? photo.error : undefined;
  useEffect(() => {
    if (!readImage || removed) {
      queueMicrotask(() => setPhoto(undefined));
      return;
    }
    const abort = new AbortController();
    let image: LocalImage | undefined;
    void fetchMomentImage({ uid, room, id }, abort.signal).then((result) => {
      if (abort.signal.aborted) { result.release(); return; }
      image = result;
      setPhoto({ revision: mediaRetry, uri: result.uri });
    }).catch((error: unknown) => {
      if (abort.signal.aborted) return;
      setPhoto({ revision: mediaRetry, error: error instanceof MomentRequestError && error.status === 404 ? 'unavailable' : 'retry' });
    });
    return () => { abort.abort(); image?.release(); };
  }, [readImage, id, uid, room, mediaRetry, removed]);
  return { media, mediaError };
}

type ShownReactions = ReturnType<typeof visibleReactions>;

function ReactionControls({ canChat, shownReactions, uid, reactions, failed }: {
  canChat: boolean; shownReactions: ShownReactions; uid: string;
  reactions: ReactionState; failed: boolean;
}) {
  const [showPeople, setShowPeople] = useState(false);
  const myReaction = shownReactions.find((item) => item.userId === uid)?.emoji;
  return <View style={{ gap: 5 }}>
    <Row style={{ flexWrap: 'wrap', gap: 4 }}>
      {canChat && emojis.map((emoji) => {
        const count = shownReactions.filter((item) => item.emoji === emoji).length;
        return <Choice key={emoji} label={emoji + (count ? ' ' + count : '')} accessibilityLabel={emojiNames[emoji] + ' 반응'}
          active={myReaction === emoji} compact onPress={() => reactions.choose(emoji)} />;
      })}
      {shownReactions.length > 0 && <Button label={showPeople ? '반응한 사람 닫기' : '반응한 사람'} compact variant="ghost"
        onPress={() => setShowPeople(!showPeople)} />}
    </Row>
    {showPeople && shownReactions.length > 0 && <T type="caption">{shownReactions.map((item) =>
      item.emoji + ' ' + (uid === item.userId ? '나' : item.name)).join(' · ')}</T>}
    {failed && <T accessibilityRole="alert" type="caption">반응을 바꾸지 못했어요. 다시 눌러 주세요.</T>}
  </View>;
}

function MomentCard({ media, mediaError, mission, caption, expanded, reactionControls, retry, expand }: {
  media?: string; mediaError?: 'unavailable' | 'retry';
  mission?: (typeof photoMissions)[number]; caption?: string | null; expanded: boolean;
  reactionControls: React.ReactNode; retry: () => void; expand: () => void;
}) {
  const colors = useColors();
  return <View style={{ gap: 7, padding: 8, borderRadius: 24, backgroundColor: colors.surface, width: '100%', maxWidth: 320 }}>
    <Pressable accessibilityRole="button" accessibilityLabel="사진 확대" onPress={expand}
      style={{ aspectRatio: 4 / 3, borderRadius: 19, overflow: 'hidden', backgroundColor: colors.surfaceSubtle }}>
      {media ? <Image source={media} accessible accessibilityLabel="그룹에서 공유한 사진 미리보기" cachePolicy="none"
        style={{ height: '100%', width: '100%' }} contentFit="contain" accessibilityIgnoresInvertColors />
        : <View style={{ flex: 1, alignItems: 'center', justifyContent: 'center', gap: 6 }}>
          <Icon name="image" /><T type="caption">{mediaError ? '사진을 불러오지 못했어요' : '공유한 사진'}</T>
        </View>}
    </Pressable>
    {mediaError === 'retry' && <Button label="사진 다시 불러오기" variant="ghost" compact onPress={retry} />}
    {mission && <T type="caption" color={colors.textSecondary}>사진 미션 · {mission.title}</T>}
    {Boolean(caption) && <T>{caption}</T>}
    {!expanded && reactionControls}
  </View>;
}

function DeleteDialog({ deleteError, deleteBusy, close, remove }: {
  deleteError: boolean; deleteBusy: boolean; close: () => void; remove: () => void;
}) {
  const colors = useColors();
  return <MomentDialog title="사진을 삭제할까요?" onClose={close}>
    <T>그룹에서 공유한 사진이 사라져요.</T>
    {deleteError && <T accessibilityRole="alert" color={colors.dangerForeground}>사진을 삭제하지 못했어요. 다시 시도해 주세요.</T>}
    <Button label="사진 삭제 확인" variant="danger" busy={deleteBusy} onPress={remove} />
  </MomentDialog>;
}
