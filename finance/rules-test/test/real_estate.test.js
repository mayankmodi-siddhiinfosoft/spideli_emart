// Spideli Real Estate (APP-SPEC-RE-REAL-ESTATE-MODULE section 6): the admin's
// catalogue (re_property_types, re_settings, re_agencies), the properties a
// property owner writes from the Driver app (status rule of spec 2.7), the
// private proof of ownership, the requests a customer sends and cancels and
// the owner answers (flow of spec 2.8), and the users fields around them
// (agencyId the admin's, a property owner's sign-up, its sections and
// services).
// OWNER is a property owner waiting for the admin's check, OWNER_OK an
// approved one in a region without review, AGENT a user of agency AG,
// ALICE / MALLORY customers, ROOT the admin.

import { describe, it, beforeEach } from 'node:test';
import { setUp, as, seed, rawBatchOf, create, update, read, Client, SERVER_TIME, ALICE, MALLORY, REGION, OFF_REGION } from '../lib/fixtures.js';
import { allowed, denied, assert } from '../lib/expect.js';

const ROOT = 'root_admin';
const OWNER = 'owner_re';
const OWNER_OK = 'owner_ok';
const DRIVER = 'driver_food';
const AGENT = 'agent_1';
const AG = 'ag_1';
const SEC = 'sec_re';
const SEC_FOOD = 'sec_food';
const NO_REVIEW = OFF_REGION; // review switched off there
const guest = new Client(null);

const del = (path) => ({ path, op: 'delete' });
const write = (uid, ...ops) => as(uid).commit(rawBatchOf(ops));
const without = (o, ...keys) => Object.fromEntries(Object.entries(o).filter(([k]) => !keys.includes(k)));

const ownerUser = (uid, extra = {}) => ({
  id: uid, role: 'driver', isOwner: true, active: true, isActive: false, isDocumentVerify: false, isAutoVerify: false,
  firstName: 'Paul', lastName: 'Biya', sectionIds: [SEC], serviceTypes: ['real-estate-service'], sectionNames: { [SEC]: 'Real Estate' },
  regionId: REGION, wallet_amount: 0, ...extra,
});

// What the owner's app writes (RealEstateRules.ownerPropertyWrite).
const prop = (id, extra = {}) => ({
  id, sectionId: SEC, regionId: REGION, currency: 'XAF', typeId: 'house', purpose: 'rent',
  title: 'Villa in Bastos', description: 'Three bedrooms', rent: { amount: 150000, depositMonths: 2, charges: 0 }, sale: null,
  address: { address: 'Rue 1.234', locality: 'Bastos', landmark: 'Near the embassy' }, city: 'Yaounde', district: 'Bastos',
  location: { latitude: 3.89, longitude: 11.51 }, features: { area: 120, bedrooms: 3, furnished: true, other: ['Garden'] },
  photos: ['https://x.test/1.jpg'], videoUrl: '', availableFrom: null,
  managedBy: 'owner', ownerId: OWNER, agencyId: '', agentId: '', status: 'pending', featured: false,
  createdBy: `owner:${OWNER}`, createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
  ...extra,
});
const stored = (id, extra = {}) => ({ ...prop(id, extra), createdAt: new Date(), updatedAt: new Date() });
const proof = (by = OWNER, extra = {}) => ({ type: 'Land title', url: 'https://x.test/proof.pdf', uploadedAt: SERVER_TIME, uploadedBy: `owner:${by}`, ...extra });
const proofPath = (id) => `re_properties/${id}/private/ownership`;
// The content an owner's update writes (no createdBy / createdAt).
const edit = (id, extra = {}) => ({ ...without(prop(id), 'createdBy', 'createdAt'), ...extra });

// What the Customer app writes (RealEstateRules.newRequest).
const request = (id, extra = {}) => ({
  id, kind: 'visit', propertyId: 'rep_1_pub', sectionId: SEC, regionId: REGION, currency: 'XAF',
  clientId: ALICE, ownerId: OWNER, agencyId: '', agentId: '', message: 'Hello',
  preferredSlots: [{ date: '2026-12-20', time: '10:00' }], offeredPrice: null,
  status: 'new', source: 'app', createdAt: SERVER_TIME, updatedAt: SERVER_TIME,
  ...extra,
});
const storedRequest = (id, extra = {}) => ({ ...request(id, extra), createdAt: new Date(), updatedAt: new Date() });
const rid = (tail) => `rer_1765000000000_${tail}`;
const answer = (status, a, extra = {}) => ({ status, answer: { text: '', by: `owner:${OWNER}`, ...a }, answeredAt: SERVER_TIME, updatedAt: SERVER_TIME, ...extra });

