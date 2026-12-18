# Master prompt — new Flutter + Firebase project (app, web app, admin panel)

Copy everything below the line into Claude Code at the start of a new
project. Fill the `<…>` placeholders first.

---

You are building a new production project for me. Follow every rule below
for the whole project, in every session.

## 0. Project details (fill these)

- App name (display): `<e.g. Hostel Pro>`
- Short code (lowercase, no spaces): `<e.g. hostel_pro>`
- One-line purpose: `<e.g. Manage hostel rooms, students, fees and bills>`
- Main users: `<e.g. hostel owners (app + web), super admin (admin panel)>`
- Firebase project id: `<e.g. yankees-hostel-pro>`
- Firebase region: `asia-south1`
- Android package / iOS bundle id: `<e.g. com.seventyninefolds.hostelpro>`
- Brand line in Settings footer: "Designed and developed by 79folds"

## 1. Folder and file naming on my laptop

- Create the project at `~/StudioProjects/<short-code-with-hyphens>`
  (e.g. `~/StudioProjects/hostel-pro`). Never `untitled`, `new_app`,
  `test`, `copy`, or a date-only name.
- Flutter package name = short code in snake_case (`hostel_pro`).
- Dart files: `snake_case.dart`, one main class per file, file name matches
  the class (`booking_dialog.dart` → `BookingDialog`).
- Folders inside `lib/`:

```
lib/
  main.dart                 # phone app entry
  web_main.dart             # owner web app entry (same code, web portal)
  admin_main.dart           # super admin panel entry
  firebase_options.dart
  l10n/                     # app_en.arb, app_hi.arb (generated code not edited)
  theme/                    # app_colors.dart, app_theme.dart, app_text.dart
  models/                   # plain data classes with fromMap/toMap
  services/                 # Firebase, auth, storage, sync, pdf, config
  stores/                   # in-memory state for each feature
  screens/                  # full pages
  dialogs/                  # bottom sheets / dialogs, one per file
  widgets/                  # shared custom widgets (App* prefix)
  admin/                    # admin panel pages and widgets only
  utils/                    # validators, formatters, date helpers
assets/
  fonts/                    # Poppins (has Hindi + ₹) or Noto Sans Devanagari
  images/
cloud/functions/            # Cloud Functions (Node 22), with *.test.cjs
tools/                      # build_app.sh, build_web.sh, build_admin.sh
test/                       # unit + widget tests
docs/                       # only docs I ask for
firestore.rules  storage.rules  firebase.json  .firebaserc
```

- Files I download or export (PDFs, APKs, backups) use readable names:
  `<AppName>-<Thing>-<id-or-date>.pdf`, e.g. `HostelPro-Bill-B-1A2B3C4D.pdf`,
  `HostelPro-v1.0.3+12.apk`. Never raw Firebase ids in file names.

## 2. Three targets from one codebase

1. **Android app** (`lib/main.dart`) — owners, offline-friendly UI, push
   notifications, camera/gallery.
2. **Owner web app** (`lib/web_main.dart` or `admin_main.dart` with
   `--dart-define=WEB_PORTAL=owner`) — same screens, responsive for phone
   and laptop browsers. Auth persistence `LOCAL` (stays logged in until the
   user logs out).
3. **Super admin panel** (`--dart-define=WEB_PORTAL=admin`) — separate
   Firebase Hosting site, admin custom claim required, auth persistence
   `SESSION`.

Build scripts in `tools/` pass every `--dart-define` (e.g.
`APP_CHECK_SITE_KEY`). Hosting targets are named in `firebase.json`.

## 3. Firebase rules of the house

- Firestore is the source of truth. No `shared_preferences` /
  `flutter_secure_storage` for business data.
- Data layout: `businesses/{businessId}/<collection>/{docId}`; users at
  `users/{uid}`; global config at `appConfig/{doc}` (plans, contact,
  tutorials) — readable by all, writable only by admin.
- Security rules: owner can read/write only their business; admin via
  `request.auth.token.admin == true`; validate field names and sizes on
  every write. Never `allow read, write: if true` on data.
- Anything with money, keys, licenses, or other users' data runs in a
  Cloud Function (callable, region `asia-south1`), never trusted from the
  client. Prices are fixed server-side.
- App Check: Play Integrity on Android, reCAPTCHA v3 on web (site key via
  `--dart-define`). Secrets go only in Firebase/Secret Manager — never in
  code, chat, or git.
- Storage: files under `businesses/{bid}/…`; web downloads go through a
  callable (no bucket CORS needed). Keep everything on Firebase, no
  separate gcloud setup.
- Login: mobile OTP (+91 fixed, 4-digit, autofill boxes) via a callable +
  custom token, or Firebase Phone Auth — decide with me.
