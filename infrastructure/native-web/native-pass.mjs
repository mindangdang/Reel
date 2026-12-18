const attemptPattern = /^pass-([a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12})$/i;
const identifier = /^[a-z0-9_-]{1,120}$/i;

export function passBridgeInput(search) {
  const query = new URLSearchParams(search);
  const field = (name) => {
    const values = query.getAll(name);
    return values.length === 1 ? values[0] : '';
  };
  const identityVerificationId = field('identityVerificationId');
  const attempt = attemptPattern.exec(identityVerificationId)?.[1];
  if (!attempt) return null;
  const storeId = field('storeId');
  const channelKey = field('channelKey');
  const callback = 'reel://pass-callback?attempt=' + attempt.toLowerCase();
  if (storeId === '' && channelKey === '') return { callback };
  if (!identifier.test(storeId) || !identifier.test(channelKey)) return null;
  return { callback, storeId, channelKey, identityVerificationId };
}

if (typeof document !== 'undefined') {
  const button = document.querySelector('#start');
  const state = document.querySelector('#state');
  const back = document.querySelector('#return');
  const input = passBridgeInput(location.search);
  if (!input) state.textContent = '유효한 본인 확인 요청을 열어 주세요.';
  else {
    back.href = input.callback;
    back.hidden = false;
    if (input.storeId && window.PortOne?.requestIdentityVerification) {
      button.disabled = false;
      button.addEventListener('click', async () => {
        button.disabled = true;
        try {
          const redirectUrl = new URL(location.pathname, location.origin);
          redirectUrl.searchParams.set('identityVerificationId', input.identityVerificationId);
          const result = await window.PortOne.requestIdentityVerification({
            storeId: input.storeId,
            channelKey: input.channelKey,
            identityVerificationId: input.identityVerificationId,
            redirectUrl: redirectUrl.href,
          });
          state.textContent = result?.code ? '본인 확인을 마치지 못했어요. 다시 시도해 주세요.' : 'Reel 앱에서 인증 결과를 확인해 주세요.';
          if (!result?.code) location.assign(input.callback);
        } catch {
          state.textContent = '본인 확인을 시작하지 못했어요. 다시 시도해 주세요.';
        } finally { button.disabled = false; }
      });
    }
  }
}