describe('real estate (spec RE 6)', () => {
  beforeEach(async () => {
    await setUp();
    await seed({
      [`users/${ROOT}`]: { id: ROOT, role: 'admin' },
      [`users/${OWNER}`]: ownerUser(OWNER),
      [`users/${OWNER_OK}`]: ownerUser(OWNER_OK, { isDocumentVerify: true, regionId: NO_REVIEW }),
      [`users/${DRIVER}`]: { id: DRIVER, role: 'driver', active: true, sectionIds: [SEC_FOOD], serviceTypes: ['delivery-service'], wallet_amount: 0 },
      [`users/${AGENT}`]: { id: AGENT, role: 'customer', active: true, agencyId: AG, wallet_amount: 0 },
      [`sections/${SEC}`]: { id: SEC, name: 'Real Estate', serviceTypeFlag: 'real-estate-service' },
      [`sections/${SEC_FOOD}`]: { id: SEC_FOOD, name: 'Food', serviceTypeFlag: 'delivery-service' },
      [`re_settings/${REGION}`]: { reviewProperties: true, maxPhotos: 3, ownershipProofs: ['Land title'] },
      [`re_settings/${NO_REVIEW}`]: { reviewProperties: false, maxPhotos: 15 },
      're_property_types/house': { id: 'house', name: { en: 'House' }, order: 1, active: true },
      [`re_agencies/${AG}`]: { id: AG, name: 'Immo CM', city: 'Yaounde', verified: true },
      're_properties/rep_1_pub': stored('rep_1_pub', { status: 'published', publishedAt: new Date(), featured: true }),
      're_properties/rep_2_draft': stored('rep_2_draft', { status: 'draft', photos: [] }),
      're_properties/rep_3_sold': stored('rep_3_sold', { status: 'sold' }),
      're_properties/rep_4_agency': stored('rep_4_agency', { status: 'published', managedBy: 'agency', agencyId: AG, agentId: AGENT, purpose: 'sale', rent: null, sale: { price: 90000000, onRequest: false }, createdBy: `agency:${AGENT}` }),
      're_properties/rep_5_pending': stored('rep_5_pending', { status: 'pending' }),
      're_properties/rep_6_refused': stored('rep_6_refused', { status: 'refused', refusedReason: 'Blurry photos' }),
      [proofPath('rep_1_pub')]: { ...proof(), uploadedAt: new Date() },
      [proofPath('rep_4_agency')]: { ...proof(AGENT, { uploadedBy: `agency:${AGENT}` }), uploadedAt: new Date() },
      [proofPath('rep_5_pending')]: { ...proof(), uploadedAt: new Date() },
      [proofPath('rep_6_refused')]: { ...proof(), uploadedAt: new Date() },
      [`re_requests/${rid('alicenew01')}`]: storedRequest(rid('alicenew01')),
      [`re_requests/${rid('aliceprog1')}`]: storedRequest(rid('aliceprog1'), { status: 'in_progress' }),
      [`re_requests/${rid('aliceplan1')}`]: storedRequest(rid('aliceplan1'), { status: 'visit_planned', answer: { text: 'See you', visitAt: new Date('2026-12-21T10:00:00Z'), by: `owner:${OWNER}` } }),
      [`re_requests/${rid('alicedone1')}`]: storedRequest(rid('alicedone1'), { status: 'done' }),
      [`re_requests/${rid('agencynew1')}`]: storedRequest(rid('agencynew1'), { propertyId: 'rep_4_agency', kind: 'buy', agencyId: AG, agentId: AGENT, offeredPrice: 85000000 }),
      [`re_requests/${rid('mallory001')}`]: storedRequest(rid('mallory001'), { clientId: MALLORY }),
    });
  });

  // ---------------------------------------------------------------- catalogue and reads

  it('types, settings and agencies are public; only the admin writes them', async () => {
    for (const c of [guest, as(ALICE), as(OWNER)]) {
      allowed(await c.get('re_property_types/house'));
      allowed(await c.get(`re_settings/${REGION}`));
      allowed(await c.get(`re_agencies/${AG}`));
      allowed(await c.query('re_property_types', {}));
    }
    for (const uid of [ALICE, OWNER, AGENT]) {
      denied(await write(uid, update(`re_settings/${REGION}`, { reviewProperties: false })), 'review off');
      denied(await write(uid, create('re_property_types/flat', { id: 'flat' })), 'a type');
      denied(await write(uid, update(`re_agencies/${AG}`, { verified: true })), 'an agency');
    }
    allowed(await write(ROOT, update(`re_settings/${REGION}`, { maxPhotos: 20 })));
    allowed(await write(ROOT, create(`re_agencies/ag_2`, { id: 'ag_2', name: 'B' })));
  });

  it('a published property is read by anyone (the home query too); the others by their owner and agency', async () => {
    for (const c of [guest, as(ALICE)]) {
      allowed(await c.get('re_properties/rep_1_pub'));
      allowed(await c.get('re_properties/rep_4_agency'));
      denied(await c.get('re_properties/rep_2_draft'), 'a draft');
      denied(await c.get('re_properties/rep_5_pending'), 'pending');
      denied(await c.get('re_properties/rep_3_sold'), 'sold');
      assert.equal((await c.get('re_properties/rep_missing')).status, 404, 'a missing property reads as missing');
      const home = await c.query('re_properties', { where: [['sectionId', '==', SEC], ['status', '==', 'published']] });
      allowed(home);
      assert.deepEqual(home.docs.map((d) => d.id).sort(), ['rep_1_pub', 'rep_4_agency']);
      denied(await c.query('re_properties', { where: [['sectionId', '==', SEC]] }), 'without the status filter');
    }
    allowed(await as(OWNER).get('re_properties/rep_2_draft'), 'the owner\'s draft');
    const mine = await as(OWNER).query('re_properties', { where: [['ownerId', '==', OWNER]] });
    allowed(mine, 'My properties');
    assert.equal(mine.docs.length, 6);
    denied(await as(MALLORY).query('re_properties', { where: [['ownerId', '==', OWNER]] }), 'someone else\'s properties');
    const agency = await as(AGENT).query('re_properties', { where: [['agencyId', '==', AG]] });
    allowed(agency, 'the agency\'s users');
    assert.deepEqual(agency.docs.map((d) => d.id), ['rep_4_agency']);
    denied(await as(ALICE).query('re_properties', { where: [['agencyId', '==', AG]] }), 'not the agency\'s user');
    allowed(await as(ROOT).query('re_properties', {}), 'the admin');
  });

  // ---------------------------------------------------------------- the owner's properties

  it('the owner adds a draft, and sends one for review with a photo and the proof', async () => {
    allowed(await write(OWNER, create('re_properties/rep_1765000000000_abcdefghij', prop('rep_1765000000000_abcdefghij', { status: 'draft', photos: [] }))), 'a draft without photos or proof');
    allowed(await write(OWNER,
      create('re_properties/rep_1765000000001_abcdefghij', prop('rep_1765000000001_abcdefghij')),
      create(proofPath('rep_1765000000001_abcdefghij'), proof())), 'sent, with the proof in the same transaction');
    const p = await read('re_properties/rep_1765000000001_abcdefghij');
    assert.equal(p.status, 'pending');
    denied(await write(OWNER, create('re_properties/rep_1765000000002_abcdefghij', prop('rep_1765000000002_abcdefghij'))), 'sent without the proof');
    denied(await write(OWNER,
      create('re_properties/rep_1765000000003_abcdefghij', prop('rep_1765000000003_abcdefghij', { photos: [] })),
      create(proofPath('rep_1765000000003_abcdefghij'), proof())), 'sent without a photo');
    denied(await write(OWNER,
      create('re_properties/rep_1765000000004_abcdefghij', prop('rep_1765000000004_abcdefghij', { photos: ['a', 'b', 'c', 'd'].map((x) => `https://x.test/${x}.jpg`) })),
      create(proofPath('rep_1765000000004_abcdefghij'), proof())), 'more photos than the region allows (3)');
  });

  it('published at once only without review, for an approved owner, with the proof', async () => {
    const id = 'rep_1765000000005_abcdefghij';
    const okProp = (extra = {}) => prop(id, { ownerId: OWNER_OK, createdBy: `owner:${OWNER_OK}`, regionId: NO_REVIEW, status: 'published', publishedAt: SERVER_TIME, ...extra });
    allowed(await write(OWNER_OK, create(`re_properties/${id}`, okProp()), create(proofPath(id), proof(OWNER_OK))), 'no review, approved, proof');
    const p = await read(`re_properties/${id}`);
    assert.equal(p.status, 'published');
    const id2 = 'rep_1765000000006_abcdefghij';
    denied(await write(OWNER_OK, create(`re_properties/${id2}`, { ...okProp(), id: id2 })), 'no proof');
    denied(await write(OWNER_OK, create(`re_properties/${id2}`, { ...without(okProp(), 'publishedAt'), id: id2 }), create(proofPath(id2), proof(OWNER_OK))), 'published without publishedAt');
    // OWNER is not approved; REGION reviews.
    denied(await write(OWNER, create(`re_properties/${id2}`, prop(id2, { status: 'published', publishedAt: SERVER_TIME })), create(proofPath(id2), proof())), 'review on');
    await seed({ [`users/${OWNER}`]: ownerUser(OWNER, { regionId: NO_REVIEW }) });
    denied(await write(OWNER, create(`re_properties/${id2}`, prop(id2, { regionId: NO_REVIEW, status: 'published', publishedAt: SERVER_TIME })), create(proofPath(id2), proof())), 'owner not approved');
    allowed(await write(OWNER, create(`re_properties/${id2}`, prop(id2, { regionId: NO_REVIEW })), create(proofPath(id2), proof())), 'pending is fine');
  });

  it('the owner never sets what the admin decides, nor who owns or manages it', async () => {
    const id = 'rep_1765000000007_abcdefghij';
    const send = (extra, uid = OWNER) => write(uid, create(`re_properties/${id}`, prop(id, extra)), create(proofPath(id), proof()));
    for (const [what, extra] of [
      ['featured', { featured: true }],
      ['refused', { status: 'refused' }],
      ['rented', { status: 'rented' }],
      ['sold', { status: 'sold' }],
      ['archived', { status: 'archived' }],
      ['a review', { review: { by: 'me' } }],
      ['a refusal reason', { refusedReason: 'x' }],
      ['publishedAt while pending', { publishedAt: SERVER_TIME }],
      ['another owner', { ownerId: MALLORY }],
      ['an agency', { agencyId: AG }],
      ['an agent', { agentId: AGENT }],
      ['agency-managed', { managedBy: 'agency' }],
      ['a delivery section', { sectionId: SEC_FOOD }],
      ['another region', { regionId: NO_REVIEW }],
      ['another creator', { createdBy: 'owner:x' }],
      ['a video that is not https', { videoUrl: 'http://x.test/v' }],
      ['a title over 120', { title: 'x'.repeat(121) }],
      ['a payment field', { paymentStatus: 'paid' }],
    ]) {
      denied(await send(extra), what);
    }
    denied(await write(OWNER, create('re_properties/rep_bad', { ...prop('rep_bad', { status: 'draft', photos: [] }) })), 'an id not rep_<ms>_<tail>');
    denied(await write(MALLORY, create(`re_properties/${id}`, prop(id, { status: 'draft', photos: [] }))), 'a customer writing as the owner');
    denied(await write(DRIVER, create(`re_properties/${id}`, prop(id, { ownerId: DRIVER, createdBy: `owner:${DRIVER}`, status: 'draft', photos: [] }))), 'a driver not in a Real Estate section');
    denied(await guest.commit(rawBatchOf([create(`re_properties/${id}`, prop(id, { status: 'draft', photos: [] }))])), 'signed out');
    allowed(await send({}), 'the same, as the app writes it');
  });

  it('changing a published or refused property sends it back to review and takes featured off', async () => {
    allowed(await write(OWNER, update('re_properties/rep_1_pub', edit('rep_1_pub', { title: 'Villa, new roof' }))), 'published -> pending');
    const p = await read('re_properties/rep_1_pub');
    assert.equal(p.status, 'pending');
    assert.equal(p.featured, false);
    allowed(await write(OWNER, update('re_properties/rep_6_refused', edit('rep_6_refused', { title: 'Better photos' }))), 'refused -> pending');
    await seed({ 're_properties/rep_1_pub': stored('rep_1_pub', { status: 'published', publishedAt: new Date(), featured: true }) });
    denied(await write(OWNER, update('re_properties/rep_1_pub', edit('rep_1_pub', { status: 'published', publishedAt: SERVER_TIME }))), 'stays published while the region reviews');
    denied(await write(OWNER, update('re_properties/rep_1_pub', edit('rep_1_pub', { featured: true }))), 'keeps featured');
    denied(await write(OWNER, update('re_properties/rep_1_pub', edit('rep_1_pub', { status: 'draft' }))), 'back to draft');
    denied(await write(OWNER, update('re_properties/rep_5_pending', edit('rep_5_pending', { status: 'draft' }))), 'pending -> draft');
    allowed(await write(OWNER, update('re_properties/rep_2_draft', edit('rep_2_draft', { status: 'draft', photos: [] }))), 'a draft saved again');
    for (const [what, extra] of [
      ['owner', { ownerId: MALLORY }], ['agency', { agencyId: AG }], ['managedBy', { managedBy: 'agency' }],
      ['section', { sectionId: SEC_FOOD }], ['region', { regionId: NO_REVIEW }], ['id', { id: 'rep_x' }],
      ['refusedReason', { refusedReason: '' }], ['review', { review: null }], ['status refused', { status: 'refused' }],
      ['status archived', { status: 'archived' }],
    ]) {
      denied(await write(OWNER, update('re_properties/rep_5_pending', edit('rep_5_pending', extra))), what);
    }
    denied(await write(OWNER, update('re_properties/rep_3_sold', edit('rep_3_sold', { title: 'x' }))), 'sold is locked');
    denied(await write(OWNER, update('re_properties/rep_4_agency', edit('rep_4_agency', { managedBy: 'agency', agencyId: AG, agentId: AGENT, purpose: 'sale', rent: null, sale: { price: 1, onRequest: false } }))), 'an agency\'s property is read-only to its owner');
    denied(await write(MALLORY, update('re_properties/rep_5_pending', { title: 'Mine' })), 'someone else');
    denied(await write(OWNER, del('re_properties/rep_2_draft')), 'no delete');
    allowed(await write(ROOT, update('re_properties/rep_5_pending', { status: 'published', publishedAt: new Date(), review: { by: ROOT } })), 'the admin publishes');
  });

  // ---------------------------------------------------------------- proof of ownership

  it('the proof is read by the owner and the agency\'s users only, and written by the owner', async () => {
    allowed(await as(OWNER).get(proofPath('rep_1_pub')));
    allowed(await as(AGENT).get(proofPath('rep_4_agency')), 'the agency\'s user');
    allowed(await as(OWNER).get(proofPath('rep_4_agency')), 'the owner of an agency\'s property');
    for (const c of [as(ALICE), as(MALLORY), guest]) denied(await c.get(proofPath('rep_1_pub')));
    denied(await as(AGENT).get(proofPath('rep_1_pub')), 'another agency\'s user');
    assert.equal((await as(OWNER).get(proofPath('rep_2_draft'))).status, 404, 'no proof yet reads as missing');
    allowed(await as(ROOT).get(proofPath('rep_1_pub')), 'the admin');

    allowed(await write(OWNER, update(proofPath('rep_1_pub'), { type: 'Sale deed' })), 'only the kind changes');
    allowed(await write(OWNER, create(proofPath('rep_2_draft'), proof())), 'a new proof');
    denied(await write(OWNER, create(proofPath('rep_5_pending'), proof(OWNER, { uploadedBy: 'owner:x' }))), 'uploadedBy someone else');
    denied(await write(OWNER, create(proofPath('rep_5_pending'), proof(OWNER, { url: 'file:///x' }))), 'not a link');
    denied(await write(OWNER, create(proofPath('rep_5_pending'), proof(OWNER, { verified: true }))), 'an extra field');
    denied(await write(OWNER, create(proofPath('rep_3_sold'), proof())), 'a sold property');
    denied(await write(OWNER, create(proofPath('rep_4_agency'), proof())), 'an agency\'s property, by its owner');
    allowed(await write(AGENT, create(proofPath('rep_4_agency'), proof(AGENT, { uploadedBy: `agency:${AGENT}` }))), 'the agency\'s user');
    denied(await write(MALLORY, create(proofPath('rep_2_draft'), proof(MALLORY))), 'someone else\'s property');
    denied(await write(OWNER, create('re_properties/rep_2_draft/private/other', proof())), 'another private document');
    denied(await write(OWNER, create(proofPath('rep_none'), proof())), 'a proof without its property');
  });

  // ---------------------------------------------------------------- requests

  it('a customer sends a request as the app writes it', async () => {
    allowed(await write(ALICE, create(`re_requests/${rid('a000000001')}`, request(rid('a000000001')))), 'a visit');
    allowed(await write(ALICE, create(`re_requests/${rid('a000000002')}`, request(rid('a000000002'), { kind: 'rent', preferredSlots: [] }))), 'to rent, no dates');
    allowed(await write(ALICE, create(`re_requests/${rid('a000000003')}`, request(rid('a000000003'), {
      kind: 'buy', propertyId: 'rep_4_agency', agencyId: AG, agentId: AGENT, offeredPrice: 85000000, preferredSlots: [],
    }))), 'to buy an agency\'s property, with an offered price');
    allowed(await write(ALICE, create(`re_requests/${rid('a000000004')}`, request(rid('a000000004'), {
      kind: 'buy', propertyId: 'rep_4_agency', agencyId: AG, agentId: AGENT, preferredSlots: [],
    }))), 'to buy, no price');
    const r = await read(`re_requests/${rid('a000000001')}`);
    assert.equal(r.status, 'new');
  });

  it('a request that breaks a rule is refused', async () => {
    const id = rid('b000000001');
    for (const [what, extra] of [
      ['to buy a property for rent only', { kind: 'buy', preferredSlots: [] }],
      ['to rent a property for sale only', { kind: 'rent', propertyId: 'rep_4_agency', agencyId: AG, agentId: AGENT }],
      ['an estimate', { kind: 'estimate' }],
      ['an unpublished property', { propertyId: 'rep_5_pending' }],
      ['a missing property', { propertyId: 'rep_none' }],
      ['another client', { clientId: MALLORY }],
      ['another owner copied', { ownerId: MALLORY }],
      ['the agency left out', { propertyId: 'rep_4_agency', kind: 'visit' }],
      ['another region', { regionId: NO_REVIEW }],
      ['another currency', { currency: 'EUR' }],
      ['status in_progress', { status: 'in_progress' }],
      ['an answer', { answer: { text: 'yes', by: 'owner:x' } }],
      ['a payment field', { paymentStatus: 'paid' }],
      ['another source', { source: 'web' }],
      ['a visit without a date', { preferredSlots: [] }],
      ['three dates', { preferredSlots: [1, 2, 3].map((d) => ({ date: `2026-12-2${d}`, time: '' })) }],
      ['a message over 1000', { message: 'x'.repeat(1001) }],
      ['an offered price on a visit', { offeredPrice: 1000 }],
      ['an offered price of 0', { kind: 'buy', propertyId: 'rep_4_agency', agencyId: AG, agentId: AGENT, offeredPrice: 0, preferredSlots: [] }],
    ]) {
      denied(await write(ALICE, create(`re_requests/${id}`, request(id, extra))), what);
    }
    denied(await write(OWNER, create(`re_requests/${id}`, request(id, { clientId: OWNER }))), 'on one\'s own property');
    denied(await write(AGENT, create(`re_requests/${id}`, request(id, { clientId: AGENT, kind: 'visit', propertyId: 'rep_4_agency', agencyId: AG, agentId: AGENT }))), 'the agent on their property');
    denied(await write(ALICE, create('re_requests/rer_bad', request('rer_bad'))), 'an id not rer_<ms>_<10>');
    denied(await guest.commit(rawBatchOf([create(`re_requests/${id}`, request(id))])), 'signed out');
  });

  it('a request is read by its client, the property\'s owner and the agency\'s users', async () => {
    const mine = await as(ALICE).query('re_requests', { where: [['clientId', '==', ALICE]] });
    allowed(mine, 'My property requests');
    assert.equal(mine.docs.length, 5);
    denied(await as(ALICE).query('re_requests', { where: [['clientId', '==', MALLORY]] }), 'another client\'s');
    denied(await as(ALICE).query('re_requests', {}), 'every request');
    const received = await as(OWNER).query('re_requests', { where: [['ownerId', '==', OWNER]] });
    allowed(received, 'Requests received');
    assert.equal(received.docs.length, 6);
    const agency = await as(AGENT).query('re_requests', { where: [['agencyId', '==', AG]] });
    allowed(agency, 'the agency');
    assert.equal(agency.docs.length, 1);
    denied(await as(MALLORY).get(`re_requests/${rid('alicenew01')}`), 'someone else\'s');
    assert.equal((await as(ALICE).get(`re_requests/${rid('missing000')}`)).status, 404, 'a lost create reads as missing');
  });

  it('the client cancels only while new', async () => {
    const cancel = { status: 'cancelled', cancelledAt: SERVER_TIME, updatedAt: SERVER_TIME };
    denied(await write(MALLORY, update(`re_requests/${rid('alicenew01')}`, cancel)), 'someone else');
    denied(await write(ALICE, update(`re_requests/${rid('alicenew01')}`, { ...cancel, message: 'changed' })), 'with another change');
    denied(await write(ALICE, update(`re_requests/${rid('alicenew01')}`, { status: 'done', updatedAt: SERVER_TIME })), 'another status');
    denied(await write(ALICE, update(`re_requests/${rid('aliceprog1')}`, cancel)), 'in progress');
    allowed(await write(ALICE, update(`re_requests/${rid('alicenew01')}`, cancel)), 'new');
    assert.equal((await read(`re_requests/${rid('alicenew01')}`)).status, 'cancelled');
    denied(await write(ALICE, del(`re_requests/${rid('alicenew01')}`)), 'no delete');
  });

  it('a paid estimate (RE3 4) is the server\'s: read by its client and the agency, never created, cancelled or changed by an app', async () => {
    const est = rid('estimate01');
    await seed({
      [`re_requests/${est}`]: {
        ...storedRequest(est, { kind: 'estimate', propertyId: '', ownerId: '', agentId: '', agencyId: AG, preferredSlots: [], message: 'Please estimate', source: 'website', checkoutId: 'rec_1' }),
        estimateOf: { typeId: 'house', city: 'Yaounde', address: 'Rue 1', area: 120, landArea: 300, bedrooms: 3, photos: ['https://firebasestorage.googleapis.com/v0/b/x/o/a.jpg'] },
        price: 25000, commission: 2500, agencyEarning: 22500, commissionRate: { type: 'percentage', commission: 10 },
        paymentMethod: 'wallet', paymentReference: '', paymentStatus: 'paid', paidAt: new Date(), answerBy: new Date(Date.now() + 7 * 86400000),
      },
      're_estimate_checkouts/rec_1': { id: 'rec_1', clientId: ALICE, agencyId: AG, price: 25000 },
    });
    allowed(await as(ALICE).get(`re_requests/${est}`), 'its client');
    allowed(await as(AGENT).get(`re_requests/${est}`), 'the agency\'s user');
    const agency = await as(AGENT).query('re_requests', { where: [['agencyId', '==', AG]] });
    allowed(agency, 'the agency\'s list');
    assert.equal(agency.docs.length, 2);
    denied(await as(MALLORY).get(`re_requests/${est}`), 'another client');
    denied(await as(OWNER).get(`re_requests/${est}`), 'a property owner (no ownerId)');

    const cancel = { status: 'cancelled', cancelledAt: SERVER_TIME, updatedAt: SERVER_TIME };
    denied(await write(ALICE, update(`re_requests/${est}`, cancel)), 'a paid estimate is never cancelled');
    for (const [what, extra] of [
      ['a refund', { paymentStatus: 'refunded', refundedAt: SERVER_TIME, refundReason: 'late', updatedAt: SERVER_TIME }],
      ['expired', { status: 'expired', updatedAt: SERVER_TIME }],
      ['the price', { price: 1, updatedAt: SERVER_TIME }],
      ['the deadline', { answerBy: new Date(Date.now() + 30 * 86400000), updatedAt: SERVER_TIME }],
      ['the agency\'s share', { agencyEarning: 25000, commission: 0, updatedAt: SERVER_TIME }],
      ['done with a range', { status: 'done', answer: { text: 'ok', estimateMin: 1, estimateMax: 2, by: `agency:${AGENT}` }, answeredAt: SERVER_TIME, updatedAt: SERVER_TIME }],
    ]) {
      denied(await write(ALICE, update(`re_requests/${est}`, extra)), `the client: ${what}`);
      denied(await write(AGENT, update(`re_requests/${est}`, extra)), `the agency's user: ${what}`);
    }
    const id2 = rid('estimate02');
    denied(await write(ALICE, create(`re_requests/${id2}`, request(id2, { kind: 'estimate', propertyId: '', ownerId: '', agencyId: AG, preferredSlots: [] }))), 'an app creates an estimate');
    for (const uid of [ALICE, AGENT, OWNER]) {
      denied(await as(uid).get('re_estimate_checkouts/rec_1'), `${uid} reads a checkout`);
      denied(await write(uid, create('re_estimate_checkouts/rec_2', { id: 'rec_2', clientId: uid })), `${uid} writes a checkout`);
    }
    allowed(await write(ROOT, update(`re_requests/${est}`, { status: 'expired', paymentStatus: 'refunded', refundReason: 'late', updatedAt: SERVER_TIME })), 'the admin');
    allowed(await write(ALICE, update(`re_requests/${rid('alicenew01')}`, cancel)), 'her visit request is still hers to cancel');
  });

  it('the owner answers with the flow of spec 2.8', async () => {
    const visit = new Date(Date.now() + 3 * 24 * 3600 * 1000);
    denied(await write(OWNER, update(`re_requests/${rid('alicenew01')}`, answer('visit_planned', { text: 'Ok' }))), 'visit planned without its date');
    denied(await write(OWNER, update(`re_requests/${rid('alicenew01')}`, answer('refused', { text: '  ' }))), 'refused without a reason');
    denied(await write(OWNER, update(`re_requests/${rid('alicenew01')}`, answer('cancelled', { text: 'x' }))), 'cancelled is the client\'s');
    denied(await write(OWNER, update(`re_requests/${rid('alicenew01')}`, answer('in_progress', { text: '', by: 'owner:x' }))), 'by someone else');
    denied(await write(OWNER, update(`re_requests/${rid('alicenew01')}`, answer('in_progress', { text: '' }, { paymentStatus: 'paid' }))), 'a payment field');
    denied(await write(OWNER, update(`re_requests/${rid('alicenew01')}`, answer('in_progress', { text: '', extra: 1 }))), 'an extra answer field');
    denied(await write(MALLORY, update(`re_requests/${rid('alicenew01')}`, answer('in_progress', { text: '', by: `owner:${MALLORY}` }))), 'not the owner');
    denied(await write(OWNER, update(`re_requests/${rid('agencynew1')}`, answer('in_progress', { text: '' }))), 'the agency answers its requests');
    denied(await write(OWNER, update(`re_requests/${rid('alicedone1')}`, answer('refused', { text: 'x' }))), 'done is final');
    denied(await write(OWNER, update(`re_requests/${rid('aliceprog1')}`, answer('new', { text: '' }))), 'back to new');
    allowed(await write(OWNER, update(`re_requests/${rid('alicenew01')}`, answer('visit_planned', { text: 'Come on Saturday', visitAt: visit }))), 'new -> visit planned');
    allowed(await write(OWNER, update(`re_requests/${rid('aliceprog1')}`, answer('refused', { text: 'Already rented' }))), 'in progress -> refused');
    allowed(await write(OWNER, update(`re_requests/${rid('aliceplan1')}`, answer('done', { text: '', visitAt: new Date('2026-12-21T10:00:00Z') }))), 'visit planned -> done, the visit kept');
    const done = await read(`re_requests/${rid('aliceplan1')}`);
    assert.equal(done.status, 'done');
    assert.ok(done.answer.visitAt);
  });

  // ---------------------------------------------------------------- users

  it('a property owner signs up switched on; nobody else does, nor takes an agency', async () => {
    const signup = (uid, extra = {}) => create(`users/${uid}`, {
      ...ownerUser(uid), ownerAddress: { address: 'Rue 1', city: 'Yaounde', zipCode: '', location: null },
      vehicleDetails: null, ownerId: null, vendorID: null, userBankDetails: { bankName: '', otherDetails: '', branchName: '', accountNumber: '', holderName: '' },
      ...extra,
    });
    allowed(await write('new_owner', signup('new_owner')), 'spec 5.1');
    denied(await write('new_2', signup('new_2', { serviceTypes: ['delivery-service'], sectionIds: [SEC_FOOD] })), 'a delivery company switched on');
    denied(await write('new_2', signup('new_2', { sectionIds: [SEC_FOOD] })), 'Real Estate in a delivery section');
    denied(await write('new_2', signup('new_2', { serviceTypes: ['real-estate-service', 'delivery-service'] })), 'with another service');
    denied(await write('new_2', signup('new_2', { isOwner: false })), 'not an owner');
    denied(await write('new_2', signup('new_2', { isDocumentVerify: true })), 'approved by itself');
    denied(await write('new_2', signup('new_2', { agencyId: AG })), 'an agency');
    allowed(await write('new_2', signup('new_2', { active: false, serviceTypes: ['delivery-service'], sectionIds: [SEC_FOOD] })), 'a company waiting, as before');
  });

  it('a Real Estate account keeps its sections and services; agencyId is the admin\'s', async () => {
    denied(await write(OWNER, update(`users/${OWNER}`, { serviceTypes: ['real-estate-service', 'delivery-service'] })), 'takes delivery');
    denied(await write(OWNER, update(`users/${OWNER}`, { sectionIds: [SEC, SEC_FOOD] })), 'another section');
    denied(await write(DRIVER, update(`users/${DRIVER}`, { serviceTypes: ['delivery-service', 'real-estate-service'], sectionIds: [SEC_FOOD, SEC] })), 'a driver adds Real Estate');
    allowed(await write(DRIVER, update(`users/${DRIVER}`, { sectionIds: ['sec_food_2'], serviceTypes: ['delivery-service'] })), 'a driver changes delivery sections, as before');
    for (const uid of [OWNER, ALICE, DRIVER]) {
      denied(await write(uid, update(`users/${uid}`, { agencyId: AG })), `${uid} joins an agency`);
    }
    denied(await write(AGENT, update(`users/${AGENT}`, { agencyId: 'ag_2' })), 'changes agency');
    denied(await write(AGENT, update(`users/${AGENT}`, { agencyId: '' })), 'leaves the agency itself');
    for (const [what, data] of [['isDocumentVerify', { isDocumentVerify: true }], ['isAutoVerify', { isAutoVerify: true }], ['isOwner', { isOwner: false }], ['role', { role: 'admin' }]]) {
      denied(await write(OWNER, update(`users/${OWNER}`, data)), what);
    }
    allowed(await write(OWNER, update(`users/${OWNER}`, { regionId: NO_REVIEW, ownerAddress: { address: 'Rue 2', city: 'Douala', zipCode: '', location: { latitude: 4.05, longitude: 9.7 } } })), 'region and address');
    allowed(await write(OWNER, update(`users/${OWNER}`, { firstName: 'Paul', fcmToken: 't' })), 'a profile save');
    allowed(await write(ROOT, update(`users/${ALICE}`, { agencyId: AG })), 'the admin');
  });
});
