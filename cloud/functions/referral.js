const {randomInt} = require('node:crypto');
const {Timestamp, FieldValue} = require('firebase-admin/firestore');

// Refer & earn: every hotel has a short code. A new hotel that signs up with
// it counts as one referral; every `requiredInstalls` referrals give the
// referrer `rewardDays` free days. The super admin edits the scheme in
// appConfig/referral.
const DAY_MS = 24 * 60 * 60 * 1000;
const APPLY_WINDOW_MS = 7 * DAY_MS; // a new hotel may enter a code within 7 days
const TRIAL_FALLBACK_MS = 10 * DAY_MS;
const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const DEFAULTS = Object.freeze({
  enabled: true,
  requiredInstalls: 1,
  rewardDays: 30,
  newHotelBonusDays: 0,
  appLink: 'https://play.google.com/store/apps/details?id=com.hotelpro1.app',
  webLink: 'https://hotelpro.79folds.com',
});

function int(value, min, max, fallback) {
  const n = Number(value);
  return Number.isInteger(n) && n >= min && n <= max ? n : fallback;
}

async function loadScheme(db) {
  const snap = await db.doc('appConfig/referral').get();
  const d = snap.exists ? snap.data() : {};
  const text = (v, fallback) => (typeof v === 'string' && v.trim() ? v.trim() : fallback);
  return {
    enabled: d.enabled === undefined ? DEFAULTS.enabled : d.enabled === true,
    requiredInstalls: int(d.requiredInstalls, 1, 100, DEFAULTS.requiredInstalls),
    rewardDays: int(d.rewardDays, 1, 365, DEFAULTS.rewardDays),
    newHotelBonusDays: int(d.newHotelBonusDays, 0, 90, DEFAULTS.newHotelBonusDays),
    appLink: text(d.appLink, DEFAULTS.appLink),
    webLink: text(d.webLink, DEFAULTS.webLink),
    message: text(d.message, ''),
  };
}

function normalizeCode(raw) {
  if (typeof raw !== 'string') throw Error('INVALID_CODE');
  const code = raw.toUpperCase().replace(/[^A-Z0-9]/g, '');
  if (!/^[A-Z0-9]{4,12}$/.test(code)) throw Error('INVALID_CODE');
  return code;
}

function newCode() {
  let code = '';
  for (let i = 0; i < 6; i++) code += ALPHABET[randomInt(0, ALPHABET.length)];
  return code;
}

async function ownerHotel(db, uid) {
  const user = (await db.doc(`users/${uid}`).get()).data();
  const id = user?.businessId;
  if (typeof id !== 'string' || !id || id.includes('/')) throw Error('OWNER_REQUIRED');
  const biz = await db.doc(`businesses/${id}`).get();
  if (!biz.exists || biz.data().ownerUid !== uid || biz.data().enabled === false) throw Error('OWNER_REQUIRED');
  return {id, biz: biz.data()};
}

async function hotelName(db, id, biz) {
  const s = (await db.doc(`businesses/${id}/settings/hotel`).get()).data() || {};
  return String(s.hotel_name || biz?.businessName || 'Hotel').slice(0, 80);
}

// India-time month, e.g. "2026-12". One reward per hotel per month.
function istMonth(ms) {
  return new Date(ms + 330 * 60000).toISOString().slice(0, 7);
}
// First day of next India-time month, as epoch ms (midnight IST).
function nextMonthStart(ms) {
  const d = new Date(ms + 330 * 60000);
  return Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 1) - 330 * 60000;
}

function millis(value) {
  return value && typeof value.toMillis === 'function' ? value.toMillis() : 0;
}

