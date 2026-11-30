# Vedora backend

The original FastAPI backend has been recovered and assembled. PostgreSQL compatibility and explicit staging protections have been added. The bundled compact browser UI is a staging test interface, not a verified final store release. The original local app package retains the original full UI.

Install backend/requirements.txt and run from backend: uvicorn app:app --host 0.0.0.0 --port 8000. Use DATABASE_URL for Postgres. REQUIRE_DATABASE_URL=1 prevents an accidental SQLite fallback. STAGING_MODE=1 and DEMO_MODE=1 allow only fictional test accounts, simulated no-payment reservations and no external messages. Never use demo mode for real users. The free SQLite service is temporary; all test data can disappear. The free Postgres database expires after 30 days.

For production use DEMO_MODE=0, STAGING_MODE=0, SECURE_COOKIE=1, REQUIRE_DATABASE_URL=1, a durable database and secure unique ADMIN_EMAIL/ADMIN_PASSWORD. Do not commit secrets. Complete verified payment/messaging configuration, privacy/legal, security and operational testing before accepting real transactions. The new PostgreSQL adapter requires integration testing against PostgreSQL.
