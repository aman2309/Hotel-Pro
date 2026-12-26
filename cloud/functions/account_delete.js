'use strict';

// Owner deletes their own account from Settings (Google Play requires this).
// A fresh OTP is needed, then the hotel, its photos and the login are removed.
const {FieldPath} = require('firebase-admin/firestore');
const smsOtp = require('./sms_otp');
const {removeHotel} = require('./admin_delete_hotel');

async function deleteDocs(db, query) {
  const docs = (await query.get()).docs;
  for (let i = 0; i < docs.length; i += 400) {
    const batch = db.batch();
    for (const doc of docs.slice(i, i + 400)) batch.delete(doc.ref);
    await batch.commit();
  }
}

// Usage counters are named {businessId}_{day}.
function byHotelPrefix(db, collection, id) {
  return db.collection(collection)
    .where(FieldPath.documentId(), '>=', `${id}_`)
    .where(FieldPath.documentId(), '<', `${id}_\uf8ff`);
}

// Records about the hotel that are kept outside businesses/{id}.
async function removeHotelTraces(db, id) {
  const statsRef = db.doc(`referralStats/${id}`);
  const referrer = (await statsRef.get()).data()?.referredByBusinessId;
  if (typeof referrer === 'string' && referrer && !referrer.includes('/')) {
    await db.doc(`referralStats/${referrer}/joins/${id}`).delete();
  }
  const referred = await db.collection('referralStats').where('referredByBusinessId', '==', id).get();
  for (const doc of referred.docs) await doc.ref.update({referredByHotel: 'Hotel'});
  await db.recursiveDelete(statsRef);
  await deleteDocs(db, db.collection('referralCodes').where('businessId', '==', id));
  await deleteDocs(db, byHotelPrefix(db, 'aiUsage', id));
  await deleteDocs(db, byHotelPrefix(db, 'ocrUsage', id));
}

// Email logins this hotel used before it moved to the mobile login.
async function removeOldLogins(db, auth, uids) {
  for (const uid of uids) {
    if (typeof uid !== 'string' || !uid) continue;
    if ((await db.doc(`users/${uid}`).get()).exists) continue; // has another hotel
    try {
      const old = await auth.getUser(uid);
      if (!old.phoneNumber && old.customClaims?.admin !== true) await auth.deleteUser(uid);
    } catch (error) {
      if (error?.code !== 'auth/user-not-found') throw error;
    }
  }
}

async function deleteOwnAccount({db, auth, uid, phone, code, confirm, deletePhotos, now = Date.now()}) {
  if (!uid || !phone) return {error: 'mobile-login-required'};
  if (confirm !== 'DELETE') return {error: 'not-confirmed'};
  const user = await auth.getUser(uid);
  // The super admin login is never removed from the hotel app.
  if (user.customClaims?.admin === true) return {error: 'admin-account'};
  const checked = await smsOtp.checkLoginOtp({db, mobile: phone, code, now});
  if (checked.error) return checked;

  const id = (await db.doc(`users/${uid}`).get()).data()?.businessId;
  if (typeof id === 'string' && id && !id.includes('/')) {
    const biz = (await db.doc(`businesses/${id}`).get()).data();
    // ownerUid is already empty when an earlier attempt stopped half way.
    if (biz && biz.ownerUid !== uid && !(biz.ownerUid === null && biz.deletingAt)) {
      return {error: 'not-owner'};
    }
    await removeHotelTraces(db, id);
    await removeHotel(db, id, deletePhotos, {actorUid: uid, action: 'hotel-deleted-by-owner'});
    await removeOldLogins(db, auth, (biz?.previousOwnerUids || []).filter((old) => old !== uid));
  }
  await Promise.all([
    db.doc(`users/${uid}`).delete(),
    db.doc(`licenseAttempts/${uid}`).delete(),
    db.collection(smsOtp.OTP_COLLECTION).doc(smsOtp.normalizeMobile(phone)).delete(),
  ]);
  await auth.deleteUser(uid);
  return {deleted: true};
}

module.exports = {deleteOwnAccount};
