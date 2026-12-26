const {onCall, HttpsError} = require('firebase-functions/v2/https');
const {defineSecret} = require('firebase-functions/params');
const {initializeApp} = require('firebase-admin/app');
const {getFirestore} = require('firebase-admin/firestore');
const {getAuth} = require('firebase-admin/auth');
const {activateLicense} = require('./license');
const {provisionHotel} = require('./onboarding');
initializeApp();
const pinSecret = defineSecret('HOTELPRO_PIN_HMAC_KEY');

function caller(request) {
  if (!request.auth?.uid || !(request.auth.token.email || request.auth.token.phone_number)) {
    throw new HttpsError('unauthenticated', 'Login required');
  }
  return {uid: request.auth.uid, phone: request.auth.token.email || request.auth.token.phone_number};
}

exports.redeemHotelPin = onCall({region: 'asia-south1', secrets: [pinSecret], maxInstances: 5}, async (request) => {
  const {uid, phone} = caller(request);
  if (typeof request.data?.pin !== 'string' || !/^\d{8}$/.test(request.data.pin)) {
    throw new HttpsError('invalid-argument', '8 digit PIN required');
  }
  let result;
  try {
    result = await activateLicense(getFirestore(), uid, phone, request.data.pin, pinSecret.value());
  } catch {
    throw new HttpsError('failed-precondition', 'Hotel setup needs review');
  }
  if (result.error) {
    throw new HttpsError(
      result.error === 'rate-limited' ? 'resource-exhausted' : 'permission-denied',
      'Activation unsuccessful. Try later or contact the seller.',
    );
  }
  return {activated: result.activated, businessId: result.businessId, expiresAt: result.expiresAt, idempotent: result.idempotent === true};
});

exports.provisionHotel = onCall({region: 'asia-south1', maxInstances: 5}, async (request) => {
  const {uid, phone} = caller(request);
  try {
    const result = await provisionHotel(getFirestore(), uid, phone);
    return {provisioned: result.provisioned, businessId: result.businessId, roomsAdded: result.roomsAdded, reason: result.reason};
  } catch {
    throw new HttpsError('failed-precondition', 'Hotel setup needs review');
  }
});

// Retain the callable name for installed apps; setup v3 seeds the standard
// twelve-room template once for a new hotel. Existing hotels are unchanged.
exports.initializeEmptyHotel = onCall({region: 'asia-south1', maxInstances: 5}, async (request) => {
  const {uid, phone} = caller(request);
  try {
    const result = await provisionHotel(getFirestore(), uid, phone);
    return {...result, setupVersion: 3};
  } catch {
    throw new HttpsError('failed-precondition', 'Hotel setup needs review');
  }
});

// Hotel owner login: OTP by SMS through the DLT gateway, then a custom token.
const smsOtp = require('./sms_otp');
const OTP_ERRORS = {
  'invalid-mobile': ['invalid-argument', 'Enter a valid 10-digit mobile number.'],
  'cooldown': ['resource-exhausted', 'Please wait before requesting another OTP.'],
  'daily-limit': ['resource-exhausted', 'Too many OTP requests today. Try again tomorrow.'],
  'sms-failed': ['unavailable', 'Could not send the OTP SMS. Please try again.'],
  'invalid-code': ['invalid-argument', 'Incorrect OTP. Please try again.'],
  'expired': ['deadline-exceeded', 'OTP expired. Please resend OTP.'],
  'too-many-attempts': ['resource-exhausted', 'Too many wrong attempts. Please resend OTP.'],
  'user-disabled': ['permission-denied', 'This account is disabled. Please contact support.'],
};
function otpError(result) {
  const [code, message] = OTP_ERRORS[result.error] || ['internal', 'Could not complete OTP login.'];
  return new HttpsError(code, message, {reason: result.error, retryAfter: result.retryAfter ?? null,
    remaining: result.remaining ?? null, gateway: result.gateway ?? null});
}
// Full Authorization header value for the SMS gateway, e.g. "Bearer <key>".
// Set with: firebase functions:secrets:set SMS_GATEWAY_AUTH
const smsGatewayAuth = defineSecret('SMS_GATEWAY_AUTH');
exports.sendLoginOtp = onCall({region: 'asia-south1', maxInstances: 10, secrets: [smsGatewayAuth]}, async (request) => {
  const result = await smsOtp.sendLoginOtp({
    db: getFirestore(), mobile: request.data?.mobile, ip: request.rawRequest?.ip,
    sendSms: (message) => smsOtp.sendSmsViaGateway(message, fetch, smsGatewayAuth.value()),
  });
  if (result.error) throw otpError(result);
  return result;
});
exports.verifyLoginOtp = onCall({region: 'asia-south1', maxInstances: 10}, async (request) => {
  let result;
  try {
    result = await smsOtp.verifyLoginOtp({db: getFirestore(), auth: getAuth(), mobile: request.data?.mobile, code: request.data?.code});
  } catch (error) {
    // Custom tokens need the functions service account to hold
    // "Service Account Token Creator" (iam.serviceAccounts.signBlob).
    console.error('verifyLoginOtp failed', {code: error?.code, message: error?.message});
    throw new HttpsError('failed-precondition', 'Login setup is incomplete on the server. Please contact support.');
  }
  if (result.error) throw otpError(result);
  return {token: result.token, isNewUser: result.isNewUser};
});

