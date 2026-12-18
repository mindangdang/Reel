import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { verifyContract } from './verify.mjs';

const fixture = (name) => JSON.parse(readFileSync(new URL(`./fixtures/${name}.json`, import.meta.url), 'utf8'));

test('Swift fixtures stay in sync with their wire schemas', () => {
  verifyContract('onboarding', fixture('onboarding'));
  verifyContract('catalog', fixture('catalog'));
  verifyContract('teamState', fixture('invitation'));
  for (const family of ['messages', 'product']) {
    for (const [name, example] of Object.entries(fixture(family))) verifyContract(name, example);
  }
});
