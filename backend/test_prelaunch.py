"""Pre-launch safety checks using the disposable CI database only."""
import os
from fastapi.testclient import TestClient
from app import app, PRELAUNCH, STAGING, transaction, add_user, broker
assert PRELAUNCH and STAGING
assert os.environ.get('VEDORA_CI_TEST_DB')=='1'
assert os.environ['DATABASE_URL'].startswith('postgresql://vedora_test:disposable_ci_database@127.0.0.1:')
with TestClient(app) as client:
    assert client.get('/healthz').json()['prelaunch'] is True
    assert client.post('/api/register',json={}).status_code==403
    assert client.post('/api/owner/register',json={}).status_code==403
    assert client.get('/api/live').status_code==503
    assert not broker.connected
    with transaction(True) as c:
        add_user(c,'prelaunch-ci-guard','CI retention sentinel','guard@invalid.test','+919999999999','test-only-password','customer')
try:
    with TestClient(app) as client:
        with transaction() as c:
            assert c.execute('SELECT id FROM users WHERE id=?',('prelaunch-ci-guard',)).fetchone()
        assert client.get('/healthz').status_code==200
        assert client.get('/api/config').json()['staging'] is True
finally:
    with transaction(True) as c:c.execute('DELETE FROM users WHERE id=?',('prelaunch-ci-guard',))
print('Pre-launch lock preserves records and blocks live writes without starting background services.')
