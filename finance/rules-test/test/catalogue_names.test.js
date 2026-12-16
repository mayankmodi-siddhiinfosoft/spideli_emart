// F62 (14 Dec 2026): sections, service groups and services carry `names:
// {en, fr}` next to `name`. The apps read all three, before and after
// signing in; only the admin writes them.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, rawBatchOf, create, update, Client, ALICE } from '../lib/fixtures.js';
import { allowed, denied } from '../lib/expect.js';

const ROOT = 'root_admin';
const guest = new Client(null);
const del = (path) => ({ path, op: 'delete' });
const write = (who, ...ops) => who.commit(rawBatchOf(ops));

const cab = { flag: 'cab-service', name: 'Cab Service', names: { en: 'Cab Service', fr: 'Service de taxi' } };

describe('section, group and service names (F62)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      'services/cab': cab,
      'sections/ph': { id: 'ph', name: 'Pharmacy', names: { en: 'Pharmacy', fr: 'Pharmacie' }, serviceTypeFlag: 'ecommerce-service', isActive: true },
      'service_groups/transport': { id: 'transport', name: 'Transport & Delivery', names: { en: 'Transport & Delivery', fr: 'Transport et livraison' }, order: 1, publish: true },
    });
  });

  it('anyone reads the services, sections and groups, signed in or not', async () => {
    for (const who of [guest, as(ALICE)]) {
      allowed(await who.get('services/cab'), 'a service');
      allowed(await who.query('services'), 'the services list');
      allowed(await who.get('sections/ph'), 'a section');
      allowed(await who.get('service_groups/transport'), 'a group');
    }
  });

  it('only the admin writes a service name', async () => {
    denied(await write(as(ALICE), update('services/cab', { names: { en: 'Cab Service', fr: 'Taxi' } })), 'a customer renames');
    denied(await write(as(ALICE), create('services/new', { ...cab, flag: 'x' })), 'a customer adds');
    denied(await write(as(ALICE), del('services/cab')), 'a customer deletes');
    denied(await write(guest, update('services/cab', { name: 'X' })), 'a guest renames');
    allowed(await write(as(ROOT), update('services/cab', { names: { en: 'Cab Service', fr: 'Taxi' } })), 'the admin');
  });

  it('the apps never write names on sections or groups either', async () => {
    denied(await write(as(ALICE), update('sections/ph', { names: { en: 'Pharmacy', fr: 'X' } })), 'a section');
    denied(await write(as(ALICE), update('service_groups/transport', { names: { en: 'X', fr: 'X' } })), 'a group');
  });
});
