import base64, hashlib, hmac, json, unittest
from owner_kyc import verify_receipt, configured
S='unit-test-only-secret-not-a-production-key'
T=1800000000
def sign(p):
    enc=lambda b:base64.urlsafe_b64encode(b).decode().rstrip('=')
    a=enc(json.dumps(p).encode())
    return a+'.'+enc(hmac.new(S.encode(),a.encode(),hashlib.sha256).digest())
class KycTests(unittest.TestCase):
    def setUp(self):
        self.payload=dict(aud='test-installation',name='Example Owner',email='owner@example.test',pan_verified=True,identity_verified=True,identity_method='aadhaar_offline',consent_at=T-100,verified_at=T-50,expires=T+100,nonce='unit_test_nonce_1234567890')
    def verify(self,p):
        return verify_receipt(sign(p),secret=S,audience='test-installation',name='Example Owner',email='owner@example.test',timestamp=T)
    def test_valid_and_alternative(self):
        self.assertEqual(self.verify(self.payload)['method'],'aadhaar_offline')
        self.assertEqual(self.verify(dict(self.payload,identity_method='passport'))['method'],'passport')
    def test_reject_invalid(self):
        for change in (dict(pan_verified=False),dict(identity_verified=False),dict(expires=T),dict(aud='other'),dict(email='other@example.test'),dict(aadhaar_number='not_allowed'),dict(consent_at=T+100)):
            with self.subTest(change=change):
                with self.assertRaises(ValueError):self.verify(dict(self.payload,**change))
    def test_forgery(self):
        with self.assertRaises(ValueError):
            verify_receipt(sign(self.payload)+'A',secret=S,audience='test-installation',name='Example Owner',email='owner@example.test',timestamp=T)
    def test_configuration(self):
        self.assertTrue(configured(S,'test','https://example.test/verify'))
        self.assertFalse(configured(S,'test','http://example.test/verify'))
if __name__=='__main__':unittest.main()
