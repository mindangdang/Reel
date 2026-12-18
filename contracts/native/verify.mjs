import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import Ajv from 'ajv';

const schema = JSON.parse(readFileSync(new URL('./v1.schema.json', import.meta.url), 'utf8'));
const validator = new Ajv({ allErrors: true, schemaId: 'auto' });
validator.addSchema(schema, 'reel-native');

export function verifyContract(name, value) {
  const check = validator.getSchema('reel-native#/definitions/' + name);
  assert.ok(check, 'Unknown native contract ' + name);
  assert.ok(check(value), name + ': ' + validator.errorsText(check.errors));
}