// Email-era hotels move to the owner's OTP login when the saved mobile matches.
const {claimHotelByPhone} = require('./phone_claim');
exports.claimHotelByPhone = onCall({region: 'asia-south1', maxInstances: 5}, async (request) => {
  const uid = request.auth?.uid;
  const phone = request.auth?.token?.phone_number;
  if (!uid || !phone) throw new HttpsError('unauthenticated', 'Mobile login required');
  // The review login has a known code, so it must never take over a real hotel.
  if (phone === `+91${smsOtp.REVIEW_MOBILE}`) return {claimed: false, reason: 'review-login', businessId: null};
  try {
    const result = await claimHotelByPhone(getFirestore(), uid, phone, async (ownerUid) => {
      try {
        return await getAuth().getUser(ownerUid);
      } catch (error) {
        if (error?.code === 'auth/user-not-found') return null;
        throw error;
      }
    });
    return {claimed: result.claimed, reason: result.reason, businessId: result.claimed ? result.businessId : null};
  } catch {
    throw new HttpsError('failed-precondition', 'Hotel lookup needs review');
  }
});

// The future admin panel uses the same Firebase project and hotel documents.
// Only an Admin SDK-issued custom claim grants access; a profile role does not.
const hotelAdmin = require('./admin');
function adminActor(request) {
  return {uid: request.auth?.uid, admin: request.auth?.token?.admin === true};
}
exports.adminListHotels = onCall({region: 'asia-south1', maxInstances: 5}, async request => {
  try { return await hotelAdmin.listHotels(getFirestore(), adminActor(request), request.data || {}); }
  catch (error) { throw new HttpsError(error.message === 'ADMIN_REQUIRED' ? 'permission-denied' : 'invalid-argument', 'Admin hotel lookup failed'); }
});
exports.adminSetHotelEnabled = onCall({region: 'asia-south1', maxInstances: 5}, async request => {
  try { return await hotelAdmin.setHotelEnabled(getFirestore(), adminActor(request), request.data?.hotelId, request.data?.enabled); }
  catch (error) { throw new HttpsError(error.message === 'ADMIN_REQUIRED' ? 'permission-denied' : 'invalid-argument', 'Admin hotel update failed'); }
});

