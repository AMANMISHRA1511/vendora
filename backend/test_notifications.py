"""Disposable CI PostgreSQL test. No provider calls or production data."""
import os
import app as module
from fastapi.testclient import TestClient
from app import app, transaction, add_user, app_alert, login_response
from staging_cleanup import clear_staging_fixtures

assert os.environ.get('VEDORA_CI_TEST_DB')=='1'
assert os.environ['DATABASE_URL'].startswith('postgresql://vedora_test:disposable_ci_database@127.0.0.1:')
with TestClient(app) as client:
    with transaction(True) as c:
        add_user(c,'admin-demo','Fixture admin','admin@vedora.demo','+910000000001','test-only-password','admin',demo=1)
        add_user(c,'customer-demo','Fixture customer','customer@vedora.demo','+910000000003','test-only-password','customer',demo=1)
        add_user(c,'fixture-two','Test Customer','other@example.test','+910000000004','test-only-password','customer')
        a=login_response(c,c.execute('SELECT * FROM users WHERE id=?',('admin-demo',)).fetchone()).headers['set-cookie'].split(';')[0]
        b=login_response(c,c.execute('SELECT * FROM users WHERE id=?',('customer-demo',)).fetchone()).headers['set-cookie'].split(';')[0]
        d=login_response(c,c.execute('SELECT * FROM users WHERE id=?',('fixture-two',)).fetchone()).headers['set-cookie'].split(';')[0]
        app_alert(c,'customer-demo','event-1','order','Booking confirmed','CI fixture')
        app_alert(c,'customer-demo','event-1','order','Booking confirmed','Duplicate')
        app_alert(c,'admin-demo','event-1','order','Booking confirmed','CI fixture')
    try:
        module.STAGING=False
        def inbox(cookie):return client.get('/api/notifications',headers={'Cookie':cookie}).json()
        assert client.get('/api/notifications').status_code==401
        assert inbox(b)['unread']==1 and inbox(a)['unread']==1
        assert inbox(d)=={'items':[],'unread':0}
        alert=inbox(b)['items'][0]['id']
        assert client.post('/api/notifications/read',headers={'Cookie':d},json={'id':alert}).status_code==404
        assert client.post('/api/notifications/read',headers={'Cookie':b},json={'id':alert}).status_code==200
        assert inbox(b)['unread']==0 and inbox(a)['unread']==1
        assert client.post('/api/notifications/read',headers={'Cookie':a},json={'all':True}).status_code==200
        assert inbox(a)['unread']==0
        assert client.post('/api/push/register',headers={'Cookie':b},json={'token':'test-token-not-a-real-token'}).status_code==503
        assert module.deliver('sms',{})[0] is False
        assert module.deliver('whatsapp',{})[0] is False
    finally:
        module.STAGING=True
        with transaction(True) as c:clear_staging_fixtures(c)
    assert client.get('/healthz').json()['empty_preview']
print('Notification deduplication, isolation, read state, disabled providers and cleanup passed.')
