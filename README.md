# Swati's Tracker

A premium, dark-neomorphism Android companion app and web consent page for **voluntary live GPS sharing**.

## Important privacy behavior

This project does **not** capture location when a link is merely opened, previewed by WhatsApp, or scanned. The recipient sees a clear disclosure page and must:

1. Tap **Share my live location**.
2. Approve the browser's location permission prompt.
3. Keep the page open while live updates are needed.

The recipient can tap **Stop sharing** at any time. Each invitation expires after 15, 30, 60 or 120 minutes. The owner can also close a link from the Android app. A share card may use a photo selected by the owner, but it visibly says that location is shared only with consent and includes the invitation QR/link; it is not a disguised bait page.

Browser geolocation requires HTTPS on a deployed server. GPS updates depend on the recipient's device, browser, location settings and network. Background browser tabs may be throttled, so the recipient should keep the invitation page open. No app can guarantee uninterrupted GPS updates.

## Project structure

- `.github/workflows/build-android.yml` — **recommended Android APK build using GitHub Actions on Ubuntu**.
- `android_app/` — Flutter Android application source.
- `backend/` — Flask API, consent webpage, SQLite persistence and API tests.
- `codemagic.yaml` — optional Codemagic fallback workflow (macOS M2 only).

## 1. Build the Android APK using GitHub Actions (recommended)

This project includes a manual GitHub Actions workflow. It uses GitHub's standard `ubuntu-latest` hosted runner rather than waiting for a Codemagic Mac machine.

1. Extract this ZIP.
2. Upload/commit the **contents** of this folder into the root of your GitHub repository. The `.github` folder must also be uploaded; on Windows, enable **View → Show → Hidden items** so you can see it.
3. Push the files to the repository's `main` branch.
4. Open the repository on GitHub and select **Actions**.
5. Select **Build Swati's Tracker Android APK** on the left.
6. Click **Run workflow**, keep branch `main`, then click the green **Run workflow** button.
7. Open the new run and wait for the job to finish with a green check mark.
8. Under **Artifacts**, download `swatis-tracker-android-apk`. Extract it to get `app-release.apk`.

The first build downloads Flutter packages and Gradle components, so it may take longer. Subsequent builds can reuse the Flutter package cache. For public repositories, standard GitHub-hosted runners are free and unlimited. For private repositories, usage draws from the GitHub account's included Actions compute allowance and may be chargeable after that allowance is used. Check your GitHub billing page before running many builds.

If the **Actions** tab is missing or workflows are disabled, check the repository's **Settings → Actions → General** and allow GitHub Actions for the repository. Do not publish private signing keys or backend owner tokens in the repository.

## 2. Optional: Codemagic build

The `codemagic.yaml` is retained as an optional fallback and requests `mac_mini_m2`, the machine associated with Codemagic's Personal Free plan. It does not request Linux X2. Codemagic machine allocation is controlled by Codemagic; project YAML cannot force a machine to become available. If Codemagic continues to show **Waiting**, use the GitHub Actions workflow above or contact Codemagic support with the build ID.

No `API_BASE_URL` Codemagic variable is required. On the first app launch, enter your deployed backend's HTTPS URL in the **Connect your private server** screen, then tap **Connect securely**.

## 3. Deploy the backend

The included root-level `render.yaml` is a starting point for Render and mounts a persistent disk at `/var/data`.

1. Push this project to a Git repository.
2. In Render, create a Blueprint from the repository (it reads the root-level `render.yaml`), or create a Python web service with `backend` as its root directory.
3. Build command: `pip install -r requirements.txt`
4. Start command: `gunicorn app:app --workers 2 --threads 4 --bind 0.0.0.0:$PORT`
5. Set `DATABASE_PATH=/var/data/swati_tracker.db` when using a persistent disk.
6. Set `PUBLIC_BASE_URL` to the complete HTTPS service URL, for example `https://your-service.onrender.com` (no trailing slash).
7. Confirm `https://your-service.onrender.com/health` returns `{"ok":true,...}`.

For production, use HTTPS, a persistent database/disk, backups, and a private Git repository. Do not commit real owner tokens or production database files. The backend uses opaque random owner and invitation tokens; the owner token is stored by Android's secure storage and invitation tokens are write-only capabilities for their single session.

## 4. Use the app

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
