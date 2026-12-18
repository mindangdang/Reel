const assert = require('node:assert/strict');
const { Buffer } = require('node:buffer');

async function runV15Socialing({ browser, button, heading, text, visible, open, shot, signup, fixture, example }) {
  const welcome = '친구와 함께 가입하기';
  const start = '친구와 시작하는 팀 소셜링';
  const waiting = '조건이 맞는 친구를 찾고 있어요';
  const review = '친구와 함께 상대 팀을 골라 보세요';
  const suffixes = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H'];
  const nickname = (suffix) => example + 'V15 ' + suffix;
  fixture('v15-enable');
  await verifyInviteAccountSwitch({ browser, button, heading, text, visible, open, fixture, signup, example, welcome });
  const pages = Object.fromEntries(await Promise.all(suffixes.map(async (suffix, index) => {
    const context = await browser.newContext({ viewport: { width: index % 2 === 0 ? 360 : 390, height: 844 },
      isMobile: true, hasTouch: true, colorScheme: index % 2 === 0 ? 'light' : 'dark' });
    return [suffix, await context.newPage()];
  })));
  const { A, B, G, H } = pages;

  const locationState = () => JSON.parse(fixture('matching-point', nickname('A')));
  const saved = (page) => text(page, '활동지역을 저장했어요.');
  const location = (page) => button(page, '현재 위치 사용');
  const regionField = (page) => page.getByLabel('행정구역');
  const removeLocation = (page) => button(page, '거리 매칭에 사용하는 위치 삭제');

  async function verifyMatchingLocation(page) {
    await open(page, '/activity-region', location(page));
    const seoul = locationState();
    assert.equal(seoul.region, '마포구');
    assert.deepEqual([seoul.lat, seoul.lon, seoul.eligible], [37.556, 126.917, true]);
    await regionField(page).fill('강서구');
    await button(page, '활동지역 저장').click();
    await visible(saved(page));
    assert.deepEqual(locationState(), { ...seoul, region: '강서구' });

    await open(page, '/activity-region', removeLocation(page));
    await removeLocation(page).click();
    await button(page, '활동지역 저장').click();
    await visible(saved(page));
    const cleared = { ...seoul, region: '강서구', lat: null, lon: null, eligible: false };
    assert.deepEqual(locationState(), cleared);
    await open(page, '/socialing', heading(page, '매칭 전에 현재 위치를 확인해 주세요'));
    await page.getByRole('link', { name: '활동지역 설정' }).click();

    const session = await page.context().newCDPSession(page);
    const { targetInfo: { browserContextId } } = await session.send('Target.getTargetInfo');
    const permission = { permission: { name: 'geolocation' }, origin: new URL(page.url()).origin, browserContextId };
    await session.send('Browser.setPermission', { ...permission, setting: 'denied' });
    await location(page).click();
    await visible(text(page, '위치 권한이 필요해요. 기기 설정에서 허용한 뒤 다시 시도해 주세요.'));
    assert.equal(await regionField(page).inputValue(), '강서구');
    assert.deepEqual(locationState(), cleared);
    await session.send('Browser.resetPermissions', { browserContextId });
    await session.detach();
    await page.context().grantPermissions(['geolocation']);
    await page.waitForFunction(async () => (await navigator.permissions.query({ name: 'geolocation' })).state === 'granted');

    const unresolved = [
      // Songjeong Beach in 해운대구, away from the district center.
      ['해운대구', 35.1799, 129.1994],
      // Cheonggyecheon, near the 종로구–중구 boundary.
      ['종로구', 37.5688, 126.98845],
      // Busan's 강서구 has the same name as the Seoul district selected above.
      ['강서구', 35.2124, 128.9805],
      // The activity region is a preference even when visiting elsewhere.
      ['강서구', 35.6812, 139.7671],
    ];
    for (const [region, lat, lon] of unresolved) {
      await open(page, '/activity-region', location(page));
      await page.context().setGeolocation({ latitude: lat, longitude: lon, accuracy: 15 });
      await location(page).click();
      await visible(text(page, '이 위치의 행정구역을 자동으로 확인하지 못했어요. 구·시·군 단위로 직접 입력해 주세요.'));
      await regionField(page).fill(region);
      await button(page, '활동지역 저장').click();
      await visible(saved(page));
      assert.deepEqual(locationState(), { ...seoul, region, lat, lon });
    }

    await open(page, '/activity-region', location(page));
    await page.context().setGeolocation({ latitude: 37.556, longitude: 126.917, accuracy: 15 });
    await page.evaluate(() => {
      const original = navigator.geolocation.getCurrentPosition.bind(navigator.geolocation);
      navigator.geolocation.getCurrentPosition = (success, failure, options) => {
        window.deliverReelPosition = () => new Promise((resolve, reject) => original((position) => {
          success(position);
          resolve();
        }, (error) => { failure(error); reject(error); }, options));
      };
    });
    await location(page).click();
    await page.waitForFunction(() => Boolean(window.deliverReelPosition));
    await regionField(page).fill('종로구');
    await page.evaluate(() => window.deliverReelPosition());
    assert.equal(await regionField(page).inputValue(), '종로구');
    await button(page, '활동지역 저장').click();
    await visible(saved(page));
    assert.deepEqual(locationState(), { ...seoul, region: '종로구', lat: 35.6812, lon: 139.7671 });

    await open(page, '/activity-region', location(page));
    await location(page).click();
    await visible(text(page, '현재 위치 주변의 추정 행정구역이에요. 맞는지 확인하고, 다르면 직접 고쳐서 저장해 주세요.'));
    await regionField(page).fill('강서구');
    await button(page, '활동지역 저장').click();
    await visible(saved(page));
    assert.deepEqual(locationState(), { ...seoul, region: '강서구' });
    await open(page, '/activity-region', location(page));
    await regionField(page).fill('마포구');
    await button(page, '활동지역 저장').click();
    await visible(saved(page));
    assert.deepEqual(locationState(), seoul);
    console.log('PASS V17.2 location: region-only save, denied permission, off-center GPS, manual edit, stale response, and matching recovery');
  }

  async function connectAndEnter(owner, peer) {
    const first = pages[owner];
    const second = pages[peer];
    await signup(first, 'V15 ' + owner, undefined, welcome, owner === 'A' ? '카카오' : 'Google');
    if (owner === 'A') {
      await open(first, '/', first.getByRole('link', { name: '친구 초대하기', exact: true }));
      await visible(heading(first, '먼저 친구와 연결해 주세요'));
      await shot(first, '360-light-home-friend-connect');
      await open(first, '/onboarding', button(first, '친구 초대 링크 만들기'));
    }
    if (owner === 'A') {
      await visible(first.getByRole('link', { name: '개인정보 및 안전' }));
      await visible(first.getByRole('link', { name: '고객지원' }));
      await visible(first.getByRole('link', { name: '탈퇴 및 개인정보 삭제' }));
      await shot(first, '360-light-v15-friend-onboarding');
    }
    await button(first, '친구 초대 링크 만들기').click();
    assert.equal(await first.getByText(/http:\/\/(?:localhost|127\.0\.0\.1):\d+\/friend-team-invite\/[0-9a-f]{64}/).count(), 0);
    await button(first, '초대 링크 직접 보기').click();
    const reveal = first.getByText(/http:\/\/(?:localhost|127\.0\.0\.1):\d+\/friend-team-invite\/[0-9a-f]{64}/);
    await visible(reveal);
    let invite = (await reveal.textContent()).trim();
    if (owner === 'A') {
      await first.reload();
      await visible(button(first, '초대 링크 직접 보기'));
      await button(first, '초대 링크 직접 보기').click();
      await visible(reveal);
      assert.equal((await reveal.textContent()).trim(), invite);
      const ownInvitation = await first.context().newPage();
      try {
        await open(ownInvitation, invite, text(ownInvitation, '내가 보낸 초대장이에요'));
        assert.equal(await button(ownInvitation, '친구 초대 수락').count(), 0);
      } finally {
        await ownInvitation.close();
      }
      const replacement = await reissueFriendInvitation(first, { button, visible }, invite);
      await open(second, invite, text(second, '취소된 초대장이에요'));
      await shot(second, '390-dark-cancelled-invitation');
      invite = replacement;
      await open(second, invite, heading(second, '친구와 함께 시작할래요?'));
      await shot(second, '390-dark-valid-invitation');
    }
    await signup(second, 'V15 ' + peer, invite, undefined, peer === 'B' ? 'Apple' : 'Google', owner === 'A' ? {
      manualRegion: '마포구',
      afterRegister: async (page) => {
        const terms = button(page, '이용 조건과 개인정보 안내에 동의');
        await visible(terms);
        await page.reload();
        await visible(terms);
      },
    } : undefined);
    await button(second, '친구 초대 수락').click();
    if (owner === 'A') {
      await visible(heading(second, '매칭 전에 현재 위치를 확인해 주세요'));
      const registered = JSON.parse(fixture('matching-point', nickname(peer)));
      assert.deepEqual([registered.region, registered.lat, registered.lon, registered.eligible], ['마포구', null, null, false]);
      await second.getByRole('link', { name: '활동지역 설정' }).click();
      await second.context().setGeolocation({ latitude: 37.556, longitude: 126.917, accuracy: 15 });
      await second.context().grantPermissions(['geolocation']);
      await location(second).click();
      await visible(text(second, '현재 위치 주변의 추정 행정구역이에요. 맞는지 확인하고, 다르면 직접 고쳐서 저장해 주세요.'));
      await button(second, '활동지역 저장').click();
      await visible(saved(second));
      assert.deepEqual(JSON.parse(fixture('matching-point', nickname(peer))), { ...registered, lat: 37.556, lon: 126.917, eligible: true });
      await open(second, '/socialing', heading(second, start));
      console.log('PASS V17.2 manual-region registration: invite accepted before GPS and existing account recovered matching after GPS');
    }
    await visible(heading(second, start));
    if (owner === 'A') {
      await shot(second, '390-dark-friend-connected');
      const replay = await browser.newPage();
      try {
        await open(replay, invite, text(replay, '이미 응답이 끝난 초대장이에요'));
        assert.equal(await button(replay, '친구 초대 수락').count(), 0);
      } finally {
        await replay.close();
      }
      await open(first, '/me', button(first, '로그아웃'));
      await button(first, '로그아웃').click();
      await first.waitForURL((url) => url.pathname !== '/me');
      await open(first, '/', button(first, '카카오 간편 로그인'));
      await button(first, '카카오 간편 로그인').click();
      await first.waitForURL((url) => url.pathname === '/onboarding' && url.searchParams.get('provider') === 'kakao');
      await first.getByRole('button', { name: '카카오 간편 로그인', exact: true }).filter({ visible: true }).click();
      await visible(first.getByRole('link', { name: '소셜링 시작하기', exact: true }));
      await verifyMatchingLocation(first);
    }
    await open(first, '/socialing', heading(first, start));
    await first.getByLabel('팀 소개 (선택)').fill(nickname(owner) + '와 함께하는 보드게임');
    await button(first, '우리 팀 조건 시작').click();
    const ready = '파트너와 조건을 확인해 주세요';
    await visible(heading(first, ready));
    if (owner === 'A') {
      await open(first, '/', first.getByRole('link', { name: '내 조건 등록하기', exact: true }));
      await visible(heading(first, '우리 팀의 희망 활동과 일정을 골라 주세요'));
      await visible(text(first, '함께할 친구 · ' + nickname(peer)));
      await shot(first, '360-light-home-conditions');
      await open(first, '/socialing', heading(first, ready));
      await visible(text(first, '함께할 친구 · ' + nickname(peer)));
    }
    await open(second, '/socialing', heading(second, ready));
    for (const page of [first, second]) {
      const age = page.getByLabel('허용할 나이 차이 (최대, 세)');
      const travel = page.getByLabel('최대 이동 시간 (분)');
      await open(page, '/people-settings', age);
      assert.equal(await age.inputValue(), '3');
      assert.equal(await travel.inputValue(), '90');
      await age.fill('4');
      await travel.fill('120');
      await button(page, '친구 탐색 범위 저장').click();
      await visible(text(page, '친구 탐색 범위를 저장했어요.'));
      await open(page, '/people-settings', age);
      assert.equal(await age.inputValue(), '4');
      assert.equal(await travel.inputValue(), '120');
      await open(page, '/socialing', heading(page, ready));
      assert.equal(await button(page, '보드게임').getAttribute('aria-pressed'), 'true');
      const nextWeek = button(page, '다음 주 일정 보기');
      if (await nextWeek.isVisible()) await nextWeek.click();
      const dates = page.getByRole('button', { name: /\d+\. \d+\./ });
      if (owner === 'A' && page === first) {
        const slots = ['09:00–12:00', '12:00–15:00', '15:00–18:00', '18:00–21:00'];
        for (const day of [0, 1]) {
          await dates.nth(day).click();
          for (const slot of slots) await button(page, slot).click();
        }
        await visible(text(page, '선택한 시간 8/8개'));
        await visible(text(page, '시간을 더 고르려면 아래에서 선택한 시간 하나를 삭제해 주세요.'));
        assert.equal(await button(page, '20:00–23:00').isDisabled(), true);
        const remove = page.getByRole('button', { name: /\d\d:\d\d–\d\d:\d\d 삭제$/ });
        assert.equal(await remove.count(), 8);
        await remove.first().click();
        await visible(text(page, '선택한 시간 7/8개'));
        assert.equal(await button(page, '20:00–23:00').isEnabled(), true);
        for (let remaining = 7; remaining > 0; remaining--) await remove.first().click();
        await visible(text(page, '선택한 시간 0/8개'));
      }
      await dates.nth(2).click();
      await button(page, '18:00–21:00').click();
      await button(page, '친목 위주, 좋은 인연도 환영').click();
      await button(page, '제안이 열리면 기본 정보와 인증 사진 공개에 동의해요').click();
      await visible(button(page, '상대 선호 설정 보기'));
      assert.equal(await text(page, '새로 만날 구성원').count(), 0);
      if (owner === 'A' && page === first) await shot(page, '360-light-v15-basic-settings');
      await button(page, '상대 선호 설정 보기').click();
      await visible(text(page, '새로 만날 구성원'));
      await button(page, '새로운 활동도 해 보고 싶어요').click();
      assert.equal(await age.count(), 0);
      assert.equal(await travel.count(), 0);
      if (page === first) await shot(page, '360-light-v15-advanced-settings');
      await button(page, '상대 선호 설정 접기').click();
      if (owner === 'A' && page === first) await page.getByLabel('1인 최대 활동비 (원)').fill('23000');
      await button(page, '내 일정과 조건에 동의').click();
      await visible(text(page, '파트너가 조건을 확인하면 매칭을 시작해요.').or(heading(page, waiting)));
      if (owner === 'A' && page === first) {
        await open(page, '/socialing', button(page, '수정한 내 조건 저장'));
        assert.equal(await page.getByLabel('1인 최대 활동비 (원)').inputValue(), '23000');
        assert.equal(await button(page, '보드게임').getAttribute('aria-pressed'), 'true');
        await visible(text(page, '선택한 시간 1/8개'));
        await button(page, '상대 선호 설정 보기').click();
        assert.equal(await button(page, '새로운 활동도 해 보고 싶어요').getAttribute('aria-pressed'), 'true');
        await shot(page, '360-light-saved-matching-conditions');
        await page.getByLabel('1인 최대 활동비 (원)').fill('24000');
        await button(page, '수정한 내 조건 저장').click();
        await visible(text(page, '파트너가 조건을 확인하면 매칭을 시작해요.'));
        await open(page, '/socialing', button(page, '수정한 내 조건 저장'));
        assert.equal(await page.getByLabel('1인 최대 활동비 (원)').inputValue(), '24000');
      }
    }
    if (owner === 'A') {
      await open(second, '/', second.getByRole('link', { name: '매칭 진행 상황 확인', exact: true }));
      await visible(heading(second, waiting));
      await shot(second, '390-dark-home-waiting');
      await open(second, '/socialing', heading(second, waiting));
      await button(second, '내가 제출한 조건 보기').click();
      await visible(text(second, '1인 최대 활동비 · 20,000원'));
      await visible(text(second, '희망 활동 · 보드게임'));
      const eligible = locationState();
      await open(first, '/activity-region', removeLocation(first));
      await removeLocation(first).click();
      await button(first, '활동지역 저장').click();
      await visible(saved(first));
      await open(first, '/socialing', heading(first, '팀 신청 대기 중 · 조건 확인 필요'));
      await visible(button(first, '이번 참여 종료'));
      await button(first, '내가 제출한 조건 보기').click();
      await visible(text(first, '1인 최대 활동비 · 24,000원'));
      await open(second, '/socialing', heading(second, '현재 팀 조건으로 매칭할 수 없어요'));
      await visible(button(second, '이번 참여 종료'));
      assert.equal(await button(first, '내 선택 제출').count(), 0);
      assert.equal(locationState().eligible, false);
      await first.getByRole('link', { name: '활동지역 설정' }).click();
      await location(first).click();
      await visible(text(first, '현재 위치 주변의 추정 행정구역이에요. 맞는지 확인하고, 다르면 직접 고쳐서 저장해 주세요.'));
      await button(first, '활동지역 저장').click();
      await visible(saved(first));
      assert.deepEqual(locationState(), eligible);
      await open(first, '/socialing', heading(first, waiting));
      await open(second, '/socialing', heading(second, waiting));
      console.log('PASS V17.2 matching: both applicants retained status and withdrawal while ineligible; GPS restored the same application and balance');
    }
    await visible(heading(second, waiting));
  }

  for (const pairs of [[['A', 'B'], ['C', 'D']], [['E', 'F'], ['G', 'H']]]) {
    await Promise.all(pairs.map(([owner, peer]) => connectAndEnter(owner, peer)));
  }
  const otherFriend = example + 'C';
  fixture('current-team', nickname('A'), nickname('B'), otherFriend);
  await open(A, '/', heading(A, waiting));
  await visible(text(A, '함께할 친구 · ' + nickname('B')));
  assert.equal(await text(A, '함께할 친구 · ' + otherFriend).count(), 0);
  await open(A, '/me', A.getByRole('link', { name: /가입 친구·팀 연결 관리/ }));
  await A.getByRole('link', { name: /가입 친구·팀 연결 관리/ }).click();
  await visible(heading(A, '친구 연결'));
  await visible(text(A, nickname('B')));
  await visible(text(A, otherFriend));
  console.log('PASS V15 browser: eight verified signups, four friend invitations, four team applications');
  assert.equal(fixture('v15-round'), '6');
  const competition = '이번 라운드에서 다른 팀도 이 팀을 검토할 수 있어요.';
  const choice = (page, suffix) => button(page, new RegExp('^후보 \\d+ .*' + nickname(suffix) + '\\b.* 선택$'));
  const choices = { A: ['C', 'E'], B: ['C', 'E'], C: ['A'], D: ['A'], E: ['A'], F: ['A'], G: [], H: [] };

  for (const suffix of suffixes) {
    const page = pages[suffix];
    if (suffix === 'A') {
      await open(page, '/', page.getByRole('link', { name: '친구와 추천 팀 고르기', exact: true }));
      await visible(heading(page, '이번 추천을 친구와 확인해 주세요'));
      await shot(page, '360-light-home-candidates');
      await open(page, '/socialing', heading(page, review));
    } else await open(page, '/socialing', heading(page, review));
    assert.equal(await heading(page, waiting).count(), 0);
    assert.equal(await page.getByRole('button', { name: /^후보 \d+ .* 선택$/ }).count(), 3);
    await visible(text(page, competition));
    if (suffix === 'A' || suffix === 'B') {
      await heading(page, review).scrollIntoViewIfNeeded();
      await shot(page, suffix === 'A' ? '360-light-v15-round-candidates' : '390-dark-v15-round-candidates');
      assert.equal(await text(page, '만남 목적 · 친목').count(), 0);
      await button(page, '상세 조건 보기').click();
      await visible(text(page, '만남 목적 · 친목'));
      await visible(text(page, '상대 팀의 희망 활동 · 보드게임'));
      if (suffix === 'A') await shot(page, '360-light-v15-candidate-details');
      await button(page, '상세 조건 접기').click();
      assert.equal(await text(page, '만남 목적 · 친목').count(), 0);
    }
    for (const other of choices[suffix]) await choice(page, other).click();
    await button(page, choices[suffix].length ? '내 선택 제출' : '이번 후보 모두 거절').click();
    if (suffix !== 'H') await visible(text(page, /내 선택 제출 완료/));
    if (suffix === 'A') {
      await visible(text(A, /친구가 선택을 제출하면 알려드려요/));
      assert.deepEqual(JSON.parse(fixture('v15-state')).rooms, []);
    }
  }

  const released = '이번 라운드에서는 그룹이 배정되지 않았어요. 다음 라운드에 자동으로 참여해요.';
  await visible(text(H, released));
  const outcome = JSON.parse(fixture('v15-state'));
  assert.equal(outcome.rooms.length, 1);
  assert.equal(outcome.roomMembers, 4);
  assert.deepEqual(outcome.teams.map(({ result }) => result).sort(), ['MATCHED', 'MATCHED', 'UNASSIGNED', 'UNASSIGNED']);
  assert.deepEqual(outcome.teams.map(({ state }) => state).sort(), ['MATCHED', 'MATCHED', 'WAITING', 'WAITING']);
  assert.equal(outcome.credits.length, 8);
  for (const receipt of outcome.credits) assert.deepEqual(receipt, { delta: 100, synthetic: true });
  assert.equal(outcome.searchCharges, 0);
  assert.ok(outcome.teams.find((team) => team.owner === nickname('A') && team.result === 'MATCHED'));
  const lost = outcome.teams.find((team) => team.result === 'UNASSIGNED' && team.owner !== nickname('G'));
  assert.ok(lost && [nickname('C'), nickname('E')].includes(lost.owner));

  await open(G, '/socialing', text(G, released));
  await text(G, released).scrollIntoViewIfNeeded();
  await shot(G, '360-light-v15-unassigned');
  const substitute = await browser.newPage({ viewport: { width: 360, height: 844 }, isMobile: true, hasTouch: true });
  try {
    const newFriend = example + '새 팀 친구';
    await signup(substitute, '새 팀 친구', undefined, welcome);
    fixture('current-team', nickname('G'), nickname('H'), newFriend);
    await open(G, '/socialing', button(G, '이번 참여 종료'));
    await visible(text(G, '함께할 친구 · ' + nickname('H')));
    await visible(text(G, released));
    await button(G, '이번 참여 종료').click();
    await button(G, '새 소셜링 시작').click();
    await button(G, newFriend).click();
    await button(G, '우리 팀 조건 시작').click();
    await visible(text(G, '함께할 친구 · ' + newFriend));
    fixture('switched-team', nickname('G'), nickname('H'), newFriend);
    console.log('PASS V15 team switch: pending matching survived the additional friend link, then an explicit restart used the chosen UUID');
  } finally {
    await substitute.close();
  }
  const match = B.getByRole('link', { name: '그룹 채팅 시작', exact: true });
  await open(B, '/socialing', match);
  const paired = lost.owner === nickname('C') ? ['E', 'F'] : ['C', 'D'];
  await visible(heading(B, '매칭 성공'));
  await visible(heading(B, '우리 팀'));
  await visible(heading(B, '함께 만날 팀'));
  for (const name of [nickname('B') + ' (나)', nickname('A'), ...paired.map(nickname)]) {
    await visible(text(B, name));
  }
  assert.equal(await button(B, '새 소셜링 시작').count(), 0);
  assert.equal(await B.getByRole('link', { name: '홈으로', exact: true }).count(), 0);
  await visible(text(B, /\d+\. \d+\. \(.*\) 18:00–21:00/));
  await shot(B, '390-dark-v16-assigned-date');
  await match.click();
  await visible(B.getByLabel('그룹 메시지'));
  assert.equal(new URL(B.url()).pathname, '/group/' + outcome.rooms[0]);
  await shot(B, '390-dark-v15-assigned-chat');
  console.log('PASS V15 browser: all eight submitted choices, one shared candidate assigned, two teams returned to free matching, and the four-person room opened');

  const attendees = [A, B, ...paired.map((person) => pages[person])];
  await button(B, '더보기').click();
  await visible(B.getByRole('link', { name: '개인 요청과 그룹 공개 설정', exact: true }));
  await button(B, '채팅 보기').click();
  await visible(B.getByLabel('그룹 메시지'));
  fixture('moment-policy', 'false');
  const assignedChat = '/group/' + outcome.rooms[0];
  await open(B, assignedChat, button(B, '사진 공유'));
  await button(B, '사진 공유').click();
  await visible(heading(B, '그룹 사진 공유'));
  assert.equal(await button(B, '앨범에서 선택해 공유').isEnabled(), false);
  await shot(B, '390-dark-moment-transition-off');
  const png = await B.evaluate(() => {
    const canvas = document.createElement('canvas');
    canvas.width = canvas.height = 48;
    const context = canvas.getContext('2d');
    context.fillStyle = '#000000';
    context.fillRect(0, 0, 24, 48);
    context.fillStyle = '#FFFFFF';
    context.fillRect(24, 0, 24, 48);
    return canvas.toDataURL('image/png').split(',')[1];
  });
  await button(B, '이 그룹에 사진을 공유하는 데 동의해요').click();
  const [fallbackPicker] = await Promise.all([B.waitForEvent('filechooser'), button(B, '앨범에서 선택해 공유').click()]);
  const [fallbackUpload] = await Promise.all([
    B.waitForResponse((response) => response.url().includes('/memory-photos?action=upload') && response.request().method() === 'POST'),
    fallbackPicker.setFiles({ name: 'transition-synthetic.png', mimeType: 'image/png', buffer: Buffer.from(png, 'base64') }),
  ]);
  assert.ok(fallbackUpload.ok(), `Fallback upload returned HTTP ${fallbackUpload.status()}`);
  await visible(text(B, '사진을 공유했어요. 지난 일상 공유에서 볼 수 있어요.'));
  fixture('moment-policy', 'true');
  await button(B, '더보기').click();
  await B.getByRole('link', { name: '지난 일상 공유', exact: true }).click();
  await button(B, '그룹 사진 보기').click();
  const fallbackImage = B.getByAltText('그룹에 공유한 사진', { exact: true });
  await visible(fallbackImage);
  await fallbackImage.evaluate((image) => image.decode());
  await shot(B, '390-dark-moment-transition-retained-photo');
  await open(B, assignedChat, button(B, '사진 공유'));
  await button(B, '사진 공유').click();
  await visible(heading(B, '모먼트 사진 공유'));
  await button(B, '닫기').click();
  const recommendations = (url) => url.pathname.endsWith('/rpc/socialing_plan');
  await B.route(recommendations, async (route) => {
    const response = await route.fetch();
    const data = await response.json();
    assert.ok(response.ok() && data.canChoose, 'Assigned group must have permission to propose an appointment');
    await route.fulfill({ response, json: { ...data, options: [] } });
  });
  await B.getByRole('link', { name: '약속·활동 조율', exact: true }).click();
  await visible(heading(B, '그룹 약속'));
  assert.equal(new URL(B.url()).pathname, '/group-appointment/' + outcome.rooms[0]);
  await visible(text(B, '현재 조건에 맞는 공개 장소와 시간이 없어요'));
  await button(B, '다른 활동과 시간 보기').click();
  await visible(button(B, '추천순'));
  await B.unroute(recommendations);
  await B.reload();
  await button(B, '다른 활동과 시간 보기').click();
  await button(B, '이 장소와 시간으로 직접 제안').first().click();
  await B.getByLabel('직접 제안할 활동').fill('보드게임 입문 모임');
  await B.getByLabel('활동 시간 (분)').fill('60');
  await button(B, '직접 조건으로 약속 제안').click();
  await visible(button(B, '이 조건으로 참여할게요'));
  await visible(heading(B, '보드게임 입문 모임'));
  const appointmentId = fixture('v15-appointment', outcome.rooms[0]);
  const appointment = '/group-activity/' + appointmentId;
  for (const [index, page] of attendees.entries()) {
    await open(page, appointment, button(page, '이 조건으로 참여할게요'));
    await button(page, '이 조건으로 참여할게요').click();
    await visible(button(page, '활동 참여 의사 철회'));
    if (index < 3) assert.equal(await button(page, '크레딧 예치').count(), 0);
  }
  for (const page of attendees) {
    await open(page, appointment, button(page, '크레딧 예치'));
    await button(page, '20C 크레딧 예치에 동의').click();
    await button(page, '크레딧 예치').click();
    await visible(text(page, '보증금 예치 완료 · 20C'));
  }
  await open(B, appointment, text(B, '약속 확정'));
  const coordinates = JSON.parse(fixture('checkin-clock', appointmentId));
  for (const page of attendees) {
    await page.context().setGeolocation({ ...coordinates, accuracy: 15 });
    await open(page, appointment, button(page, 'GPS 체크인'));
    await button(page, 'GPS 체크인').click();
    await visible(text(page, '보증금 전액 반환 · 20C'));
    await visible(text(page, 'GPS 참석 확인 완료'));
  }
  for (const page of attendees) await open(page, appointment, text(page, '참석 보상 +30C'));
  console.log('PASS V15 browser: four agreed, deposited 20C each, and received refunds and attendance rewards');
  fixture('first-followup', appointmentId);
  await open(B, appointment, heading(B, '함께한 추억'));
  assert.equal(await button(B, '내 참석 기록하기').count(), 0, 'GPS attendance does not prompt for a second record');
  assert.equal(await button(B, '참석하지 않았어요').count(), 0, 'GPS attendance does not show the manual absence action');
  const memory = '보드게임을 같이 하며 새 친구를 만났어요.';
  await B.getByLabel('확인된 참석자에게 남길 한 줄').fill(memory);
  await button(B, '추억 남기기 · +10C').click();
  await visible(text(B, memory));
  await open(A, appointment, text(A, memory));
  for (const page of attendees) {
    await open(page, appointment, button(page, '이 만남의 사진 공유에 동의'));
    await button(page, '이 만남의 사진 공유에 동의').click();
    await visible(button(page, '사진 공유 동의 철회'));
  }
  await open(B, appointment, button(B, '추억 사진 공유'));
  await button(B, '이 사진 속 모든 사람이 공개 범위에 동의했어요').click();
  const [picker] = await Promise.all([B.waitForEvent('filechooser'), button(B, '추억 사진 공유').click()]);
  const [upload] = await Promise.all([
    B.waitForResponse((response) => response.url().includes('/memory-photos?action=upload') && response.request().method() === 'POST'),
    picker.setFiles({ name: 'v15-synthetic.png', mimeType: 'image/png', buffer: Buffer.from(png, 'base64') }),
  ]);
  assert.ok(upload.ok(), `V15 album upload returned HTTP ${upload.status()}`);
  await open(A, appointment, button(A, '추억 사진 1 보기'));
  const [read] = await Promise.all([
    A.waitForResponse((response) => response.url().includes('/memory-photos?action=read') && response.request().method() === 'POST'),
    button(A, '추억 사진 1 보기').click(),
  ]);
  assert.equal(read.status(), 200);
  assert.match(read.headers()['content-type'], /^image\/jpeg/);
  const albumImage = A.getByAltText('함께한 만남의 추억 사진', { exact: true });
  await albumImage.scrollIntoViewIfNeeded();
  await A.waitForFunction((alt) => Array.from(document.images)
    .some((image) => image.alt === alt && image.complete && image.naturalWidth > 0), '함께한 만남의 추억 사진');
  await button(A, '사진 공유 동의 철회').click();
  await visible(button(A, '이 만남의 사진 공유에 동의'));
  assert.equal(await albumImage.count(), 0);
  await open(B, appointment, heading(B, '함께한 추억'));
  assert.equal(await button(B, '추억 사진 1 보기').count(), 0);
  console.log('PASS V15 browser: four agreed and deposited credits, checked in and received refunds, then shared text and a JPEG with revocable consent');

  const chat = '/group/' + outcome.rooms[0];
  const caption = '카페에서 점심을 먹었어요';
  const uploadRoute = (url) => url.pathname.endsWith('/group-moments') && url.searchParams.get('action') === 'upload';
  await open(B, chat, button(B, '사진 공유'));
  await button(B, '사진 공유').click();
  await button(B, '사진 미션 선택').click();
  await button(B, '좋아하는 음식').click();
  const [momentPicker] = await Promise.all([B.waitForEvent('filechooser'), button(B, '앨범에서 사진 선택').click()]);
  await momentPicker.setFiles({ name: 'v16-synthetic.png', mimeType: 'image/png', buffer: Buffer.from(png, 'base64') });
  await B.getByLabel('모먼트 캡션').fill(caption);
  await button(B, '이 그룹에 사진을 공유하는 데 동의해요').click();
  await shot(B, '390-dark-v16-moment-consent');

  const attempts = [];
  await B.route(uploadRoute, async (route) => {
    if (route.request().method() !== 'POST') return route.continue();
    attempts.push(new URL(route.request().url()).searchParams.get('id'));
    await route.abort();
  });
  await button(B, '사진 보내기').click();
  await visible(button(B, '다시 시도'));
  await B.unroute(uploadRoute);
  await open(B, chat, button(B, '사진 전송 확인'));
  await button(B, '사진 전송 확인').click();
  const retryStatus = button(B, '전송 다시 확인');
  await visible(retryStatus);
  await retryStatus.click();
  await visible(button(B, '다시 시도'));
  await shot(B, '390-dark-v16-moment-recovery');

  let committed;
  await B.route(uploadRoute, async (route) => {
    if (route.request().method() !== 'POST') return route.continue();
    attempts.push(new URL(route.request().url()).searchParams.get('id'));
    const result = await route.fetch();
    committed = result.status();
    await route.abort();
  });
  await button(B, '다시 시도').click();
  await visible(button(B, '사진 확대'));
  await B.unroute(uploadRoute);
  assert.match(attempts[0], /^[0-9a-f-]{36}$/);
  assert.deepEqual(attempts, [attempts[0], attempts[0]]);
  assert.ok(committed >= 200 && committed < 300, `Photo publication returned HTTP ${committed}`);
  assert.deepEqual(JSON.parse(fixture('v16-moments', outcome.rooms[0])), { published: 1, deleted: 0 });

  await open(A, chat, button(A, '사진 확대'));
  await button(A, '사진 확대').click();
  const momentImage = A.getByAltText('그룹에서 공유한 사진', { exact: true });
  await visible(momentImage);
  await momentImage.evaluate((image) => image.decode());
  await button(A, '좋아요 반응').click();
  await visible(button(A, '반응한 사람'));
  await shot(A, '360-light-v16-moment-photo');
  await button(A, '이 사진에 답장').click();
  const question = '이런 분위기에서 자주 시간을 보내요?';
  await visible(button(A, '이 메뉴를 처음 먹는다면 뭘 같이 시키면 좋을까요?'));
  await button(A, question).click();
  assert.equal(await A.getByLabel('그룹 메시지').inputValue(), question);
  await button(A, '보내기').click();
  await visible(text(A, question));

  const desktop = await browser.newPage({ viewport: { width: 1280, height: 900 },
    storageState: await B.context().storageState() });
  try {
    await open(desktop, chat, button(desktop, '반응한 사람'));
    const thumbnail = desktop.getByAltText('그룹에서 공유한 사진 미리보기', { exact: true });
    await button(desktop, '사진 확대').scrollIntoViewIfNeeded();
    await visible(thumbnail);
    await thumbnail.evaluate((image) => image.decode());
    await button(desktop, '반응한 사람').click();
    await visible(text(desktop, '👍 ' + nickname('A')));
    await visible(text(desktop, question));
    await shot(desktop, '1280-light-v16-moment-thread');
  } finally { await desktop.close(); }

  await open(B, chat, button(B, '사진 삭제'));
  await button(B, '사진 삭제').click();
  await button(B, '사진 삭제 확인').click();
  await A.reload();
  await visible(text(A, question));
  assert.equal(await button(A, '사진 확대').count(), 0);
  assert.deepEqual(JSON.parse(fixture('v16-moments', outcome.rooms[0])), { published: 0, deleted: 1 });
  console.log('PASS V16 browser: durable photo retry with one publication, reaction, suggested reply and deletion');
  const privacy = '/my-group?section=privacy&room=' + outcome.rooms[0];
  await open(B, privacy, button(B, '그룹원의 개인 요청 받기'));
  const receive = B.getByRole('button', { name: '그룹원의 개인 요청 받기', pressed: false });
  if (await receive.isVisible()) await receive.click();
  await visible(B.getByRole('button', { name: '그룹원의 개인 요청 받기', pressed: true }));
  await open(A, privacy, button(A, '친구 그룹 나가기'));
  await button(A, '친구 그룹 나가기').click();
  await button(A, '친구 그룹 나가기 확인').click();
  await visible(text(A, '이 그룹의 현재 설정을 열 수 없어요'));
  await open(A, privacy, text(A, '이 그룹의 현재 설정을 열 수 없어요'));
  await open(A, appointment, button(A, '함께 만난 그룹원'));
  await button(A, '함께 만난 그룹원').click();
  await visible(heading(A, nickname('B')));
  await shot(A, '360-light-archived-appointment-peers');
  await button(A, '호감 메시지 쓰기').click();
  await A.getByLabel('조금 더 친해지고 싶은 이유').fill('지난 만남이 즐거웠어요. 다음에도 함께 산책하고 싶어요.');
  await button(A, '호감 메시지 보내기').click();
  await visible(text(A, '호감 메시지를 보냈어요. 상대방이 수락하면 개인 대화가 열려요.'));
  await open(B, '/social?section=requests&request=interest', button(B, '대화 수락'));
  await button(B, '대화 수락').click();
  await visible(B.getByRole('link', { name: '개인 대화 열기', exact: true }));
  await open(A, appointment, button(A, '함께 만난 그룹원'));
  await button(A, '함께 만난 그룹원').click();
  await visible(A.getByRole('link', { name: '개인 대화 열기', exact: true }));
  await A.getByRole('link', { name: '공동 참여할 활동 찾기', exact: true }).click();
  await visible(heading(A, '함께할 활동 고르기'));
  console.log('PASS archived appointment: old settings remained unavailable and an attended peer accepted a personal request');
}

