# Prompt — add SMS OTP login to another app

**How to use:** fill the 5 values in "Project details" below, then paste this
whole file into Claude Code inside the other project. Nothing else is needed.

---

You are adding mobile-number OTP login to this Flutter + Firebase project.
Implement it exactly as specified below. It is a proven production system
(server-generated 4-digit OTP → DLT SMS gateway → server verify → Firebase
custom token). Do not use Firebase Phone Auth or reCAPTCHA for this.

## Project details (I filled these)

- App name shown to users: `<e.g. Hostel Pro>`
- Firebase project id: `<e.g. yankees-hostel-pro>`
- Functions folder and codebase name (if any): `<e.g. functions / "hostel">`
- SMS text and DLT template id: `<same as section 1 below, OR my new registered template + its id>`
- After login, where the user's data lives: `<e.g. users/{uid} + businesses/{businessId}>`

## What to build

1. **Server (Cloud Functions, Node 22, v2, region `asia-south1`):**
   `functions/sms_otp.js` and the two callables `sendLoginOtp` (also used
   for resend) and `verifyLoginOtp` in `functions/index.js`, using the code
   in section 3 as-is. Only change the SMS text / template id if I gave a
   new one above. Add unit tests with a fake Firestore and mocked SMS
   sender (never send a real SMS in tests).
2. **App (Flutter, Android + web):**
   - Login and Signup both use mobile number + OTP. Remove all password
     fields. `+91` is a fixed, non-editable prefix; field accepts exactly
     10 digits starting 6–9.
   - Signup keeps its information fields; after OTP verify the user is
     signed in directly and the signup info is saved.
   - OTP screen: 4 boxes, auto-verify on the 4th digit, paste works,
     keyboard OTP suggestion (`AutofillHints.oneTimeCode`), Android SMS
     User Consent autofill (`smart_auth`), Resend button with a visible
     30-second countdown, "Change number" link.
   - Show the server's error messages as-is (they are user friendly), and
     "attempts left" / "wait N seconds" from `details`.
   - Loading state on every button; never an endless spinner (timeouts).
   - All texts in English and Hindi if the app supports both languages.
3. **Security:** Firestore rules must not let clients read or write
   `loginOtps` or `loginOtpIps`. The gateway key is only a Firebase secret
   (`SMS_GATEWAY_AUTH`) — never in code, git, logs or chat.
4. **Keep** any existing user/business data model. If users currently log
   in some other way, map an existing account to the same `+91` phone user
   so nobody loses data — ask me before changing how accounts are linked.

## Rules for you

- Don't ask me for the gateway key; I set the secret myself (section 4).
- Don't deploy without my explicit OK. When I say deploy, deploy only the
  two functions (and rules if changed), with `--project <id>`.
- When done, give me a 3-line summary plus the one-time setup steps from
  section 4 that I still have to do, and how to test on a real phone.

---

## 1. The SMS gateway API

- **URL:** `POST http://165.101.248.69/api/v1/sms/mt`
- **Headers:**
  - `Content-Type: application/json`
  - `Authorization: <gateway key>` — the gateway rejects calls without it.
    Store the full header value in a Firebase secret (step 4), never in code.
- **Body:**

```json
{
  "senderId": "NCDMPL",
  "dcs": 0,
  "peId": "1402491070000048262",
  "text": "Your OTP for Hotel Pro login is {#num#} Valid for 2 minutes only. Do not share this OTP with anyone for security reasons. NCDM",
  "dltTemplateId": "1477179455315438973",
  "messageId": "<unique id for every request>",
  "numbers": ["9977243008"]
}
```

- `{#num#}` is replaced by the 4-digit OTP. **Nothing else in `text` may
  change** — it must match the registered DLT template character for
  character, or the SMS is rejected.
- `numbers`: 10-digit Indian mobile, no `+91`.
- `messageId`: new random id per request.
- **Success response:** `{"code":"200","message":"[{\"number\":\"9977243008\",\"messageId\":\"jndakjbk\"}]"}`.
  Treat anything other than `code` = `"200"` as a failed send.

