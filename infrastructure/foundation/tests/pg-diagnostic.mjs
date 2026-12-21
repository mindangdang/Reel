// Only emit fixed stages, classification and SQLSTATE; stderr may contain secrets.
const states = /^[A-Z0-9]{5}$/;
const stages = new Set(['client-version','connection','protected-connection','bind-probe','statement','transaction']);
export function pgDiagnostic(stage, stderr='', code) {
  const safeStage = stages.has(stage) ? stage : 'statement';
  const raw = typeof stderr === 'string' ? stderr : '';
  // VERBOSITY=verbose formats SQL errors as ERROR:  42501: ... .
  // Never scan arbitrary SQL text/DETAIL/HINT for an error code.
  const state = raw.match(/^(?:psql: (?:error: )?)?(?:ERROR|FATAL|PANIC):\s+([A-Z0-9]{5}):/m)?.[1];
  let kind = 'postgres_command_failed';
  if (state === '42501' || /permission denied to set parameter/i.test(raw)) kind = 'permission_denied';
  else if (state?.startsWith('08') || /connection refused|could not connect|connection to server.*failed/i.test(raw)) kind = 'connection_failed';
  else if (/invalid command \\bind|unknown command \\bind/i.test(raw)) kind = 'extended_protocol_unsupported';
  else if (state === '57014') kind = 'statement_cancelled';
  else if (state === '40P01') kind = 'deadlock';
  else if (code === 'ENOENT') kind = 'client_missing';
  else if (code === 'ETIMEDOUT') kind = 'client_timeout';
  return `local PostgreSQL stage=${safeStage} class=${kind} SQLSTATE=${states.test(state ?? '') ? state : 'unavailable'}`;
}
