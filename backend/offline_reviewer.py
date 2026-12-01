"""Offline receipt issuer for a separately authorized identity reviewer.
Run only after actual consent, identity and PAN checks. Never enter document numbers.
"""
import argparse
import base64
import getpass
import hashlib
import hmac
import json
import secrets
import time
from owner_kyc import METHODS, verify_receipt

def issue(secret, audience, name, email, method, consent_at, verified_at):
    if method not in METHODS or len(secret.encode()) < 32 or not audience:
        raise ValueError("Invalid reviewer configuration")
    data = dict(aud=audience, name=name.strip(), email=email.strip().lower(),
                pan_verified=True, identity_verified=True, identity_method=method,
                consent_at=consent_at, verified_at=verified_at,
                expires=verified_at+3600, nonce=secrets.token_urlsafe(32))
    enc=lambda b:base64.urlsafe_b64encode(b).decode().rstrip("=")
    payload=enc(json.dumps(data,separators=(",",":")).encode())
    token=payload+"."+enc(hmac.new(secret.encode(),payload.encode(),hashlib.sha256).digest())
    verify_receipt(token,secret=secret,audience=audience,name=name,email=email)
    return token

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--audience",required=True)
    p.add_argument("--method",choices=METHODS,required=True)
    args=p.parse_args()
    name=input("Verified name: ").strip()
    email=input("Verified email: ").strip()
    if input("Confirm actual identity, email, PAN checks and consent completed (type VERIFIED): ")!="VERIFIED":
        p.error("No receipt issued")
    consent=int(input("Actual consent timestamp (Unix seconds): "))
    secret=getpass.getpass("Private reviewer signing secret: ")
    print(issue(secret,args.audience,name,email,args.method,consent,int(time.time())))

if __name__=="__main__":
    main()