const keys = require('./license_keys');
const adminData = require('./admin_data');
function callableError(error) {
  if(error instanceof HttpsError) return error;
  const denied=['ADMIN_REQUIRED','OWNER_REQUIRED'].includes(error.message);
  return new HttpsError(denied?'permission-denied':'failed-precondition',
    error.message === 'ADMIN_REQUIRED' ? 'Administrator access required.' : error.message);
}
function adminCall(handler, secret = false) {
  return onCall({region:'asia-south1',maxInstances:5,...(secret?{secrets:[pinSecret]}:{})},async request=>{
    try {return await handler(getFirestore(),adminActor(request),request.data||{},secret?pinSecret.value():null);}
    catch(error){throw callableError(error);}
  });
}
const {deleteHotel} = require('./admin_delete_hotel');
const {getStorage} = require('firebase-admin/storage');
exports.adminDeleteHotel = onCall({region: 'asia-south1', maxInstances: 5, timeoutSeconds: 540}, async request => {
  try {
    return await deleteHotel(getFirestore(), adminActor(request), request.data, prefix =>
      getStorage().bucket('yankees-hotel-pro.firebasestorage.app').deleteFiles({prefix, force: true}));
  } catch (error) {
    throw callableError(error);
  }
});
// The owner deletes their own hotel and login (Settings > Delete account).
const {deleteOwnAccount} = require('./account_delete');
const DELETE_ERRORS = {
  'mobile-login-required': 'Sign in with your mobile number to delete the account.',
  'not-confirmed': 'Type DELETE to confirm.',
  'admin-account': 'This login cannot be deleted from the app.',
  'not-owner': 'Only the hotel owner can delete this account.',
};
exports.deleteMyAccount = onCall({region: 'asia-south1', maxInstances: 5, timeoutSeconds: 540}, async request => {
  let result;
  try {
    result = await deleteOwnAccount({
      db: getFirestore(), auth: getAuth(), uid: request.auth?.uid,
      phone: request.auth?.token?.phone_number, code: request.data?.code, confirm: request.data?.confirm,
      deletePhotos: prefix => getStorage().bucket('yankees-hotel-pro.firebasestorage.app').deleteFiles({prefix, force: true}),
    });
  } catch (error) {
    console.error('deleteMyAccount failed', {uid: request.auth?.uid, message: error?.message});
    throw new HttpsError('failed-precondition',
      'Could not finish deleting. Request a new OTP and try again, or contact us.');
  }
  if (result.error) {
    if (DELETE_ERRORS[result.error]) throw new HttpsError('failed-precondition', DELETE_ERRORS[result.error]);
    throw otpError(result);
  }
  return result;
});
exports.adminListHotelsV2=adminCall(adminData.listHotels);
exports.adminHotelDetails=adminCall(adminData.hotelDetails);
exports.adminHotelRecords=adminCall(adminData.records);
exports.adminAuditLog=adminCall(adminData.audit);
exports.adminIssueLicenseKey=adminCall(keys.issueKey,true);
exports.adminListLicenseKeys=adminCall(keys.listKeys);
exports.adminRevokeLicenseKey=adminCall((db,actor,input)=>keys.revokeKey(db,actor,input.keyId));
exports.adminLicenseRevenue=adminCall((db,actor,input)=>keys.revenue(db,actor,input));
exports.redeemHotelLicenseKey=onCall({region:'asia-south1',secrets:[pinSecret],maxInstances:5},async request=>{
  const {uid,phone}=caller(request);
  try {
    const result=await keys.redeemKey(getFirestore(),uid,phone,request.data?.key,pinSecret.value());
    if(result.error) throw new HttpsError(result.error==='rate-limited'?'resource-exhausted':'permission-denied',
      result.error==='rate-limited'?'Too many attempts. Try again in 15 minutes.':'This key is invalid, already used, revoked, or assigned to another hotel.');
    return result;
  } catch(error) {throw callableError(error);}
});

// Guest ID photos for the web app (avoids needing a Storage bucket CORS rule).
const guestPhoto = require('./guest_photo');
exports.getGuestPhoto = onCall({region: 'asia-south1', maxInstances: 10, memory: '512MiB'}, async request => {
  const result = await guestPhoto.readGuestPhoto({
    db: getFirestore(),
    bucket: getStorage().bucket('yankees-hotel-pro.firebasestorage.app'),
    uid: request.auth?.uid,
    isAdmin: request.auth?.token?.admin === true,
    path: request.data?.path,
  });
  if (result.error) {
    // An empty path is the app's warm-up ping; don't log it as a failure.
    if (request.data?.path) console.warn('getGuestPhoto failed', {reason: result.error, path: request.data.path});
    throw new HttpsError(result.error, 'Photo is not available');
  }
  return result;
});

