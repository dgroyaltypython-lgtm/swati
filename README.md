# Swati's Tracker

A premium, dark-neomorphism Android companion app and web consent page for **voluntary live GPS sharing**.

## Important privacy behavior

This project deliberately does **not** capture location when a link is merely opened, previewed by WhatsApp, or scanned. The recipient sees a clear disclosure page and must:

1. Tap **Share my live location**.
2. Approve the browser's location permission prompt.
3. Keep the page open while live updates are needed.

The recipient can tap **Stop sharing** at any time. Each invitation expires after 15, 30, 60 or 120 minutes. The owner can also close a link from the Android app. A share card may use a photo selected by the owner, but it visibly says that location is shared only with consent and includes the invitation QR/link; it is not a disguised bait page.

Browser geolocation requires HTTPS on a deployed server. GPS updates depend on the recipient's device, browser, location settings and network. Background browser tabs may be throttled, so the recipient should keep the invitation page open. No app can guarantee uninterrupted GPS updates.

## Project structure

- `android_app/` — Flutter Android application source.
- `backend/` — Flask API, consent webpage, SQLite persistence and API tests.
- `codemagic.yaml` — root-level Codemagic Android build workflow.

## 1. Deploy the backend

The included root-level `render.yaml` is a starting point for Render and mounts a persistent disk at `/var/data`.

1. Push this project to a Git repository.
2. In Render, create a Blueprint from the repository (it reads the root-level `render.yaml`), or create a Python web service with `backend` as its root directory.
3. Build command: `pip install -r requirements.txt`
4. Start command: `gunicorn app:app --workers 2 --threads 4 --bind 0.0.0.0:$PORT`
5. Set `DATABASE_PATH=/var/data/swati_tracker.db` when using a persistent disk.
6. Set `PUBLIC_BASE_URL` to the complete HTTPS service URL, for example `https://your-service.onrender.com` (no trailing slash).
7. Confirm `https://your-service.onrender.com/health` returns `{"ok":true,...}`.

For a production deployment, use HTTPS, a persistent database/disk, backups, and a private Git repository. Do not commit real owner tokens or production database files. The backend uses opaque random owner and invitation tokens; the owner token is stored by Android's secure storage and invitation tokens are write-only capabilities for their single session.

## 2. Build Android APK with Codemagic

1. Push this complete project to a Git repository. Keep `codemagic.yaml` in the repository root.
2. In Codemagic, open the connected application and select the only workflow **Swati's Tracker - Android APK (macOS M2)**.
3. **Important:** this workflow deliberately uses `mac_mini_m2`, which is included in Codemagic's individual Free plan (500 M2 build minutes per month). It does not request Linux X2, macOS M4, or another billing-restricted machine. If you are using a Team account rather than a Personal account, free monthly minutes may not apply.
4. Do not select an older Linux X2 workflow from a stale build configuration. This ZIP contains only the macOS M2 workflow.
5. Start the selected workflow. It verifies the Flutter environment, generates the Android Gradle platform files from the Flutter SDK on the machine, downloads Flutter packages, and builds the release APK.
6. Download `app-release.apk` from the build artifacts when the workflow finishes.
7. No `API_BASE_URL` Codemagic variable is required. On the first app launch, enter your deployed backend's HTTPS URL in the **Connect your private server** screen, then tap **Connect securely**.

The YAML caches the Dart package cache and Gradle dependency caches to reduce repeated downloads after the first successful build. The first build still needs to download dependencies and initialize Gradle. The macOS M2 machine may still show `waiting` while Codemagic allocates capacity. This is separate from compilation. If it remains waiting for an unusually long time, contact Codemagic in-app support and provide the build ID.

The included workflow builds an installable release APK using Flutter's generated default Android signing configuration. For public Play Store distribution, configure your own release keystore and signing secrets in Codemagic.

## 3. Use the app

1. Open Swati's Tracker and connect it to the backend HTTPS URL.
2. Choose an invitation expiry and generate a link.
3. Optionally select a photo. The app creates a branded share card with a visible consent notice and QR code.
4. Use the Android share sheet to send the image and invitation link through WhatsApp or another app. Send it transparently; do not describe it as an unrelated creative link.
5. When the recipient knowingly accepts and grants location permission, the Android app's session view refreshes approximately every five seconds and shows the last GPS coordinates, accuracy and update time.
6. Close the invitation from the Android app to revoke that link.

## API notes

- `POST /api/v1/register` — creates an owner key for a new app installation.
- `POST /api/v1/sessions` — owner creates a time-limited invitation.
- `GET /api/v1/sessions` and `GET /api/v1/sessions/<id>` — owner reads session state and last accepted location.
- `POST /api/v1/public/<token>/location` — consent page submits GPS updates after the button and browser permission flow.
- `POST /api/v1/public/<token>/stop` — recipient stops sharing.
- `POST /api/v1/sessions/<id>/close` — owner closes a session.

Location is not collected from link previews or page opens. Expired sessions have their last coordinates cleared when the service next receives a request; expired/closed session records are cleaned after 30 days on a subsequent request.

## Test the backend

From the `backend` directory:

```bash
python -m pip install -r requirements.txt
python -m unittest discover -s tests -v
```

## Known limitations

- This starter uses SQLite. For a larger production deployment, use PostgreSQL and add operational monitoring and automated retention jobs.
- Live browser location requires a supported browser, HTTPS, user permission, location services, and an open page. It is not a background tracking SDK.
- The server does not identify a visitor by real-world identity. A link holder can choose to share coordinates, but coordinates alone do not prove who is holding the device.
