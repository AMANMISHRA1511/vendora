import os
import psycopg
from fastapi.testclient import TestClient
from app import app
from live import permitted, CHANNEL

assert not permitted({'scope':'owner','customer':'one'}, 'two','customer')
assert permitted({'scope':'owner','customer':'one'}, 'one','customer')
assert permitted({'scope':'owner','customer':'one'}, 'owner','admin')
assert permitted({'scope':'public'}, None,None)
assert not permitted({'scope':'owner','customer':'one'}, None,None)
with TestClient(app) as c:
    assert c.get('/healthz').json()['database']=='postgresql'
    assert c.get('/').status_code==200
    assert c.get('/owner').status_code==200
    assert '__UI_VERSION__' not in c.get('/').text
    assert c.get('/api/site').json()['ready']
    assert c.get('/api/owner/profile').status_code==401
    with psycopg.connect(os.environ['DATABASE_URL'],autocommit=True) as listener:
        listener.execute('LISTEN '+CHANNEL)
        with psycopg.connect(os.environ['DATABASE_URL']) as writer:
            writer.execute("UPDATE products SET stock=stock+1 WHERE id='ganesh'")
        notice=next(listener.notifies(timeout=5),None)
        assert notice is not None, 'No committed database notification'
        assert '"public"' in notice.payload
    assert c.post('/api/register',json={'role':'pandit','email':'owner@example.test'}).status_code==403
    assert c.post('/api/owner/login',json={'email':'admin@vedora.demo','password':'VedoraAdmin123!'}).status_code==200
    assert c.get('/api/owner/calendar').status_code==200
print('Backend, owner access, committed change notification and event audience checks passed.')