async function verifyInviteAccountSwitch({ browser, button, heading, text, visible, open, fixture, signup, example, welcome }) {
  const contexts = await Promise.all([browser.newContext(), browser.newContext()]);
  const [sender, recipient] = await Promise.all(contexts.map((context) => context.newPage()));
  try {
    await Promise.all([signup(sender, '초대 보낸 계정', undefined, welcome, 'Google'),
      signup(recipient, '초대 받을 계정', undefined, welcome, '카카오')]);
    await checkInvitationFlow({ browser, sender, recipient, senderName: example + '초대 보낸 계정',
      recipientName: example + '초대 받을 계정', button, heading, text, visible, open, fixture, welcome });
  } finally {
    await Promise.all(contexts.map((context) => context.close()));
  }
}

async function checkInvitationFlow({ browser, sender, recipient, senderName, recipientName, button, heading, text, visible, open, fixture, welcome }) {
  const manage = '/settings?section=team';
  const login = button(recipient, '카카오 간편 로그인');
  const accept = button(recipient, '친구 초대 수락');
  const enterLogin = button(recipient, '로그인하고 친구 초대 확인');
  const issue = async () => {
    const create = button(sender, '친구 초대 링크 만들기');
    await open(sender, manage, create);
    await create.click();
    await button(sender, '초대 링크 직접 보기').click();
    const reveal = sender.getByText(/http:\/\/(?:localhost|127\.0\.0\.1):\d+\/friend-team-invite\/[0-9a-f]{64}/);
    await visible(reveal);
    return (await reveal.textContent()).trim();
  };
  const logout = async () => {
    await open(recipient, '/me', button(recipient, '로그아웃'));
    await button(recipient, '로그아웃').click();
    await visible(login);
  };
  const invite = await issue();
  await logout();
  const register = button(recipient, '회원가입하고 친구 초대 확인');
  await open(recipient, invite, register);
  await register.click();
  await button(recipient, 'Apple로 가입하기').click();
  await visible(button(recipient, '이용 조건과 개인정보 안내에 동의'));
  assert.notEqual(await recipient.evaluate(() => sessionStorage.getItem('reel.pendingFriendInvite')), null);

  const stillOpen = await recipient.context().newPage();
  try {
    await open(stillOpen, invite, button(stillOpen, '가입 계속하고 친구 초대 확인'));
    await button(recipient, '로그아웃').click();
    await visible(button(recipient, '이미 가입했어요? 로그인'));
    assert.equal(await recipient.evaluate(() => sessionStorage.getItem('reel.pendingFriendInvite')), null);
    // A V17.2 tab may still have its pre-fix continuation URL in history.
    const oldContinuation = '/onboarding?friendTeamInvite=' + new URL(invite).pathname.split('/').at(-1);
    await open(recipient, oldContinuation, login);
    await login.click();
    await visible(heading(recipient, welcome));
    assert.equal(new URL(recipient.url()).pathname, '/onboarding');
    await open(recipient, '/me', text(recipient, recipientName));
    await visible(text(stillOpen, '로그인 계정이 바뀌었어요'));
    assert.equal(await button(stillOpen, '친구 초대 수락').count(), 0);
    await button(stillOpen, '현재 계정으로 초대 다시 확인').click();
    await visible(button(stillOpen, '친구 초대 수락'));
    assert.equal(new URL(stillOpen.url()).href, invite);
  } finally { await stillOpen.close(); }

  await logout();
  const preview = '**/rest/v1/rpc/v15_team_invite_preview';
  await recipient.route(preview, (route) => route.abort(), { times: 1 });
  await open(recipient, invite, button(recipient, '다시 확인하기'));
  await visible(text(recipient, '초대장을 확인하지 못했어요'));
  await button(recipient, '다시 확인하기').click();
  await visible(enterLogin);
  await enterLogin.click();
  await login.click();
  await visible(accept);
  assert.equal(new URL(recipient.url()).href, invite);
  const acceptWrite = '**/rest/v1/rpc/v15_team_onboarding';
  let interrupted = false;
  const failAccept = (route) => {
    if (route.request().postDataJSON()?.action === 'accept') {
      interrupted = true;
      return route.abort();
    }
    return route.fallback();
  };
  await recipient.route(acceptWrite, failAccept);
  const previewAfterFailure = recipient.waitForResponse((response) => response.url().endsWith('/v15_team_invite_preview'));
  await accept.click();
  await previewAfterFailure;
  assert.equal(interrupted, true);
  await visible(text(recipient, '연결 상태를 확인한 뒤 다시 시도해 주세요.'));
  await recipient.unroute(acceptWrite, failAccept);
  await accept.click();
  await recipient.waitForURL((url) => url.pathname === '/socialing');
  await open(sender, manage, text(sender, recipientName));
  await open(recipient, manage, text(recipient, senderName));
  const expired = await issue();
  fixture('expire-invite', expired);
  const anonymous = await browser.newPage();
  try {
    await open(anonymous, expired, text(anonymous, '응답 기한이 지난 초대장이에요'));
    assert.equal(await button(anonymous, '친구 초대 수락').count(), 0);
  } finally { await anonymous.close(); }
  console.log('PASS V17.2 invitation: existing login, account switch, retry and expiry with unchanged issued URLs and reciprocal connection');
}

