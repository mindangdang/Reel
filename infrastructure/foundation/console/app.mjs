const content = document.querySelector('#content');
const status = document.querySelector('#status');
const retry = document.querySelector('#retry');
const logout = document.querySelector('#logout');
const nav = document.querySelector('nav');
const tabs = {
  dashboard: '대시보드', reports: '신고', accounts: '계정 제한', settlement: '정산',
  reconciliation: '대사', audit: '감사 기록', workers: 'Worker · 보존',
};
const labels = {
  paymentSucceeded: '결제 성공', paymentFailed: '결제 실패·만료', refundOutstanding: '미완료 환불',
  completed: '종료 만남', reportsDecided: '종결 신고', meanReportSeconds: '평균 신고 처리 시간(초)',
  activeRestrictions: '활성 제한', groups: '그룹', retainedGroups: '유지 그룹',
  reunionRequests: '재만남 신청', reunions: '확정 재만남', appeals: '이의제기',
  targetId: '대상 ID', targetAccountId: '대상 계정', reporterId: '신고자', state: '상태',
  accountState: '계정 상태', status: '상태', revision: '버전', createdAt: '생성 시각',
  reasonCode: '사유', reasonDetail: '상세 사유', urgency: '긴급도', assigneeId: '담당자',
  sla: '처리 기한', firstReviewState: '첫 심사', finalState: '최종 판정',
  firstReviewDeadlineAt: '첫 심사 기한', finalDeadlineAt: '최종 기한', statement: '신고 내용',
  contextEvidence: '관련 메시지', contextKind: '증거 유형', assignments: '배정 이력',
  restriction: '현재 제한', restrictionId: '제한 ID', warnings: '경고', history: '종료 이력',
  pendingProposal: '추가 승인 대기', appealPending: '심사 대기', approvalPending: '승인 대기',
  appealId: '이의제기 ID', reviewState: '심사 상태', groundsDetail: '제출 근거',
  reviewDeadlineAt: '심사 기한', level: '제한 기간', expiresAt: '만료 시각',
  participants: '참가자', participantId: '참가자 ID', payments: '결제', refunds: '환불',
  obligationStatus: '결제 의무', adjudications: '판정 이력', faultPending: '귀책 승인 대기',
  canConfirmFault: '추가 승인 가능', canReview: '판정 가능', canRedetermine: '재판정 가능',
  operatorVerdictCount: '운영자 판정 횟수', evidence: '증거', amountKrw: '금액(원)',
  alerts: '경보', workers: 'Worker', instances: '인스턴스', backlog: '대기 작업',
  retention: '보존 작업', preview: '최근 모의 실행', dryRun: '모의 실행', counts: '건수',
  waiting: '대기', overdue: '기한 초과', consecutiveFailures: '연속 실패', severity: '등급',
  generatedAt: '조회 시각', applications: '신청', matched: '예약 성립', paymentStarted: '결제 의무 생성',
  fullyPaid: '4인 결제 완료', paid: '결제 이력 있는 신청', confirmed: '확정 만남', attended: '출석 기록', noShows: '최종 귀책 결석',
  reports: '신고', openReports: '미처리 신고', restrictions: '제한 이력', settlements: '미종결 정산',
  reconciliation: '미종결 대사', interests: '유효 호감', afterRequests: '애프터 신청',
  afterAccepted: '애프터 수락', occurredAt: '행위 시각', operatorId: '운영자', action: '행위',
  result: '결과', role: '역할', valid: '승인 유효', decision: '판정', receivedAt: '접수 시각',
  delivery: '통지 전송', retrying: '재시도 중', failed: '실패', mediaPending: '미디어 삭제 대기',
  mediaFailed: '미디어 삭제 실패', signal: '경보 항목', latest: '최근 실행', ran_at: '실행 시각',
  instanceId: '인스턴스 ID', lastOutcome: '최근 실행 결과', startedAgeSeconds: '실행 후 경과(초)',
  areas: '영역별 상태', oldestWaitingAgeSeconds: '최장 대기(초)', oldestOverdueAgeSeconds: '최장 초과(초)',
  groundsCode: '근거 코드', newLevel: '변경 기간', relatedReportId: '관련 신고 ID',
};
const periods = {hours_24: '24시간', days_7: '7일', days_30: '30일'};
const values = {
  ...periods, lifecycle: '생명주기', reservation: '예약', meetings: '만남', groups: '그룹',
  reportReview: '신고 심사', accountAppeals: '제한 이의제기', refunds: '환불',
  finance_unknown: '금융 대사 필요', refund_failed: '영구 환불 실패',
  retention_failed: '보존 작업 실패', media_failed: '미디어 삭제 실패',
  delivery_failed: '통지 전달 실패', warning: '경고', critical: '위험', overdue: '기한 초과', pending: '대기',
  submitted: '접수', under_review: '검토 중', resolved: '종결', rejected: '기각',
  urgent: '긴급', normal: '일반', indefinite: '무기한', lifted: '해제', active: '적용 중',
  recorded: '기록됨', proposed: '추가 승인 대기', applied: '확정', received: '접수',
  upheld: '유지', shortened: '단축', attended: '출석', absent_fault: '귀책 결석',
  absent_excused: '면책 결석', new_evidence: '새 증거', clear_error: '명백한 오류',
  material_error: '중대한 오류', harassment: '괴롭힘', impersonation: '사칭',
  safety_violation: '안전 위반', spam_abuse: '스팸', meeting_abuse: '만남 악용',
  service_abuse: '서비스 악용', other: '기타', failed: '실패', unknown: '결과 불명',
  closed: '종결', open: '미종결', sent: '전송됨', cancelled: '취소됨', ok: '정상',
  superseded: '무효', invalidated: '무효', partial_failure: '일부 실패',
  attendance_confirmed: '출석 확인', excusing_evidence: '면책 증거', fault_evidence: '귀책 증거',
  held_external_review: '심사 보류', never_run: '실행 이력 없음', succeeded: '성공',
};
let token = '';
let current = '';
let busy = false;

