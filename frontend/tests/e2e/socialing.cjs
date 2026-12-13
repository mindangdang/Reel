const assert = require('node:assert/strict');
const { Buffer } = require('node:buffer');
const { execFileSync } = require('node:child_process');

const fixture = (mode, ...args) => execFileSync(process.execPath,
  [require.resolve('./socialing-db.mjs'), 'browser-' + mode, ...args], { encoding: 'utf8' }).trim();

async function runSocialing({ browser, button, heading, text, visible, open, shot }) {
  const start = '어떤 방식으로 만날까요?';
  const pending = '파트너의 응답을 기다려요';
  const ready = '파트너와 조건을 확인해 주세요';
  const waiting = '조건이 맞는 친구를 찾고 있어요';
  const example = '격리 소셜링 ';
  const pages = await Promise.all(Array.from({ length: 6 }, (_, index) =>
    browser.newPage({ viewport: { width: index % 2 === 0 ? 360 : 390, height: 844 },
      isMobile: true, hasTouch: true, colorScheme: index % 2 === 0 ? 'light' : 'dark' })));
  const [a, b, c, d, e, f] = pages;

  async function signup(page, name, invitation) {
    if (invitation) {
      await open(page, invitation, button(page, '로그인하고 초대 확인'));
      await button(page, '로그인하고 초대 확인').click();
    } else {
      await open(page, '/onboarding?socialingStart=1', button(page, '새 테스트 계정 가입'));
    }
    await button(page, '새 테스트 계정 가입').click();
    await button(page, '이용 조건과 개인정보 안내에 동의').click();
    await button(page, '동의하고 계속').click();
    await button(page, '테스트 PASS 인증').click();
    await button(page, '테스트 얼굴 인증 완료').click();
    await page.context().setGeolocation({ latitude: 37.556, longitude: 126.917, accuracy: 15 });
    await page.context().grantPermissions(['geolocation']);
    await button(page, '현재 위치 사용').click();
    await page.getByLabel('행정구역').fill('마포구');
    await button(page, '활동지역 저장').click();
    await page.getByLabel('닉네임').fill(example + name);
    await button(page, '선택 프로필 항목').click();
    await button(page, '여성').click();
    await button(page, '보드게임').click();
    await button(page, '가입 완료').click();
    if (invitation) {
      await visible(button(page, '초대 수락'));
      assert.equal(new URL(page.url()).pathname, invitation);
    } else {
      await visible(heading(page, start));
    }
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
    const route = new URL(await reveal.textContent()).pathname;
    await signup(partner, second, route);
    await button(partner, '초대 수락').click();
    await visible(heading(partner, ready));
    await open(owner, '/socialing', heading(owner, ready));
    for (const page of [owner, partner]) {
      await page.getByRole('button', { name: /\d+\. \d+\./ }).nth(3).click();
      await button(page, '18:00–21:00').click();
      await button(page, '친목 위주, 좋은 인연도 환영').click();
      await button(page, '제안이 열리면 기본 정보와 인증 사진 공개에 동의해요').click();
      await button(page, '내 일정과 조건에 동의').click();
      await visible(text(page, '파트너가 조건을 확인하면 매칭을 시작해요.').or(heading(page, waiting)));
    }
    await open(owner, '/socialing', heading(owner, waiting));
  }

  await open(a, '/socialing-welcome', heading(a, '친구와 함께, 새 친구를 만나세요'));
  await shot(a, '360-light-welcome');
  await makeTeam(a, b, 'A', 'B');
  await makeTeam(c, d, 'C', 'D');
  assert.equal(fixture('socialing-match'), '1');
  const offer = '상대 팀을 먼저 알아보세요';
  for (const [page, peer] of [[a, 'C'], [c, 'A']]) {
    await open(page, '/my-group', heading(page, offer));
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
    await visible(heading(second, '상대 팀의 응답을 기다려요').or(heading(second, '두 팀이 모두 수락했어요')));
    if (first === a) assert.equal(await button(second, '5,000원 모의 예치').count(), 0);
  }
  const active = [a, b, e, f];
  for (const [index, page] of active.entries()) {
    await open(page, '/my-group', heading(page, '두 팀이 모두 수락했어요'));
    await button(page, '모의 예치와 반환 조건에 동의').click();
    await button(page, '5,000원 모의 예치').click();
    if (index < 3) {
      await visible(text(page, '예치 완료 ' + (index + 1) + '/4명 · 내 예치 완료'));
      assert.equal(await button(page, '그룹 대화하기').count(), 0);
    }
  }
  await visible(heading(f, '그룹원 소개'));
  const room = fixture('socialing-room');
  assert.match(room, /^[a-f0-9-]{36}$/);
  await shot(f, '390-dark-group-intro');
  for (const page of active) {
    await open(page, '/group/' + room, heading(page, '그룹원 소개'));
    assert.equal(await page.getByLabel('그룹 메시지').count(), 0);
    for (let card = 1; card <= 3; card++) {
      await visible(text(page, card + ' / 3'));
      const next = button(page, card === 3 ? '소개 확인 마치기' : '다음 멤버 보기');
      for (let attempt = 0; attempt < 2; attempt++) {
        const [response] = await Promise.all([
          page.waitForResponse((reply) => reply.url().endsWith('/rpc/friend_group')
            && reply.request().method() === 'POST' && reply.request().postDataJSON()?.action === 'review', { timeout: 60000 }),
          next.click(),
        ]);
        if (response.ok()) break;
        const error = await response.json().catch(() => ({}));
        const retryable = [503, 504].includes(response.status()) || ['57014', '40P01', '40001'].includes(error.code);
        assert.ok(attempt === 0 && retryable, `Review card ${card} returned HTTP ${response.status()} (${error.code ?? 'unknown'})`);
      }
    }
    await visible(heading(page, '단체 채팅'));
  }
  await a.getByLabel('그룹 메시지').fill('협력 보드게임을 찾아볼까요?');
  await button(a, '보내기').click();
  await visible(text(b, '협력 보드게임을 찾아볼까요?'));
  await button(a, '소개 미션 보기').click();
  await button(a, '취향 세 가지 소개하기 작성').click();
  await a.getByLabel('미션 메시지').fill('협력 보드게임, 주말 산책, 조용한 카페를 좋아해요.');
  await button(a, '채팅에 공유하고 완료').click();
  await visible(text(a, '크레딧 지급 완료'));
  const shares = '/socialing-group/' + room;
  await open(a, shares, heading(a, '일상 공유'));
  await button(a, '활동 질문').click();
  await a.getByLabel('그룹에 남길 이야기').fill('서로 도와주는 협력 게임을 좋아해요.');
  await button(a, '이야기 공유').click();
  await visible(text(a, '그룹에 공유했어요.'));
  await open(b, shares, text(b, '서로 도와주는 협력 게임을 좋아해요.'));
  await visible(text(b, '현재 이 활동과 일정에 적용되는 제휴 혜택이 없어요. 그룹 약속은 계속 정할 수 있어요.'));
  await shot(b, '390-dark-sharing-and-benefits');
  const paint = await a.evaluate(() => {
    const canvas = document.createElement('canvas');
    canvas.width = 48;
    canvas.height = 48;
    const context = canvas.getContext('2d');
    context.fillStyle = '#4964e8';
    context.fillRect(0, 0, 48, 48);
    return canvas.toDataURL('image/png').split(',')[1];
  });
  await button(a, '사진 속 모든 사람이 그룹 공유에 동의했어요').click();
  const [picker] = await Promise.all([
    a.waitForEvent('filechooser'), button(a, '사진 한 장 공유').click(),
  ]);
  const [upload] = await Promise.all([
    a.waitForResponse((response) => response.url().includes('/memory-photos?action=upload') && response.request().method() === 'POST'),
    picker.setFiles({ name: 'synthetic.png', mimeType: 'image/png', buffer: Buffer.from(paint, 'base64') }),
  ]);
  assert.ok(upload.ok(), `Group photo upload returned HTTP ${upload.status()}`);
  await visible(button(a, '그룹 사진 보기'));
  await open(b, shares, button(b, '그룹 사진 보기'));
  const [read] = await Promise.all([
    b.waitForResponse((response) => response.url().includes('/memory-photos?action=read') && response.request().method() === 'POST'),
    button(b, '그룹 사진 보기').click(),
  ]);
  assert.equal(read.status(), 200);
  assert.match(read.headers()['content-type'], /^image\/jpeg/);
  const img = b.getByAltText('그룹에 공유한 사진');
  await visible(img);
  await img.evaluate((image) => image.decode());
  for (const page of active) {
    const ballot = button(page, / · 가능 \d명 · (선택하기|선택됨)/);
    const candidates = button(page, '첫 활동 후보 보기');
    await open(page, '/group/' + room, candidates.or(ballot).first());
    if (await candidates.isVisible()) await candidates.click();
    await ballot.click();
    await visible(button(page, /선택됨/));
  }
  const venueLink = a.getByRole('link', { name: /최종 장소 정하기/ }).first();
  const candidates = button(a, '첫 활동 후보 보기');
  await open(a, '/group/' + room, candidates.or(venueLink).first());
  if (await candidates.isVisible()) await candidates.click();
  await venueLink.click();
  const final = heading(a, '최종 시간과 장소 선택');
  await visible(final);
  await final.locator('..').getByRole('button', { name: /\d{1,2}:\d{2}$/ }).first().click();
  await button(a, '망원한강공원 · 마포구').click();
  await a.getByLabel('1인 활동비 (원)').fill('8000');
  await button(a, '이 시간과 장소로 참가 모집').click();
  await visible(button(a, '이 조건으로 참여할게요'));
  const detail = new URL(a.url());
  const appointment = detail.pathname + detail.search;
  for (const page of active) {
    await open(page, appointment, button(page, '이 조건으로 참여할게요'));
    await button(page, '이 조건으로 참여할게요').click();
    await visible(button(page, '활동 참여 의사 철회'));
  }
  await open(a, appointment, a.getByText(/모의 보증금 예치 완료/));
  assert.equal(await button(a, '내 참가 확정 및 모의 예치').count(), 0);
  await shot(a, '360-light-activity-agreement');
  const coordinates = JSON.parse(fixture('checkin-clock'));
  for (const page of active) {
    await page.context().setGeolocation({ ...coordinates, accuracy: 15 });
    await page.context().grantPermissions(['geolocation']);
    await open(page, appointment, button(page, 'GPS 체크인'));
    await button(page, 'GPS 체크인').click();
    await visible(text(page, '모의 보증금 전액 반환 · 5,000원'));
  }
  fixture('first-followup');
  const followup = button(a, '첫 활동과 다음 행동 보기');
  await open(a, '/', followup);
  await followup.click();
  await visible(heading(a, '함께한 활동을 이어가 볼까요?'));
  await shot(a, '360-light-after-visit');

  await open(a, '/my-group', button(a, example + 'E'));
  await button(a, example + 'E').click();
  await button(a, '그룹원 신고').click();
  await button(a, '불쾌한 언행').click();
  await a.getByLabel('신고 사유').fill('격리 체험에서 확인한 신고입니다.');
  await button(a, '신고 제출').click();
  await visible(text(a, '신고를 접수했어요.'));
  fixture('socialing-report', example + 'A', example + 'E');

  const program = fixture('socialing-program', example + 'A');
  await open(f, '/my-group', button(f, '그룹 설정'));
  await button(f, '그룹 설정').click();
  await button(f, '그룹원의 개인 요청 받기').click();
  await visible(f.getByRole('button', { name: '그룹원의 개인 요청 받기', pressed: true }));
  await open(a, '/my-group', button(a, example + 'F'));
  await button(a, example + 'F').click();
  await a.getByRole('link', { name: '활동 같이하기' }).click();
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
  await visible(text(a, '전체 참가자 100명'));
  await visible(text(a, '추천 참가자'));
  await button(a, '전체 참가자').click();
  await visible(heading(a, '공개 참가자 둘러보기'));
  console.log('PASS V13.2 browser: signup, private chat and rematch, team acceptance, four holds, first appointment, GPS returns, participant board, report and joint enrollment');
}

module.exports = { runSocialing };