async function reissueFriendInvitation(page, { button, visible }, original) {
  await button(page, '초대 링크 숨기기').click();
  await visible(button(page, '초대 링크 직접 보기'));
  await button(page, '새 초대 링크 만들기').click();
  const rpc = '**/rest/v1/rpc/v15_team_onboarding';
  let releaseReply;
  let continueReply;
  const reply = new Promise((resolve) => { releaseReply = resolve; });
  const continued = new Promise((resolve) => { continueReply = resolve; });
  const isInvite = (request) => request.method() === 'POST' && request.postDataJSON()?.action === 'invite';
  const holdReissue = async (route) => {
    if (!isInvite(route.request())) return route.fallback();
    await reply;
    try {
      await route.continue();
    } finally {
      continueReply();
    }
  };
  await page.route(rpc, holdReissue);
  let held = false;
  try {
    const requested = page.waitForRequest((request) => new URL(request.url()).pathname.endsWith('/v15_team_onboarding')
      && isInvite(request));
    await button(page, '기존 링크를 무효로 하고 새 링크 만들기').click();
    await requested;
    held = true;
    assert.equal(await button(page, '초대 링크 직접 보기').count(), 0,
      'The old invitation must remain hidden while reissue is in flight');
  } finally {
    releaseReply();
    if (held) await continued;
    await page.unroute(rpc, holdReissue);
  }
  await visible(button(page, '초대 링크 직접 보기'));
  await button(page, '초대 링크 직접 보기').click();
  const revealed = page.getByText(/http:\/\/(?:localhost|127\.0\.0\.1):\d+\/friend-team-invite\/[0-9a-f]{64}/);
  await visible(revealed);
  const replacement = (await revealed.textContent()).trim();
  assert.notEqual(replacement, original, 'Reissue must generate a different invitation URL');
  return replacement;
}

module.exports = { runV15Socialing, reissueFriendInvitation };