// Adds free days on top of whatever is left (trial or paid), like a renewal.
function extendLicense(tx, licenseRef, license, days, now, reason) {
  const base = Math.max(now, millis(license.expiresAt),
    license.activated ? 0 : millis(license.trialEndsAt) || (millis(license.trialStart) + TRIAL_FALLBACK_MS));
  const expiry = base + days * DAY_MS;
  tx.set(licenseRef, {
    activated: true,
    expiresAt: Timestamp.fromMillis(expiry),
    ...(license.activated ? {} : {plan: 'referral', planLabel: 'Referral reward', activatedAt: Timestamp.fromMillis(now)}),
    referralDaysAdded: FieldValue.increment(days),
    lastReferralReward: {days, reason, at: Timestamp.fromMillis(now)},
  }, {merge: true});
  return expiry;
}

// Code for this hotel, created on first use.
async function ensureCode(db, id, uid) {
  const statsRef = db.doc(`referralStats/${id}`);
  const existing = (await statsRef.get()).data();
  if (existing?.code) return existing.code;
  for (let attempt = 0; attempt < 8; attempt++) {
    const code = newCode();
    const created = await db.runTransaction(async (tx) => {
      const [codeSnap, statsSnap] = await Promise.all([
        tx.get(db.doc(`referralCodes/${code}`)), tx.get(statsRef)]);
      if (statsSnap.data()?.code) return statsSnap.data().code;
      if (codeSnap.exists) return null;
      tx.create(db.doc(`referralCodes/${code}`), {businessId: id, ownerUid: uid, createdAt: FieldValue.serverTimestamp()});
      tx.set(statsRef, {code, count: 0, rewardsGiven: 0, createdAt: FieldValue.serverTimestamp()}, {merge: true});
      return code;
    });
    if (created) return created;
  }
  throw Error('CODE_UNAVAILABLE');
}

async function referralInfo(db, uid, now = Date.now()) {
  const scheme = await loadScheme(db);
  const {id, biz} = await ownerHotel(db, uid);
  const code = await ensureCode(db, id, uid);
  const stats = (await db.doc(`referralStats/${id}`).get()).data() || {};
  const joins = await db.collection(`referralStats/${id}/joins`).orderBy('at', 'desc').limit(30).get();
  const count = stats.count || 0;
  const created = millis(biz.createdAt);
  const month = istMonth(now);
  const locked = stats.lastRewardMonth === month;
  return {
    ...scheme,
    code,
    count,
    rewardsGiven: stats.rewardsGiven || 0,
    rewardDaysEarned: stats.rewardDaysEarned || 0,
    progress: locked ? scheme.requiredInstalls : (stats.monthKey === month ? stats.monthCount || 0 : 0),
    lockedUntil: locked ? nextMonthStart(now) : null,
    referredBy: stats.referredByHotel || null,
    canApply: scheme.enabled && !stats.referredBy && created > 0 && now - created < APPLY_WINDOW_MS,
    joins: joins.docs.map((d) => ({hotelName: d.get('hotelName') || 'Hotel', at: millis(d.get('at'))})),
  };
}