function element(tag, text) {
  const el = document.createElement(tag);
  if (text !== undefined) el.textContent = text;
  return el;
}

function button(text, handler) {
  const el = element('button', text);
  el.type = 'button';
  el.onclick = handler;
  return el;
}

function show(value) {
  if (Array.isArray(value)) {
    const box = element('div');
    if (!value.length) box.textContent = '없음';
    for (const item of value) {
      const row = element('article');
      row.append(show(item));
      box.append(row);
    }
    return box;
  }
  if (value && typeof value === 'object') {
    const list = element('dl');
    for (const [key, item] of Object.entries(value)) {
      const cell = element('dd');
      cell.append(show(item));
      list.append(element('dt', labels[key] ?? key), cell);
    }
    return list;
  }
  const text = value === null ? '없음' : typeof value === 'boolean' ? (value ? '예' : '아니요')
    : Object.hasOwn(values, value) ? values[value] : String(value);
  const el = element('span', text);
  if (['critical', 'warning', 'overdue'].includes(value)) el.className = value;
  return el;
}

function message(text, error = false) {
  status.textContent = text;
  status.classList.toggle('error', error);
}

async function request(route, body, success) {
  if (busy) return;
  busy = true;
  retry.hidden = true;
  message('처리 중…');
  const controls = [...document.querySelectorAll('button:not(:disabled)')];
  controls.forEach(el => { el.disabled = true; });
  try {
    const response = await fetch('/api/' + route, {
      method: 'POST', headers: {'Content-Type': 'application/json', Authorization: 'Bearer ' + token},
      body: JSON.stringify(body), signal: AbortSignal.timeout(25000),
    });
    const data = await response.json();
    if (!response.ok) {
      if (response.status === 403) return message('권한 또는 인증 상태를 확인해 주세요.', true);
      if (response.status === 409) return message('상태가 변경됐거나 요청이 중복됐습니다. 목록을 다시 열어 확인하세요.', true);
      if (response.status === 422) return message('입력값과 처리 조건을 확인하세요.', true);
      throw new Error();
    }
    message('');
    success(data);
  } catch {
    message('응답을 확인하지 못했습니다. 같은 요청으로 다시 시도하세요.', true);
    retry.hidden = false;
    retry.onclick = () => request(route, body, success);
  } finally {
    busy = false;
    controls.forEach(el => { el.disabled = false; });
  }
}

