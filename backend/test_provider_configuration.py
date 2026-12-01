"""Test configuration boundaries without any real merchant or private key."""
import json
import os
import unittest
from unittest.mock import patch
import app
import push_delivery

class GatewayConfigurationTests(unittest.TestCase):
    def setUp(self):
        self.env=patch.dict(os.environ,{'RAZORPAY_KEY_ID':'rzp_live_example123','RAZORPAY_KEY_SECRET':'fixture-only','RAZORPAY_WEBHOOK_SECRET':'fixture-only'},clear=False)
        self.env.start()
        self.addCleanup(self.env.stop)
    def test_matching_server_key_only(self):
        with patch.object(app,'STAGING',False):
            self.assertTrue(app.online_enabled({'gateway_key':'rzp_live_example123'}))
            self.assertFalse(app.online_enabled({'gateway_key':'rzp_live_other123'}))
            self.assertFalse(app.online_enabled({'gateway_key':'rzp_test_example123'}))
            self.assertFalse(app.online_enabled({'gateway_key':''}))
    def test_no_secret_no_payments(self):
        with patch.object(app,'STAGING',False),patch.dict(os.environ,{'RAZORPAY_KEY_SECRET':''}):
            self.assertFalse(app.online_enabled({'gateway_key':'rzp_live_example123'}))
    def test_preview_never_enables_gateway(self):
        with patch.object(app,'STAGING',True):
            self.assertFalse(app.online_enabled({'gateway_key':'rzp_live_example123'}))
    def test_first_key_adopted_only_into_empty_installation(self):
        # The disposable CI database is the only database permitted in this test.
        self.assertEqual(os.getenv('VEDORA_CI_TEST_DB'),'1')
        self.assertTrue(os.environ['DATABASE_URL'].startswith('postgresql://vedora_test:disposable_ci_database@127.0.0.1:'))
        with app.transaction(True) as c:
            original=app.settings(c)['gateway_key']
            c.execute('UPDATE payment_settings SET gateway_key=? WHERE id=1',('',))
        try:
            with patch.object(app,'STAGING',False),patch.dict(os.environ,{'OWNER_SETUP_TOKEN':'fixture-only-not-a-production-token-12345'}):
                app.init_db()
                with app.transaction() as c:
                    self.assertEqual(app.settings(c)['gateway_key'],'rzp_live_example123')
                with patch.dict(os.environ,{'RAZORPAY_KEY_ID':'rzp_live_different123'}):
                    app.init_db()
                    with app.transaction() as c:
                        self.assertEqual(app.settings(c)['gateway_key'],'rzp_live_example123')
                        self.assertFalse(app.online_enabled(app.settings(c)))
        finally:
            with app.transaction(True) as c:c.execute('UPDATE payment_settings SET gateway_key=? WHERE id=1',(original,))

class PushConfigurationTests(unittest.TestCase):
    def test_invalid_and_mismatched_configuration(self):
        for raw in ('','{','{}',json.dumps({'type':'service_account','project_id':'other-project'})):
            with patch.dict(os.environ,{'FIREBASE_PROJECT_ID':'vedora-9f65c','FIREBASE_SERVICE_ACCOUNT_JSON':raw}):
                self.assertFalse(push_delivery.configured())
    def test_requires_valid_service_account_key(self):
        raw=json.dumps({'type':'service_account','project_id':'vedora-9f65c'})
        with patch.dict(os.environ,{'FIREBASE_PROJECT_ID':'vedora-9f65c','FIREBASE_SERVICE_ACCOUNT_JSON':raw}),patch.object(push_delivery,'credentials',side_effect=ValueError('invalid')):
            self.assertFalse(push_delivery.configured())
        with patch.dict(os.environ,{'FIREBASE_PROJECT_ID':'vedora-9f65c','FIREBASE_SERVICE_ACCOUNT_JSON':raw}),patch.object(push_delivery,'credentials',return_value=object()):
            self.assertTrue(push_delivery.configured())

if __name__=='__main__':unittest.main()
