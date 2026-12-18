# 10-day free trial + admin-issued license keys (Firebase) — copy into another app

Paste this whole file to Claude in the other project (Hostel Pro) and say:
"Implement the 10-day trial and admin license key system exactly as described
here. In this app the tenant is a hostel: use our existing hostel/business
collection where this says `businesses/{businessId}`."

This is the system Hotel Pro runs in production:

1. A new owner signs up → the **server** writes a license record with a
   10-day trial. The app can never start or restart a trial itself.
2. The owner pays the admin → the admin opens the admin panel, picks a plan
   (1 / 3 / 6 / 12 months), ticks "payment received" and gets a one-time key
   like `HP-1A2B-3C4D-5E6F-7A8B-9C0D-1E2F-3A4B-5C6D`.
3. The owner enters the key in the app → the **server** checks it, marks it
   used and extends the license. Remaining trial/paid days are kept
   (renewing early never loses days).
4. When the trial/license ends, the app becomes **read-only**: old data stays
   visible and safe, but nothing new can be saved (enforced by Firestore and
   Storage rules, not only by the app).

Keys are never stored in plain text: Firestore keeps only an HMAC of the key,
made with a server secret.

---

## 1. Data model

| Path | Written by | Purpose |
|---|---|---|
| `businesses/{businessId}` | signup / server | must have `ownerUid` and optional `enabled` (false = blocked by admin) |
| `users/{uid}` | signup / server | `businessId`, `phoneNumber` (or `email`) — maps a login to its business |
| `businesses/{businessId}/settings/license` | **server only** | the trial / license state (below) |
| `licenseKeys/{hmacOfKey}` | **server only** | one doc per issued key |
| `licenseAttempts/{uid}` | **server only** | wrong-key rate limit (5 tries/hour, then 15-min lock) |
| `adminAuditLogs/{auto}` | **server only** | who issued / redeemed / revoked which key |

`settings/license` fields:

```js
// after signup (trial)
{trialStart: Timestamp, trialEndsAt: Timestamp /* +10 days */, activated: false,
 plan: null, expiresAt: null, setupVersion: 1}
// after a key is redeemed (merged in)
{activated: true, issuer: 'license-server-v2', plan: '3m', planLabel: '3 months',
 durationMonths: 3, expiresAt: Timestamp, activatedAt, renewedAt,
 lastRedemptionId, activationId}
```

`licenseKeys/{id}` fields: `version: 2, status: 'issued'|'redeemed'|'revoked',
disabled, planId, planLabel, amount, currency: 'INR', paymentReceived: true,
paymentConfirmedBy, paymentConfirmedAt, durationMonths, reservedBusinessId
(null = any business), issuedBy, keyHint (last 4 chars), createdAt` and after
use `businessId, ownerUid, redeemedAt, resultExpiresAt`.

---

## 2. Firestore rules

```
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    function signedIn() { return request.auth != null; }
    function isAdmin() { return signedIn() && request.auth.token.get('admin', false) == true; }
    function isBusinessOwner(businessId) {
      return signedIn()
        && exists(/databases/$(database)/documents/businesses/$(businessId))
        && get(/databases/$(database)/documents/businesses/$(businessId)).data.ownerUid == request.auth.uid;
    }
    // Trial still running, or a paid license not yet expired, and not blocked by admin.
    function isLicensedOwner(businessId) {
      let license = /databases/$(database)/documents/businesses/$(businessId)/settings/license;
      return isBusinessOwner(businessId)
        && get(/databases/$(database)/documents/businesses/$(businessId)).data.get('enabled', true) == true
        && exists(license) && (
          (get(license).data.expiresAt is timestamp && request.time < get(license).data.expiresAt) ||
          (get(license).data.activated != true &&
            get(license).data.trialStart is timestamp &&
            request.time < get(license).data.trialStart + duration.value(10, 'd'))
        );
    }

    match /licenseKeys/{keyId}       { allow read, write: if false; }
    match /licenseAttempts/{id}      { allow read, write: if false; }
    match /adminAuditLogs/{id}       { allow read: if isAdmin(); allow write: if false; }

    match /businesses/{businessId} {
      allow read: if isAdmin() || isBusinessOwner(businessId);

      match /settings/{settingId} {
        allow read: if isAdmin() || isBusinessOwner(businessId);
        // The license (and onboarding marker) can only be written by the server.
        allow create, update: if settingId != 'license' && settingId != 'onboarding'
          && isLicensedOwner(businessId);
        allow delete: if false;
      }

      // EVERY data collection of the app (rooms, beds, students, payments, …):
      match /{collection}/{docId} {
        allow read: if isAdmin() || isBusinessOwner(businessId);
        allow create, update: if collection != 'settings' && isLicensedOwner(businessId);
        allow delete: if false; // or your own soft-delete rule
      }
    }
  }
}
```