function form(title, fields, submit) {
  const box = element('form');
  box.append(element('h2', title));
  for (const [name, type, caption = labels[name] ?? name, optional = false, initial = ''] of fields) {
    const label = element('label', caption);
    const field = element(typeof type === 'object' ? 'select' : type === 'textarea' ? type : 'input');
    if (field.tagName === 'SELECT') {
      if (optional) field.add(new Option('선택 안 함', ''));
      for (const option of type) field.add(new Option(values[option] ?? option, option));
    } else if (field.tagName === 'INPUT') field.type = type;
    field.name = name;
    field.required = !optional;
    if (type !== 'checkbox' && initial) field.value = initial;
    if (name === 'code') {
      field.inputMode = 'numeric';
      field.pattern = '[0-9]{6}';
      field.autocomplete = 'one-time-code';
    }
    if (name === 'reasonCode' || name === 'groundsCode') {
      field.pattern = '[a-z][a-z0-9_]{0,63}';
    }
    if (type === 'textarea') field.maxLength = 2000;
    label.append(field);
    box.append(label);
  }
  box.append(element('button', title));
  box.onsubmit = event => {
    event.preventDefault();
    const data = Object.fromEntries([...new FormData(box)].map(([key, value]) => [key, value || null]));
    submit(data);
  };
  return box;
}

function login() {
  token = '';
  nav.hidden = logout.hidden = true;
  content.replaceChildren(form('운영자 로그인', [
    ['email', 'email', '이메일'], ['password', 'password', '비밀번호'],
  ], data => request('login', data, session => {
    token = session.token;
    content.replaceChildren(form('2단계 인증', [['code', 'text', '인증 앱의 6자리 코드']],
      ({code}) => request('mfa', {code, factor: session.factor}, verified => {
        token = verified.token;
        nav.hidden = logout.hidden = false;
        queueMicrotask(() => open('dashboard'));
      })));
  })));
}

logout.onclick = () => {
  const old = token;
  login();
  message('');
  fetch('/api/logout', {method: 'POST', headers: {'Content-Type': 'application/json',
    Authorization: 'Bearer ' + old}, body: '{}'}).catch(() => message('서버 로그아웃을 확인하지 못했습니다.', true));
};

function mutate(route, body) {
  if (!confirm('입력한 내용으로 처리 요청을 제출할까요?')) return;
  request(route, {...body, idempotencyKey: crypto.randomUUID()}, result => {
    content.replaceChildren(element('h1', values[result.result]), show(result),
      button('목록으로', () => open(current)));
  });
}

function reportActions(report) {
  const base = {action: 'report.review', targetId: report.targetId, expectedRevision: report.revision};
  const add = (operation, title, fields, reasonCode) => {
    if (report.actions.includes(operation)) content.append(form(title, fields,
      data => mutate('safety', {...base, operation, reasonCode, ...data})));
  };
  add('assign', '담당자 배정', [['assigneeId', 'text']], 'report_assignment');
  add('triage', '긴급도 변경', [['urgency', ['normal', 'urgent']]], 'report_triaged');
  add('decide', '판정 및 종결', [['decision', ['resolved', 'rejected']], ['reasonCode', 'text', '판정 사유 코드']]);
}

