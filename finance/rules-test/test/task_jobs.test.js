// On Demand jobs over several days (client point 88): who may touch a booking's
// tasks and comments. Alice is the customer, Bob the provider, Carol the booking's
// worker, Dave another of Bob's workers, Eve a worker of someone else, Mallory
// nobody on the job.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, rawBatchOf, create, update, ALICE, BOB, CAROL, DAVE, EVE, MALLORY, SERVER_TIME } from '../lib/fixtures.js';
import { allowed, denied } from '../lib/expect.js';

const TASK = 'provider_orders/b1/tasks/t1';
const COMMENTS = `${TASK}/comments`;
const DONE = 'provider_orders/b1/tasks/done';
const PAID = 'provider_orders/b1/tasks/paid';
const NAMED = 'provider_orders/b1/tasks/named';
const CLOSED = 'provider_orders/closed/tasks';

const task = (extra = {}) => ({ id: 't1', title: 'Walls', price: 100, status: 'pending', paid: false, files: [], order: 0, createdBy: BOB, ...extra });
const comment = (userId, role, text = 'Looks good') => ({ id: 'c9', userId, role, text, createdAt: SERVER_TIME });

const write = (uid, ...ops) => as(uid).commit(rawBatchOf(ops));
const del = (path) => ({ path, op: 'delete' });

const booking = (status) => ({ authorID: ALICE, workerId: CAROL, provider: { author: BOB }, status, hasTasks: true });