Storage rules: use the same `isLicensedOwner` (with `firestore.get` /
`firestore.exists`) on every `allow create, update` for the business's files,
and `isAdmin() || isBusinessOwner(businessId)` for reads. Read stays allowed
after expiry so old data is never lost.

---

## 3. Cloud Functions (Node 22, firebase-functions v2, region `asia-south1`)

### `functions/calendar.js`

```js
/** Add calendar months in UTC, clamping to the target month's last day. */
function addCalendarMonths(date, months) {
  if (!Number.isInteger(months) || months < 1 || months > 1200) throw Error('INVALID_DURATION');
  const target = new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth() + months, 1));
  const last = new Date(Date.UTC(target.getUTCFullYear(), target.getUTCMonth() + 1, 0)).getUTCDate();
  target.setUTCDate(Math.min(date.getUTCDate(), last));
  target.setUTCHours(date.getUTCHours(), date.getUTCMinutes(), date.getUTCSeconds(), date.getUTCMilliseconds());
  return target;
}
module.exports = {addCalendarMonths};
```

### Trial start (server side, at signup)

Call this inside the function/transaction that finishes a new owner's signup
(Hotel Pro does it in its `provisionHotel` callable). It only creates the
license once; it never overwrites or restarts an existing one.

```js
const {Timestamp} = require('firebase-admin/firestore');
const TRIAL_MS = 10 * 24 * 60 * 60 * 1000;

// inside db.runTransaction(async tx => { ... })
const licenseRef = db.doc(`businesses/${businessId}/settings/license`);
const licenseSnap = await tx.get(licenseRef);         // read before any write
// ... check businesses/{id}.ownerUid === request.auth.uid ...
if (!licenseSnap.exists) {
  tx.set(licenseRef, {
    trialStart: Timestamp.fromMillis(now),
    trialEndsAt: Timestamp.fromMillis(now + TRIAL_MS),
    activated: false, plan: null, expiresAt: null, setupVersion: 1,
  });
}
```

Only start a trial for a genuinely new, empty business (Hotel Pro checks that
no rooms/bookings/bills exist yet and that the signup flag is set). An old
business without a license record must **not** get a new trial — a fresh
phone or reinstall is not proof of a new customer.

### `functions/license_keys.js`

Change the `KEY_PREFIX` (e.g. `HS` for Hostel Pro) and the `PLANS` prices.