> **Other app's SMS text:** the template above says "Hotel Pro login".
> If the other app needs different wording (its own app name), register a
> new DLT template with the SMS provider first, and use that new
> `dltTemplateId` and its exact text. `senderId` and `peId` stay the same
> if it is the same company (entity). Using the Hotel Pro template as-is
> works, but users will see "Hotel Pro" in the SMS.

---

## 2. Rules the server enforces

| Rule | Value |
|---|---|
| OTP length | 4 digits, `crypto.randomInt` |
| Valid for | 2 minutes (matches the SMS text) |
| Stored as | salted SHA-256 hash only, in Firestore `loginOtps/{mobile}` |
| Wrong attempts | max 5, then the OTP is wiped and must be resent |
| Resend | same function; new OTP, old one stops working |
| Resend cooldown | 30 seconds |
| Daily limit | 10 SMS per number, 40 per IP (IST day) |
| Use | one time only; wiped after a correct verify |
| Mobile format | `^[6-9]\d{9}$` (accepts `91XXXXXXXXXX` too) |

`loginOtps` and `loginOtpIps` are written only by the Admin SDK. Firestore
rules must **not** allow clients to read or write them (default deny is fine).

---

## 3. Cloud Functions (Node 22, firebase-functions v2, region `asia-south1`)

### `functions/sms_otp.js`

