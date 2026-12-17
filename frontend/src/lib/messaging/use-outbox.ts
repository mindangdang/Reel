import { randomUUID } from 'expo-crypto';
import { useFocusEffect } from 'expo-router';
import { useCallback, useEffect, useRef, useState } from 'react';
import { AppState } from 'react-native';
import { isCurrentAccount } from '@/lib/api';
import { OutboxStore, type SendFn } from './outbox';
import { isDue, type MessageAck, type PendingMessage } from './pending';
import { outboxStorage } from './storage';

const outbox = new OutboxStore(outboxStorage, isCurrentAccount);

type SubmitOptions = { replyId?: string; promptId?: string };

/**
 * Optimistic pending messages for one conversation. Submission persists
 * the durable op first, shows it immediately, then attempts delivery;
 * due ops also flush on focus, foreground return, and backoff timers.
 */
export function usePendingMessages(
  uid: string | null,
  kind: PendingMessage['kind'],
  conversationId: string,
  send: SendFn,
  onAck?: (ack: MessageAck, op: PendingMessage) => void,
) {
  const sendRef = useRef(send);
  const ackRef = useRef(onAck);
  useEffect(() => { sendRef.current = send; ackRef.current = onAck; });
  const [, setVersion] = useState(0);
  useEffect(() => outbox.subscribe(() => setVersion((value) => value + 1)), []);

  const flush = useCallback(async () => {
    if (!uid || !isCurrentAccount(uid)) return;
    await outbox.load(uid);
    for (const op of outbox.list(uid, kind, conversationId)) {
      if (!isDue(op, Date.now())) continue;
      const ack = await outbox.attempt(op, sendRef.current);
      if (ack) ackRef.current?.(ack, op);
    }
  }, [uid, kind, conversationId]);

  useEffect(() => { void flush(); }, [flush]);
  useFocusEffect(useCallback(() => { void flush(); }, [flush]));
  useEffect(() => {
    const subscription = AppState.addEventListener('change', (state) => {
      if (state === 'active') void flush();
    });
    return () => subscription.remove();
  }, [flush]);

  const pending = uid ? outbox.list(uid, kind, conversationId) : [];
  const nextDue = pending
    .filter((op) => op.state === 'FAILED' && op.nextRetryAt)
    .reduce<number | undefined>((min, op) => Math.min(min ?? Infinity, op.nextRetryAt ?? Infinity), undefined);
  useEffect(() => {
    if (!nextDue) return;
    const timer = setTimeout(() => void flush(), Math.max(0, nextDue - Date.now()));
    return () => clearTimeout(timer);
  }, [nextDue, flush]);

  const submit = useCallback(async (text: string, options: SubmitOptions = {}) => {
    if (!uid) throw new Error('로그인이 필요해요.');
    const op: PendingMessage = {
      owner: uid, kind, conversationId, clientId: randomUUID(), text,
      replyId: options.replyId, promptId: options.promptId,
      createdAt: Date.now(), state: 'QUEUED', attempts: 0,
    };
    await outbox.enqueue(op);
    const ack = await outbox.attempt(op, sendRef.current);
    if (ack) ackRef.current?.(ack, op);
    return op;
  }, [uid, kind, conversationId]);

  const retry = useCallback(async (op: PendingMessage) => {
    const ack = await outbox.retryNow(op, sendRef.current);
    if (ack) ackRef.current?.(ack, op);
  }, []);
  const discard = useCallback(async (op: PendingMessage) => {
    await outbox.discard(op.owner, op.clientId);
  }, []);

  return { pending, submit, retry, discard, flush };
}
