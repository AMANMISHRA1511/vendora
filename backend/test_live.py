import os
import psycopg
from fastapi.testclient import TestClient
from app import app, transaction, add_user
from live import permitted, CHANNEL
from staging_cleanup import clear_staging_fixtures, counts, LEGACY_PRODUCTS

assert not permitted({'scope':'owner','customer':'one'}, 'two','customer')
assert permitted({'scope':'owner','customer':'one'}, 'one','customer')
assert permitted({'scope':'owner','customer':'one'}, 'owner','admin')
assert permitted({'scope':'public'}, None,None)
assert not permitted({'scope':'owner','customer':'one'}, None,None)

# All test data exists ONLY in the disposable CI PostgreSQL instance.
assert os.environ.get('VEDORA_CI_TEST_DB')=='1'
assert os.environ['DATABASE_URL'].startswith('postgresql://vedora_test:disposable_ci_database@127.0.0.1:')
with TestClient(app) as client:
    h=client.get('/healthz').json()
    assert h['database']=='postgresql' and h['empty_preview']
    assert not any(h['preview_record_counts'].values())
    assert client.get('/api/site').json()['ready'] is False
    assert client.get('/api/products').json()==[]
    assert client.get('/api/pandits').json()==[]
    assert client.get('/api/owner/profile').status_code==401
    assert client.post('/api/register',json={'email':'test@example.test'}).status_code==403
    assert client.post('/api/owner/login',json={'email':'admin@vedora.demo','password':'unused'}).status_code==403

    with psycopg.connect(os.environ['DATABASE_URL'],autocommit=True) as listener:
        listener.execute('LISTEN '+CHANNEL)
        with transaction(True) as c:
            p=LEGACY_PRODUCTS[0]
            c.execute('INSERT INTO products(id,name,description,contents,price,stock,art) VALUES(?,?,?,?,?,?,?)',p)
        notice=next(listener.notifies(timeout=5),None)
        assert notice is not None and '"public"' in notice.payload

    with transaction(True) as c:
        add_user(c,'admin-demo','Fixture administrator','admin@vedora.demo','+910000000001','test-only-password','admin',demo=1)
        add_user(c,'unrecognized','Unrecognized CI sentinel','sentinel@invalid.test','+919999999999','test-only-password','customer')
    try:
        with transaction(True) as c:clear_staging_fixtures(c)
    except RuntimeError as exc:
        assert 'unrecognized account' in str(exc)
    else:
        raise AssertionError('Unknown account did not block fixture deletion')
    with transaction(True) as c:
        assert counts(c)['users']==2 and counts(c)['products']==1
        c.execute('DELETE FROM users WHERE id=?',('unrecognized',))
        removed=clear_staging_fixtures(c)
        assert removed['users']==1 and removed['products']==1
        assert not any(counts(c).values())
    assert client.get('/healthz').json()['empty_preview']
    assert client.get('/api/products').json()==[]
print('Empty startup, read-only preview, committed event, guarded cleanup and rollback checks passed.')