function accountActions(account) {
  const {targetId, restriction, pendingProposal: proposal} = account;
  const reason = [['reasonCode', 'text', '사유 코드'], ['reasonDetail', 'textarea', '상세 사유', true]];
  const levels = Object.keys(periods);
  if (proposal?.valid && proposal.canConfirm) {
    const {kind, reasonCode, reasonDetail, relatedReportId, newLevel, restrictionId,
      expectedRestrictionRevision: expectedRevision} = proposal;
    const body = kind === 'restrict_indefinite'
      ? {action: 'account.restrict', operation: 'restrict', relatedReportId, level: 'indefinite'}
      : {action: 'account.lift', operation: kind, restrictionId, expectedRevision,
        ...(kind === 'shorten' ? {newLevel} : {})};
    content.append(button('동일 조건으로 추가 승인', () => mutate('account',
      {...body, targetId, reasonCode, reasonDetail})));
  }
  if (!proposal?.valid) content.append(form('제재 요청', [
    ['level', ['warning', ...levels, 'indefinite']],
    ['reasonCode', ['harassment', 'impersonation', 'safety_violation', 'spam_abuse', 'meeting_abuse', 'service_abuse', 'other']],
    ['reasonDetail', 'textarea', '상세 사유 (기타는 필수)', true], ['relatedReportId', 'text', '관련 신고 ID', true],
  ], data => mutate('account', {action: 'account.restrict', operation: 'restrict', targetId, ...data})));
  if (restriction && !proposal?.valid) {
    const base = {action: 'account.lift', targetId, restrictionId: restriction.restrictionId,
      expectedRevision: restriction.revision};
    content.append(form('해제 요청', reason, data => mutate('account', {...base, operation: 'lift', ...data})),
      form('단축 요청', [['newLevel', levels], ...reason],
        data => mutate('account', {...base, operation: 'shorten', ...data})));
  }
  for (const item of [restriction, ...account.history, ...account.warnings].filter(Boolean)) {
    if (account.appeals.some(a => a.restrictionId === item.restrictionId && a.state === 'received')) continue;
    content.append(form('이의제기 접수 · ' + item.restrictionId, [
      ['receivedAt', 'datetime-local'], ['identityVerified', 'checkbox', '본인확인 완료'],
      ['groundsCode', 'text'], ['groundsDetail', 'textarea'],
      ['exceptionReasonCode', ['material_error', 'new_evidence'], '기한 예외', true],
    ], data => mutate('account', {action: 'account.appeal', operation: 'appeal_register', targetId,
      restrictionId: item.restrictionId, ...data, identityVerified: true, receivedAt: new Date(data.receivedAt).toISOString()})));
  }
  for (const appeal of account.appeals.filter(a => a.state === 'received')) {
    content.append(form('독립 심사 · ' + appeal.appealId, [
      ['decision', ['upheld', 'shortened', 'lifted']], ['newLevel', levels, '단축 시 기간', true], ...reason,
    ], data => mutate('account', {action: 'account.appeal', operation: 'appeal_decide', targetId,
      appealId: appeal.appealId, expectedRevision: appeal.revision, ...data})));
  }
}

function financeActions(item) {
  const base = {targetId: item.targetId, expectedRevision: item.revision};
  for (const operation of ['resolve', 'acknowledge_overdue']) {
    if (!item.actions?.includes(operation)) continue;
    const action = operation === 'resolve' ? 'reconciliation.resolve' : 'settlement.review';
    const reasonCode = operation === 'resolve' && item.cause !== 'settlement_review_overdue'
      ? 'pg_match' : 'overdue_acknowledged';
    content.append(button(reasonCode === 'pg_match' ? '대사 일치 확인' : '기한 초과 확인',
      () => mutate('finance', {...base, action, operation, participantId: null, reasonCode})));
  }
  for (const person of item.participants ?? []) {
    const participant = {...base, action: 'settlement.review', participantId: person.participantId};
    if (person.canReview) {
      content.append(form('최초 판정 · ' + person.participantId, [
        ['reasonCode', ['attendance_confirmed', 'excusing_evidence', 'fault_evidence']],
      ], data => mutate('finance', {...participant, operation: 'review', ...data})));
    }
    if (person.canRedetermine) {
      content.append(form('재판정 · ' + person.participantId, [
        ['verdict', ['attended', 'absent_excused', 'absent_fault']],
        ['grounds', ['new_evidence', 'clear_error']],
      ], data => mutate('finance', {...participant, operation: 'redetermine',
        ...data, reasonCode: 'redetermination_' + data.grounds})));
    }
    if (person.canConfirmFault) {
      const redetermine = person.proposalKind === 'redetermination';
      const terms = redetermine
        ? {operation: 'redetermine', reasonCode: 'redetermination_' + person.proposalGrounds,
          grounds: person.proposalGrounds, verdict: person.proposalVerdict}
        : {operation: 'review', reasonCode: 'fault_evidence'};
      content.append(button('귀책 추가 승인 · ' + person.participantId,
        () => mutate('finance', {...participant, ...terms})));
    }
  }
}