```js
const {createHmac} = require('node:crypto');
const {Timestamp, FieldValue} = require('firebase-admin/firestore');
const {addCalendarMonths} = require('./calendar');

const KEY_PREFIX = 'HP'; // two letters, e.g. 'HS' for Hostel Pro
const KEY_PATTERN = new RegExp(`^${KEY_PREFIX}[A-F0-9]{32}$`);

function requireAdmin(actor) {
  if (!actor?.uid || actor.admin !== true) throw Error('ADMIN_REQUIRED');
}
function normalizeKey(raw) {
  if (typeof raw !== 'string') throw Error('INVALID_KEY');
  const key = raw.toUpperCase().replace(/[\s-]/g, '');
  if (!KEY_PATTERN.test(key)) throw Error('INVALID_KEY');
  return key;
}
function hashKey(raw, secret) {
  if (!secret) throw Error('MISSING_SECRET');
  return createHmac('sha256', secret).update('license-key-v2:' + normalizeKey(raw)).digest('hex');
}
// Prices are fixed on the server so revenue can't be changed by the client.
const PLANS = Object.freeze({
  '1m': {months: 1, amount: 1000, label: '1 month'},
  '3m': {months: 3, amount: 2500, label: '3 months'},
  '6m': {months: 6, amount: 5000, label: '6 months'},
  '12m': {months: 12, amount: 10000, label: '12 months'},
});
function planFor(id) {
  if (typeof id !== 'string' || !Object.hasOwn(PLANS, id)) throw Error('INVALID_PLAN');
  return PLANS[id];
}

/// Admin issues a key. `requestId` makes a retried call return the same key.
/// `hotelId` (optional) reserves the key for one business.
async function issueKey(db, actor, input, secret) {
  requireAdmin(actor);
  const plan = planFor(input.planId);
  if (input.paymentReceived !== true) throw Error('PAYMENT_REQUIRED');
  const months = plan.months;
  const hotelId = input.hotelId || null;
  if (hotelId !== null && (typeof hotelId !== 'string' || hotelId.includes('/') || hotelId.length > 150)) throw Error('INVALID_HOTEL');
  if (typeof input.requestId !== 'string' || !/^[a-zA-Z0-9_-]{20,100}$/.test(input.requestId)) throw Error('INVALID_REQUEST');
  const hex = createHmac('sha256', secret).update(`issue-v2:${actor.uid}:${input.requestId}`)
    .digest('hex').slice(0, 32).toUpperCase();
  const key = `${KEY_PREFIX}-` + hex.match(/.{4}/g).join('-');
  const id = hashKey(key, secret), ref = db.doc(`licenseKeys/${id}`);
  const audit = db.collection('adminAuditLogs').doc();
  await db.runTransaction(async tx => {
    const prior = await tx.get(ref);
    const hotel = hotelId ? await tx.get(db.doc(`businesses/${hotelId}`)) : null;
    if (hotelId && !hotel.exists) throw Error('HOTEL_NOT_FOUND');
    if (prior.exists) {
      const p = prior.data();
      if (p.issuedBy !== actor.uid || p.planId !== input.planId || p.reservedBusinessId !== hotelId) throw Error('REQUEST_REUSED');
      return; // idempotent retry
    }
    tx.create(ref, {version: 2, status: 'issued', disabled: false, plan: input.planId,
      planId: input.planId, planLabel: plan.label, amount: plan.amount, currency: 'INR',
      paymentReceived: true, paymentConfirmedBy: actor.uid, paymentConfirmedAt: FieldValue.serverTimestamp(),
      durationMonths: months, duration: months, durationUnit: 'months',
      reservedBusinessId: hotelId, issuedBy: actor.uid, keyHint: hex.slice(-4),
      createdAt: FieldValue.serverTimestamp()});
    tx.create(audit, {actorUid: actor.uid, action: 'license-key-issued', hotelId,
      keyId: id, durationMonths: months, planId: input.planId, amount: plan.amount,
      createdAt: FieldValue.serverTimestamp()});
  });
  // The plain key is returned ONCE here; it is not stored anywhere.
  return {key, keyId: id, durationMonths: months, hotelId, planId: input.planId,
    planLabel: plan.label, amount: plan.amount};
}

/// Owner redeems a key for their own business.
async function redeemKey(db, uid, identity, raw, secret, now = Date.now()) {
  const id = hashKey(raw, secret);
  return db.runTransaction(async tx => {
    const user = (await tx.get(db.doc(`users/${uid}`))).data();
    if (!user || (identity.includes('@') ? user.email !== identity : user.phoneNumber !== identity)) throw Error('OWNER_REQUIRED');
    const bid = user.businessId;
    if (typeof bid !== 'string' || !bid || bid.includes('/')) throw Error('INVALID_HOTEL');
    const biz = db.doc(`businesses/${bid}`), licenseRef = biz.collection('settings').doc('license');
    const keyRef = db.doc(`licenseKeys/${id}`), attemptRef = db.doc(`licenseAttempts/${uid}`);
    const [hotel, licenseSnap, keySnap, attempts] = await Promise.all(
      [tx.get(biz), tx.get(licenseRef), tx.get(keyRef), tx.get(attemptRef)]);
    if (hotel.data()?.ownerUid !== uid || hotel.data()?.enabled === false) throw Error('OWNER_REQUIRED');
    const license = licenseSnap.data() || {}, issued = keySnap.data(), prior = attempts.data() || {};
    if (prior.lockedUntil > now) return {error: 'rate-limited'};
    // Same key redeemed again by the same business: success, nothing changes.
    if (issued?.version === 2 && issued.status === 'redeemed' && issued.businessId === bid) {
      return {activated: true, businessId: bid, expiresAt: license.expiresAt?.toDate().toISOString(), idempotent: true};
    }
    const months = issued?.durationMonths;
    if (!issued || issued.version !== 2 || issued.status !== 'issued' || issued.disabled ||
        (issued.reservedBusinessId && issued.reservedBusinessId !== bid) ||
        !Number.isInteger(months) || months < 1 || months > 1200) {
      // 5 wrong keys within an hour → locked for 15 minutes.
      const same = prior.windowStart && now - prior.windowStart < 3600000;
      const count = (same ? prior.count || 0 : 0) + 1;
      tx.set(attemptRef, {windowStart: same ? prior.windowStart : now, count: count >= 5 ? 0 : count,
        lockedUntil: count >= 5 ? now + 900000 : 0}, {merge: true});
      return {error: 'invalid-key'};
    }
    if (!licenseSnap.exists) throw Error('LICENSE_MISSING');
    // Start from whichever is later: now, current paid expiry, or trial end.
    const base = Math.max(now, license.expiresAt?.toMillis() || 0,
      license.activated ? 0 : license.trialEndsAt?.toMillis() || (license.trialStart?.toMillis() || 0) + 864000000);
    const expiry = addCalendarMonths(new Date(base), months);
    tx.set(keyRef, {status: 'redeemed', businessId: bid, ownerUid: uid, redeemedAt: Timestamp.fromMillis(now),
      resultExpiresAt: Timestamp.fromDate(expiry)}, {merge: true});
    tx.set(licenseRef, {activated: true, issuer: 'license-server-v2', plan: issued.planId || 'custom',
      planLabel: issued.planLabel || `${months} months`, durationMonths: months,
      expiresAt: Timestamp.fromDate(expiry), lastRedemptionId: id, activationId: id,
      activatedAt: license.activatedAt || Timestamp.fromMillis(now), renewedAt: Timestamp.fromMillis(now)}, {merge: true});
    tx.set(attemptRef, {windowStart: now, count: 0, lockedUntil: 0});
    tx.create(db.collection('adminAuditLogs').doc(), {actorUid: uid, action: 'license-key-redeemed', hotelId: bid,
      keyId: id, durationMonths: months, createdAt: Timestamp.fromMillis(now)});
    return {activated: true, businessId: bid, expiresAt: expiry.toISOString(), idempotent: false};
  });
}

/// Admin key list (newest first, 50 per page; pass `after` = last keyId).
async function listKeys(db, actor, input = {}) {
  requireAdmin(actor);
  const limit = input.limit ?? 50;
  if (!Number.isInteger(limit) || limit < 1 || limit > 100) throw Error('INVALID_LIMIT');
  let q = db.collection('licenseKeys').orderBy('createdAt', 'desc').limit(limit);
  if (input.after) {
    if (typeof input.after !== 'string' || !/^[a-f0-9]{64}$/.test(input.after)) throw Error('INVALID_CURSOR');
    const cursor = await db.doc(`licenseKeys/${input.after}`).get();
    if (!cursor.exists) throw Error('INVALID_CURSOR');
    q = q.startAfter(cursor);
  }
  const snap = await q.get();
  return {items: snap.docs.map(d => { const p = d.data(); return {keyId: d.id, hint: p.keyHint,
    status: p.disabled ? 'revoked' : p.status, durationMonths: p.durationMonths || 0,
    hotelId: p.businessId || p.reservedBusinessId || null, createdAt: p.createdAt?.toMillis() || null,
    redeemedAt: p.redeemedAt?.toMillis() || null, expiresAt: p.resultExpiresAt?.toMillis() || null,
    planId: p.planId || null, planLabel: p.planLabel || null, amount: p.amount || 0,
    paymentReceived: p.paymentReceived === true}; }),
    nextCursor: snap.size === limit ? snap.docs.at(-1).id : null};
}

/// Admin revokes an unused key.
async function revokeKey(db, actor, keyId) {
  requireAdmin(actor);
  if (typeof keyId !== 'string' || !/^[a-f0-9]{64}$/.test(keyId)) throw Error('INVALID_KEY');
  const ref = db.doc(`licenseKeys/${keyId}`);
  await db.runTransaction(async tx => {
    const key = await tx.get(ref);
    if (!key.exists || key.data().status !== 'issued') throw Error('KEY_NOT_UNUSED');
    tx.update(ref, {disabled: true, status: 'revoked', revokedAt: FieldValue.serverTimestamp(), revokedBy: actor.uid});
    tx.create(db.collection('adminAuditLogs').doc(), {actorUid: actor.uid, action: 'license-key-revoked', keyId,
      hotelId: key.data().reservedBusinessId || null, createdAt: FieldValue.serverTimestamp()});
  });
  return {revoked: true};
}

module.exports = {PLANS, planFor, normalizeKey, hashKey, issueKey, redeemKey, listKeys, revokeKey};
```

