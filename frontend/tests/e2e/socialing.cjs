const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const { runV15Socialing, reissueFriendInvitation } = require('./socialing-v15.cjs');

const fixture = (mode, ...args) => execFileSync(process.execPath,
  [require.resolve('./socialing-db.mjs'), 'browser-' + mode, ...args], { encoding: 'utf8' }).trim();

async function runSocialing({ base, browser, button, heading, text, visible, open, shot }) {
  const start = '어떤 방식으로 만날까요?';
  const pending = '파트너의 응답을 기다려요';
  const ready = '파트너와 조건을 확인해 주세요';
  const waiting = '조건이 맞는 친구를 찾고 있어요';
  const example = '격리 소셜링 ';
  const pages = await Promise.all(Array.from({ length: 6 }, (_, index) =>
    browser.newPage({ viewport: { width: index % 2 === 0 ? 360 : 390, height: 844 },
      isMobile: true, hasTouch: true, colorScheme: index % 2 === 0 ? 'light' : 'dark' })));
  const [a, b, c, d, e, f] = pages;
  await open(a, '/', button(a, 'Google 간편 로그인'));
  await visible(button(a, '카카오 간편 로그인'));
  await visible(button(a, 'Apple 간편 로그인'));
  await visible(a.getByRole('link', { name: '처음이라면? 회원가입' }));
  await visible(a.getByRole('link', { name: '가입 전 앱 둘러보기' }));
  await shot(a, '360-light-welcome');
  await a.getByRole('link', { name: '가입 전 앱 둘러보기' }).click();
  await visible(heading(a, '친구와 함께 시작해요'));
  await shot(a, '360-light-guest-preview');
  for (const step of ['만나고 싶은 팀을 확인해요', '그룹에서 첫 대화를 나눠요', '함께할 약속을 정해요']) {
    await button(a, '다음 단계 보기').click();
    await visible(heading(a, step));
  }
  await button(a, '로그인하고 친구와 시작').click();
  await visible(button(a, 'Google 간편 로그인'));

  await button(a, 'Apple 간편 로그인').click();
  await visible(text(a, '가입된 계정이 없어요'));
  await visible(button(a, 'Apple로 회원가입'));

  async function signup(page, name, invitation, welcome = start, provider = 'Google', { afterRegister, manualRegion } = {}) {
    const inviteRoute = invitation && new URL(invitation).pathname;
    const teamInvite = inviteRoute?.startsWith('/friend-team-invite/');
    if (invitation) {
      assert.equal(new URL(invitation).origin, base.origin, 'Issued invitation must use the running app origin');
      const login = button(page, teamInvite ? '회원가입하고 친구 초대 확인' : '로그인하고 초대 확인');
      await open(page, invitation, login);
      await login.click();
      // Socialing invites land on the login intent; a new member switches to
      // register (the invite params carry over) before creating the account.
      if (!teamInvite) await button(page, '처음이라면? 회원가입').click();
    } else {
      const register = page.getByRole('link', { name: '처음이라면? 회원가입' });
      await open(page, '/', register);
      await register.click();
    }
    await button(page, provider + '로 가입하기').click();
    if (afterRegister) await afterRegister(page);
    await button(page, '이용 조건과 개인정보 안내에 동의').click();
    await button(page, '동의하고 계속').click();
    await button(page, '테스트 PASS 인증').click();
    await button(page, '테스트 얼굴 인증 완료').click();
    if (manualRegion) await page.getByLabel('행정구역').fill(manualRegion);
    else {
      await page.context().setGeolocation({ latitude: 37.556, longitude: 126.917, accuracy: 15 });
      await page.context().grantPermissions(['geolocation']);
      await button(page, '현재 위치 사용').click();
      await page.waitForFunction(() => document.querySelector('input[aria-label="행정구역"]')?.value === '마포구', null, { timeout: 20000 });
      if (name === 'A') await shot(page, '360-light-location-suggestion');
    }
    await button(page, '활동지역 저장').click();
    await page.getByLabel('닉네임').fill(example + name);
    await button(page, '선택 프로필 항목').click();
    await button(page, '여성').click();
    await button(page, '보드게임').click();
    await button(page, '가입 완료').click();
    if (invitation) {
      await visible(button(page, teamInvite ? '친구 초대 수락' : '초대 수락'));
      assert.equal(new URL(page.url()).pathname, inviteRoute);
    } else {
      if (welcome === start) {
        await visible(button(page, '친구와 2:2 소셜링'));
        await button(page, '친구와 2:2 소셜링').click();
      }
      await visible(heading(page, welcome));
    }
  }

  if (process.env.DONGNE_E2E_INVITE_REISSUE_ONLY==='1') {
    fixture('v15-enable');
    await signup(a, 'reissue', undefined, '친구와 함께 가입하기', 'Google');
    await button(a, '친구 초대 링크 만들기').click();
    await button(a, '초대 링크 직접 보기').click();
    const reveal = a.getByText(/http:\/\/(?:localhost|127\.0\.0\.1):\d+\/friend-team-invite\/[0-9a-f]{64}/);
    await visible(reveal);
    const original = (await reveal.textContent()).trim();
    const replacement = await reissueFriendInvitation(a, { button, visible }, original);
    await open(b, original, text(b, '취소된 초대장이에요'));
    await open(b, replacement, heading(b, '친구와 함께 시작할래요?'));
    console.log('PASS browser reissue invalidates the original URL and reveals only the replacement');
    return;
  }

  async function makeTeam(owner, partner, first, second) {
    await signup(owner, first);
    await open(owner, '/socialing', heading(owner, start));
    await button(owner, '초대 링크 만들기').click();
    await visible(heading(owner, pending));
    await owner.evaluate(() => {
      Object.defineProperty(navigator, 'share', { configurable: true, value: undefined });
      Object.defineProperty(navigator, 'clipboard', { configurable: true, value: undefined });
    });
    await button(owner, '초대 링크 공유').click();
    const reveal = owner.getByText(/http:\/\/(?:localhost|127\.0\.0\.1):\d+\/socialing-invite\/[0-9a-f]{64}/);
    await visible(reveal);
    const invite = (await reveal.textContent()).trim();
    await signup(partner, second, invite);
    await button(partner, '초대 수락').click();
    await visible(heading(partner, ready));
    await open(owner, '/socialing', heading(owner, ready));
    for (const page of [owner, partner]) {
      const dates = page.getByRole('button', { name: /\d+\. \d+\./ });
      if (await dates.count() < 4 && await button(page, '다음 주 일정 보기').isVisible()) {
        await button(page, '다음 주 일정 보기').click();
      }
      await dates.nth(3).click();
      await button(page, '18:00–21:00').click();
      await button(page, '친목 위주, 좋은 인연도 환영').click();
      await button(page, '제안이 열리면 기본 정보와 인증 사진 공개에 동의해요').click();
      await button(page, '내 일정과 조건에 동의').click();
      await visible(text(page, '파트너가 조건을 확인하면 매칭을 시작해요.').or(heading(page, waiting)));
    }
    await open(owner, '/socialing', heading(owner, waiting));
  }

  await open(a, '/socialing-welcome', heading(a, 'Reel'));
  await visible(text(a, '친구와 함께 가입하고, 새로운 친구를 만나요.'));
  await shot(a, '360-light-welcome');
  await makeTeam(a, b, 'A', 'B');
  const program = fixture('socialing-program', example + 'A');
  await makeTeam(c, d, 'C', 'D');
  assert.equal(fixture('socialing-match'), '1');
  const offer = '넷이서 어떤 활동을 할까요?';
  for (const [page, peer] of [[a, 'C'], [c, 'A']]) {
    await open(page, '/my-group', heading(page, offer));
    await visible(text(page, '보드게임 · 보드게임 라운지 (가상)'));
    await button(page, '상대 팀 소개 보기').click();
    await visible(heading(page, example + peer));
    assert.equal(await page.getByLabel('그룹 메시지').count(), 0);
    assert.equal(await button(page, '5,000원 모의 예치').count(), 0);
  }
  await button(a, '파트너 1대1 채팅').click();
  await a.getByLabel('파트너 메시지').fill('새 상대 팀을 만나보면 어때요?');
  await button(a, '파트너에게 보내기').click();
  await visible(a.getByText(/나 · .*새 상대 팀을 만나보면 어때요/));
  await button(a, '새 팀을 만나고 싶어요').click();
  await open(b, '/my-group', heading(b, offer));
  await button(b, '파트너 1대1 채팅').click();
  await visible(b.getByText(/파트너 · .*새 상대 팀을 만나보면 어때요/));
  assert.equal(await button(b, '새 상대 팀 요청').isDisabled(), true);
  await button(b, '새 팀을 만나고 싶어요').click();
  await button(b, '새 상대 팀 요청').click();
  await open(a, '/socialing', heading(a, '새 상대 팀을 찾고 있어요'));
  assert.equal(fixture('socialing-match'), '0');
  await button(a, '파트너 1대1 채팅').click();
  await visible(a.getByText(/나 · .*새 상대 팀을 만나보면 어때요/));
  await shot(a, '360-light-rematching');

  await makeTeam(e, f, 'E', 'F');
  assert.equal(fixture('socialing-match'), '1');
  await open(a, '/my-group', heading(a, offer));
  await button(a, '상대 팀 소개 보기').click();
  await visible(heading(a, example + 'E'));
  assert.equal(await heading(a, example + 'C').count(), 0);
  for (const [first, second] of [[a, b], [e, f]]) {
    await open(first, '/my-group', heading(first, offer));
    await button(first, '이번 제안에 동의').click();
    await open(second, '/my-group', heading(second, offer));
    assert.equal(await button(second, '팀으로 수락').isDisabled(), true);
    await button(second, '이번 제안에 동의').click();
    await button(second, '팀으로 수락').click();
    if (first === a) await visible(heading(second, '상대 팀의 응답을 기다려요'));
    else await open(second, '/', button(second, '첫 대화 시작하기'));
    if (first === a) assert.equal(await button(second, '5,000원 모의 예치').count(), 0);
  }
  const active = [a, b, e, f];
  const room = fixture('socialing-room');
  assert.match(room, /^[a-f0-9-]{36}$/);
  for (const [page, name] of [[a, '360-light'], [f, '390-dark']]) {
    await open(page, '/me', button(page, '프로필 수정'));
    await visible(text(page, '사용 가능 크레딧'));
    await visible(page.getByRole('link', { name: /가입 친구·팀 연결 관리/ }));
    await visible(text(page, '실제 만난 친구').first());
    await shot(page, name + '-profile');
    await page.getByRole('link', { name: '크레딧 잔액 및 원장', exact: true }).click();
    await visible(heading(page, '내 크레딧'));
    await visible(text(page, '사용 가능한 크레딧'));
    await shot(page, name + '-credit-ledger');
  }
  if (process.env.DONGNE_E2E_SCREENSHOTS === '1') {
    for (const [page, width, alternate] of [[a, 360, 'dark'], [f, 390, 'light']]) {
      await page.emulateMedia({ colorScheme: alternate });
      await open(page, '/me', button(page, '프로필 수정'));
      await shot(page, width + '-' + alternate + '-profile');
      await page.emulateMedia({ colorScheme: alternate === 'dark' ? 'light' : 'dark' });
    }
  }
  const longName = '다같이산책하고이야기나누기를좋아하는친구';
  fixture('profile-appearance', example + 'D', longName);
  await d.setViewportSize({ width: 360, height: 844 });
  await open(d, '/me', heading(d, longName));
  assert.equal(await d.getByLabel(longName + ' 프로필 사진', { exact: true }).count(), 0);
  await visible(text(d, longName.slice(0, 2)));
  await shot(d, '360-dark-profile-long-name-no-photo');
  await d.getByRole('link', { name: /실제 만난 친구/ }).click();
  await visible(heading(d, '실제 만난 친구'));
  await d.goBack();
  await d.getByRole('link', { name: '개인정보 및 안전', exact: true }).click();
  await visible(heading(d, '개인정보 및 안전'));
  await open(a, '/social', heading(a, '채팅'));
  const groupChat = a.getByRole('button', { name: /대화 열기/ }).first();
  await visible(groupChat);
  await shot(a, '360-light-conversations');
  await groupChat.click();
  await a.waitForURL((url) => url.pathname === '/group/' + room);
  assert.equal(new URL(a.url()).pathname, '/group/' + room);
  for (const page of active) {
    await open(page, '/group/' + room, page.getByLabel('그룹 메시지'));
    await visible(page.getByLabel('그룹 메시지'));
    assert.equal(await button(page, '내 참가 확정 및 모의 예치').count(), 0);
  }
  const activityList = (url) => url.pathname.endsWith('/rpc/friend_activity');
  const delayed = Promise.withResolvers();
  await f.route(activityList, async (route) => {
    await delayed.promise;
    await route.fulfill({ status: 503, json: { message: '격리 테스트 약속 조회 오류' } });
  });
  const firstChat = button(f, '첫 대화 시작하기');
  try {
    await open(f, '/', button(f, example + 'A 프로필'));
    await visible(f.getByRole('progressbar', { name: '불러오는 중' }));
    assert.equal(await firstChat.count(), 0, 'loading activity details must not offer a stale primary action');
  } finally {
    delayed.resolve();
  }
  const retryActivities = button(f, '다시 시도');
  await visible(retryActivities);
  assert.equal(await firstChat.count(), 0, 'a failed activity lookup must surface retry');
  await f.unroute(activityList);
  await retryActivities.click();
  await visible(firstChat);
  await visible(f.getByRole('link', { name: '공개 활동 둘러보기' }));
  const members = '/my-group?room=' + room;
  await open(a, members, button(a, new RegExp('^' + example + 'F(?: 프로필)?$')));
  await button(a, new RegExp('^' + example + 'F(?: 프로필)?$')).click();
  await visible(text(a, '함께한 활동의 참석이 확인되면 개인 요청을 보낼 수 있어요.'));
  assert.equal(await button(a, '호감 메시지 쓰기').count(), 0);
  await open(a, '/group/' + room, a.getByLabel('그룹 메시지'));
  await a.getByLabel('그룹 메시지').fill('협력 보드게임을 찾아볼까요?');
  await button(a, '보내기').click();
  await visible(text(b, '협력 보드게임을 찾아볼까요?'));
  await visible(text(a, '협력 보드게임을 찾아볼까요?'));
  await open(f, '/group/' + room, text(f, '협력 보드게임을 찾아볼까요?'));
  await shot(a, '360-light-free-group-chat');
  await shot(f, '390-dark-free-group-chat');
  if (process.env.DONGNE_E2E_SCREENSHOTS === '1') {
    for (const [page, width, alternate] of [[a, 360, 'dark'], [f, 390, 'light']]) {
      await page.emulateMedia({ colorScheme: alternate });
      await shot(page, width + '-' + alternate + '-free-group-chat');
      await page.emulateMedia({ colorScheme: alternate === 'dark' ? 'light' : 'dark' });
    }
  }
  await a.emulateMedia({ colorScheme: 'light', reducedMotion: 'reduce', forcedColors: 'active' });
  await a.setViewportSize({ width: 360, height: 540 });
  const composer = a.getByLabel('그룹 메시지');
  await composer.focus();
  assert.equal(await composer.evaluate((field) => document.activeElement === field
    && matchMedia('(prefers-reduced-motion: reduce)').matches && matchMedia('(forced-colors: active)').matches
    && field.getBoundingClientRect().bottom <= innerHeight), true, 'focused composer stays above a reduced viewport');
  await shot(a, '360-light-chat-focused-high-contrast');
  await composer.blur();
  await a.setViewportSize({ width: 360, height: 844 });
  await a.emulateMedia({ colorScheme: 'light', reducedMotion: null, forcedColors: null });
  await button(a, '더보기').click();
  await button(a, '소개 미션 보기').click();
  await button(a, '네 명의 공통점 찾기 작성').click();
  await a.getByLabel('미션 메시지').fill('협력 보드게임, 주말 산책, 조용한 카페를 좋아해요.');
  await button(a, '채팅에 공유하고 완료').click();
  await visible(text(a, '크레딧 지급 완료'));
  const shares = '/socialing-group/' + room;
  await open(a, shares, heading(a, '지난 일상 공유'));
  assert.equal(await button(a, '이야기 공유').count(), 0);
  assert.equal(await button(a, '사진 한 장 공유').count(), 0);
  const jpeg = await a.evaluate(() => {
    const canvas = document.createElement('canvas');
    canvas.width = 48;
    canvas.height = 48;
    const context = canvas.getContext('2d');
    context.fillStyle = '#4964e8';
    context.fillRect(0, 0, 48, 48);
    return canvas.toDataURL('image/jpeg').split(',')[1];
  });
  fixture('legacy-share', room, example + 'A', jpeg);
  await open(b, shares, text(b, '서로 도와주는 협력 게임을 좋아해요.'));
  await shot(b, '390-dark-past-sharing');
  await open(b, shares, button(b, '그룹 사진 보기'));
  // Edge cold boot can fail (BOOT_ERROR 503) or take well over the 30s
  // default before the first memory-photos response; retry only that,
  // keeping the status/content assertions intact.
  let read;
  for (let attempt = 0; ; attempt++) {
    [read] = await Promise.all([
      b.waitForResponse((response) => response.url().includes('/memory-photos?action=read') && response.request().method() === 'POST',
        { timeout: 60000 }),
      button(b, '그룹 사진 보기').click(),
    ]);
    if (read.status() !== 503 || attempt >= 5) break;
    await button(b, '사진 닫기').click();
  }
  assert.equal(read.status(), 200);
  assert.match(read.headers()['content-type'], /^image\/jpeg/);
  const img = b.getByAltText('그룹에 공유한 사진');
  await visible(img);
  await img.evaluate((image) => image.decode());
  const plan = '/group-appointment/' + room;
  await open(a, '/group/' + room, a.getByRole('link', { name: '약속·활동 조율', exact: true }));
  await a.getByRole('link', { name: '약속·활동 조율', exact: true }).click();
  await visible(button(a, '이 추천으로 약속 제안'));
  assert.equal(new URL(a.url()).pathname, plan);
  await open(b, '/my-group?section=activity&room=' + room, button(b, '이 추천으로 약속 제안'));
  assert.equal(new URL(b.url()).pathname, plan);
  await open(b, '/my-group?section=activity&room=invalid', text(b, '그룹 주소를 확인해 주세요'));
  assert.equal(new URL(b.url()).pathname, '/my-group');
  await button(a, '장소 혜택 보기').click();
  await visible(text(a, /보드게임 체험 혜택/).first());
  await heading(a, '함께할 추천 활동').scrollIntoViewIfNeeded();
  await shot(a, '360-light-activity-recommendation');
  const [choose] = await Promise.all([
    a.waitForResponse((response) => response.url().endsWith('/rpc/socialing_plan')
      && response.request().postDataJSON()?.action === 'choose'),
    button(a, '이 추천으로 약속 제안').click(),
  ]);
  if (!choose.ok()) {
    const failure = await choose.json();
    assert.fail(`Activity choice returned HTTP ${choose.status()} (${failure.code}): ${failure.message}`);
  }
  await visible(button(a, '이 조건으로 참여할게요'));
  await button(a, '이 조건으로 참여할게요').click();
  await visible(text(a, /활동 참여 의사 1\/4명/));
  await visible(heading(a, '이번 활동이 얼마나 기대되나요?'));
  await button(a, '4점').click();
  await button(a, '다른 활동과 시간 보기').click();
  const bowling = text(a, '볼링 · 볼링장 (가상)').first().locator('..');
  const change = bowling.getByRole('button', { name: '이 조건으로 약속 변경' });
  await change.scrollIntoViewIfNeeded();
  await change.press('Enter');
  await visible(text(a, /활동 참여 의사 0\/4명/));
  const detail = new URL(a.url());
  const appointment = detail.pathname + detail.search;
  for (const page of active) {
    await open(page, appointment, button(page, '이 조건으로 참여할게요'));
    await button(page, '이 조건으로 참여할게요').click();
    await visible(button(page, '활동 참여 의사 철회'));
    if (page !== f) assert.equal(await button(page, '내 참가 확정 및 모의 예치').count(), 0);
  }
  await open(a, appointment, button(a, '2 크레딧 적용'));
  await shot(a, '360-light-home-appointment-detail');
  await button(a, '2 크레딧 적용').click();
  await visible(text(a, '활동 크레딧 적용 완료'));
  assert.equal(await button(a, '2 크레딧 적용').count(), 0);
  await text(a, '활동 크레딧 적용 완료').scrollIntoViewIfNeeded();
  await shot(a, '360-light-activity-agreement');
  for (const page of active) {
    await open(page, appointment, button(page, '내 참가 확정 및 모의 예치'));
    if (page === f) await shot(page, '390-dark-deposit');
    await button(page, '5,000원 모의 예치에 동의').click();
    await button(page, '내 참가 확정 및 모의 예치').click();
    await visible(page.getByText(/모의 보증금 예치 완료/));
  }
  await visible(text(f, '약속 확정'));
  await open(a, '/', button(a, '약속 상세 보기'));
  await shot(a, '360-light-home-appointment');
  const coordinates = JSON.parse(fixture('checkin-clock'));
  for (const page of active) {
    await page.context().setGeolocation({ ...coordinates, accuracy: 15 });
    await page.context().grantPermissions(['geolocation']);
    await open(page, appointment, button(page, 'GPS 체크인'));
    if (page === f) await shot(page, '390-dark-checkin');
    await button(page, 'GPS 체크인').click();
    await visible(text(page, '모의 보증금 전액 반환 · 5,000원'));
  }
  await open(f, appointment, text(f, '참석 보상 +5C'));
  fixture('first-followup');
  const followup = button(a, '첫 활동과 다음 행동 보기');
  await open(a, '/', followup);
  await shot(a, '360-light-home-visit-complete');
  await followup.click();
  await visible(heading(a, '함께한 활동을 이어가 볼까요?'));
  await heading(a, '함께한 활동을 이어가 볼까요?').scrollIntoViewIfNeeded();
  await shot(a, '360-light-after-visit');
  for (const [index, page] of active.entries()) {
    await open(page, plan, button(page, '가능한 일정 추가'));
    await button(page, '가능한 일정 추가').click();
    const nextDates = page.getByRole('button', { name: /\d+\. \d+\./ });
    if (await nextDates.count() < 4 && await button(page, '다음 주 일정 보기').isVisible()) {
      await button(page, '다음 주 일정 보기').click();
    }
    await nextDates.nth(3).click();
    await button(page, '18:00–21:00').click();
    await button(page, '보드게임').click();
    await button(page, '다음 일정 저장').click();
    await visible(text(page, `${index + 1}/4명 일정 등록`));
  }
  const nextPlan = button(a, '약속 정하기');
  await open(a, '/', nextPlan);
  assert.equal(await followup.count(), 0, 'active planning takes priority over the completed appointment');
  await shot(a, '360-light-home-followup-planning');
  await nextPlan.click();
  await visible(heading(a, '이 멤버와 다음 활동'));
  await open(b, '/my-group?section=activity&room=' + room, heading(b, '이 멤버와 다음 활동'));
  assert.equal(new URL(b.url()).pathname, plan);
  await visible(button(b, '이 추천으로 약속 제안'));
  await visible(text(b, '보드게임 · 보드게임 라운지 (가상)'));
  await heading(b, '이 멤버와 다음 활동').scrollIntoViewIfNeeded();
  await shot(b, '390-dark-followup');

  await open(a, members, button(a, new RegExp('^' + example + 'E(?: 프로필)?$')));
  await button(a, new RegExp('^' + example + 'E(?: 프로필)?$')).click();
  await button(a, '그룹원 차단').click();
  await visible(button(a, '그룹원 차단 확인'));
  await button(a, '차단 취소').click();
  assert.equal(await button(a, '그룹원 차단 확인').count(), 0);
  await button(a, '그룹원 신고').click();
  await button(a, '불쾌한 언행').click();
  await a.getByLabel('신고 사유').fill('격리 체험에서 확인한 신고입니다.');
  await button(a, '신고 제출').click();
  await visible(text(a, '신고를 접수했어요.'));
  fixture('socialing-report', example + 'A', example + 'E');

  const settings = button(f, '더보기');
  await open(f, '/group/' + room, settings);
  await settings.click();
  await f.getByRole('link', { name: '개인 요청과 그룹 공개 설정', exact: true }).click();
  const allowRequests = f.getByRole('button', { name: '그룹원의 개인 요청 받기', pressed: false });
  await allowRequests.scrollIntoViewIfNeeded();
  await allowRequests.press('Enter');
  await visible(f.getByRole('button', { name: '그룹원의 개인 요청 받기', pressed: true }));
  await open(a, members, button(a, new RegExp('^' + example + 'F(?: 프로필)?$')));
  await button(a, new RegExp('^' + example + 'F(?: 프로필)?$')).click();
  await visible(a.getByRole('link', { name: '공동 참여할 활동 찾기' }));
  await shot(a, '360-light-personal-relationship');
  await a.getByRole('link', { name: '공동 참여할 활동 찾기' }).click();
  await visible(heading(a, '함께할 활동 고르기'));
  await visible(a.getByRole('link', { name: /성인 태권도/ }).first());
  await button(a, '활동 같이할래요?').first().click();
  await button(a, '둘이 함께할 때만 참가').click();
  await button(a, /^같이하자고 제안 보내기/).click();
  await visible(text(a, '공동 참여 제안을 보냈어요.'));
  const invite = text(f, '공동 참여 제안');
  await open(f, '/notifications', invite);
  await f.getByTestId('notification-card').filter({ has: invite }).getByRole('button', { name: '내용 보기' }).click();
  await button(f, '조건을 확인하고 같이 참여하기').click();
  await visible(text(f, '두 사람 참가 확정').or(text(f, '개별 참가 조건 확인 중')));
  await open(a, '/experiences/' + program, heading(a, '성인 태권도'));
  await shot(a, '360-light-public-program');
  await visible(text(a, '전체 참가자 100명'));
  await visible(text(a, '추천 참가자'));
  await button(a, '전체 참가자').click();
  await visible(heading(a, '공개 참가자 둘러보기'));
  console.log('PASS V14 browser: signup, rematch, free group, optional mission, revised agreement, demo credits, four holds, GPS returns, follow-up, report and participant board');
  await Promise.all(pages.map((page) => page.context().close()));
  await runV15Socialing({ browser, button, heading, text, visible, open, shot, signup, fixture, example });
}

module.exports = { runSocialing };
