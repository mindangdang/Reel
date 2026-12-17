import { useEffect, useRef, useState } from 'react';
import { Platform, View } from 'react-native';
import { Button, Card, ErrorText, Field, T, useColors } from '@/components/ui';
import { currentLocation, reverseGeocodeRegion } from '@/lib/location';

type Coordinates = { lat: number; lon: number };
// Coordinates are optional: denying location permission must not block
// saving a manually chosen region (the server stores a null point then).
type ActivityPosition = Partial<Coordinates> & { region: string };

// Matching readiness only accepts a single whitespace-free 구/시/군 token.
const validRegion = /^[가-힣]{1,12}[구시군]$/;

export function LocationForm({ onChoose, initialRegion = '', saving, saved, error }: {
  onChoose: (position: ActivityPosition) => void; initialRegion?: string; saving?: boolean;
  saved?: boolean; error?: unknown;
}) {
  const colors = useColors();
  const [region, setRegion] = useState('');
  const [position, setPosition] = useState<Coordinates>();
  const [locationError, setLocationError] = useState<unknown>();
  const [notice, setNotice] = useState<string>();
  const [locating, setLocating] = useState(false);
  // Generation guards: only the latest locate request may apply its result,
  // and a region the user typed manually is never overwritten by a
  // reverse-geocode response that was already in flight.
  const requestGeneration = useRef(0);
  const manualRegion = useRef(false);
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
      setPosition(coordinates);
      try {
        const resolved = await reverseGeocodeRegion(coordinates);
        if (!current()) return;
        if (manualRegion.current) {
          setNotice('직접 입력한 행정구역을 유지했어요. 자동으로 바꾸려면 입력값을 지우고 현재 위치를 다시 사용해 주세요.');
        } else {
          setRegion(resolved.region);
          setNotice(resolved.approximate
            ? '행정구역을 정확히 확인하지 못해 가까운 지역으로 추정해 입력했어요. 맞는지 확인하고, 다르면 직접 고쳐서 저장해 주세요.'
            : '현재 위치의 행정구역을 입력했어요. 맞는지 확인하고 저장해 주세요.');
        }
      } catch (failure) {
        // Coordinates are kept so manual entry below can still be saved.
        if (current()) setLocationError(failure);
      }
    } catch (failure) {
      if (current()) { setPosition(undefined); setLocationError(failure); }
    } finally {
      if (current()) setLocating(false);
    }
  }

  const trimmedRegion = region.trim();
  const regionValid = validRegion.test(trimmedRegion);
  return <Card>
    <View style={{ gap: 4 }}>
      <T type="small" color={colors.textSecondary}>현재 활동지역</T>
      <T type="h3">{initialRegion || '설정한 활동지역이 없어요'}</T>
    </View>
    <T color={colors.textSecondary}>가까운 활동과 그룹을 찾는 데 위치를 사용해요. 다른 사용자에게는 행정구역만 표시돼요.</T>
    <Button variant="secondary" label="현재 위치 사용" icon="map-pin" disabled={saving} busy={locating}
      onPress={() => void locate()} />
    {Platform.OS === 'web' && <T type="small" color={colors.textSecondary}>
      웹에서는 행정구역 확인을 위해 현재 좌표가 OpenStreetMap으로 전송돼요.
    </T>}
    <Field label="행정구역" placeholder="예: 유성구" maxLength={13} autoCorrect={false}
      value={region} onChangeText={(value) => {
        manualRegion.current = value.trim().length > 0;
        setRegion(value);
      }} />
    <T type="small" color={colors.textSecondary}>
      구·시·군 단위로 한 단어만 입력해 주세요. 현재 위치를 사용하면 자동으로 입력되고, 직접 고칠 수도 있어요.
    </T>
    {Boolean(notice) && <T type="small" accessibilityLiveRegion="polite">{notice}</T>}
    {trimmedRegion.length > 0 && !regionValid &&
      <T type="small" accessibilityLiveRegion="polite">행정구역을 구·시·군 단위 한 단어로 입력해 주세요. 예: 유성구</T>}
    {regionValid && !position && !locating &&
      <T type="small" accessibilityLiveRegion="polite">위치 확인 없이 행정구역만 저장할 수 있어요.</T>}
    <Button label="활동지역 저장" icon="check" busy={saving} disabled={locating || !regionValid}
      onPress={() => onChoose(position
        ? { region: trimmedRegion, lat: position.lat, lon: position.lon }
        : { region: trimmedRegion })} />
    <ErrorText error={locationError ?? error} retry={locationError ? () => void locate() : undefined} />
    {saved && <T accessibilityLiveRegion="polite">활동지역을 저장했어요.</T>}
  </Card>;
}
