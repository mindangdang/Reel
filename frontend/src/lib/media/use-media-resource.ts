import { useEffect, useRef, useState } from 'react';
import { mediaCoordinator, type MediaKey, type MediaValue } from './coordinator';

/**
 * Consume a coordinated media resource. The loader runs at most once per
 * resource identity across all mounted consumers; unmounting releases the
 * consumer pin (cancelling an in-flight load nobody waits for). An
 * authorization failure evicts the resource so stale private content is
 * never shown from cache after permission is withdrawn.
 */
export function useMediaResource(
  key: MediaKey | null,
  load: (signal: AbortSignal) => Promise<MediaValue>,
  enabled: boolean,
) {
  const [state, setState] = useState<{ id: string; uri?: string; error?: unknown }>({ id: '' });
  const loadRef = useRef(load);
  loadRef.current = load;
  const keyRef = useRef(key);
  keyRef.current = key;
  const id = key && enabled ? [key.account, key.category, key.resource, key.revision ?? ''].join('|') : '';

  useEffect(() => {
    const currentKey = keyRef.current;
    if (!currentKey || !id) return;
    let alive = true;
    const handle = mediaCoordinator.acquire(currentKey, (signal) => loadRef.current(signal));
    handle.promise.then((value) => {
      if (alive) setState({ id, uri: value.uri });
    }).catch((error: unknown) => {
      if (alive) setState({ id, error });
    });
    return () => {
      alive = false;
      handle.release();
    };
  }, [id]);

  const current = state.id === id && id ? state : undefined;
  return { uri: current?.uri, error: current?.error, loading: Boolean(id) && !current };
}
