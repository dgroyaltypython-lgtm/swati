from __future__ import annotations

import hashlib
import os
import secrets
import sqlite3
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

from flask import Flask, abort, jsonify, render_template, request

BASE_DIR = Path(__file__).resolve().parent
DB_PATH = Path(os.environ.get("DATABASE_PATH", str(BASE_DIR / "swati_tracker.db")))
PUBLIC_BASE_URL = os.environ.get("PUBLIC_BASE_URL", "").rstrip("/")
APP_NAME = "Swati's Tracker"

app = Flask(__name__)
app.config["JSON_SORT_KEYS"] = False


def utc_now() -> datetime:
    return datetime.now(timezone.utc)


def iso(value: datetime | None) -> str | None:
    return value.astimezone(timezone.utc).isoformat() if value else None


def parse_dt(value: str) -> datetime:
    return datetime.fromisoformat(value.replace("Z", "+00:00")).astimezone(timezone.utc)


def digest(value: str) -> str:
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def db() -> sqlite3.Connection:
    DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row
    return conn


def init_db() -> None:
    with db() as conn:
        conn.execute("""CREATE TABLE IF NOT EXISTS owners (
            owner_hash TEXT PRIMARY KEY,
            created_at TEXT NOT NULL
        )""")
        conn.execute("""CREATE TABLE IF NOT EXISTS sessions (
            id TEXT PRIMARY KEY,
            owner_hash TEXT NOT NULL,
            token_hash TEXT NOT NULL UNIQUE,
            created_at TEXT NOT NULL,
            expires_at TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'waiting',
            consent_at TEXT,
            last_seen TEXT,
            latitude REAL,
            longitude REAL,
            accuracy REAL,
            position_at TEXT,
            closed_at TEXT,
            FOREIGN KEY(owner_hash) REFERENCES owners(owner_hash)
        )""")
        conn.execute("CREATE INDEX IF NOT EXISTS idx_sessions_owner ON sessions(owner_hash, created_at DESC)")


@app.before_request
def expire_old_sessions() -> None:
    now = iso(utc_now())
    with db() as conn:
        conn.execute("""UPDATE sessions SET status = 'expired', latitude = NULL, longitude = NULL,
            accuracy = NULL, position_at = NULL WHERE expires_at <= ? AND status != 'closed' AND status != 'expired'""", (now,))
        conn.execute("DELETE FROM sessions WHERE expires_at <= ? AND status IN ('expired', 'closed') AND created_at <= ?",
                     (now, iso(utc_now() - timedelta(days=30))))


def owner_hash_from_request() -> str:
    auth = request.headers.get("Authorization", "")
    if not auth.startswith("Bearer "):
        abort(401)
    token = auth[7:].strip()
    if len(token) < 32:
        abort(401)
    hashed = digest(token)
    with db() as conn:
        row = conn.execute("SELECT owner_hash FROM owners WHERE owner_hash = ?", (hashed,)).fetchone()
    if not row:
        abort(401)
    return hashed


def get_public_session(token: str) -> sqlite3.Row:
    if len(token) < 32 or len(token) > 200:
        abort(404)
    with db() as conn:
        row = conn.execute("SELECT * FROM sessions WHERE token_hash = ?", (digest(token),)).fetchone()
    if not row:
        abort(404)
    if parse_dt(row["expires_at"]) <= utc_now() or row["status"] == "closed":
        abort(410)
    return row


def session_json(row: sqlite3.Row, include_link: bool = False, token: str | None = None) -> dict[str, Any]:
    result: dict[str, Any] = {
        "id": row["id"],
        "created_at": row["created_at"],
        "expires_at": row["expires_at"],
        "status": row["status"],
        "consent_at": row["consent_at"],
        "last_seen": row["last_seen"],
        "latitude": row["latitude"],
        "longitude": row["longitude"],
        "accuracy": row["accuracy"],
        "position_at": row["position_at"],
    }
    if include_link and token:
        root = PUBLIC_BASE_URL or request.url_root.rstrip("/")
        result["share_url"] = f"{root}/s/{token}"
    return result


@app.get("/health")
def health():
    return jsonify({"ok": True, "service": "swatis-tracker", "utc": iso(utc_now())})


@app.post("/api/v1/register")
def register():
    owner_token = secrets.token_urlsafe(40)
    owner_hash = digest(owner_token)
    with db() as conn:
        conn.execute("INSERT INTO owners(owner_hash, created_at) VALUES (?, ?)", (owner_hash, iso(utc_now())))
    return jsonify({"owner_token": owner_token}), 201