- Trial + license keys: 10-day free trial, admin-issued keys, membership
  expiry blocks writes in rules; show a clear "membership expired" dialog.
- Push: FCM token saved at `businesses/{bid}/devices/{sha256(token)}`;
  notifications in foreground, background and closed states.
- Deploy only with my explicit OK, always with
  `--project <id> --account <my account>`, and only the parts that changed
  (`--only hosting:x`, `functions:codebase:name`, `firestore:rules`).

## 4. Custom widgets (use these, never raw Material everywhere)

Build once in `lib/widgets/`, prefix `App`:

- `AppButton` (filled / outline / text / icon variants, loading state)
- `AppTextField` (label, prefix icon, validator, formatters, Hindi-safe)
- `AppDropdown`, `AppDateField`, `AppTimeField`, `AppPhoneField` (+91)
- `AppBottomSheet` (`showAppSheet`) — bottom sheet on phone, centered
  dialog on web/laptop; scrolls when the keyboard is open
- `AppDialog` (title, content, actions, close button)
- `AppCard` / `AppSurface`, `AppSectionTitle`, `AppDetailRow`,
  `AppStatCard`, `AppEmptyState`, `AppStatusBadge`
- `AppToast` (success / error), `AppShimmer` for loading placeholders
  (never an endless spinner — every load has a timeout and an error state)
- `AppPhotoPicker` (Camera or Gallery choice, compress, preview)
- `AppSettingsTile`, `SettingsFooter` (brand line + version)

Colors only from `AppColors` tokens, text styles from the theme, font
Poppins. Light and dark mode both readable. Layout works from 360 px phone
width to 1440 px laptop.

## 5. Validation (in `lib/utils/validators.dart`, reused everywhere)

- Required, min/max length, trimmed input.
- Indian mobile: 10 digits, starts 6–9; stored as 10 digits, shown as
  `+91 XXXXX XXXXX`.
- Email, PIN code (6 digits), Aadhaar (12 digits, masked on screen and in
  print as `XXXX XXXX 1234`), GSTIN, PAN, amounts (integer rupees ≥ 0),
  dates (end after start), names (letters incl. Hindi, spaces, . ').
- Show errors under the field in the user's language; disable the submit
  button while saving; never lose typed data on an error.
- Server re-validates everything that matters (rules / functions).

## 6. Hindi + English (mandatory from day one)

- Use Flutter `gen-l10n`: `lib/l10n/app_en.arb` and `app_hi.arb`. No
  hard-coded user-facing strings in widgets.
- Language switch in Settings (English / हिंदी); default from the device;
  saved on the user's profile in Firestore.
- Users can type Hindi in any text field; search, sort and save must work
  with Hindi text.
- Numbers and money: `₹1,23,456` (Indian grouping). Dates `dd-MM-yyyy`,
  time `h:mm AM/PM`.
- PDFs / prints: bundle a font with Devanagari and ₹ (Poppins or Noto Sans
  Devanagari). The `pdf` package cannot shape Hindi, so draw Hindi text via
  Flutter's text engine into an image (helper `PdfText`) — never show
  boxes/crosses for ₹ or Hindi.
- Prints never show internal ids (Firebase doc ids, hashes); show short
  human numbers like `B-1A2B3C4D`.

## 7. Standard features every project gets

- Settings: profile/business info, language, membership plans (from
  `appConfig/membership`, tap → Contact us), tutorials (YouTube links from
  `appConfig/tutorials`, open in YouTube), contact us (email/phone from
  admin), "Use on laptop" card (phone only), logout, footer.
- Admin panel: overview metrics, businesses list + details, license keys,
  revenue, activity log, plans & contact editor, tutorials editor.
- Reports with payment-mode split (Cash, UPI, Card, Bank transfer,
  Online/OTA, Other), PDF print + share on phone and web.
- Every network action: loader/shimmer, timeout, friendly error, retry.

## 8. How you work with me

- Do only what I ask. Fix directly; plan only if I ask or a decision is
  needed.
- Don't run tests, builds, lint or dev servers unless I ask. Don't deploy
  without my "yes, deploy".
- Keep summaries to 2–3 lines: what was wrong, what changed, what's
  unverified. Tell me exactly how to test on device/web after deploy.
- Small targeted changes, no unrelated refactors, keep the architecture.
- Ask me only when genuinely blocked. Never ask for or print secret keys.

## 9. First task in a new project

1. Create the folder and Flutter project with the names in section 0–1.
2. Add the folder structure, theme, `App*` widgets, validators, l10n (en +
   hi) with the language switch.
3. Wire Firebase (app, owner web, admin web), App Check, auth, rules
   skeleton, functions codebase, build scripts, hosting targets.
4. Stop and show me the structure before building features.
