"""Check the account-only production backend before signing registration builds."""
import os
from release_check import fetch

origin = os.environ['VEDORA_PRODUCTION_ORIGIN'].rstrip('/')
if origin != 'https://vedora-production.onrender.com':
    raise SystemExit('Expected the Vedora production backend')
health = fetch(origin, '/healthz')
config = fetch(origin, '/api/config')
readiness = fetch(origin, '/api/release-readiness')
if not (health.get('status') == 'ok' and health.get('database') == 'postgresql'
        and config.get('accounts_only') is True and config.get('demo') is False
        and readiness.get('secure_cookies') is True):
    raise SystemExit('Account registration is not ready')
