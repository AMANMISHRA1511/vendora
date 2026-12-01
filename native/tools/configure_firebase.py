"""Generate Android Firebase SDK resources; never accept server credentials.

Bundled client-only values were verified against the Vedora Firebase console
and the Firebase-only API allowlist in Google Cloud Console. Firebase API keys
identify a project, not authorize access. Explicit config overrides may be
supplied through the existing protected CI environment variables.
"""
import json
import os
import re
from pathlib import Path
from xml.etree.ElementTree import Element, SubElement, ElementTree

CLIENT_FILE=Path(__file__).resolve().parent.parent/'config'/'firebase-android-client.json'

def reject_credentials(value):
    if isinstance(value,dict):
        if any(k in value for k in ('private_key','private_key_id','client_email','client_secret','refresh_token','access_token')):
            raise ValueError('Server credentials must never be included in a mobile configuration')
        for v in value.values():reject_credentials(v)
    elif isinstance(value,list):
        for v in value:reject_credentials(v)

def resources(app,config):
    if app not in ('customer','pandit'):raise ValueError('Unknown application')
    reject_credentials(config)
    package='com.vedora.nativeapp.'+app
    clients=[c for c in config.get('client',[]) if c['client_info']['android_client_info']['package_name']==package]
    if len(clients)!=1:raise ValueError('Firebase client must match the Android package exactly')
    c=clients[0]
    info=config['project_info']
    values={'google_app_id':c['client_info']['mobilesdk_app_id'],'gcm_defaultSenderId':str(info['project_number']),'google_api_key':c['api_key'][0]['current_key'],'project_id':info['project_id']}
    if info.get('storage_bucket'):values['google_storage_bucket']=info['storage_bucket']
    if not all(isinstance(v,str) and v.strip() for v in values.values()):raise ValueError('Incomplete Firebase client configuration')
    number=values['gcm_defaultSenderId']
    if not re.fullmatch(r'\d+',number) or not re.fullmatch(r'1:'+number+r':android:[0-9a-f]+',values['google_app_id']):
        raise ValueError('Firebase app ID must belong to the configured project number')
    if not re.fullmatch(r'AIza[0-9A-Za-z_-]{35}',values['google_api_key']) or not re.fullmatch(r'[a-z][a-z0-9-]{3,62}',values['project_id']):
        raise ValueError('Invalid Firebase client identifiers')
    return values

def main():
    app=os.environ['APP']
    if app not in ('customer','pandit'):raise ValueError('Unknown application')
    raw=os.environ.get('FIREBASE_'+app.upper()+'_CONFIG','').strip()
    if not raw and os.environ.get('USE_VEDORA_FIREBASE_CLIENT')=='1':
        raw=CLIENT_FILE.read_text(encoding='utf-8')
    out=Path('native/android/app/src/main/res/values/vedora_firebase.xml')
    if raw:
        values=resources(app,json.loads(raw))
        root=Element('resources')
        for name,value in values.items():SubElement(root,'string',name=name,translatable='false').text=value
        out.parent.mkdir(parents=True,exist_ok=True)
        ElementTree(root).write(out,encoding='utf-8',xml_declaration=True)
    else:
        out.unlink(missing_ok=True)
    with open(os.environ['GITHUB_ENV'],'a',encoding='utf-8') as f:
        f.write('FIREBASE_CONFIGURED='+str(bool(raw)).lower()+'\n')
    print('Firebase Android client configured' if raw else 'Firebase not configured; inbox-only build')

if __name__=='__main__':main()
