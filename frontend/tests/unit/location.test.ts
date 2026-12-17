import { expect, test } from '@jest/globals';
import { nearestRegionToken, normalizeRegionToken, resolveRegion } from '@/lib/location';

test('역지오코딩 결과를 단일 구·시·군 토큰으로 정규화한다', () => {
  // Native geocoder shape: district wins over the 광역시 city value.
  expect(normalizeRegionToken(['유성구', '대전광역시', '대전광역시'])).toBe('유성구');
  // District, county and city fallbacks.
  expect(normalizeRegionToken(['강남구', undefined, '서울특별시'])).toBe('강남구');
  expect(normalizeRegionToken([undefined, undefined, '완주군', '전주시'])).toBe('완주군');
  expect(normalizeRegionToken([undefined, undefined, undefined, '제주시'])).toBe('제주시');
  expect(normalizeRegionToken(['세종특별자치시'])).toBe('세종특별자치시');
});

test('여러 단어 값에서는 마지막 구·시·군 토큰만 남긴다', () => {
  expect(normalizeRegionToken(['대전광역시 유성구'])).toBe('유성구');
  expect(normalizeRegionToken(['경기도 성남시 분당구'])).toBe('분당구');
  expect(normalizeRegionToken(['  유성구  '])).toBe('유성구');
});

test('지원하지 않는 지역 값은 null을 반환해 수동 입력으로 넘긴다', () => {
  expect(normalizeRegionToken(['경기도'])).toBeNull();
  expect(normalizeRegionToken(['궁동'])).toBeNull();
  expect(normalizeRegionToken(['Yuseong-gu', 'Daejeon'])).toBeNull();
  expect(normalizeRegionToken([null, undefined, ''])).toBeNull();
  expect(normalizeRegionToken([])).toBeNull();
});

test('오프라인 카탈로그가 가까운 행정구역을 찾고 먼 곳은 null이다', () => {
  expect(nearestRegionToken({ lat: 37.556, lon: 126.917 })).toBe('마포구');
  expect(nearestRegionToken({ lat: 36.362, lon: 127.356 })).toBe('유성구');
  expect(nearestRegionToken({ lat: 34.0, lon: 126.0 })).toBeNull();
});

test('오프라인 폴백 결과는 추정으로 표시해 조용한 오입력을 막는다', () => {
  expect(resolveRegion('마포구', { lat: 37.556, lon: 126.917 }))
    .toEqual({ region: '마포구', approximate: false });
  expect(resolveRegion(null, { lat: 37.556, lon: 126.917 }))
    .toEqual({ region: '마포구', approximate: true });
  expect(resolveRegion(null, { lat: 34.0, lon: 126.0 })).toBeNull();
});

test('경계처럼 가까운 중심이 여럿이거나 중심에서 멀면 행정구역을 추정하지 않는다', () => {
  expect(nearestRegionToken({ lat: 37.5688, lon: 126.98845 })).toBeNull();
  expect(nearestRegionToken({ lat: 37.69, lon: 126.92 })).toBeNull();
});

test('같은 이름의 다른 도시나 먼 지역에 서울 중심점 제안을 재사용하지 않는다', () => {
  expect(nearestRegionToken({ lat: 37.5509, lon: 126.8495 })).toBe('강서구');
  // 부산 강서구청과 도쿄는 근처 중심점 제안이 없다.
  expect(nearestRegionToken({ lat: 35.2124, lon: 128.9805 })).toBeNull();
  expect(nearestRegionToken({ lat: 35.6812, lon: 139.7671 })).toBeNull();
  expect(nearestRegionToken({ lat: 35.1799, lon: 129.1994 })).toBeNull();
});
