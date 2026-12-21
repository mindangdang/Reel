import {test} from 'node:test';
import assert from 'node:assert/strict';
import {valid} from '../supabase/functions/profile-photo/png.ts';
import {invalidPNGs,validPNGs} from './png-fixture.mjs';
for(const [name,png] of Object.entries(invalidPNGs()))test('reject '+name,async()=>assert.equal(await valid(png),false));
for(const [name,png] of Object.entries(validPNGs()))test('accept '+name,async()=>assert.equal(await valid(png),true));
