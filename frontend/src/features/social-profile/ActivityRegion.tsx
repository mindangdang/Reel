import { useEffect, useRef, useState } from 'react';
import { View } from 'react-native';
import { Button, Card, Choice, ErrorText, Field, T, useColors } from '@/components/ui';
import { currentLocation, reverseGeocodeRegion } from '@/lib/location';

type Coordinates = { lat: number; lon: number };
// Coordinates are optional: denying location permission must not block
// saving a manually chosen region (the server stores a null point then).
type ActivityPosition = Partial<Coordinates> & { region: string; keepCurrentPosition?: boolean };

// Matching readiness only accepts a single whitespace-free 구/시/군 token.
const validRegion = /^[가-힣]{1,12}[구시군]$/;

export function LocationForm({ onChoose, initialRegion = '', hasStoredPosition, saving, saved, error }: {
  onChoose: (position: ActivityPosition) => void; initialRegion?: string; hasStoredPosition?: boolean; saving?: boolean;
  saved?: boolean; error?: unknown;
}) {
  const colors = useColors();
  const [region, setRegion] = useState(initialRegion);
  const [removePosition, setRemovePosition] = useState(false);
  const { position, locationError, notice, locating, locate, stopResolving } = useActivityPosition(setRegion, () => setRemovePosition(false));

  const trimmedRegion = region.trim();
  const regionValid = validRegion.test(trimmedRegion);
  const savePosition = positionToSave(removePosition, position, hasStoredPosition);
  const hasPosition = Object.keys(savePosition).length > 0;
  return <Card>
    <View style={{ gap: 4 }}>
      <T type="small" color={colors.textSecondary}>현재 활동지역</T>
      <T type="h3">{initialRegion || '설정한 활동지역이 없어요'}</T>
    </View>
    <T color={colors.textSecondary}>가까운 활동과 그룹을 찾는 데 위치를 사용해요. 다른 사용자에게는 행정구역만 표시돼요.</T>
    <Button variant="secondary" label="현재 위치 사용" icon="map-pin" disabled={saving} busy={locating}
      onPress={() => void locate()} />
    <Field label="행정구역" placeholder="예: 유성구" maxLength={13} autoCorrect={false}
      value={region} onChangeText={(value) => {
        stopResolving();
        setRegion(value);
      }} />
    <T type="small" color={colors.textSecondary}>
      구·시·군 단위로 한 단어만 입력해 주세요. 현재 위치를 사용하면 자동으로 입력되고, 직접 고칠 수도 있어요.
    </T>
    {Boolean(notice) && <T type="small" accessibilityLiveRegion="polite">{notice}</T>}
    {trimmedRegion.length > 0 && !regionValid &&
      <T type="small" accessibilityLiveRegion="polite">행정구역을 구·시·군 단위 한 단어로 입력해 주세요. 예: 유성구</T>}
    <MatchingPositionNotice locating={locating} hasPosition={hasPosition} regionValid={regionValid}
      canRemove={Boolean(position ?? hasStoredPosition)} remove={removePosition} toggle={() => setRemovePosition(!removePosition)} />
    <Button label="활동지역 저장" icon="check" busy={saving} disabled={locating || !regionValid}
      onPress={() => onChoose({ region: trimmedRegion, ...savePosition })} />
    {error ? <ErrorText error={error} /> : <ErrorText error={locationError} retry={() => void locate()} />}
    {saved && <T accessibilityLiveRegion="polite">활동지역을 저장했어요.</T>}
  </Card>;
}

function positionToSave(remove: boolean, position?: Coordinates, stored?: boolean) {
  if (remove) return {};
  return position ?? (stored ? { keepCurrentPosition: true } : {});
}

function MatchingPositionNotice({ locating, hasPosition, regionValid, canRemove, remove, toggle }: {
  locating: boolean; hasPosition: boolean; regionValid: boolean; canRemove: boolean; remove: boolean; toggle: () => void;
}) {
  return <>
    {!locating && hasPosition &&
      <T type="small" accessibilityLiveRegion="polite">거리 매칭에는 확인한 현재 위치를 사용하고, 다른 사람에게는 선택한 활동지역을 표시해요.</T>}
    {canRemove && <Choice label="거리 매칭에 사용하는 위치 삭제" active={remove} onPress={toggle} />}
    {!locating && !hasPosition && regionValid &&
      <T type="small" accessibilityLiveRegion="polite">행정구역만 저장할 수 있어요. 거리 기반 매칭을 신청하려면 현재 위치를 확인해 주세요.</T>}
  </>;
}

function useActivityPosition(suggestRegion: (region: string) => void, onCapture: () => void) {
  const [position, setPosition] = useState<Coordinates>();
  const [locationError, setLocationError] = useState<unknown>();
  const [notice, setNotice] = useState<string>();
  const [locating, setLocating] = useState(false);
  // Generation guards: only the latest locate request may apply its result,
  // and a region the user typed manually is never overwritten by a
  // reverse-geocode response that was already in flight.
  const requestGeneration = useRef(0);
  useEffect(() => () => { requestGeneration.current += 1; }, []);

  async function locate() {
    const generation = ++requestGeneration.current;
    const current = () => requestGeneration.current === generation;
    setLocating(true);
    setLocationError(undefined);
    setNotice(undefined);
    try {
      const coordinates = await currentLocation();
      if (!current()) return;
      if (coordinates.mocked) throw new Error('기기 위치가 시뮬레이션으로 표시돼요. 현재 위치를 다시 확인해 주세요.');
      setPosition({ lat: coordinates.lat, lon: coordinates.lon });
      onCapture();
      const resolved = await reverseGeocodeRegion(coordinates);
      if (!current()) return;
      suggestRegion(resolved.region);
      setNotice(resolved.approximate
        ? '현재 위치 주변의 추정 행정구역이에요. 맞는지 확인하고, 다르면 직접 고쳐서 저장해 주세요.'
        : '현재 위치의 행정구역을 입력했어요. 맞는지 확인하고 저장해 주세요.');
    } catch (failure) {
      if (current()) setLocationError(failure);
    } finally {
      if (current()) setLocating(false);
    }
  }

  function stopResolving() {
    requestGeneration.current += 1;
    setLocating(false);
    setNotice(undefined);
    setLocationError(undefined);
  }

  return { position, locationError, notice, locating, locate, stopResolving };
}