### Add to `functions/index.js`

```js
const {onCall, HttpsError} = require('firebase-functions/v2/https');
const {defineSecret} = require('firebase-functions/params');
const {getFirestore} = require('firebase-admin/firestore');
const keys = require('./license_keys');

// HMAC secret for keys. Changing it later makes all old keys invalid.
const licenseSecret = defineSecret('LICENSE_KEY_HMAC_SECRET');

function caller(request) {
  const phone = request.auth?.token?.phone_number || request.auth?.token?.email;
  if (!request.auth?.uid || !phone) throw new HttpsError('unauthenticated', 'Login required');
  return {uid: request.auth.uid, phone};
}
function adminActor(request) {
  // Only an Admin-SDK custom claim makes someone admin (see setup step 3).
  return {uid: request.auth?.uid, admin: request.auth?.token?.admin === true};
}
function callableError(error) {
  if (error instanceof HttpsError) return error;
  const denied = ['ADMIN_REQUIRED', 'OWNER_REQUIRED'].includes(error.message);
  return new HttpsError(denied ? 'permission-denied' : 'failed-precondition',
    error.message === 'ADMIN_REQUIRED' ? 'Administrator access required.' : error.message);
}
function adminCall(handler, secret = false) {
  return onCall({region: 'asia-south1', maxInstances: 5, ...(secret ? {secrets: [licenseSecret]} : {})},
    async request => {
      try { return await handler(getFirestore(), adminActor(request), request.data || {}, secret ? licenseSecret.value() : null); }
      catch (error) { throw callableError(error); }
    });
}

exports.adminIssueLicenseKey = adminCall(keys.issueKey, true);
exports.adminListLicenseKeys = adminCall(keys.listKeys);
exports.adminRevokeLicenseKey = adminCall((db, actor, input) => keys.revokeKey(db, actor, input.keyId));

exports.redeemLicenseKey = onCall({region: 'asia-south1', secrets: [licenseSecret], maxInstances: 5}, async request => {
  const {uid, phone} = caller(request);
  try {
    const result = await keys.redeemKey(getFirestore(), uid, phone, request.data?.key, licenseSecret.value());
    if (result.error) throw new HttpsError(
      result.error === 'rate-limited' ? 'resource-exhausted' : 'permission-denied',
      result.error === 'rate-limited'
        ? 'Too many attempts. Try again in 15 minutes.'
        : 'This key is invalid, already used, revoked, or assigned to another business.');
    return result;
  } catch (error) { throw callableError(error); }
});
```