describe('task jobs', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      'providers_workers/dave': { id: DAVE, providerId: BOB },
      'providers_workers/eve': { id: EVE, providerId: 'someone-else' },
      'provider_orders/b1': { id: 'b1', ...booking('Order Ongoing') },
      [TASK]: task(),
      [`${TASK}/comments/c1`]: comment(ALICE, 'customer'),
      [DONE]: task({ id: 'done', status: 'done' }),
      [PAID]: task({ id: 'paid', status: 'done', paid: true }),
      [NAMED]: task({ id: 'named', workerId: DAVE }),
      'provider_orders/closed': { id: 'closed', ...booking('Order Completed') },
      [`${CLOSED}/t1`]: task(),
      [`${CLOSED}/done`]: task({ id: 'done', status: 'done' }),
      'provider_orders/placed': { id: 'placed', ...booking('Order Placed') },
      'provider_orders/placed/tasks/t1': task(),
      'provider_orders/placed/tasks/done': task({ id: 'done', status: 'done' }),
    });
  });

  it('the parties of the booking and the provider\'s workers see the tasks and comments', async () => {
    for (const uid of [ALICE, BOB, CAROL, DAVE]) {
      allowed(await as(uid).get(TASK), uid);
      allowed(await as(uid).get(`${COMMENTS}/c1`), uid);
    }
    for (const uid of [MALLORY, EVE]) {
      denied(await as(uid).get(TASK), uid);
      denied(await as(uid).get(`${COMMENTS}/c1`), uid);
    }
  });

  it('a worker can ask whether a job has a task of theirs', async () => {
    const mine = (uid) => ({ where: [['workerId', '==', uid]], limit: 1 });
    allowed(await as(DAVE).query('tasks', mine(DAVE), 'provider_orders/b1'));
    denied(await as(EVE).query('tasks', mine(EVE), 'provider_orders/b1'), 'not of this provider');
    denied(await as(MALLORY).query('tasks', mine(MALLORY), 'provider_orders/b1'));
  });

  it('the provider creates tasks; nobody else does, and none starts paid or done', async () => {
    allowed(await write(BOB, create('provider_orders/b1/tasks/t2', task({ id: 't2', workerId: DAVE }))));
    allowed(await write(BOB, create('provider_orders/placed/tasks/t2', task({ id: 't2' }))), 'from when it is placed');
    denied(await write(ALICE, create('provider_orders/b1/tasks/t3', task({ id: 't3' }))), 'the customer does not');
    denied(await write(CAROL, create('provider_orders/b1/tasks/t3', task({ id: 't3' }))), 'the worker does not');
    denied(await write(DAVE, create('provider_orders/b1/tasks/t3', task({ id: 't3' }))), 'nor another worker');
    denied(await write(MALLORY, create('provider_orders/b1/tasks/t3', task({ id: 't3' }))));
    denied(await write(BOB, create('provider_orders/b1/tasks/t3', task({ id: 't3', paid: true }))), 'paid at birth');
    denied(await write(BOB, create('provider_orders/b1/tasks/t3', task({ id: 't3', status: 'done' }))), 'done at birth');
    denied(await write(BOB, create(`${CLOSED}/t3`, task({ id: 't3' }))), 'not on a finished booking');
  });

  it('the provider edits or removes a task only while it is neither done nor paid', async () => {
    allowed(await write(BOB, update(TASK, { title: 'All walls', price: 150 })));
    allowed(await write(BOB, update(TASK, { workerId: DAVE })), 'names its worker');
    denied(await write(BOB, update(DONE, { price: 1 })), 'done');
    denied(await write(BOB, update(PAID, { price: 1 })), 'paid');
    denied(await write(BOB, update(DONE, { workerId: DAVE })), 'not the worker of a done task');
    allowed(await write(BOB, del(TASK)));
    denied(await write(BOB, del(DONE)), 'done');
    denied(await write(BOB, del(PAID)), 'paid');
    denied(await write(CAROL, del(PAID)), 'not the worker');
    denied(await write(ALICE, del(PAID)), 'not the customer');
  });

  it('a finished booking\'s tasks are read only', async () => {
    denied(await write(BOB, update(`${CLOSED}/t1`, { price: 1 })), 'the provider');
    denied(await write(BOB, update(`${CLOSED}/t1`, { status: 'done', doneBy: BOB })), 'nor its status');
    denied(await write(BOB, update(`${CLOSED}/done`, { files: [] })), 'nor its files');
    denied(await write(BOB, del(`${CLOSED}/t1`)), 'nor removed');
    denied(await write(CAROL, update(`${CLOSED}/t1`, { status: 'done', doneBy: CAROL })), 'the worker');
  });

  it('the provider never marks a task paid', async () => {
    denied(await write(BOB, update(TASK, { paid: true })));
    denied(await write(BOB, update(TASK, { paidAt: SERVER_TIME })));
    denied(await write(BOB, update(TASK, { paidMethod: 'cod' })));
  });

  it('a worker moves the status of their own task and adds files, and nothing else', async () => {
    allowed(await write(CAROL, update(TASK, { status: 'in_progress', updatedAt: SERVER_TIME })), 'the booking\'s worker, on a task naming none');
    allowed(await write(CAROL, update(TASK, { status: 'done', doneBy: CAROL, doneAt: SERVER_TIME })));
    allowed(await write(DAVE, update(NAMED, { status: 'done', doneBy: DAVE, doneAt: SERVER_TIME })), 'the worker it names');
    allowed(await write(CAROL, update(DONE, { files: [{ url: 'https://x/a.jpg', name: 'a.jpg', type: 'image' }] })), 'photos of finished work');
    denied(await write(CAROL, update(DONE, { status: 'pending' })), 'done is final');
    denied(await write(CAROL, update(PAID, { price: 1 })), 'not the price');
    denied(await write(CAROL, update(PAID, { title: 'x' })), 'not the title');
    denied(await write(CAROL, update(DONE, { paid: true })), 'not paid');
    denied(await write(CAROL, update(DONE, { workerId: CAROL })), 'not its worker');
  });

  it('a worker leaves another worker\'s task alone', async () => {
    const start = { status: 'in_progress', updatedAt: SERVER_TIME };
    denied(await write(CAROL, update(NAMED, start)), 'it names another, even for the booking\'s worker');
    denied(await write(CAROL, update(NAMED, { files: [] })), 'nor its files');
    denied(await write(DAVE, update(TASK, start)), 'names none: the booking\'s worker\'s');
    denied(await write(EVE, update(TASK, start)), 'not of this provider');
    denied(await write(MALLORY, update(TASK, start)));
  });

  it('the customer only marks a done task paid, once, while it can be paid; they approve and change nothing', async () => {
    const paid = { paid: true, paidAt: SERVER_TIME, paidMethod: 'stripe', updatedAt: SERVER_TIME };
    allowed(await write(ALICE, update(DONE, paid)));
    denied(await write(ALICE, update(TASK, paid)), 'not done yet');
    denied(await write(ALICE, update(PAID, { paidMethod: 'cod', paid: true })), 'already paid');
    denied(await write(ALICE, update(DONE, { paid: false })), 'not unpaying');
    denied(await write(ALICE, update(DONE, { status: 'pending' })), 'not the status');
    denied(await write(ALICE, update(DONE, { price: 1 })), 'not the price');
    denied(await write(ALICE, update(DONE, { ...paid, price: 1 })), 'not with the price');
    denied(await write(ALICE, update(`${CLOSED}/done`, paid)), 'not on a finished booking');
    denied(await write(ALICE, update('provider_orders/placed/tasks/done', paid)), 'not before it is accepted');
    denied(await write(MALLORY, update(DONE, paid)), 'not a stranger');
    denied(await write(CAROL, update(DONE, paid)), 'not the worker');
  });

  it('each party comments as itself', async () => {
    allowed(await write(ALICE, create(`${COMMENTS}/a`, comment(ALICE, 'customer'))));
    allowed(await write(BOB, create(`${COMMENTS}/b`, comment(BOB, 'provider'))));
    allowed(await write(CAROL, create(`${COMMENTS}/c`, comment(CAROL, 'worker'))));
    allowed(await write(DAVE, create(`${COMMENTS}/e`, comment(DAVE, 'worker'))), 'another of the provider\'s workers');
    denied(await write(EVE, create(`${COMMENTS}/f`, comment(EVE, 'worker'))), 'not of this provider');
    denied(await write(MALLORY, create(`${COMMENTS}/d`, comment(MALLORY, 'customer'))), 'a stranger');
    denied(await write(ALICE, create(`${COMMENTS}/d`, comment(BOB, 'provider'))), 'as someone else');
    denied(await write(ALICE, create(`${COMMENTS}/d`, comment(ALICE, 'provider'))), 'in another role');
    denied(await write(ALICE, create(`${COMMENTS}/d`, comment(ALICE, 'admin'))), 'as the admin');
    denied(await write(ALICE, create(`${COMMENTS}/d`, comment(ALICE, 'customer', ''))), 'empty');
  });

  it('comments are not rewritten; they go only with the provider', async () => {
    denied(await write(ALICE, update(`${COMMENTS}/c1`, { text: 'changed' })));
    denied(await write(BOB, update(`${COMMENTS}/c1`, { text: 'changed' })));
    denied(await write(ALICE, del(`${COMMENTS}/c1`)));
    denied(await write(CAROL, del(`${COMMENTS}/c1`)));
    allowed(await write(BOB, del(`${COMMENTS}/c1`)));
  });
});
