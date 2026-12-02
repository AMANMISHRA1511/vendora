import unittest
from release_check import valid_origin, missing

class ReleaseChecks(unittest.TestCase):
    def test_reject_insecure_and_preview_origins(self):
        for x in ('','http://vedora.app','https://vedora-staging.onrender.com','https://user:pass@vedora.app','https://vedora.app/api','https://vedora.app?token=x'):
            self.assertFalse(valid_origin(x),x)
        self.assertTrue(valid_origin('https://api.vedora.app'))
    def test_reject_unconfigured_backend(self):
        self.assertEqual(len(missing({}, {}, {}, {}, {})),8)
    def test_reject_test_gateway(self):
        health={'status':'ok','database':'postgresql','staging':False}
        config={'staging':False,'demo':False,'online':True,'gateway_test':True,'key':'rzp_test_example','push_ready':True,'paid_sms':False,'paid_whatsapp':False}
        site={'ready':True};setup={'kyc_ready':True}
        readiness={'verified_owner':True,'secure_cookies':True,'production_database_confirmed':True}
        self.assertEqual(missing(health,config,site,setup,readiness),['Configured payment method'])
        config.update(gateway_test=False,key='rzp_live_example')
        self.assertEqual(missing(health,config,site,setup,readiness),[])
        config.update(online=False,key='',manual=True,upi_id='merchant@upi')
        self.assertEqual(missing(health,config,site,setup,readiness),[])
        config.update(upi_id='',has_qr=True)
        self.assertEqual(missing(health,config,site,setup,readiness),[])
        config.update(has_qr=False)
        self.assertEqual(missing(health,config,site,setup,readiness),['Configured payment method'])
    def test_multi_pandit_requires_scoping_and_events_without_global_owner(self):
        health={'status':'ok','database':'postgresql','staging':False}
        cfg={'staging':False,'demo':False,'gateway_test':False,'push_ready':True,'paid_sms':False,'paid_whatsapp':False}
        readiness={'multi_pandit':True,'secure_cookies':True,'production_database_confirmed':True,'public_admin_registration':False,'merchant_scoped_checkout':True,'live_connected':True}
        self.assertEqual(missing(health,cfg,{}, {'available':False},readiness),[])
        self.assertIn('Administrator signup closed',missing(health,cfg,{}, {'available':True},readiness))
        self.assertIn('PostgreSQL live events',missing(health,cfg,{}, {'available':False},{**readiness,'live_connected':False}))
if __name__=='__main__':unittest.main()
