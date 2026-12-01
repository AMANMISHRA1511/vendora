import unittest,time
from offline_reviewer import issue
from owner_kyc import configured,verify_receipt
class OfflineTests(unittest.TestCase):
    def test_offline_config(self):
        self.assertTrue(configured('x'*32,'test','',offline=True))
        self.assertFalse(configured('short','test','',offline=True))
        self.assertFalse(configured('x'*32,'test',''))
    def test_receipt(self):
        t=int(time.time())
        token=issue('x'*32,'test','Example Owner','owner@example.test','passport',t-10,t)
        self.assertEqual(verify_receipt(token,secret='x'*32,audience='test',name='Example Owner',email='owner@example.test')['method'],'passport')
        with self.assertRaises(ValueError):
            verify_receipt(token,secret='y'*32,audience='test',name='Example Owner',email='owner@example.test')