// Saved guest details + both ID photos for a mobile number (booking form).
exports.lookupGuest = onCall({region: 'asia-south1', maxInstances: 10, memory: '512MiB'}, async request => {
  const result = await guestPhoto.lookupGuestByMobile({
    db: getFirestore(),
    bucket: getStorage().bucket('yankees-hotel-pro.firebasestorage.app'),
    uid: request.auth?.uid,
    isAdmin: request.auth?.token?.admin === true,
    businessId: request.data?.businessId,
    mobile: request.data?.mobile,
  });
  if (result.error) {
    if (request.data?.mobile) console.warn('lookupGuest failed', {reason: result.error});
    throw new HttpsError(result.error, 'Guest lookup failed');
  }
  return result;
});

// Push notification to the hotel's devices when a room's status changes.
const {onDocumentWritten} = require('firebase-functions/v2/firestore');
const {getMessaging} = require('firebase-admin/messaging');
const roomNotifications = require('./room_notifications');
exports.notifyRoomChange = onDocumentWritten(
  {document: 'businesses/{businessId}/rooms/{roomId}', region: 'asia-south1', maxInstances: 10, retry: false},
  async (event) => {
    const change = roomNotifications.describeRoomChange(
      event.data?.before?.data() || null, event.data?.after?.data() || null);
    if (!change) return;
    try {
      await roomNotifications.notifyBusinessDevices({
        db: getFirestore(), messaging: getMessaging(),
        businessId: event.params.businessId, roomId: event.params.roomId, change,
      });
    } catch (error) {
      console.error('Room notification failed', {businessId: event.params.businessId,
        roomId: event.params.roomId, error: String(error)});
    }
  });

// Web app ID photo reading (Google Cloud Vision). Android reads on the phone.
const idCardVision = require('./id_card_vision');
exports.readIdCard = onCall({region: 'asia-south1', maxInstances: 10, memory: '512MiB'}, async (request) => {
  const result = await idCardVision.readIdCardText({
    db: getFirestore(),
    uid: request.auth?.uid,
    businessId: request.data?.businessId,
    image: request.data?.image,
  });
  if (result.error) {
    const message = result.error === 'resource-exhausted'
      ? 'Daily ID reading limit reached. Enter details manually.'
      : 'Could not read the ID photo.';
    throw new HttpsError(result.error, message);
  }
  return {text: result.text};
});

// Refer & earn: hotel code, progress, and applying a friend's code.
const referral = require('./referral');
function referralError(error) {
  const message = referral.MESSAGES[error.message];
  if (!message) {
    console.error('referral failed', error);
    return new HttpsError('internal', 'Could not complete referral. Try again.');
  }
  return new HttpsError(error.message === 'OWNER_REQUIRED' ? 'permission-denied' : 'failed-precondition', message);
}
exports.getReferralInfo = onCall({region: 'asia-south1', maxInstances: 10}, async (request) => {
  const {uid} = caller(request);
  try { return await referral.referralInfo(getFirestore(), uid); }
  catch (error) { throw referralError(error); }
});
exports.applyReferralCode = onCall({region: 'asia-south1', maxInstances: 10}, async (request) => {
  const {uid} = caller(request);
  try {
    return await referral.applyCode(getFirestore(), uid, request.data?.code, {dryRun: request.data?.dryRun === true});
  } catch (error) { throw referralError(error); }
});

// "Ask AI" about the hotel's own data (OpenAI; key kept in Secret Manager).
const openAiKey = defineSecret('OPENAI_API_KEY');
const hotelAi = require('./hotel_ai');
exports.askHotelAi = onCall({region: 'asia-south1', maxInstances: 10, memory: '512MiB', timeoutSeconds: 120,
  secrets: [openAiKey]}, async (request) => {
  const result = await hotelAi.askHotelAi({
    db: getFirestore(), uid: request.auth?.uid, businessId: request.data?.businessId,
    question: request.data?.question, history: request.data?.history, apiKey: openAiKey.value(),
  });
  if (result.error) {
    const messages = {
      'resource-exhausted': `Today's limit of ${hotelAi.DAILY_LIMIT} questions is used. Try again tomorrow.`,
      'unavailable': 'AI is busy right now. Try again in a minute.',
      'permission-denied': 'Hotel owner login required.',
      'invalid-argument': 'Please type a shorter question.',
    };
    throw new HttpsError(result.error, messages[result.error] || 'Could not get an answer. Try again.');
  }
  return result;
});
