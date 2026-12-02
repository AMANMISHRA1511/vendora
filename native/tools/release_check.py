"""Release builds must target a configured, separate production API."""
import json
import os
import re
from urllib.parse import urlsplit
from urllib.request import build_opener, HTTPRedirectHandler, Request

def valid_origin(value):
    try:
        u=urlsplit(value)
        return (u.scheme=='https' and bool(u.hostname) and not u.username and not u.password
                and u.port in (None,443) and u.path in ('','/') and not u.query and not u.fragment
                and not any(word in u.hostname.lower() for word in ('staging','preview','localhost'))
                and '.' in u.hostname)
    except ValueError:return False

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs):return None

def fetch(origin,path):
    with build_opener(NoRedirect()).open(Request(origin.rstrip('/')+path,headers={'Accept':'application/json'}),timeout=30) as r:
        data=json.loads(r.read(131072))
    if not isinstance(data,dict):raise ValueError('Invalid API response')
    return data

def missing(health,config,site,setup,readiness):
    checks={
      'Production PostgreSQL':health.get('status')=='ok' and health.get('database')=='postgresql' and health.get('staging') is False,
      'No preview or demo mode':config.get('staging') is False and config.get('demo') is False,
      'Verified owner':site.get('ready') is True and readiness.get('verified_owner') is True,
      'Identity provider':setup.get('kyc_ready') is True,
      'Configured payment method':config.get('gateway_test') is False and ((config.get('online') is True and str(config.get('key','')).startswith('rzp_live_')) or (config.get('manual') is True and (bool(str(config.get('upi_id') or '').strip()) or config.get('has_qr') is True))),
      'Firebase push server':config.get('push_ready') is True,
      'No paid SMS/WhatsApp':config.get('paid_sms') is False and config.get('paid_whatsapp') is False,
      'Secure production configuration':readiness.get('secure_cookies') is True and readiness.get('production_database_confirmed') is True,
    }
    if readiness.get('multi_pandit') is True:
        # No global owner, merchant account or recipient is provisioned by public signup.
        del checks['Verified owner'],checks['Identity provider'],checks['Configured payment method']
        checks['Administrator signup closed']=setup.get('available') is False and readiness.get('public_admin_registration') is False
        checks['Merchant-scoped checkout']=readiness.get('merchant_scoped_checkout') is True and config.get('gateway_test') is False
        checks['PostgreSQL live events']=readiness.get('live_connected') is True
    return [name for name,ok in checks.items() if not ok]

def main():
    origin=os.environ.get('VEDORA_PRODUCTION_ORIGIN','')
    if not valid_origin(origin):raise SystemExit('A distinct HTTPS production API origin is required.')
    try:
        failures=missing(*(fetch(origin,path) for path in ('/healthz','/api/config','/api/site','/api/owner/setup','/api/release-readiness')))
    except Exception:raise SystemExit('Production API readiness could not be verified.')
    if failures:raise SystemExit('Release blocked: '+', '.join(failures))
    print('Production API configuration checks passed. Device and transaction testing still required.')

if __name__=='__main__':main()
