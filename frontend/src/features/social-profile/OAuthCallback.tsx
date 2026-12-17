import { router, useLocalSearchParams } from 'expo-router';
import { useEffect, useRef } from 'react';
import { Busy, Heading, Screen } from '@/components/ui';
import { finishOAuth } from './oauth';

export function OAuthCallback() {
  const started = useRef(false);
  // Native browser OAuth returns via dongnefriend://auth-callback?code=…;
  // on web finishOAuth reads the query itself.
  const { code } = useLocalSearchParams<{ code?: string }>();
  useEffect(() => {
    if (started.current) return;
    started.current = true;
    void finishOAuth(typeof code === 'string' ? code : undefined).then(({ params, failed }) => {
      const retry = failed ? { oauthError: '1' } : {};
      router.replace({ pathname: '/onboarding', params: { ...params, ...retry } });
    }, () => router.replace('/onboarding?oauthError=1'));
  }, [code]);
  return <Screen header={false} pageWidth={565}>
    <Heading title="로그인 확인" />
    <Busy />
  </Screen>;
}
