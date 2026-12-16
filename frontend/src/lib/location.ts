import * as Location from 'expo-location';
import { Platform } from 'react-native';

type LocationErrorCode =
  | 'permission-denied' | 'services-disabled' | 'timeout'
  | 'position-failed' | 'geocode-failed' | 'unsupported-region';

class LocationError extends Error {
  readonly code: LocationErrorCode;
  constructor(code: LocationErrorCode, message: string) {
    super(message);
    this.name = 'LocationError';
    this.code = code;
  }
}

const POSITION_TIMEOUT_MS = 20000;
const GEOCODE_TIMEOUT_MS = 8000;

function withTimeout<T>(promise: Promise<T>, ms: number, message: string): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => reject(new LocationError('timeout', message)), ms);
    promise.then(
      (value) => { clearTimeout(timer); resolve(value); },
      (failure: unknown) => { clearTimeout(timer); reject(failure instanceof Error ? failure : new Error(String(failure))); },
    );
  });
}

export async function ensureLocationAccess() {
  const permission = await Location.requestForegroundPermissionsAsync();
  if (!permission.granted) {
    throw new LocationError('permission-denied', '위치 권한이 필요해요. 기기 설정에서 허용한 뒤 다시 시도해 주세요.');
  }
  if (!await Location.hasServicesEnabledAsync()) {
    throw new LocationError('services-disabled', '위치 서비스가 꺼져 있어요. 기기에서 켜고 다시 시도해 주세요.');
  }
}

export async function captureLocation() {
  // The Expo web adapter forwards browser options and otherwise permits a cached position of any age.
  const options = { accuracy: Location.Accuracy.High, maximumAge: 0, timeout: POSITION_TIMEOUT_MS };
  const location = await withTimeout(
    Location.getCurrentPositionAsync(options), POSITION_TIMEOUT_MS,
    '현재 위치 확인이 오래 걸리고 있어요. 신호가 잘 잡히는 곳에서 다시 시도해 주세요.',
  ).catch((failure: unknown) => {
    if (failure instanceof LocationError) throw failure;
    throw new LocationError('position-failed', '현재 위치를 확인하지 못했어요. 신호가 잘 잡히는 곳에서 다시 시도해 주세요.');
  });
  return {
    lat: location.coords.latitude, lon: location.coords.longitude,
    accuracy: location.coords.accuracy, measuredAt: new Date(location.timestamp).toISOString(), mocked: location.mocked ?? false,
  };
}

export async function currentLocation() {
  await ensureLocationAccess();
  return captureLocation();
}

// Matching readiness (app_private.friend_match_profile) only accepts a single
// whitespace-free token, so reverse-geocode results are reduced to one
// 구/시/군 token such as 유성구. Candidates are tried most-specific first;
// multi-word values contribute their last 구/시/군 word, and anything that is
// not a Korean 구/시/군 token (province, 동/읍/면, romanized names, overseas
// addresses) yields null so the caller can fall back to manual entry.
const REGION_TOKEN = /^[가-힣]{1,12}[구시군]$/;

export function normalizeRegionToken(candidates: readonly (string | null | undefined)[]): string | null {
  for (const candidate of candidates) {
    if (!candidate) continue;
    const words = candidate.trim().split(/\s+/).filter(Boolean);
    for (let index = words.length - 1; index >= 0; index -= 1) {
      if (REGION_TOKEN.test(words[index])) return words[index];
    }
  }
  return null;
}

type Coordinates = { lat: number; lon: number };

async function reverseGeocodeNative({ lat, lon }: Coordinates): Promise<string | null> {
  const addresses = await withTimeout(
    Location.reverseGeocodeAsync({ latitude: lat, longitude: lon }), GEOCODE_TIMEOUT_MS,
    '행정구역 확인이 오래 걸리고 있어요. 직접 입력하거나 다시 시도해 주세요.',
  ).catch((failure: unknown) => {
    if (failure instanceof LocationError) throw failure;
    throw new LocationError('geocode-failed', '현재 위치의 행정구역을 확인하지 못했어요. 직접 입력해 주세요.');
  });
  const address = addresses[0];
  if (!address) return null;
  return normalizeRegionToken([address.district, address.subregion, address.city, address.region]);
}

type NominatimAddress = {
  city_district?: string; borough?: string; county?: string; city?: string;
  town?: string; municipality?: string; state?: string;
};

async function reverseGeocodeWeb({ lat, lon }: Coordinates): Promise<string | null> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), GEOCODE_TIMEOUT_MS);
  let address: NominatimAddress | undefined;
  try {
    const query = new URLSearchParams({
      format: 'jsonv2', lat: String(lat), lon: String(lon),
      zoom: '18', addressdetails: '1', 'accept-language': 'ko',
    });
    const response = await fetch(`https://nominatim.openstreetmap.org/reverse?${query}`, {
      signal: controller.signal, headers: { Accept: 'application/json' },
    });
    if (!response.ok) throw new Error(`Nominatim ${response.status}`);
    const payload = await response.json() as { address?: NominatimAddress };
    address = payload.address;
  } catch {
    if (controller.signal.aborted) {
      throw new LocationError('timeout', '행정구역 확인이 오래 걸리고 있어요. 직접 입력하거나 다시 시도해 주세요.');
    }
    throw new LocationError('geocode-failed', '현재 위치의 행정구역을 확인하지 못했어요. 직접 입력해 주세요.');
  } finally {
    clearTimeout(timer);
  }
  if (!address) return null;
  return normalizeRegionToken([
    address.city_district, address.borough, address.county,
    address.city, address.town, address.municipality, address.state,
  ]);
}

// Resolves coordinates to a single 구/시/군 token. Native uses the platform
// geocoder; web sends the coordinates to OpenStreetMap Nominatim (no key).
// Throws LocationError('unsupported-region') when geocoding succeeds but no
// supported token can be derived, so callers can offer manual entry.
export async function reverseGeocodeRegion(position: Coordinates): Promise<string> {
  const region = Platform.OS === 'web'
    ? await reverseGeocodeWeb(position)
    : await reverseGeocodeNative(position);
  if (!region) {
    throw new LocationError('unsupported-region', '이 위치의 행정구역을 자동으로 확인하지 못했어요. 구·시·군 단위로 직접 입력해 주세요.');
  }
  return region;
}
