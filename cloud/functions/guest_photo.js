'use strict';

// Web browsers cannot download Storage objects without a bucket CORS rule.
// This callable reads a guest ID photo server-side with the same access rule
// as storage.rules (`allow read: if isAdmin() || isBusinessOwner(businessId)`).
const MAX_BYTES = 5 * 1024 * 1024;
const PATH = /^businesses\/([A-Za-z0-9_-]+)\/guests\/([A-Za-z0-9_-]+)\/(?:([A-Za-z0-9_-]+)\/)*?(?:additional\/([A-Za-z0-9_-]+)\/)?(?:[A-Za-z0-9_-]+\/)*id_(front|back)\.jpg$/;

function parsePhotoPath(path) {
  if (typeof path !== 'string' || path.length > 512 || path.includes('..')) return null;
  const match = PATH.exec(path);
  if (!match) return null;
  const additional = /\/additional\/([A-Za-z0-9_-]+)\//.exec(path);
  return {
    businessId: match[1],
    guestId: match[2],
    additionalId: additional ? additional[1] : null,
    side: match[5],
  };
}

async function readGuestPhoto({db, bucket, uid, isAdmin, path}) {
  const parsed = parsePhotoPath(path);
  if (!parsed) return {error: 'invalid-argument'};
  if (!uid) return {error: 'unauthenticated'};
  if (!isAdmin) {
    const business = await db.doc(`businesses/${parsed.businessId}`).get();
    if (!business.exists || business.get('ownerUid') !== uid) {
      return {error: 'permission-denied'};
    }
  }
  let file = bucket.file(path);
  let [exists] = await file.exists();
  if (!exists) {
    // The guest record can point at an old or unversioned location. Use the
    // newest photo of the same guest and side that is actually in Storage.
    file = await newestGuestPhoto(bucket, parsed);
    exists = Boolean(file);
  }
  if (!exists) return {error: 'not-found'};
  const [metadata] = await file.getMetadata();
  if (Number(metadata.size) > MAX_BYTES) return {error: 'failed-precondition'};
  const [bytes] = await file.download();
  return {base64: bytes.toString('base64'), contentType: metadata.contentType || 'image/jpeg'};
}

async function newestGuestPhoto(bucket, {businessId, guestId, additionalId, side}) {
  const base = `businesses/${businessId}/guests/${guestId}/`;
  const prefix = additionalId ? `${base}additional/${additionalId}/` : base;
  const [files] = await bucket.getFiles({prefix, maxResults: 200});
  const wanted = files.filter((f) => {
    if (!f.name.endsWith(`/id_${side}.jpg`)) return false;
    // A primary guest's photo must not be one of their additional guests'.
    return additionalId || !f.name.slice(base.length).startsWith('additional/');
  });
  if (!wanted.length) return null;
  const updated = (f) => Date.parse(f.metadata?.updated || f.metadata?.timeCreated || 0) || 0;
  wanted.sort((a, b) => updated(b) - updated(a));
  return wanted[0];
}

const crypto = require('crypto');

function photoPathFromDoc(doc, side) {
  const top = String(doc[side === 'front' ? 'idFrontStoragePath' : 'idBackStoragePath'] || '').trim();
  if (top) return top;
  const nested = doc[side === 'front' ? 'idFrontPhotoPath' : 'idBackPhotoPath'];
  if (nested && typeof nested === 'object') {
    const path = String(nested.storagePath || '').trim();
    if (path) return path;
  }
  return null;
}

function docUpdatedAt(doc) {
  for (const key of ['photoUpdatedAt', 'updatedAtMs']) {
    const value = doc[key];
    if (typeof value === 'number') return value;
    if (value && typeof value.toMillis === 'function') return value.toMillis();
  }
  return 0;
}

// Saved guest details and both ID photos for a mobile number, in one call, so
// the booking form fills at once on web and phone.
async function lookupGuestByMobile({db, bucket, uid, isAdmin, businessId, mobile}) {
  if (!uid) return {error: 'unauthenticated'};
  if (typeof businessId !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(businessId)) {
    return {error: 'invalid-argument'};
  }
  const ten = String(mobile || '').replace(/\D/g, '').slice(-10);
  if (ten.length !== 10) return {error: 'invalid-argument'};
  if (!isAdmin) {
    const business = await db.doc(`businesses/${businessId}`).get();
    if (!business.exists || business.get('ownerUid') !== uid) return {error: 'permission-denied'};
  }
  const guests = db.collection(`businesses/${businessId}/guests`);
  const byId = new Map();
  const snap = await guests.where('mobile', 'in', [ten, `+91${ten}`, `91${ten}`]).get();
  for (const doc of snap.docs) byId.set(doc.id, doc.data());
  // Guest ids are derived from the number, so the record is found even if its
  // mobile field was saved in another format.
  const derivedId = `guest_${crypto.createHash('sha256').update(ten).digest('hex')}`;
  if (!byId.has(derivedId)) {
    const doc = await guests.doc(derivedId).get();
    byId.set(derivedId, doc.exists ? doc.data() : null);
  }
  const records = [...byId.entries()]
    .filter(([, data]) => !data || data.deleted !== true)
    .sort((a, b) => docUpdatedAt(b[1] || {}) - docUpdatedAt(a[1] || {}));
  const info = records.find(([, data]) => data);

  async function photo(side) {
    for (const [guestId, data] of records) {
      const candidates = [];
      const recorded = data ? photoPathFromDoc(data, side) : null;
      if (recorded && parsePhotoPath(recorded)?.businessId === businessId) {
        candidates.push(bucket.file(recorded));
      }
      for (const file of candidates) {
        const [exists] = await file.exists();
        if (exists) return file;
      }
      const newest = await newestGuestPhoto(bucket, {businessId, guestId, additionalId: null, side});
      if (newest) return newest;
    }
    return null;
  }

  async function read(file) {
    if (!file) return '';
    try {
      const [metadata] = await file.getMetadata();
      if (Number(metadata.size) > MAX_BYTES) return '';
      const [bytes] = await file.download();
      return bytes.toString('base64');
    } catch (error) {
      console.warn('lookupGuestByMobile photo read failed', {path: file.name, error: String(error)});
      return '';
    }
  }

  const [frontFile, backFile] = await Promise.all([photo('front'), photo('back')]);
  const [front, back] = await Promise.all([read(frontFile), read(backFile)]);
  const data = info ? info[1] : null;
  return {
    found: Boolean(data || front || back),
    guest: data ? {
      customerId: info[0],
      mobile: String(data.mobile || ten),
      guestName: String(data.guestName || ''),
      idType: String(data.idType || ''),
      idNumber: String(data.idNumber || ''),
      address: String(data.address || ''),
    } : null,
    front,
    back,
  };
}

module.exports = {parsePhotoPath, readGuestPhoto, newestGuestPhoto, lookupGuestByMobile, MAX_BYTES};
