// Local synthetic provider receipts survive worker process restarts.
// Never persist request bodies, raw keys, participant IDs or credentials.
import {mkdirSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {DatabaseSync} from 'node:sqlite';
import {FakePaymentProvider} from './payment-provider.ts';

export function localFakeProvider(directory = join(tmpdir(), 'reel-foundation-fake-' + process.getuid())) {
  mkdirSync(directory, {recursive: true, mode: 0o700});
  const db = new DatabaseSync(join(directory, 'refunds.sqlite'));
  db.exec(`pragma busy_timeout=5000;
    create table if not exists refunds (
      ref text primary key, terms text not null, kind text not null
        check (kind in ('succeed','fail','unknown')), failure text
    )`);
  const lookup = db.prepare('select terms,kind,failure from refunds where ref=?');
  const insert = db.prepare('insert into refunds values (?,?,?,?) on conflict(ref) do nothing');
  function read(key, terms) {
    const row = lookup.get(key);
    if (!row) return undefined;
    if (row.terms !== terms) throw new Error('IDEMPOTENCY_CONFLICT');
    return row.kind === 'fail' ? {kind: row.kind, failureCode: row.failure} : {kind: row.kind};
  }
  return new FakePaymentProvider(undefined, {
    read,
    record(key, terms, outcome) {
      const code = outcome.kind === 'fail' ? outcome.failureCode ?? 'provider_refund_failed' : null;
      insert.run(key, terms, outcome.kind, code);
      return read(key, terms);
    },
  });
}
