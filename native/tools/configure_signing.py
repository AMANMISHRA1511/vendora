"""Configure a release signer from private GitHub environment secrets."""
import base64
import os
import pathlib
import re

def main():
    names=('VEDORA_SIGNING_KEYSTORE_BASE64','VEDORA_SIGNING_STORE_PASSWORD','VEDORA_SIGNING_KEY_PASSWORD','VEDORA_SIGNING_KEY_ALIAS','VEDORA_SIGNING_CERT_SHA256')
    if not all(os.environ.get(n,'') for n in names):
        raise SystemExit('Missing private release signing configuration.')
    fingerprint=re.sub(r'[^0-9a-fA-F]','',os.environ['VEDORA_SIGNING_CERT_SHA256'])
    if len(fingerprint)!=64:raise SystemExit('Invalid expected signing certificate fingerprint.')
    store=pathlib.Path(os.environ['RUNNER_TEMP'])/'vedora-release.jks'
    try:raw=base64.b64decode(os.environ['VEDORA_SIGNING_KEYSTORE_BASE64'],validate=True)
    except Exception:raise SystemExit('Invalid signing keystore encoding.')
    if len(raw)<100:raise SystemExit('Invalid signing keystore.')
    fd=os.open(store,os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o600)
    with os.fdopen(fd,'wb') as f:f.write(raw)
    p=pathlib.Path('native/android/app/build.gradle.kts')
    source=p.read_text()
    old='signingConfig = signingConfigs.getByName("debug")'
    if source.count(old)!=1:raise SystemExit('Unexpected Android release signing template.')
    if source.count('    buildTypes {')!=1:raise SystemExit('Unexpected Android build configuration.')
    source=source.replace('    buildTypes {','''    signingConfigs {
        create("vedoraRelease") {
            storeFile = file(System.getenv("RUNNER_TEMP") + "/vedora-release.jks")
            storePassword = System.getenv("VEDORA_SIGNING_STORE_PASSWORD")
            keyAlias = System.getenv("VEDORA_SIGNING_KEY_ALIAS")
            keyPassword = System.getenv("VEDORA_SIGNING_KEY_PASSWORD")
        }
    }
    buildTypes {''',1).replace(old,'signingConfig = signingConfigs.getByName("vedoraRelease")')
    p.write_text(source)
    print('Private release signer configured; debug signing removed from release build.')

if __name__=='__main__':main()