function detail(item) {
  const {targetId, revision: expectedRevision} = item;
  const body = {targetId, idempotencyKey: crypto.randomUUID()};
  const account = current === 'accounts';
  const report = current === 'reports';
  const route = account ? 'account' : report ? 'safety' : 'finance';
  const params = account ? {action: 'account.lift', operation: 'status', reasonCode: 'account_viewed'}
    : {operation: 'detail', expectedRevision, ...(report
      ? {action: 'report.view', reasonCode: 'report_viewed'}
      : {action: current + '.view', reasonCode: 'case_viewed', participantId: null})};
  request(route, {...body, ...params}, data => {
    const panel = element('article');
    panel.append(show(data));
    content.replaceChildren(button('목록으로', () => open(current)), element('h1', tabs[current]), panel);
    if (report) reportActions(data);
    else if (account) accountActions(data);
    else financeActions(data);
  });
}

function list(route, params, afterId = null) {
  request(route, {...params, afterId}, data => {
    if (!data.items.length) content.append(element('p', '조회된 항목이 없습니다.'));
    for (const item of data.items) {
      const panel = element('article');
      panel.append(show(item));
      if (current !== 'audit') panel.append(button('상세 보기', () => detail(item)));
      content.append(panel);
    }
    const last = data.items.at(-1);
    const next = data.nextAfterId ?? (route === 'read' && data.items.length === 30 && (last.id ?? last.targetId));
    if (next) content.append(button('다음 페이지', () => {
      content.replaceChildren(element('h1', tabs[current]));
      list(route, params, next);
    }));
  });
}

function open(tab) {
  current = tab;
  for (const el of nav.children) el.setAttribute('aria-current', el.dataset.tab === tab ? 'page' : 'false');
  content.replaceChildren(element('h1', tabs[tab]));
  if (tab === 'dashboard' || tab === 'workers') {
    const panel = element('article');
    content.append(panel);
    request('workers', {}, data => {
      const {alerts, workers, backlog, ...rest} = data;
      panel.append(show(tab === 'dashboard' ? {alerts, workers, backlog} : {alerts, workers, backlog, ...rest}));
    }).then(() => {
      if (current !== 'dashboard' || !retry.hidden) return;
      request('read', {action: 'queue.list', operation: 'metrics', afterId: null}, data => {
        const metrics = element('article');
        metrics.append(show(data));
        content.append(element('h2', '운영 지표'), metrics);
      });
    });
  } else if (tab === 'reports') {
    list('safety', {action: 'report.view', operation: 'list', state: null});
  } else if (tab === 'accounts') {
    content.append(form('계정 조회', [['targetId', 'text', '계정 ID']], detail));
    list('read', {action: 'account.lift', operation: 'accounts'});
  } else if (tab === 'audit') {
    list('read', {action: 'audit.list', operation: 'audit'});
  } else {
    content.append(button('전체 이력 보기', () => {
      content.replaceChildren(element('h1', tabs[tab] + ' 전체 이력'), button('처리 대기 보기', () => open(tab)));
      list('read', {action: tab + '.view', operation: tab + '_history'});
    }));
    list('finance', {action: tab + '.view', operation: 'list'});
  }
}
for (const [tab, title] of Object.entries(tabs)) {
  const el = button(title, () => open(tab));
  el.dataset.tab = tab;
  nav.append(el);
}
login();
