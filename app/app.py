import os
import re
import sqlite3
from functools import wraps

from flask import Flask, g, jsonify, request, session
from werkzeug.security import check_password_hash, generate_password_hash

app = Flask(__name__)
app.config.update(
    # No default: the app refuses to start without a secret (never hard-code one)
    SECRET_KEY=os.environ["SECRET_KEY"],
    SESSION_COOKIE_HTTPONLY=True,
    SESSION_COOKIE_SAMESITE="Lax",
    # True once the site is served over HTTPS; set to "false" only for HTTP testing
    SESSION_COOKIE_SECURE=os.environ.get("SESSION_COOKIE_SECURE", "true").lower() == "true",
    MAX_CONTENT_LENGTH=16 * 1024,  # reject oversized request bodies
)

DB_PATH = os.environ.get("DB_PATH", "/tmp/app.db")
USERNAME_RE = re.compile(r"[A-Za-z0-9_]{3,32}")
# Compared against when the user doesn't exist, so login timing doesn't reveal valid usernames
DUMMY_HASH = generate_password_hash("not-a-real-password")


# ---------- database ----------
def get_db():
    if "db" not in g:
        g.db = sqlite3.connect(DB_PATH)
        g.db.row_factory = sqlite3.Row
    return g.db


@app.teardown_appcontext
def close_db(_exc):
    db = g.pop("db", None)
    if db is not None:
        db.close()


def init_db():
    db = sqlite3.connect(DB_PATH)
    db.executescript(
        """
        CREATE TABLE IF NOT EXISTS users (
            id            INTEGER PRIMARY KEY AUTOINCREMENT,
            username      TEXT UNIQUE NOT NULL,
            password_hash TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS notes (
            id         INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id    INTEGER NOT NULL REFERENCES users(id),
            body       TEXT NOT NULL,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        );
        """
    )
    db.commit()
    db.close()


init_db()


# ---------- helpers ----------
def json_body():
    data = request.get_json(silent=True)
    return data if isinstance(data, dict) else {}


def error(message, status):
    return jsonify(error=message), status


def login_required(view):
    @wraps(view)
    def wrapped(*args, **kwargs):
        if "uid" not in session:
            return error("Authentication required", 401)
        return view(*args, **kwargs)

    return wrapped


@app.after_request
def security_headers(resp):
    resp.headers["X-Content-Type-Options"] = "nosniff"
    resp.headers["X-Frame-Options"] = "DENY"
    resp.headers["Content-Security-Policy"] = "default-src 'none'; frame-ancestors 'none'"
    resp.headers["Referrer-Policy"] = "no-referrer"
    resp.headers["Cache-Control"] = "no-store"
    return resp


# Generic errors: never leak stack traces or internals
@app.errorhandler(404)
def not_found(_e):
    return error("Not found", 404)


@app.errorhandler(405)
def bad_method(_e):
    return error("Method not allowed", 405)


@app.errorhandler(413)
def too_large(_e):
    return error("Request too large", 413)


@app.errorhandler(500)
def server_error(_e):
    return error("Internal server error", 500)


# ---------- routes ----------
@app.get("/")
def index():
    return jsonify(service="cloudops-app", status="running")


@app.get("/health")
def health():
    return jsonify(status="ok")


@app.post("/register")
def register():
    data = json_body()
    username, password = data.get("username"), data.get("password")

    if not isinstance(username, str) or not USERNAME_RE.fullmatch(username):
        return error("Username must be 3-32 letters, digits or underscores", 400)
    if not isinstance(password, str) or not 10 <= len(password) <= 128:
        return error("Password must be 10-128 characters", 400)

    try:
        db = get_db()
        # Parameterized query: user input is never concatenated into SQL
        db.execute(
            "INSERT INTO users (username, password_hash) VALUES (?, ?)",
            (username, generate_password_hash(password)),
        )
        db.commit()
    except sqlite3.IntegrityError:
        return error("Username already taken", 409)
    return jsonify(message="registered"), 201


@app.post("/login")
def login():
    data = json_body()
    username, password = data.get("username"), data.get("password")
    if not isinstance(username, str) or not isinstance(password, str):
        return error("Invalid credentials", 401)

    row = get_db().execute(
        "SELECT id, password_hash FROM users WHERE username = ?", (username,)
    ).fetchone()
    valid = check_password_hash(row["password_hash"] if row else DUMMY_HASH, password)
    if not row or not valid:
        return error("Invalid credentials", 401)  # same message either way

    session.clear()  # fresh session on login
    session["uid"] = row["id"]
    return jsonify(message="logged in")


@app.post("/logout")
def logout():
    session.clear()
    return jsonify(message="logged out")


@app.get("/notes")
@login_required
def list_notes():
    rows = get_db().execute(
        "SELECT id, body, created_at FROM notes WHERE user_id = ? ORDER BY id DESC LIMIT 50",
        (session["uid"],),
    ).fetchall()
    return jsonify(notes=[dict(r) for r in rows])


@app.post("/notes")
@login_required
def add_note():
    body = json_body().get("body")
    if not isinstance(body, str) or not 1 <= len(body) <= 500:
        return error("Note must be 1-500 characters", 400)
    db = get_db()
    db.execute("INSERT INTO notes (user_id, body) VALUES (?, ?)", (session["uid"], body))
    db.commit()
    return jsonify(message="note added"), 201
