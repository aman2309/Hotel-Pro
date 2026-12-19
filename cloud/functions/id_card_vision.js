'use strict';

// Reads the text of a guest ID photo with Google Cloud Vision for the web app
// (Android reads IDs on the phone). The photo is not stored. Each hotel has a
// daily cap so the Vision bill cannot run away.

const MAX_BASE64 = 3 * 1024 * 1024; // ~2.2 MB image
const DAILY_LIMIT = 300;
const VISION_URL = 'https://vision.googleapis.com/v1/images:annotate';

async function metadataToken(fetchImpl) {
  const res = await fetchImpl(
    'http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token',
    {headers: {'Metadata-Flavor': 'Google'}});
  if (!res.ok) throw new Error(`token ${res.status}`);
  return (await res.json()).access_token;
}

function maskLayout(text) {
  return String(text).slice(0, 900)
    .replace(/[A-Za-z]/g, 'a')
    .replace(/[\u0900-\u097F]/g, 'ह')
    .replace(/[0-9]/g, '9');
}

/// Returns {text} or {error: <HttpsError code>}.
async function readIdCardText({db, uid, businessId, image, fetchImpl = fetch, getToken, now = new Date()}) {
  if (!uid) return {error: 'unauthenticated'};
  if (typeof businessId !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(businessId)) {
    return {error: 'invalid-argument'};
  }
  if (typeof image !== 'string' || image.length < 100 || image.length > MAX_BASE64) {
    return {error: 'invalid-argument'};
  }
  const business = await db.doc(`businesses/${businessId}`).get();
  if (!business.exists || business.get('ownerUid') !== uid) return {error: 'permission-denied'};

  const day = now.toISOString().slice(0, 10);
  const usageRef = db.doc(`ocrUsage/${businessId}_${day}`);
  const allowed = await db.runTransaction(async (tx) => {
    const snap = await tx.get(usageRef);
    const count = snap.exists ? Number(snap.get('count')) || 0 : 0;
    if (count >= DAILY_LIMIT) return false;
    tx.set(usageRef, {businessId, day, count: count + 1}, {merge: true});
    return true;
  });
  if (!allowed) return {error: 'resource-exhausted'};

  const token = await (getToken ? getToken() : metadataToken(fetchImpl));
  const res = await fetchImpl(VISION_URL, {
    method: 'POST',
    headers: {'Authorization': `Bearer ${token}`, 'Content-Type': 'application/json'},
    body: JSON.stringify({requests: [{
      image: {content: image},
      features: [{type: 'DOCUMENT_TEXT_DETECTION'}],
      imageContext: {languageHints: ['en', 'hi']},
    }]}),
  });
  if (!res.ok) {
    console.error('Vision request failed', {status: res.status});
    return {error: 'unavailable'};
  }
  const body = await res.json();
  const first = body.responses?.[0] || {};
  if (first.error) {
    console.error('Vision error', {code: first.error.code});
    return {error: 'unavailable'};
  }
  const text = first.fullTextAnnotation?.text || first.textAnnotations?.[0]?.description || '';
  // Layout only, no personal data: letters -> a, Hindi -> ह, digits -> 9.
  console.log('ID text layout', {businessId, layout: maskLayout(text)});
  return {text};
}

module.exports = {readIdCardText, DAILY_LIMIT};