// Checks a code (dryRun) or records the caller's hotel as referred by it.
async function applyCode(db, uid, rawCode, {dryRun = false, now = Date.now()} = {}) {
  const scheme = await loadScheme(db);
  if (!scheme.enabled) throw Error('REFERRAL_OFF');
  const code = normalizeCode(rawCode);
  const codeSnap = await db.doc(`referralCodes/${code}`).get();
  if (!codeSnap.exists) throw Error('CODE_NOT_FOUND');
  const referrerId = codeSnap.get('businessId');
  const referrerBiz = (await db.doc(`businesses/${referrerId}`).get()).data();
  if (!referrerBiz || referrerBiz.enabled === false || referrerBiz.deletedAt) throw Error('CODE_NOT_FOUND');
  const referrerName = await hotelName(db, referrerId, referrerBiz);
  if (referrerBiz.ownerUid === uid) throw Error('OWN_CODE');
  const month = istMonth(now);
  const refStatsNow = (await db.doc(`referralStats/${referrerId}`).get()).data() || {};
  if (refStatsNow.lastRewardMonth === month) throw Error('CODE_PAUSED');
  if (dryRun) return {valid: true, hotelName: referrerName, bonusDays: scheme.newHotelBonusDays};

  const {id, biz} = await ownerHotel(db, uid);
  if (id === referrerId) throw Error('OWN_CODE');
  if (referrerBiz.phoneNumber && biz.phoneNumber && referrerBiz.phoneNumber === biz.phoneNumber) throw Error('OWN_CODE');
  const created = millis(biz.createdAt);
  if (!created || now - created >= APPLY_WINDOW_MS) throw Error('TOO_LATE');
  const myName = await hotelName(db, id, biz);

  return db.runTransaction(async (tx) => {
    const myStatsRef = db.doc(`referralStats/${id}`);
    const refStatsRef = db.doc(`referralStats/${referrerId}`);
    const refLicenseRef = db.doc(`businesses/${referrerId}/settings/license`);
    const myLicenseRef = db.doc(`businesses/${id}/settings/license`);
    const [myStats, refStats, refLicense, myLicense] = await Promise.all([
      tx.get(myStatsRef), tx.get(refStatsRef), tx.get(refLicenseRef), tx.get(myLicenseRef)]);
    if (myStats.data()?.referredBy) throw Error('ALREADY_REFERRED');
    const rs = refStats.data() || {};
    // Code rests for the rest of the month once its monthly reward is given.
    if (rs.lastRewardMonth === month) throw Error('CODE_PAUSED');
    const count = (rs.count || 0) + 1;
    const monthCount = (rs.monthKey === month ? rs.monthCount || 0 : 0) + 1;
    const given = rs.rewardsGiven || 0;
    let rewardDays = 0;
    if (monthCount >= scheme.requiredInstalls && refLicense.exists) {
      rewardDays = scheme.rewardDays;
      extendLicense(tx, refLicenseRef, refLicense.data(), rewardDays, now, 'referrals');
    }
    tx.set(refStatsRef, {
      count,
      monthKey: month,
      monthCount,
      ...(rewardDays ? {lastRewardMonth: month} : {}),
      rewardsGiven: given + (rewardDays ? 1 : 0),
      rewardDaysEarned: FieldValue.increment(rewardDays),
      hotelName: referrerName,
      updatedAt: Timestamp.fromMillis(now),
    }, {merge: true});
    tx.set(db.doc(`referralStats/${referrerId}/joins/${id}`), {
      businessId: id, hotelName: myName, at: Timestamp.fromMillis(now)});
    tx.set(myStatsRef, {
      referredBy: code, referredByBusinessId: referrerId, referredByHotel: referrerName,
      referredAt: Timestamp.fromMillis(now), hotelName: myName,
    }, {merge: true});
    const bonus = scheme.newHotelBonusDays > 0 && myLicense.exists ? scheme.newHotelBonusDays : 0;
    if (bonus) extendLicense(tx, myLicenseRef, myLicense.data(), bonus, now, 'joined-with-code');
    tx.create(db.collection('adminAuditLogs').doc(), {actorUid: uid, action: 'referral-applied',
      hotelId: id, referrerHotelId: referrerId, code, rewardDays, bonusDays: bonus,
      createdAt: Timestamp.fromMillis(now)});
    return {applied: true, hotelName: referrerName, bonusDays: bonus};
  });
}

const MESSAGES = {
  INVALID_CODE: 'Enter a valid referral code.',
  CODE_NOT_FOUND: 'This referral code was not found.',
  OWN_CODE: 'You cannot use your own referral code.',
  REFERRAL_OFF: 'Refer & earn is not available right now.',
  TOO_LATE: 'A referral code can be added only in the first 7 days.',
  CODE_PAUSED: 'This referral code has reached its limit for this month. Sign up without a code, or use it next month.',
  ALREADY_REFERRED: 'A referral code is already added for this hotel.',
  OWNER_REQUIRED: 'Hotel owner login required.',
};

module.exports = {referralInfo, applyCode, loadScheme, normalizeCode, extendLicense, MESSAGES, DEFAULTS};
