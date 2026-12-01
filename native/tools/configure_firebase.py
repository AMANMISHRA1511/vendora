"""Generate Firebase Android resources from the official client config.
No service-account key belongs in an APK. Fail if the package doesn't match.
"""
import json
import os
from pathlib import Path
from xml.etree.ElementTree import Element, SubElement, ElementTree

app=os.environ['APP']
if app not in ('customer','pandit'):raise RuntimeError('Unknown application')
raw=os.environ.get('FIREBASE_'+app.upper()+'_CONFIG','').strip()
ready=False
if raw:
    config=json.loads(raw)
    if 'private_key' in config or 'client_email' in config:raise RuntimeError('Never use a service account as client config')
    package='com.vedora.nativeapp.'+app
    clients=[c for c in config.get('client',[]) if c['client_info']['android_client_info']['package_name']==package]
    if len(clients)!=1:raise RuntimeError('Firebase Android client does not match application package')
    client=clients[0]
    info=config['project_info']
    values={
        'google_app_id':client['client_info']['mobilesdk_app_id'],
        'gcm_defaultSenderId':str(info['project_number']),
        'google_api_key':client['api_key'][0]['current_key'],
        'project_id':info['project_id'],
    }
    if info.get('storage_bucket'):values['google_storage_bucket']=info['storage_bucket']
    if not all(isinstance(v,str) and v.strip() for v in values.values()):raise RuntimeError('Incomplete Firebase configuration')
    root=Element('resources')
    for name,value in values.items():SubElement(root,'string',name=name,translatable='false').text=value
    out=Path('native/android/app/src/main/res/values/vedora_firebase.xml')
    out.parent.mkdir(parents=True,exist_ok=True)
    ElementTree(root).write(out,encoding='utf-8',xml_declaration=True)
    ready=True
with open(os.environ['GITHUB_ENV'],'a',encoding='utf-8') as f:f.write('FIREBASE_CONFIGURED='+str(ready).lower()+'\n')
print('Firebase Android client configured' if ready else 'Firebase not configured; inbox-only build')
