// Driver bonuses (client point 104, APP-SPEC-DRIVER-BONUSES): the admin panel's job
// writes; a driver reads only their own progress and results, and can never set a level.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, rawBatchOf, create, update, ALICE, BOB } from '../lib/fixtures.js';
import { allowed, denied } from '../lib/expect.js';

const result = (driverId) => ({ driverId, ruleId: 'r1', ruleName: 'Weekly', periodKey: '2026-W44', status: 'paid', bonus: 2000 });

describe('driver bonuses', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${ALICE}`]: { id: ALICE, role: 'driver', firstName: 'Alice', wallet_amount: 0, driverLevel: 'silver' },
      [`driver_bonus_progress/${ALICE}`]: { regionId: 'r', rules: [] },
      [`driver_bonus_progress/${BOB}`]: { regionId: 'r', rules: [] },
      [`driver_bonus_results/${ALICE}_r1_2026-W44`]: result(ALICE),
      [`driver_bonus_results/${BOB}_r1_2026-W44`]: result(BOB),
    });
  });

  it('a driver reads their own progress, not another driver\'s', async () => {
    allowed(await as(ALICE).get(`driver_bonus_progress/${ALICE}`));
    denied(await as(ALICE).get(`driver_bonus_progress/${BOB}`));
  });

  it('a driver reads their own results, and the screen\'s query is allowed', async () => {
    allowed(await as(ALICE).get(`driver_bonus_results/${ALICE}_r1_2026-W44`));
    denied(await as(ALICE).get(`driver_bonus_results/${BOB}_r1_2026-W44`));
    allowed(await as(ALICE).query('driver_bonus_results', { where: [['driverId', '==', ALICE]] }));
    denied(await as(ALICE).query('driver_bonus_results', { where: [['driverId', '==', BOB]] }));
    denied(await as(ALICE).query('driver_bonus_results', {}), 'every driver\'s results');
  });

  it('a driver writes neither, so nobody can raise their own progress or pay a bonus', async () => {
    denied(await as(ALICE).commit(rawBatchOf([update(`driver_bonus_progress/${ALICE}`, { regionId: 'x' })])));
    denied(await as(ALICE).commit(rawBatchOf([update(`driver_bonus_results/${ALICE}_r1_2026-W44`, { bonus: 900000 })])));
    denied(await as(ALICE).commit(rawBatchOf([create(`driver_bonus_results/${ALICE}_r2_2026-W44`, result(ALICE))])));
  });

  it('a driver cannot set their own level, and still edits their own profile', async () => {
    denied(await as(ALICE).commit(rawBatchOf([update(`users/${ALICE}`, { driverLevel: 'gold' })])));
    denied(await as(ALICE).commit(rawBatchOf([update(`users/${ALICE}`, { driverLevelMonth: '2026-10' })])));
    allowed(await as(ALICE).commit(rawBatchOf([update(`users/${ALICE}`, { firstName: 'Alicia' })])));
  });
});
