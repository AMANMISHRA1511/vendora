"""Remove legacy fixtures only from the isolated staging database.

Never run this cleanup against production or an unrecognized dataset.
Any unrecognized record aborts the transaction before a deletion is made.
"""
import logging

LOG=logging.getLogger('vedora.cleanup')
LEGACY_PRODUCTS = [('satyanarayan','Satyanarayan Puja Box','Everything for a peaceful Satyanarayan katha.','Roli, chawal, moli, kapoor, diya, incense, supari and puja essentials',89900,12,'satya'),('griha','Griha Pravesh Puja Box','A thoughtful collection for your new home.','Kalash, haldi, kumkum, sacred thread, havan samagri, diya and incense',149900,9,'griha'),('ganesh','Ganesh Puja Box','Simple essentials for daily or special Ganesh puja.','Kumkum, durva substitute listing, cotton wicks, diya, incense and roli',59900,15,'ganesh'),('havan','Havan Samagri Box','A curated set of ritual materials.','Havan samagri, ghee, camphor, sacred wood, moli and rice',119900,8,'havan')]
TABLES=('users','products','orders','slots','items','payments','sessions','chats','messages','outbox','owner_verification','app_notifications','push_devices')
def counts(c):
    return {t:c.execute('SELECT count(*) AS n FROM '+t).fetchone()['n'] for t in TABLES}

def clear_staging_fixtures(c):
    before=counts(c)
    if not any(before.values()):
        return before
    # A staging signup was forcibly assigned this exact fictional name/phone.
    # Seeded owner/customer IDs are reserved and explicitly marked as demo.
    for u in c.execute('SELECT id,email,name,phone,role,demo FROM users').fetchall():
        seeded=u['demo']==1 and u['id'] in ('admin-demo','pandit-demo','customer-demo')
        signup=(u['role']=='customer' and u['email'].lower().endswith('@example.test') and u['name']=='Test Customer' and u['phone']=='+910000000004')
        if not (seeded or signup):
            raise RuntimeError('Fixture cleanup blocked: unrecognized account. No records deleted.')
    expected={p[0]:(p[1],p[2],p[3],p[4],p[6]) for p in LEGACY_PRODUCTS}
    for p in c.execute('SELECT id,name,description,contents,price,art FROM products').fetchall():
        if p['id'] not in expected or tuple(p[k] for k in ('name','description','contents','price','art'))!=expected[p['id']]:
            raise RuntimeError('Fixture cleanup blocked: unrecognized catalog entry. No records deleted.')
    if before['owner_verification'] or before['payments']:
        raise RuntimeError('Fixture cleanup blocked: verified identity or payment record. No records deleted.')
    if c.execute('SELECT id FROM orders WHERE mode!=? OR payment_id IS NOT NULL OR razorpay_order IS NOT NULL LIMIT 1',('offline',)).fetchone():
        raise RuntimeError('Fixture cleanup blocked: payment-linked order. No records deleted.')
    if c.execute('SELECT id FROM outbox WHERE status=? LIMIT 1',('sent',)).fetchone():
        raise RuntimeError('Fixture cleanup blocked: sent notifications. No records deleted.')
    if c.execute('SELECT id FROM site_profile WHERE photo!=? LIMIT 1',('',)).fetchone():
        raise RuntimeError('Fixture cleanup blocked: custom profile image. No records deleted.')
    # All remaining operational rows belong to the identified fictional dataset.
    # Foreign-key dependent rows must be removed before parent rows.
    for table in ('push_devices','app_notifications','outbox','messages','chats','items','orders','slots','sessions','products','users'):
        c.execute('DELETE FROM '+table)
    after=counts(c)
    if any(after.values()):
        raise RuntimeError('Fixture cleanup did not empty the test dataset; transaction rolled back.')
    return before