### Callable contract

| Function | Who | Request `data` | Success |
|---|---|---|---|
| `adminIssueLicenseKey` | admin | `{planId: '1m'\|'3m'\|'6m'\|'12m', paymentReceived: true, requestId: '<24+ random hex>', hotelId?: '<businessId>'}` | `{key: 'HP-XXXX-…', keyId, durationMonths, planId, planLabel, amount, hotelId}` |
| `adminListLicenseKeys` | admin | `{limit?: 50, after?: '<keyId>'}` | `{items: [...], nextCursor}` |
| `adminRevokeLicenseKey` | admin | `{keyId}` | `{revoked: true}` (only unused keys) |
| `redeemLicenseKey` | owner | `{key: 'HP-XXXX-…'}` (dashes/spaces/lowercase OK) | `{activated: true, businessId, expiresAt: ISO, idempotent}` |

Errors: `permission-denied` (not admin / not owner / bad key),
`resource-exhausted` (5 wrong keys → wait 15 min), `failed-precondition`
(e.g. `PAYMENT_REQUIRED`, `INVALID_PLAN`, `LICENSE_MISSING`).

Write unit tests (Firestore emulator) for: trial created once, issue is
idempotent per `requestId`, redeem extends from trial end / current expiry,
same key twice = idempotent, used/revoked/other-business key refused,
5 wrong keys → lock, non-admin can't issue.

---

## 4. One-time setup (other Firebase project)

1. **Secret:** `firebase functions:secrets:set LICENSE_KEY_HMAC_SECRET --project <project-id>`
   — paste a long random value (e.g. output of `openssl rand -hex 32`).
   Keep it forever; changing it invalidates every issued key.
2. **Deploy:** functions + `firestore.rules` + `storage.rules`.
3. **Make the admin account** (one time, run locally with the project's
   service account or `gcloud auth application-default login`):

```js
// make_admin.js  →  node make_admin.js admin@example.com
const {initializeApp} = require('firebase-admin/app');
const {getAuth} = require('firebase-admin/auth');
initializeApp({projectId: '<project-id>'});
getAuth().getUserByEmail(process.argv[2])
  .then(u => getAuth().setCustomUserClaims(u.uid, {admin: true}))
  .then(() => console.log('admin claim set; sign out and in again'));
```