@app.post("/api/v1/sessions")
def create_session():
    owner_hash = owner_hash_from_request()
    body = request.get_json(silent=True) or {}
    try:
        minutes = int(body.get("duration_minutes", 60))
    except (TypeError, ValueError):
        return jsonify({"error": "duration_minutes must be a number"}), 400
    if minutes not in (15, 30, 60, 120):
        return jsonify({"error": "Choose 15, 30, 60 or 120 minutes"}), 400

    session_id = secrets.token_urlsafe(15)
    share_token = secrets.token_urlsafe(36)
    now = utc_now()
    expires = now + timedelta(minutes=minutes)
    with db() as conn:
        conn.execute("""INSERT INTO sessions(id, owner_hash, token_hash, created_at, expires_at, status)
            VALUES (?, ?, ?, ?, ?, 'waiting')""",
            (session_id, owner_hash, digest(share_token), iso(now), iso(expires)))
        row = conn.execute("SELECT * FROM sessions WHERE id = ?", (session_id,)).fetchone()
    return jsonify(session_json(row, include_link=True, token=share_token)), 201


@app.get("/api/v1/sessions")
def list_sessions():
    owner_hash = owner_hash_from_request()
    with db() as conn:
        rows = conn.execute("SELECT * FROM sessions WHERE owner_hash = ? ORDER BY created_at DESC LIMIT 50", (owner_hash,)).fetchall()
    return jsonify({"sessions": [session_json(row) for row in rows]})


@app.get("/api/v1/sessions/<session_id>")
def get_session(session_id: str):
    owner_hash = owner_hash_from_request()
    with db() as conn:
        row = conn.execute("SELECT * FROM sessions WHERE id = ? AND owner_hash = ?", (session_id, owner_hash)).fetchone()
    if not row:
        abort(404)
    return jsonify(session_json(row))


@app.post("/api/v1/sessions/<session_id>/close")
def close_session(session_id: str):
    owner_hash = owner_hash_from_request()
    now = iso(utc_now())
    with db() as conn:
        cur = conn.execute("UPDATE sessions SET status = 'closed', closed_at = ?, latitude = NULL, longitude = NULL, accuracy = NULL, position_at = NULL WHERE id = ? AND owner_hash = ?", (now, session_id, owner_hash))
        if cur.rowcount == 0:
            abort(404)
        row = conn.execute("SELECT * FROM sessions WHERE id = ?", (session_id,)).fetchone()
    return jsonify(session_json(row))


@app.get("/s/<token>")
def share_page(token: str):
    try:
        row = get_public_session(token)
    except Exception:
        # The template still explains expired/invalid links without revealing session data.
        return render_template("share.html", token=token, unavailable=True, app_name=APP_NAME), 410
    return render_template("share.html", token=token, unavailable=False, app_name=APP_NAME,
                           expires_at=row["expires_at"])


@app.post("/api/v1/public/<token>/location")
def publish_location(token: str):
    row = get_public_session(token)
    body = request.get_json(silent=True) or {}
    try:
        lat = float(body["latitude"])
        lon = float(body["longitude"])
        accuracy = float(body.get("accuracy", 0))
    except (KeyError, TypeError, ValueError):
        return jsonify({"error": "Valid latitude and longitude are required"}), 400
    if not (-90 <= lat <= 90 and -180 <= lon <= 180 and 0 <= accuracy <= 100000):
        return jsonify({"error": "Location values are outside valid ranges"}), 400

    now = utc_now()
    with db() as conn:
        conn.execute("""UPDATE sessions SET status = 'sharing', consent_at = COALESCE(consent_at, ?),
            last_seen = ?, latitude = ?, longitude = ?, accuracy = ?, position_at = ?
            WHERE id = ? AND token_hash = ?""",
            (iso(now), iso(now), lat, lon, accuracy, iso(now), row["id"], digest(token)))
    return jsonify({"ok": True, "received_at": iso(now)})


@app.post("/api/v1/public/<token>/stop")
def stop_public_share(token: str):
    row = get_public_session(token)
    now = iso(utc_now())
    with db() as conn:
        conn.execute("UPDATE sessions SET status = 'stopped', last_seen = ?, latitude = NULL, longitude = NULL, accuracy = NULL, position_at = NULL WHERE id = ? AND token_hash = ?",
                     (now, row["id"], digest(token)))
    return jsonify({"ok": True})


@app.after_request
def add_privacy_headers(response):
    response.headers["Cache-Control"] = "no-store, max-age=0"
    response.headers["Referrer-Policy"] = "no-referrer"
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["X-Frame-Options"] = "DENY"
    response.headers["Permissions-Policy"] = "geolocation=(self)"
    return response


@app.errorhandler(401)
def unauthorized(_error):
    return jsonify({"error": "Authentication required"}), 401


@app.errorhandler(404)
def not_found(_error):
    return jsonify({"error": "Not found"}), 404


@app.errorhandler(410)
def gone(_error):
    return jsonify({"error": "This sharing link has expired or been closed"}), 410


init_db()

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", "5000")), debug=True)
