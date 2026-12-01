"""Verify a minimal, signed owner identity receipt from a trusted verifier.

This is the integration boundary, not a PAN or Aadhaar verification service.
Only a contracted, authorized verifier should issue a receipt after real checks.
Do not send or retain raw document numbers, images, biometrics or OTPs here.
"""
import base64
import hashlib
import hmac
import json
import re
import time
from urllib.parse import urlparse

METHODS = ('aadhaar_offline', 'passport', 'driving_licence', 'voter_id')
FIELDS = frozenset(('aud','name','email','pan_verified','identity_verified','identity_method','consent_at','verified_at','expires','nonce'))

def configured(secret, audience, start_url, offline=False):
    if offline:
        return len(secret.encode()) >= 32 and bool(audience)
    try:
        u = urlparse(start_url)
        return len(secret.encode()) >= 32 and bool(audience) and u.scheme == 'https' and bool(u.hostname) and not u.username and not u.password and not u.fragment
    except ValueError:
        return False

def decode(value):
    return base64.b64decode(value + '=' * (-len(value) % 4), altchars=b'-_', validate=True)

def verify_receipt(token, *, secret, audience, name, email, timestamp=None):
    """Return verification metadata only; reject malformed, expired or unbound proof."""
    t = int(time.time()) if timestamp is None else timestamp
    if len(secret.encode()) < 32 or not audience or not isinstance(token,str) or len(token)>4096:
        raise ValueError('Verification is not configured or the receipt is invalid.')
    try:
        payload, signature = token.split('.')
        expected = hmac.new(secret.encode(),payload.encode('ascii'),hashlib.sha256).digest()
        if not hmac.compare_digest(expected,decode(signature)):
            raise ValueError()
        data = json.loads(decode(payload))
        if not isinstance(data,dict) or set(data)!=FIELDS:raise ValueError()
        if data['aud']!=audience or data['name'].strip().casefold()!=name.strip().casefold() or data['email'].strip().casefold()!=email.strip().casefold():raise ValueError()
        if data['pan_verified'] is not True or data['identity_verified'] is not True or data['identity_method'] not in METHODS:raise ValueError()
        consent,verified,expires=(data[k] for k in ('consent_at','verified_at','expires'))
        if not all(type(x) is int for x in (consent,verified,expires)):raise ValueError()
        if not (t-86400*7 <= consent <= verified <= t+60 and t < expires <= verified+86400):raise ValueError()
        if not isinstance(data['nonce'],str) or not re.fullmatch(r'[A-Za-z0-9_-]{24,100}',data['nonce']):raise ValueError()
    except (ValueError,TypeError,KeyError,AttributeError,UnicodeError):
        raise ValueError('Complete PAN and identity verification with the authorized verifier and use a valid receipt.') from None
    return {'method':data['identity_method'],'consent_at':consent,'verified_at':verified,'receipt_hash':hashlib.sha256((audience+':'+data['nonce']).encode()).hexdigest()}
