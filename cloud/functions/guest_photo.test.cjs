const {test} = require('node:test');
const assert = require('node:assert/strict');
const {parsePhotoPath, readGuestPhoto} = require('./guest_photo');

const db = owner => ({doc: () => ({get: async () => ({exists: owner !== null, get: () => owner})})});
const bucket = (bytes = Buffer.from('jpeg')) => ({
  file: () => ({
    exists: async () => [bytes !== null],
    getMetadata: async () => [{size: String(bytes?.length ?? 0), contentType: 'image/jpeg'}],
    download: async () => [bytes],
  }),
  getFiles: async () => [[]],
});
const path = 'businesses/biz1/guests/g1/versions/abc123/id_front.jpg';

test('accepts only guest ID photo paths', () => {
  assert.equal(parsePhotoPath(path).businessId, 'biz1');
  assert.equal(parsePhotoPath('businesses/biz1/guests/g1/additional/ag_9/id_back.jpg').additionalId, 'ag_9');
  assert.equal(parsePhotoPath('businesses/biz1/guests/g1/../../x/id_front.jpg'), null);
  assert.equal(parsePhotoPath('businesses/biz1/bills/b1.pdf'), null);
  assert.equal(parsePhotoPath(42), null);
});

test('owner gets the photo bytes', async () => {
  const result = await readGuestPhoto({db: db('u1'), bucket: bucket(), uid: 'u1', isAdmin: false, path});
  assert.equal(Buffer.from(result.base64, 'base64').toString(), 'jpeg');
});

test('another hotel owner is refused', async () => {
  const result = await readGuestPhoto({db: db('u1'), bucket: bucket(), uid: 'u2', isAdmin: false, path});
  assert.equal(result.error, 'permission-denied');
});

test('admin may read and missing objects report not-found', async () => {
  const result = await readGuestPhoto({db: db('u1'), bucket: bucket(null), uid: 'admin', isAdmin: true, path});
  assert.equal(result.error, 'not-found');
});

test('missing exact path falls back to the newest photo of that guest and side', async () => {
  const files = [
    {name: 'businesses/biz1/guests/g1/versions/old/id_front.jpg', metadata: {updated: '2026-11-01T00:00:00Z'}},
    {name: 'businesses/biz1/guests/g1/versions/new/id_front.jpg', metadata: {updated: '2026-11-20T00:00:00Z'}},
    {name: 'businesses/biz1/guests/g1/versions/new/id_back.jpg', metadata: {updated: '2026-11-21T00:00:00Z'}},
    {name: 'businesses/biz1/guests/g1/additional/a1/versions/x/id_front.jpg', metadata: {updated: '2026-11-25T00:00:00Z'}},
  ].map((f) => ({...f,
    getMetadata: async () => [{size: '4', contentType: 'image/jpeg'}],
    download: async () => [Buffer.from(f.name.includes('/new/') ? 'newest' : 'other')]}));
  const fallbackBucket = {
    file: () => ({exists: async () => [false]}),
    getFiles: async ({prefix}) => [files.filter((f) => f.name.startsWith(prefix))],
  };
  const result = await readGuestPhoto({db: db('u1'), bucket: fallbackBucket, uid: 'u1', isAdmin: false,
    path: 'businesses/biz1/guests/g1/id_front.jpg'});
  assert.equal(Buffer.from(result.base64, 'base64').toString(), 'newest');
});