```js
'use strict';
const crypto = require('node:crypto');

const SMS_URL = 'http://165.101.248.69/api/v1/sms/mt';
const SENDER_ID = 'NCDMPL';
const PE_ID = '1402491070000048262';
const DLT_TEMPLATE_ID = '1477179455315438973'; // change if the other app has its own template
// Must match the registered DLT template exactly, or the SMS is rejected.
const TEMPLATE = 'Your OTP for Hotel Pro login is {#num#} Valid for 2 minutes only. Do not share this OTP with anyone for security reasons. NCDM';

const OTP_TTL_MS = 2 * 60 * 1000;
const RESEND_COOLDOWN_MS = 30 * 1000;
const MAX_VERIFY_ATTEMPTS = 5;
const DAILY_SENDS_PER_NUMBER = 10;
const DAILY_SENDS_PER_IP = 40;
const OTP_COLLECTION = 'loginOtps';
const IP_COLLECTION = 'loginOtpIps';

function normalizeMobile(value) {
  const digits = typeof value === 'string' ? value.replace(/\D/g, '') : '';
  const ten = digits.length === 12 && digits.startsWith('91') ? digits.slice(2) : digits;
  return /^[6-9]\d{9}$/.test(ten) ? ten : null;
}
function istDay(now) {
  return new Date(now + 5.5 * 60 * 60 * 1000).toISOString().slice(0, 10);
}
function hashCode(salt, code) {
  return crypto.createHash('sha256').update(`${salt}:${code}`).digest('hex');
}
function randomCode() {
  return String(crypto.randomInt(0, 10000)).padStart(4, '0');
}
function smsText(code) {
  return TEMPLATE.replace('{#num#}', code);
}

async function sendSmsViaGateway({mobile, text, messageId}, fetchImpl = fetch, authorization = '') {
  const headers = {'Content-Type': 'application/json'};
  if (authorization) headers.Authorization = authorization;
  const response = await fetchImpl(SMS_URL, {
    method: 'POST',
    headers,
    body: JSON.stringify({
      senderId: SENDER_ID, dcs: 0, peId: PE_ID, text,
      dltTemplateId: DLT_TEMPLATE_ID, messageId, numbers: [mobile],
    }),
    signal: AbortSignal.timeout(15000),
  });
  let body = null;
  try { body = await response.json(); } catch { body = null; }
  if (!body || String(body.code) !== '200') {
    throw Error(`SMS gateway rejected the message: HTTP ${response.status} ${JSON.stringify(body)}`);
  }
  return body;
}

async function sendLoginOtp({db, mobile: rawMobile, ip, now = Date.now(), sendSms, makeCode = randomCode}) {
  const mobile = normalizeMobile(rawMobile);
  if (!mobile) return {error: 'invalid-mobile'};
  const day = istDay(now);
  const ref = db.collection(OTP_COLLECTION).doc(mobile);
  const ipRef = ip
    ? db.collection(IP_COLLECTION).doc(crypto.createHash('sha256').update(String(ip)).digest('hex'))
    : null;
  const code = makeCode();
  const salt = crypto.randomBytes(16).toString('hex');
  const messageId = crypto.randomBytes(8).toString('hex');

  const reserved = await db.runTransaction(async (tx) => {
    const [snap, ipSnap] = await Promise.all([tx.get(ref), ipRef ? tx.get(ipRef) : null]);
    const data = snap.data() || {};
    const lastSentAt = data.lastSentAt || 0;
    if (now - lastSentAt < RESEND_COOLDOWN_MS) {
      return {error: 'cooldown', retryAfter: Math.ceil((RESEND_COOLDOWN_MS - (now - lastSentAt)) / 1000)};
    }
    const dayCount = data.day === day ? data.dayCount || 0 : 0;
    if (dayCount >= DAILY_SENDS_PER_NUMBER) return {error: 'daily-limit'};
    const ipData = ipSnap?.data() || {};
    const ipCount = ipData.day === day ? ipData.count || 0 : 0;
    if (ipRef && ipCount >= DAILY_SENDS_PER_IP) return {error: 'daily-limit'};
    tx.set(ref, {
      hash: hashCode(salt, code), salt, expiresAt: now + OTP_TTL_MS, attempts: 0,
      lastSentAt: now, day, dayCount: dayCount + 1, messageId,
    });
    if (ipRef) tx.set(ipRef, {day, count: ipCount + 1});
    return {ok: true};
  });
  if (reserved.error) return reserved;

  try {
    await sendSms({mobile, text: smsText(code), messageId});
  } catch (error) {
    console.error('Login OTP SMS failed', {mobileEnding: mobile.slice(-4), error: String(error)});
    // The code never reached the user: invalidate it and allow an immediate retry.
    await ref.set({hash: null, salt: null, lastSentAt: 0}, {merge: true});
    return {error: 'sms-failed', gateway: String(error?.message || error).slice(0, 300)};
  }
  return {sent: true, resendAfter: RESEND_COOLDOWN_MS / 1000, expiresIn: OTP_TTL_MS / 1000};
}

async function verifyLoginOtp({db, auth, mobile: rawMobile, code, now = Date.now()}) {
  const mobile = normalizeMobile(rawMobile);
  if (!mobile) return {error: 'invalid-mobile'};
  if (typeof code !== 'string' || !/^\d{4}$/.test(code)) return {error: 'invalid-code', remaining: null};
  const ref = db.collection(OTP_COLLECTION).doc(mobile);

  const checked = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const data = snap.data();
    if (!data || !data.hash || !data.salt) return {error: 'expired'};
    if (now > data.expiresAt) {
      tx.set(ref, {hash: null, salt: null}, {merge: true});
      return {error: 'expired'};
    }
    const attempts = data.attempts || 0;
    if (attempts >= MAX_VERIFY_ATTEMPTS) return {error: 'too-many-attempts'};
    const expected = Buffer.from(data.hash, 'hex');
    const actual = Buffer.from(hashCode(data.salt, code), 'hex');
    if (expected.length !== actual.length || !crypto.timingSafeEqual(expected, actual)) {
      const used = attempts + 1;
      if (used >= MAX_VERIFY_ATTEMPTS) {
        tx.set(ref, {attempts: used, hash: null, salt: null}, {merge: true});
        return {error: 'too-many-attempts'};
      }
      tx.set(ref, {attempts: used}, {merge: true});
      return {error: 'invalid-code', remaining: MAX_VERIFY_ATTEMPTS - used};
    }
    tx.set(ref, {hash: null, salt: null, verifiedAt: now}, {merge: true}); // one use only
    return {ok: true};
  });
  if (checked.error) return checked;

  // Same Firebase user for the same number every time (existing +91 users keep their uid).
  const phoneNumber = `+91${mobile}`;
  let user;
  let isNewUser = false;
  try {
    user = await auth.getUserByPhoneNumber(phoneNumber);
  } catch (error) {
    if (error?.code !== 'auth/user-not-found') throw error;
    user = await auth.createUser({phoneNumber});
    isNewUser = true;
  }
  if (user.disabled) return {error: 'user-disabled'};
  const token = await auth.createCustomToken(user.uid);
  return {token, isNewUser};
}

module.exports = {sendLoginOtp, verifyLoginOtp, sendSmsViaGateway, normalizeMobile, smsText};
```