There is no admin signup. Only this claim grants admin access; a field in
Firestore does not.

---

## 5. Flutter app (owner side)

### Read the license and decide what the user can do

Read `businesses/{businessId}/settings/license` after login (and after a
redeem). Decide the state with this pure function — never create a trial on
the device:

```dart
enum LicenseView { missing, trial, expired, activated, unreadable }

LicenseView assessLicense({
  required bool readFailed,
  required bool documentExists,
  required DateTime now,
  DateTime? trialStart,
  DateTime? trialEndsAt,
  DateTime? expiresAt,
  bool activated = false,
  int trialDays = 10,
}) {
  if (readFailed) return LicenseView.unreadable;
  if (!documentExists) return LicenseView.missing;
  if (expiresAt != null && now.isBefore(expiresAt)) return LicenseView.activated;
  if (expiresAt != null || activated) return LicenseView.expired;
  final trialEnd = trialEndsAt ?? trialStart?.add(Duration(days: trialDays));
  if (trialEnd != null && now.isBefore(trialEnd)) return LicenseView.trial;
  if (trialEnd != null) return LicenseView.expired;
  return LicenseView.missing;
}
```

- `trial` / `activated` → full app.
- `expired` → app opens **read-only**: hide/disable add/edit/save, show a
  "Trial/License khatam. License key daalein. Purana data safe hai." banner
  with an **Enter key** button. (The rules block writes anyway.)
- `missing` / `unreadable` → show the message and a Retry; do not start a trial.

Show a banner while on trial: "Trial: 6 din 4 ghante baki" with a **Buy /
Enter key** button; when activated: "License 21 Feb 2027 tak".

### Enter key screen

```dart
Future<void> redeem(String key) async {
  final res = await FirebaseFunctions.instanceFor(region: 'asia-south1')
      .httpsCallable('redeemLicenseKey')
      .call({'key': key.trim()});
  final data = Map<String, dynamic>.from(res.data as Map);
  if (data['activated'] != true) throw Exception('Activation unsuccessful');
  // re-read settings/license and refresh the UI
}
```

On `FirebaseFunctionsException`: `resource-exhausted` → "Bahut attempts.
15 minute baad try karein."; otherwise show `error.message`. Never log or
save the key on the device.

Screen: one text field ("Paste the HP-… key from your administrator"),
**Activate** button with a loading state, a note "Validity is added to your
remaining trial or membership", and **Continue trial** while the trial is
still running.

---

## 6. Admin panel (web)

Admin logs in with email/password; the app checks
`(await user.getIdTokenResult()).claims['admin'] == true` before showing the
panel.

**Generate key dialog:**
- Plan cards: 1 month ₹1000, 3 months ₹2500, 6 months ₹5000, 12 months ₹10000
  (display only — the server's `PLANS` is the real price).
- Optional business picker (reserves the key for that business).
- Required checkbox "Payment received".
- Make `requestId` **once when the dialog opens** (24 random bytes, hex) and
  reuse it on retry, so a double-tap or network retry returns the same key:

```dart
String requestId() {
  final r = Random.secure();
  return List.generate(24, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}
// call('adminIssueLicenseKey', {'planId': '3m', 'paymentReceived': true,
//   'requestId': id, if (hotelId != null) 'hotelId': hotelId})
```

- Show the returned key with **Copy** and **Download** buttons and the note:
  "Copy or download this key now. It is not shown again." The list only
  shows the last 4 characters (`hint`).

**Keys list:** `adminListLicenseKeys` — plan, amount, status (issued /
redeemed / revoked), business, created, redeemed, expiry; **Revoke** on
unused keys (`adminRevokeLicenseKey`), "Load more" with `nextCursor`.

---

## 7. Checklist

- [ ] Trial is created only by the server at signup, once per business.
- [ ] `settings/license`, `licenseKeys`, `licenseAttempts` are not writable
      by any client (rules).
- [ ] Every data write in Firestore and Storage rules uses `isLicensedOwner`.
- [ ] `LICENSE_KEY_HMAC_SECRET` set; admin claim set on the admin account.
- [ ] Test: new signup gets 10 days; issue key → redeem → expiry =
      trial end + plan months; same key again does nothing; wrong key 5× →
      15-min lock; after expiry the app is read-only and data still visible.
