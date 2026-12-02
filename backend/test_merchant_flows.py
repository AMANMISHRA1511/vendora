"""Exercise separate merchant sessions on the disposable PostgreSQL database."""
import base64
import hashlib
import hmac
import json
import os
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from io import BytesIO
from PIL import Image
from fastapi.testclient import TestClient
import app as m

assert os.environ.get('VEDORA_CI_TEST_DB')=='1'
assert m.DATABASE_URL.startswith('postgresql://vedora_test:disposable_ci_database@127.0.0.1:')
assert not m.STAGING
os.environ['VEDORA_MULTI_PANDIT']='1'
m.init_db()

def ok(response):
    assert response.status_code==200,response.text
    return response.json()

def signup(role,name,code=''):
    client=TestClient(m.app,base_url='https://testserver')
    user=ok(client.post('/api/register',json={'role':role,'name':name,'email':name+'@invalid.test',
        'phone':'+919000000001','password':'ci-only-password','pandit_id':code}))['user']
    return client,user

anonymous=TestClient(m.app)
assert ok(anonymous.get('/api/owner/setup'))['available'] is False
assert anonymous.post('/api/owner/register',json={}).status_code==403
assert anonymous.post('/api/register',json={'role':'admin'}).status_code==403
a,provider=signup('pandit','MerchantA')
b,other=signup('pandit','MerchantB')
x,customer=signup('customer','CustomerX',provider['pandit_code'])
y,_=signup('customer','CustomerY',provider['pandit_code'])
z,_=signup('customer','CustomerZ',other['pandit_code'])
assert len(ok(a.get('/api/pandit/customers')))==2
assert len(ok(b.get('/api/pandit/customers')))==1
assert ok(x.get('/api/me'))['user']['pandit']['id']==provider['id']
assert a.post('/api/pandit/login',json={'email':'CustomerX@invalid.test','password':'ci-only-password'}).status_code==401
assert len(ok(a.get('/api/notifications'))['items'])==2
image=BytesIO()
Image.new('RGB',(40,40),'white').save(image,'PNG')
encoded=base64.b64encode(image.getvalue()).decode()
for client,label in ((a,'alpha'),(b,'bravo')):
    ok(client.post('/api/admin/payment-settings',json={'merchant_name':label,'upi_id':label+'@upi',
       'qr':'data:image/png;base64,'+encoded,'allow_offline':True}))
    ok(client.post('/api/pandit/profile',json={'name':label,'city':'Mumbai','specialty':'Puja',
       'price':1000,'phone':'+919000000001','public_call':True}))
ok(a.put('/api/pandit/prices',json={'Puja':1250}))
assert ok(x.get('/api/pandits'))[0]['service_prices']['Puja']==125000
assert ok(z.get('/api/pandits'))[0]['service_prices']['Puja']==100000
assert ok(x.get('/api/config'))['upi_id']=='alpha@upi'
assert ok(z.get('/api/config'))['upi_id']=='bravo@upi'
assert x.get('/api/payment-qr').content.startswith(b'\x89PNG')
product={'name':'Test puja box','contents':'Incense','description':'CI sample','price':300,'stock':1,'image':encoded}
ok(a.post('/api/admin/products',json=product))
item=ok(x.get('/api/products'))[0]
assert item['image'] and ok(z.get('/api/products'))==[]
assert b.post('/api/admin/products',json={**product,'id':item['id']}).status_code==403
cart={'kind':'product','mode':'offline','address':'Disposable test address','items':[{'product_id':item['id'],'qty':1}]}
assert z.post('/api/orders',json=cart).status_code==404
def race(payload):
    with ThreadPoolExecutor(2) as pool:
        responses=list(pool.map(lambda c:c.post('/api/orders',json=payload),(x,y)))
    assert sorted(r.status_code for r in responses)==[200,409],[(r.status_code,r.text) for r in responses]
    index=next(i for i,r in enumerate(responses) if r.status_code==200)
    return (x,y)[index],responses[index].json()['id']
race(cart)
future=datetime.now(timezone.utc)+timedelta(days=7)
slot_payload={'start':future.isoformat(),'duration':60}
ok(a.post('/api/pandit/slots',json=slot_payload))
assert a.post('/api/pandit/slots',json=slot_payload).status_code==409
slots='/api/pandits/'+provider['id']+'/slots'
sid=ok(x.get(slots))[0]['id']
assert ok(z.get(slots))==[]
ok(a.put('/api/pandit/slots/'+sid,json={**slot_payload,'start':(future+timedelta(days=1)).isoformat()}))
appointment={'kind':'appointment','mode':'offline','slot_id':sid,'venue':'CI test ceremony venue'}
assert z.post('/api/orders',json=appointment).status_code==403
winner,oid=race(appointment)
assert ok(x.get(slots))==[]
ok(winner.post('/api/orders/'+oid+'/cancel'))
assert len(ok(x.get(slots)))==1
order=ok(x.post('/api/orders',json={**appointment,'mode':'manual','payment_choice':'advance'}))
pay=order['manual']
assert pay['upi_id']=='alpha@upi' and pay['qr'] and pay['amount']==30000
review='/api/admin/payments/'+pay['id']+'/review'
proof={'reference':'CI-TEST-001'}
detail=ok(x.post('/api/orders/'+order['id']+'/manual/'+pay['id'],json=proof))
assert detail['paid']==0 and detail['payment_status']=='pending'
assert b.post(review,json={'approve':True,'bank_verified':True}).status_code==403
assert a.post(review,json={'approve':True}).status_code==400
ok(a.post(review,json={'approve':True,'bank_verified':True}))
detail=ok(x.get('/api/orders/'+order['id']))
assert detail['paid']==30000 and detail['payment_status']=='partially_paid'
second=ok(x.post('/api/orders/'+order['id']+'/pay',json={'mode':'manual'}))['manual']
assert x.post('/api/orders/'+order['id']+'/manual/'+second['id'],json=proof).status_code==409
assert ok(b.get('/api/pandit/dashboard'))['orders']==[]
assert ok(a.get('/api/pandit/dashboard'))['metrics']['paid']==30000
chat=ok(x.post('/api/chat/start',json={'pandit_id':provider['id']}))['id']
ok(x.post('/api/chats/'+chat,json={'body':'Test message'}))
assert b.get('/api/chats/'+chat).status_code==404
with m.transaction(True) as c:
    c.execute('UPDATE payments SET method="online",gateway_order=? WHERE id=?',('ci-gateway-order',second['id']))
payload=json.dumps({'event':'payment.captured','payload':{'payment':{'entity':{'order_id':'ci-gateway-order','id':'ci-payment','currency':'INR','amount':70000,'status':'captured'}}}}).encode()
webhook='/api/razorpay/webhook'
assert x.post(webhook,content=payload).status_code==400
os.environ['RAZORPAY_WEBHOOK_SECRET']='isolated-test-only'
signature=hmac.new(b'isolated-test-only',payload,hashlib.sha256).hexdigest()
for _ in range(2):ok(x.post(webhook,content=payload,headers={'X-Razorpay-Signature':signature}))
assert ok(x.get('/api/orders/'+order['id']))['paid']==100000
print('Merchant isolation, slot and stock races, cancellation, QR checkout, manual approval, duplicate reference, webhook idempotency, chat and inbox passed.')