### Add to `functions/index.js`

```js
const {onCall, HttpsError} = require('firebase-functions/v2/https');
const {defineSecret} = require('firebase-functions/params');
const {initializeApp} = require('firebase-admin/app');
const {getFirestore} = require('firebase-admin/firestore');
const {getAuth} = require('firebase-admin/auth');
initializeApp(); // skip if index.js already calls it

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
// Full Authorization header value for the SMS gateway.
const smsGatewayAuth = defineSecret('SMS_GATEWAY_AUTH');

exports.sendLoginOtp = onCall({region: 'asia-south1', maxInstances: 10, secrets: [smsGatewayAuth]}, async (request) => {
  const result = await smsOtp.sendLoginOtp({
    db: getFirestore(), mobile: request.data?.mobile, ip: request.rawRequest?.ip,
    sendSms: (message) => smsOtp.sendSmsViaGateway(message, fetch, smsGatewayAuth.value()),
  });
  if (result.error) throw otpError(result);
  return result; // {sent, resendAfter: 30, expiresIn: 120}
});

exports.verifyLoginOtp = onCall({region: 'asia-south1', maxInstances: 10}, async (request) => {
  let result;
  try {
    result = await smsOtp.verifyLoginOtp({db: getFirestore(), auth: getAuth(),
      mobile: request.data?.mobile, code: request.data?.code});
  } catch (error) {
    // Usually: functions service account lacks "Service Account Token Creator".
    console.error('verifyLoginOtp failed', {code: error?.code, message: error?.message});
    throw new HttpsError('failed-precondition', 'Login setup is incomplete on the server. Please contact support.');
  }
  if (result.error) throw otpError(result);
  return {token: result.token, isNewUser: result.isNewUser};
});
```

### Callable contract (what the app sends / gets back)

| Function | Request `data` | Success | Error `details.reason` |
|---|---|---|---|
| `sendLoginOtp` (also resend) | `{"mobile": "9977243008"}` | `{"sent": true, "resendAfter": 30, "expiresIn": 120}` | `invalid-mobile`, `cooldown` (+`retryAfter` sec), `daily-limit`, `sms-failed` |
| `verifyLoginOtp` | `{"mobile": "9977243008", "code": "1234"}` | `{"token": "<custom token>", "isNewUser": false}` | `invalid-mobile`, `invalid-code` (+`remaining`), `expired`, `too-many-attempts`, `user-disabled` |

Write unit tests for both functions with a fake Firestore and a mocked
`sendSms` / `fetch` — never send a real SMS from tests.

---

## 4. One-time Firebase / Google Cloud setup (other project)

