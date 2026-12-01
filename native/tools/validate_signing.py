"""Verify the release signing identity privately; no build or publication."""
import base64
import hashlib
import os
from pathlib import Path
import re
import subprocess
import tempfile

def verify():
    names=('VEDORA_SIGNING_KEYSTORE_BASE64','VEDORA_SIGNING_STORE_PASSWORD',
           'VEDORA_SIGNING_KEY_PASSWORD','VEDORA_SIGNING_KEY_ALIAS','VEDORA_SIGNING_CERT_SHA256')
    if not all(os.environ.get(k) for k in names):
        raise ValueError('Missing signing configuration')
    expected=re.sub(r'[^0-9a-fA-F]','',os.environ[names[-1]]).lower()
    if len(expected)!=64:
        raise ValueError('Invalid expected certificate fingerprint')
    raw=base64.b64decode(os.environ[names[0]],validate=True)
    with tempfile.TemporaryDirectory() as directory:
        store=Path(directory)/'signer.jks'
        store.write_bytes(raw)
        store.chmod(0o600)
        args=['keytool','-exportcert','-keystore',str(store),'-alias',os.environ[names[3]],
              '-storepass:env',names[1]]
        result=subprocess.run(args,capture_output=True,check=True)
        if hashlib.sha256(result.stdout).hexdigest()!=expected:
            raise ValueError('Signing certificate mismatch')
        # Sign a disposable test JAR to verify both key and store passwords.
        import zipfile
        jar=Path(directory)/'check.jar'
        with zipfile.ZipFile(jar,'w') as archive:
            archive.writestr('check.txt','Vedora signing validation')
        subprocess.run(['jarsigner','-keystore',str(store),'-storepass:env',names[1],
                        '-keypass:env',names[2],str(jar),os.environ[names[3]]],
                       capture_output=True,check=True)
        subprocess.run(['jarsigner','-verify',str(jar)],capture_output=True,check=True)
    print('Private signing configuration validated; certificate SHA-256:',expected)

if __name__=='__main__':
    try:
        verify()
    except Exception:
        raise SystemExit('Signing validation failed; verify the existing owner backup and configured secrets.')
