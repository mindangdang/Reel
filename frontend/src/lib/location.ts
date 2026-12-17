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


// Offline fallback for the densest service areas, used only when the platform
// geocoder / Nominatim is unreachable (for example CI or a blocked network).
// Centroids are approximate; resolveRegion flags the result so the caller
// discloses the estimate and the user confirms or corrects it before saving.
const REGION_CENTROIDS: readonly (readonly [string, number, number])[] = [
  ['종로구', 37.5735, 126.9790], ['중구', 37.5641, 126.9979], ['용산구', 37.5326, 126.9905],
  ['성동구', 37.5633, 127.0371], ['광진구', 37.5385, 127.0823], ['동대문구', 37.5744, 127.0396],
  ['중랑구', 37.6063, 127.0925], ['성북구', 37.5894, 127.0167], ['강북구', 37.6396, 127.0257],
  ['도봉구', 37.6688, 127.0471], ['노원구', 37.6542, 127.0568], ['은평구', 37.6027, 126.9291],
  ['서대문구', 37.5791, 126.9368], ['마포구', 37.5663, 126.9019], ['양천구', 37.5270, 126.8565],
  ['강서구', 37.5509, 126.8495], ['구로구', 37.4954, 126.8874], ['금천구', 37.4569, 126.8955],
  ['영등포구', 37.5264, 126.8962], ['동작구', 37.5124, 126.9393], ['관악구', 37.4784, 126.9516],
  ['서초구', 37.4837, 127.0324], ['강남구', 37.5172, 127.0473], ['송파구', 37.5145, 127.1059],
  ['강동구', 37.5301, 127.1238], ['유성구', 36.3622, 127.3561], ['서구', 36.3554, 127.3838],
  ['분당구', 37.3827, 127.1189], ['일산동구', 37.6584, 126.7748], ['일산서구', 37.6750, 126.7515],
  ['덕양구', 37.6374, 126.8320], ['수지구', 37.3220, 127.0970], ['기흥구', 37.2750, 127.1150],
  ['해운대구', 35.1631, 129.1636], ['수영구', 35.1455, 129.1132], ['연수구', 37.4100, 126.6783],
  ['남동구', 37.4470, 126.7315], ['제주시', 33.4996, 126.5312],
];

export function nearestRegionToken({ lat, lon }: Coordinates): string | null {
  let best: string | null = null;
  let bestDistance = 0.25; // roughly 25 km in latitude degrees
  for (const [name, centerLat, centerLon] of REGION_CENTROIDS) {
    const distance = Math.hypot(lat - centerLat, (lon - centerLon) * 0.8);
    if (distance < bestDistance) { bestDistance = distance; best = name; }
  }
  return best;
}

type ResolvedRegion = { region: string; approximate: boolean };

// A geocoder result is exact; the offline centroid fallback is only an
// estimate and must be flagged so the caller can disclose it and let the
// user confirm or correct it instead of silently saving a wrong region.
export function resolveRegion(geocoded: string | null, position: Coordinates): ResolvedRegion | null {
  if (geocoded) return { region: geocoded, approximate: false };
  const nearest = nearestRegionToken(position);
  return nearest ? { region: nearest, approximate: true } : null;
}

// Resolves coordinates to a single 구/시/군 token. Native uses the platform
// geocoder; web sends the coordinates to OpenStreetMap Nominatim (no key).
// Throws LocationError('unsupported-region') when neither geocoding nor the
// offline fallback can derive a supported token, so callers can offer
// manual entry.
export async function reverseGeocodeRegion(position: Coordinates): Promise<ResolvedRegion> {
  const geocoded = await (Platform.OS === 'web'
    ? reverseGeocodeWeb(position)
    : reverseGeocodeNative(position)).catch(() => null);
  const resolved = resolveRegion(geocoded, position);
  if (!resolved) {
    throw new LocationError('unsupported-region', '이 위치의 행정구역을 자동으로 확인하지 못했어요. 구·시·군 단위로 직접 입력해 주세요.');
  }
  return resolved;
}