1. **Gateway key secret** (from the `functions` folder's project):
   `firebase functions:secrets:set SMS_GATEWAY_AUTH --project <other-project-id>`
   and paste the full `Authorization` header value when asked.
2. **Allow custom tokens:** in Google Cloud Console → IAM, give the
   functions' runtime service account
   (`<project-number>-compute@developer.gserviceaccount.com` for 2nd-gen
   functions) the role **Service Account Token Creator**. Without it,
   `verifyLoginOtp` fails with "Login setup is incomplete on the server".
3. **Deploy:** `firebase deploy --only functions:sendLoginOtp,functions:verifyLoginOtp --project <other-project-id>`
   (add the codebase prefix if `firebase.json` uses codebases, e.g.
   `functions:hotel:sendLoginOtp`).
4. **Auth:** custom-token sign-in needs no provider switch. Firebase "Phone"
   sign-in can stay off. No reCAPTCHA, no SHA keys needed for OTP.
5. **Outbound HTTP:** the gateway is plain `http://` on an IP; Cloud
   Functions can call it. Billing (Blaze plan) must be on, as for any
   function making external calls.

---

## 5. Flutter app

`pubspec.yaml`: `firebase_auth`, `cloud_functions`, `smart_auth: ^4.0.0`
(Android SMS autofill).

### Calls

```dart
final _fn = FirebaseFunctions.instanceFor(region: 'asia-south1');

/// Send and resend. Returns the resend countdown.
Future<Duration> sendOtp(String mobile) async {
  final res = await _fn.httpsCallable('sendLoginOtp').call({'mobile': mobile.trim()});
  final s = (res.data as Map)['resendAfter'];
  return Duration(seconds: s is num ? s.toInt() : 30);
}

/// Verify, then sign in to Firebase with the returned custom token.
Future<UserCredential> verifyOtp(String mobile, String code) async {
  final res = await _fn
      .httpsCallable('verifyLoginOtp')
      .call({'mobile': mobile.trim(), 'code': code.trim()});
  final token = (res.data as Map)['token'] as String;
  return FirebaseAuth.instance.signInWithCustomToken(token);
}
```

Show errors from `FirebaseFunctionsException.message` (already user
friendly). `details['reason']` tells which case it was; `details['retryAfter']`
(cooldown) and `details['remaining']` (wrong-attempts left) are useful in the UI.

### Screens

- **Mobile field:** fixed, non-editable `+91` prefix + 10-digit field
  (digits only, max 10, `AutofillHints.telephoneNumberNational`).
- **Signup:** keep the app's info fields, no password. Submit → `sendOtp`
  → OTP screen → `verifyOtp` → user is logged in directly; save the signup
  info after sign-in (or pass it to your own setup function).
- **OTP screen:** 4 boxes, a **Resend OTP** button disabled with a visible
  countdown (`resendAfter` seconds), "Change number" link. Auto-verify when
  the 4th digit is entered.

### 4 boxes with keyboard autofill

One transparent `TextField` lies over 4 drawn boxes, so typing, backspace,
paste and the keyboard's OTP suggestion all work like one normal field:

```dart
Stack(children: [
  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
    for (var i = 0; i < 4; i++) ...[
      if (i > 0) const SizedBox(width: 12),
      _box(i < code.length ? code[i] : '', highlighted: focused && i == code.length.clamp(0, 3)),
    ],
  ]),
  Positioned.fill(
    child: TextField(
      controller: otpController,
      autofocus: true,
      keyboardType: TextInputType.number,
      autofillHints: const [AutofillHints.oneTimeCode], // iOS + web suggestion
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(4),
      ],
      showCursor: false,
      enableSuggestions: false,
      autocorrect: false,
      style: const TextStyle(color: Colors.transparent),
      decoration: const InputDecoration(border: InputBorder.none, counterText: ''),
      onChanged: (t) { if (t.length == 4) verify(t); },
    ),
  ),
])
```

(Rebuild the boxes from `otpController` with a `ValueListenableBuilder`.)

### Android SMS autofill (no app hash needed)

The DLT template can't carry an app hash, so use the SMS **User Consent
API**: Android shows "Allow app to read this message?" and fills the code.
Start listening right after `sendOtp` succeeds, stop when leaving the screen:

```dart
if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
  final r = await SmartAuth.instance.getSmsWithUserConsentApi(matcher: r'\b\d{4}\b');
  if (r.hasData && r.requireData.code != null) {
    otpController.text = r.requireData.code!;
    verify(otpController.text);
  }
}
// on dispose / change number:
SmartAuth.instance.removeUserConsentApiListener();
```

---

## 6. Checklist before going live

- [ ] Secret `SMS_GATEWAY_AUTH` set in the other project.
- [ ] Service Account Token Creator role given (step 4.2).
- [ ] Functions deployed in `asia-south1`; app calls the same region.
- [ ] Firestore rules don't open `loginOtps` / `loginOtpIps` to clients.
- [ ] SMS text uses a DLT template registered for that exact wording.
- [ ] Real test on a phone: SMS arrives, autofill works, resend countdown,
      wrong code shows attempts left, expired code after 2 minutes.
