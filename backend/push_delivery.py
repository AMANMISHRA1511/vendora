"""Optional, free Firebase Cloud Messaging HTTP v1 transport.
Event labels appear on the lock screen; private details stay in the app.
Never commit service account credentials or device tokens.
"""
import json
import os
import re
from functools import lru_cache
from google.oauth2.service_account import Credentials
from google.auth.transport.requests import AuthorizedSession

def configured():
    project=os.getenv('FIREBASE_PROJECT_ID','').strip()
    raw=os.getenv('FIREBASE_SERVICE_ACCOUNT_JSON','').strip()
    if not raw or not re.fullmatch(r'[a-z][a-z0-9-]{3,62}',project):return False
    try:
        info=json.loads(raw)
        if not isinstance(info,dict) or info.get('type')!='service_account' or info.get('project_id')!=project:return False
        credentials(raw)
        return True
    except (ValueError,TypeError,KeyError,AttributeError):
        return False

@lru_cache(maxsize=1)
def credentials(raw):
    return Credentials.from_service_account_info(json.loads(raw),scopes=['https://www.googleapis.com/auth/firebase.messaging'])

def send(token,alert_id,title='Vedora',body='You have a new update. Open the app to view it.'):
    if not configured():raise RuntimeError('Firebase server credentials are missing or invalid')
    project=os.environ['FIREBASE_PROJECT_ID'].strip()
    if not re.fullmatch(r'[a-z][a-z0-9-]{3,62}',project):raise ValueError('Invalid Firebase project ID')
    cred=credentials(os.environ['FIREBASE_SERVICE_ACCOUNT_JSON'])
    is_call=title.startswith(('Incoming voice call from ','Incoming video call from '))
    android_options={'tag':alert_id,'channel_id':'vedora_calls_v1' if is_call else 'vedora_alerts_v2','sound':'default','visibility':'PRIVATE','notification_priority':'PRIORITY_MAX' if is_call else 'PRIORITY_HIGH'}
    android={'priority':'HIGH','notification':android_options}
    if is_call:android['ttl']='60s'
    with AuthorizedSession(cred) as session:
        r=session.post('https://fcm.googleapis.com/v1/projects/'+project+'/messages:send',json={
            'message':{'token':token,'notification':{'title':title,'body':body},'data':{'alert_id':alert_id},'android':android,'apns':{'headers':{'apns-push-type':'alert','apns-priority':'10'},'payload':{'aps':{'sound':'default'}}}}
        },timeout=12)
        if r.status_code==404:
            try:
                if any(d.get('errorCode')=='UNREGISTERED' for d in r.json().get('error',{}).get('details',[])):return False
            except (ValueError,AttributeError):pass
        r.raise_for_status()
        return bool(r.json().get('name')) or (_ for _ in ()).throw(RuntimeError('FCM did not return message ID'))
