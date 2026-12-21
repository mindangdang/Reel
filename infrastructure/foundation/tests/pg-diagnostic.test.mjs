import {test} from 'node:test';
import assert from 'node:assert/strict';
import {pgDiagnostic} from './pg-diagnostic.mjs';
test('only controlled postgres diagnostic metadata is emitted',()=>{
  const synthetic='TOKEN_0123456789 +821012345678 password=fixture';
  const d=pgDiagnostic('protected-connection','ERROR:  42501: '+synthetic+'\nDETAIL: '+synthetic);
  assert.equal(d,'local PostgreSQL stage=protected-connection class=permission_denied SQLSTATE=42501');
  assert.ok(!d.includes(synthetic));
  assert.equal(pgDiagnostic(synthetic,'FATAL: permission denied to set parameter "log_parameter_max_length" '+synthetic),
    'local PostgreSQL stage=statement class=permission_denied SQLSTATE=unavailable');
  assert.equal(pgDiagnostic('bind-probe','invalid command \\bind '+synthetic),
    'local PostgreSQL stage=bind-probe class=extended_protocol_unsupported SQLSTATE=unavailable');
  assert.equal(pgDiagnostic('connection','psql: error: connection to server failed: '+synthetic),
    'local PostgreSQL stage=connection class=connection_failed SQLSTATE=unavailable');
  assert.equal(pgDiagnostic('statement','DETAIL: ERROR:  42501: '+synthetic),
    'local PostgreSQL stage=statement class=postgres_command_failed SQLSTATE=unavailable');
});
