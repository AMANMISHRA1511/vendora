"""Only run with the isolated CI PostgreSQL database."""
import os
import json
import time
import base64
import hmac
import hashlib
from unittest.mock import patch
from fastapi.testclient import TestClient
import app as module
from app import app, transaction
assert os.environ.get('VEDORA_CI_TEST_DB')=='1'
assert os.environ['DATABASE_URL'].startswith('postgresql://vedora_test:disposable_ci_database@127.0.0.1:')
assert module.PRELAUNCH and module.STAGING and module.SECURE_COOKIE
secret='disposable-ci-verifier-secret-not-for-production'
invite='disposable-ci-owner-invitation-not-for-production'
mail='onboarding-ci@invalid.test'
settings={'OWNER_ONBOARDING_MODE':'1','OWNER_SETUP_TOKEN':invite,'OWNER_KYC_RECEIPT_SECRET':secret,'OWNER_KYC_AUDIENCE':'ci-onboarding','OWNER_KYC_START_URL':'https://example.test/verify'}
t=int(time.time())
enc=lambda b:base64.urlsafe_b64encode(b).decode().rstrip('=')
payload={'aud':'ci-onboarding','name':'CI Owner','email':mail,'pan_verified':True,'identity_verified':True,'identity_method':'aadhaar_offline','consent_at':t-10,'verified_at':t-5,'expires':t+300,'nonce':'ci_only_nonce_1234567890123456'}
raw=enc(json.dumps(payload).encode())
proof=raw+'.'+enc(hmac.new(secret.encode(),raw.encode(),hashlib.sha256).digest())
data={'name':'CI Owner','email':mail,'phone':'+919999999999','password':'fixture-password-only','city':'CI city','specialty':'CI ceremony','price':100,'setup_token':invite,'verification_receipt':proof}
with patch.dict(os.environ,settings), TestClient(app,base_url='https://testserver') as client:
    with transaction() as c:
        assert not c.execute('SELECT id FROM users WHERE role="admin"').fetchone()
    try:
        assert client.get('/api/owner/setup').json()['available'] is True
        assert client.get('/owner-onboarding').status_code==200
        for flag in ('STAGING_MODE','DEMO_MODE'):
            with patch.dict(os.environ,{flag:'1'}):
                assert client.post('/api/owner/register',json=data).status_code==403
        with patch.dict(os.environ,{'OWNER_ONBOARDING_MODE':'0'}):
            assert client.post('/api/owner/register',json=data).status_code==403
        assert client.post('/api/owner/register',json=dict(data,setup_token='wrong')).status_code==403
        assert client.post('/api/owner/register',json=dict(data,verification_receipt='forged')).status_code==400
        assert client.post('/api/owner/register',headers={'Origin':'https://other.test'},json=data).status_code==403
        assert client.post('/api/register',json={}).status_code==403
        assert client.post('/api/owner/register',json=data).status_code==200
        assert client.post('/api/owner/register',json=data).status_code==409
        assert client.get('/api/owner/setup').json()['available'] is False
        readiness=client.get('/api/release-readiness').json()
        assert readiness['owner_identity_recorded'] is True and readiness['verified_owner'] is False
        assert client.get('/api/site').json()=={'ready':False,'name':'Vedora'}
        assert client.get('/api/pandits').json()==[] and client.get('/api/products').json()==[]
        assert client.get('/api/admin').status_code==503
        for path in ('/api/register','/api/owner/login','/api/customer/login','/api/push/register','/api/razorpay/webhook','/api/admin/payment-settings'):
            assert client.post(path,json={}).status_code==403
        config=client.get('/api/config').json()
        assert config['staging'] and not config['online'] and not config['push_ready']
        assert not module.broker.connected
        assert client.post('/api/logout',json={}).status_code==200
    finally:
        with transaction(True) as c:
            owner=c.execute('SELECT id FROM users WHERE email=?',(mail,)).fetchone()
            if owner:
                c.execute('DELETE FROM sessions WHERE user_id=?',(owner['id'],))
                c.execute('DELETE FROM owner_verification WHERE owner_id=?',(owner['id'],))
                c.execute('DELETE FROM users WHERE id=?',(owner['id'],))
print('Verified private owner onboarding and public pre-launch isolation checks passed.')
