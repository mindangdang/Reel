const assert = require('node:assert/strict');

async function runV15Socialing({ browser, button, heading, text, visible, open, shot, signup, fixture, example }) {
  const welcome = '친구와 함께 가입하기';
  const start = '친구와 시작하는 팀 소셜링';
  const waiting = '조건이 맞는 친구를 찾고 있어요';
  const review = '친구와 함께 상대 팀을 골라 보세요';
  const suffixes = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H'];
  const nickname = (suffix) => example + 'V15 ' + suffix;
  fixture('v15-enable');
  const pages = Object.fromEntries(await Promise.all(suffixes.map(async (suffix, index) => [suffix,
    await browser.newPage({ viewport: { width: index % 2 === 0 ? 360 : 390, height: 844 },
      isMobile: true, hasTouch: true, colorScheme: index % 2 === 0 ? 'light' : 'dark' }),
  ])));
  const { A, B, G, H } = pages;

  async function connectAndEnter(owner, peer) {
    const first = pages[owner];
    const second = pages[peer];
    await signup(first, 'V15 ' + owner, undefined, welcome);
    if (owner === 'A') {
      await visible(first.getByRole('link', { name: '개인정보 및 안전' }));
      await visible(first.getByRole('link', { name: '고객지원' }));
      await visible(first.getByRole('link', { name: '탈퇴 및 개인정보 삭제' }));
      await shot(first, '360-light-v15-friend-onboarding');
    }
    await button(first, '친구 초대 링크 만들기').click();
    const reveal = first.getByText(/http:\/\/(?:localhost|127\.0\.0\.1):\d+\/friend-team-invite\/[0-9a-f]{64}/);
    await visible(reveal);
    const route = new URL(await reveal.textContent()).pathname;
    await signup(second, 'V15 ' + peer, route);
    await button(second, '친구 초대 수락').click();
    await visible(heading(second, start));
    await open(first, '/socialing', heading(first, start));
    await first.getByLabel('팀 소개 (선택)').fill(nickname(owner) + '와 함께하는 보드게임');
    await button(first, '우리 팀 조건 시작').click();
    const ready = '파트너와 조건을 확인해 주세요';
    await visible(heading(first, ready));
    await open(second, '/socialing', heading(second, ready));
    for (const page of [first, second]) {
      await button(page, '보드게임').click();
      await button(page, '새로운 활동도 해 보고 싶어요').click();
      const nextWeek = button(page, '다음 주 일정 보기');
      if (await nextWeek.isVisible()) await nextWeek.click();
      const dates = page.getByRole('button', { name: /\d+\. \d+\./ });
      await dates.nth(2).click();
      await button(page, '18:00–21:00').click();
      await button(page, '친목 위주, 좋은 인연도 환영').click();
      await button(page, '제안이 열리면 기본 정보와 인증 사진 공개에 동의해요').click();
      await button(page, '내 일정과 조건에 동의').click();
      await visible(text(page, '파트너가 조건을 확인하면 매칭을 시작해요.').or(heading(page, waiting)));
    }
    await visible(heading(second, waiting));
  }

  for (const pairs of [[['A', 'B'], ['C', 'D']], [['E', 'F'], ['G', 'H']]]) {
    await Promise.all(pairs.map(([owner, peer]) => connectAndEnter(owner, peer)));
  }
  console.log('PASS V15 browser: eight verified signups, four friend invitations, four team applications');
  assert.equal(fixture('v15-round'), '6');
  const competition = '이번 라운드에서 다른 팀도 이 팀을 검토할 수 있어요.';
  const choice = (page, suffix) => button(page, new RegExp('^후보 \\d+ .*' + nickname(suffix) + '\\b.* 선택$'));
  const choices = { A: ['C', 'E'], B: ['C', 'E'], C: ['A'], D: ['A'], E: ['A'], F: ['A'], G: [], H: [] };

  for (const suffix of suffixes) {
    const page = pages[suffix];
    await open(page, '/socialing', heading(page, review));
    assert.equal(await page.getByRole('button', { name: /^후보 \d+ .* 선택$/ }).count(), 3);
    await visible(text(page, competition));
    if (suffix === 'A' || suffix === 'B') {
      await heading(page, review).scrollIntoViewIfNeeded();
      await shot(page, suffix === 'A' ? '360-light-v15-round-candidates' : '390-dark-v15-round-candidates');
    }
    for (const other of choices[suffix]) await choice(page, other).click();
    await button(page, choices[suffix].length ? '내 선택 제출' : '선택 없이 제출').click();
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
  const match = B.getByRole('link', { name: '날짜와 그룹 대화 보기', exact: true });
  await open(B, '/socialing', match);
  await match.click();
  await visible(text(B, /\d+\. \d+\. \(.*\) 18:00–21:00/));
  await shot(B, '390-dark-v15-assigned-date');
  await B.getByRole('link', { name: '그룹 대화 열기', exact: true }).click();
  await visible(heading(B, '단체 채팅'));
  await visible(B.getByLabel('그룹 메시지'));
  assert.equal(new URL(B.url()).pathname, '/group/' + outcome.rooms[0]);
  await shot(B, '390-dark-v15-assigned-chat');
  console.log('PASS V15 browser: all eight submitted choices, one shared candidate assigned, two teams returned to free matching, and the four-person room opened');
}

module.exports = { runV15Socialing };
