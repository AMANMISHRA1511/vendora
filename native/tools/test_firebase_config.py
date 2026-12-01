import copy
import json
import unittest
from configure_firebase import CLIENT_FILE, resources

class ClientConfigTests(unittest.TestCase):
    def setUp(self):
        self.config=json.loads(CLIENT_FILE.read_text(encoding='utf-8'))
    def test_verified_packages_and_project(self):
        customer=resources('customer',self.config)
        pandit=resources('pandit',self.config)
        self.assertEqual(customer['project_id'],'vedora-9f65c')
        self.assertEqual(customer['gcm_defaultSenderId'],'363217990951')
        self.assertEqual(pandit['project_id'],customer['project_id'])
        self.assertNotEqual(customer['google_app_id'],pandit['google_app_id'])
    def test_server_secrets_rejected(self):
        for secret in ('private_key','client_secret','access_token'):
            config=copy.deepcopy(self.config)
            config['client'][0][secret]='fixture'
            with self.assertRaises(ValueError):resources('customer',config)
    def test_mismatched_project_rejected(self):
        config=copy.deepcopy(self.config)
        config['project_info']['project_number']='999999'
        with self.assertRaises(ValueError):resources('pandit',config)
    def test_wrong_package_rejected(self):
        with self.assertRaises(ValueError):resources('other',self.config)
    def test_duplicate_client_rejected(self):
        config=copy.deepcopy(self.config)
        config['client'].append(config['client'][0])
        with self.assertRaises(ValueError):resources('customer',config)
if __name__=='__main__':unittest.main()
