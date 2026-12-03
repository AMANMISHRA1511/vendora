"""Vedora: mobile-first booking and puja box marketplace."""
import os, sqlite3, json, time, secrets, hashlib, hmac, re, threading, uuid
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo
from pathlib import Path
from contextlib import contextmanager, asynccontextmanager
from urllib.parse import parse_qsl, quote, urlparse
from html import escape
from starlette.concurrency import run_in_threadpool
import requests
import base64, io
from PIL import Image
from fastapi import FastAPI, Request, HTTPException
from fastapi.responses import FileResponse, JSONResponse, HTMLResponse, StreamingResponse
from fastapi.staticfiles import StaticFiles
try:
    from dotenv import load_dotenv
    load_dotenv()
except ImportError:
    pass
import asyncio
from live import broker, install as install_live
from staging_cleanup import clear_staging_fixtures, counts as staging_counts
import logging
from push_delivery import configured as push_configured, send as push_send
from owner_kyc import configured as kyc_configured, verify_receipt, METHODS as ID_METHODS
ROOT = Path(__file__).resolve().parent

def ui_version():
    h=hashlib.sha256()
    for p in sorted((ROOT/'static').glob('*')):
        if p.is_file() and p.suffix in ('.html','.js','.css'):
            h.update(p.name.encode());h.update(p.read_bytes())
    return h.hexdigest()[:16]
UI_VERSION=ui_version()
DB = Path(os.getenv('VEDORA_DB', str(ROOT / 'data' / 'vedora.sqlite3')))
IST = ZoneInfo('Asia/Kolkata')
DEMO = False  # Application startup never seeds demo data.
SECURE_COOKIE = os.getenv('SECURE_COOKIE', '0') == '1'
HOLD = 15 * 60
STOP = threading.Event()
PRELAUNCH = os.getenv('PRELAUNCH_MODE', '0') == '1'
STAGING = PRELAUNCH or os.getenv('STAGING_MODE', '0') == '1' or os.getenv('DEMO_MODE', '0') == '1'
DATABASE_URL = os.getenv('DATABASE_URL', '').strip()
if os.getenv('REQUIRE_DATABASE_URL', '0') == '1' and not DATABASE_URL:
    raise RuntimeError('DATABASE_URL is required; refusing ephemeral database.')

def env(k): return os.getenv(k, '').strip()
def multi_pandit():return env('VEDORA_MULTI_PANDIT')=='1'

def accounts_only():
    return bool(PRELAUNCH and SECURE_COOKIE and DATABASE_URL
                and env('STAGING_MODE') != '1' and env('DEMO_MODE') != '1'
                and env('ENABLE_PUBLIC_REGISTRATION') == '1')

def prelaunch_owner_onboarding():
    """Only permit verified owner registration on a locked production database."""
    return bool(PRELAUNCH and SECURE_COOKIE and DATABASE_URL
                and env('STAGING_MODE')!='1' and env('DEMO_MODE')!='1'
                and env('OWNER_ONBOARDING_MODE')=='1'
                and len(env('OWNER_SETUP_TOKEN'))>=32
                and kyc_configured(env('OWNER_KYC_RECEIPT_SECRET'),env('OWNER_KYC_AUDIENCE'),env('OWNER_KYC_START_URL'),offline=env('OWNER_KYC_MODE')=='offline'))

def now(): return int(time.time())
def fail(code, msg): raise HTTPException(code, msg)
def uid(): return uuid.uuid4().hex
def money(v):
    try: n = int(v)
    except (ValueError, TypeError): fail(400, 'Invalid amount or quantity.')
    return n

def password_hash(s, salt=None):
    salt = salt or secrets.token_hex(16)
    return salt + ':' + hashlib.pbkdf2_hmac('sha256', s.encode(), bytes.fromhex(salt), 240000).hex()
def password_ok(s, hashed):
    return hmac.compare_digest(password_hash(s, hashed.split(':')[0]), hashed)
def phone(v):
    p = re.sub(r'[\s()\-]', '', str(v or ''))
    if re.fullmatch(r'[6-9]\d{9}', p): p = '+91' + p
    if not re.fullmatch(r'\+[1-9]\d{7,14}', p): fail(400, 'Enter a valid mobile number with country code.')
    return p

def field(data, key, minlen=1, maxlen=200):
    v = str(data.get(key, '')).strip()
    if not minlen <= len(v) <= maxlen: fail(400, f'Enter a valid {key.replace("_", " ")}.')
    return v

def connect():
    if DATABASE_URL:
        from dbcompat import PgConnection
        return PgConnection(DATABASE_URL)
    c = sqlite3.connect(str(DB), timeout=15, isolation_level=None)
    c.row_factory = sqlite3.Row
    c.execute('PRAGMA foreign_keys=ON'); c.execute('PRAGMA busy_timeout=15000')
    return c
@contextmanager
def transaction(write=False):
    c = connect()
    try:
        c.execute('BEGIN IMMEDIATE' if write else 'BEGIN')
        yield c
        c.commit()
    except BaseException:
        c.rollback(); raise
    finally: c.close()

def one(c,q,args=()): return c.execute(q,args).fetchone()
def rows(c,q,args=()): return [dict(r) for r in c.execute(q,args).fetchall()]
def public_user(r):
    return {k:r[k] for k in ('id','name','email','phone','role','notify','active')}

def init_db():
    if not DATABASE_URL: DB.parent.mkdir(parents=True,exist_ok=True)
    c=connect(); c.execute('PRAGMA journal_mode=WAL')
    c.executescript('''
    CREATE TABLE IF NOT EXISTS users(id TEXT PRIMARY KEY,name TEXT NOT NULL,email TEXT UNIQUE COLLATE NOCASE NOT NULL,phone TEXT NOT NULL,pw TEXT NOT NULL,role TEXT NOT NULL CHECK(role IN ('customer','pandit','admin')),city TEXT NOT NULL DEFAULT '',specialty TEXT NOT NULL DEFAULT '',bio TEXT NOT NULL DEFAULT '',price INTEGER NOT NULL DEFAULT 0,public_call INTEGER NOT NULL DEFAULT 0,notify INTEGER NOT NULL DEFAULT 0,active INTEGER NOT NULL DEFAULT 1,demo INTEGER NOT NULL DEFAULT 0,created INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS pandit_codes(pandit_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,code TEXT NOT NULL UNIQUE);
    CREATE TABLE IF NOT EXISTS customer_pandits(customer_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,pandit_id TEXT NOT NULL REFERENCES users(id),CHECK(customer_id<>pandit_id));
    CREATE INDEX IF NOT EXISTS customer_pandits_provider ON customer_pandits(pandit_id,customer_id);
    CREATE TABLE IF NOT EXISTS app_notifications(id TEXT PRIMARY KEY,user_id TEXT NOT NULL REFERENCES users(id),event_key TEXT NOT NULL,kind TEXT NOT NULL,title TEXT NOT NULL,body TEXT NOT NULL,reference TEXT NOT NULL DEFAULT '',created INTEGER NOT NULL,read_at INTEGER,UNIQUE(user_id,event_key));
    CREATE INDEX IF NOT EXISTS app_notifications_inbox ON app_notifications(user_id,read_at,created);
    CREATE TABLE IF NOT EXISTS push_devices(id TEXT PRIMARY KEY,user_id TEXT NOT NULL REFERENCES users(id),session_hash TEXT NOT NULL,token TEXT NOT NULL UNIQUE,updated INTEGER NOT NULL);
    CREATE INDEX IF NOT EXISTS push_devices_user ON push_devices(user_id);
    CREATE TABLE IF NOT EXISTS push_call_capabilities(device_id TEXT PRIMARY KEY REFERENCES push_devices(id) ON DELETE CASCADE);
    CREATE TABLE IF NOT EXISTS owner_verification(owner_id TEXT PRIMARY KEY REFERENCES users(id),method TEXT NOT NULL,consent_at INTEGER NOT NULL,verified_at INTEGER NOT NULL,receipt_hash TEXT NOT NULL UNIQUE);
    CREATE TABLE IF NOT EXISTS site_profile(id INTEGER PRIMARY KEY CHECK(id=1),photo TEXT NOT NULL DEFAULT '');
    CREATE TABLE IF NOT EXISTS sessions(token TEXT PRIMARY KEY,user_id TEXT NOT NULL REFERENCES users(id),expires INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS slots(id TEXT PRIMARY KEY,pandit_id TEXT NOT NULL REFERENCES users(id),start INTEGER NOT NULL,end INTEGER NOT NULL,reserved_by TEXT,UNIQUE(pandit_id,start),CHECK(end>start));
    CREATE TABLE IF NOT EXISTS availability_rules(pandit_id TEXT PRIMARY KEY REFERENCES users(id),days TEXT NOT NULL,opening INTEGER NOT NULL,closing INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS products(id TEXT PRIMARY KEY,name TEXT NOT NULL,description TEXT NOT NULL,contents TEXT NOT NULL,price INTEGER NOT NULL CHECK(price>=0),stock INTEGER NOT NULL CHECK(stock>=0),art TEXT NOT NULL DEFAULT 'puja',active INTEGER NOT NULL DEFAULT 1);
    CREATE TABLE IF NOT EXISTS orders(id TEXT PRIMARY KEY,user_id TEXT NOT NULL REFERENCES users(id),kind TEXT NOT NULL CHECK(kind IN ('appointment','product')),slot_id TEXT REFERENCES slots(id),status TEXT NOT NULL,mode TEXT NOT NULL,total INTEGER NOT NULL,expires INTEGER,created INTEGER NOT NULL,phone TEXT NOT NULL,notify INTEGER NOT NULL,address TEXT NOT NULL DEFAULT '',razorpay_order TEXT UNIQUE,payment_id TEXT UNIQUE);
    CREATE TABLE IF NOT EXISTS items(order_id TEXT REFERENCES orders(id),product_id TEXT REFERENCES products(id),name TEXT NOT NULL,price INTEGER NOT NULL,qty INTEGER NOT NULL CHECK(qty>0),PRIMARY KEY(order_id,product_id));
    CREATE TABLE IF NOT EXISTS outbox(id TEXT PRIMARY KEY,event_id TEXT NOT NULL,channel TEXT NOT NULL,payload TEXT NOT NULL,status TEXT NOT NULL DEFAULT 'pending',attempts INTEGER NOT NULL DEFAULT 0,next_attempt INTEGER NOT NULL,last_error TEXT NOT NULL DEFAULT '',UNIQUE(event_id,channel));
    CREATE TABLE IF NOT EXISTS chats(id TEXT PRIMARY KEY,customer_id TEXT NOT NULL REFERENCES users(id),pandit_id TEXT NOT NULL REFERENCES users(id),created INTEGER NOT NULL,UNIQUE(customer_id,pandit_id));
    CREATE TABLE IF NOT EXISTS messages(id TEXT PRIMARY KEY,chat_id TEXT NOT NULL REFERENCES chats(id),sender_id TEXT NOT NULL REFERENCES users(id),body TEXT NOT NULL,created INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS appointment_series(id TEXT PRIMARY KEY,provider_id TEXT NOT NULL REFERENCES users(id),customer_id TEXT NOT NULL REFERENCES users(id),frequency TEXT NOT NULL,created INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS appointment_series_orders(series_id TEXT NOT NULL REFERENCES appointment_series(id),order_id TEXT PRIMARY KEY REFERENCES orders(id));
    CREATE TABLE IF NOT EXISTS chat_calls(id TEXT PRIMARY KEY,chat_id TEXT NOT NULL REFERENCES chats(id),caller_id TEXT NOT NULL REFERENCES users(id),callee_id TEXT NOT NULL REFERENCES users(id),video INTEGER NOT NULL,state TEXT NOT NULL,offer TEXT NOT NULL,answer TEXT NOT NULL DEFAULT '',created INTEGER NOT NULL,updated INTEGER NOT NULL);
    CREATE INDEX IF NOT EXISTS chat_calls_callee ON chat_calls(callee_id,state,created);
    CREATE TABLE IF NOT EXISTS chat_message_edits(message_id TEXT PRIMARY KEY REFERENCES messages(id) ON DELETE CASCADE,edited_at INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS chat_attachments(message_id TEXT PRIMARY KEY REFERENCES messages(id) ON DELETE CASCADE,filename TEXT NOT NULL,mime TEXT NOT NULL,content TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS payment_settings(id INTEGER PRIMARY KEY CHECK(id=1),gateway_key TEXT NOT NULL,upi_id TEXT NOT NULL DEFAULT '',merchant_name TEXT NOT NULL DEFAULT 'Vedora',qr TEXT NOT NULL DEFAULT '',advance_percent INTEGER NOT NULL DEFAULT 30,allow_offline INTEGER NOT NULL DEFAULT 0);
    CREATE TABLE IF NOT EXISTS payments(id TEXT PRIMARY KEY,order_id TEXT NOT NULL REFERENCES orders(id),method TEXT NOT NULL CHECK(method IN ('online','manual')),amount INTEGER NOT NULL CHECK(amount>0),status TEXT NOT NULL,created INTEGER NOT NULL,expires INTEGER NOT NULL,gateway_order TEXT UNIQUE,gateway_payment TEXT UNIQUE,reference TEXT UNIQUE,upi_id TEXT NOT NULL DEFAULT '',merchant_name TEXT NOT NULL DEFAULT '',qr TEXT NOT NULL DEFAULT '');
    CREATE INDEX IF NOT EXISTS payments_order ON payments(order_id,status);
    CREATE INDEX IF NOT EXISTS slots_search ON slots(pandit_id,start,reserved_by);
    CREATE INDEX IF NOT EXISTS orders_expiry ON orders(status,expires);
    CREATE INDEX IF NOT EXISTS outbox_ready ON outbox(status,next_attempt);
    CREATE TABLE IF NOT EXISTS provider_payments(provider_id TEXT PRIMARY KEY REFERENCES users(id),upi_id TEXT NOT NULL,merchant_name TEXT NOT NULL,qr TEXT NOT NULL,advance_percent INTEGER NOT NULL,allow_offline INTEGER NOT NULL);
    CREATE TABLE IF NOT EXISTS ceremony_prices(provider_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,name TEXT NOT NULL,price INTEGER NOT NULL CHECK(price>0),PRIMARY KEY(provider_id,name));
    CREATE TABLE IF NOT EXISTS product_images(product_id TEXT PRIMARY KEY REFERENCES products(id) ON DELETE CASCADE,image TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS product_providers(product_id TEXT PRIMARY KEY REFERENCES products(id) ON DELETE CASCADE,provider_id TEXT NOT NULL REFERENCES users(id));
    CREATE INDEX IF NOT EXISTS provider_products ON product_providers(provider_id,product_id);
    CREATE TABLE IF NOT EXISTS order_providers(order_id TEXT PRIMARY KEY REFERENCES orders(id) ON DELETE CASCADE,provider_id TEXT NOT NULL REFERENCES users(id));
    CREATE INDEX IF NOT EXISTS provider_orders ON order_providers(provider_id,order_id);
    CREATE INDEX IF NOT EXISTS messages_chat ON messages(chat_id,created);
    '''); c.close()
    with transaction(True) as c:
        c.execute('INSERT OR IGNORE INTO payment_settings(id,gateway_key,allow_offline) VALUES(1,?,?)',(env('RAZORPAY_KEY_ID'),0))
        # Existing empty installations must be able to adopt the first merchant
        # key without a manual database edit. Never rotate an existing key or
        # attach a new merchant to historical gateway payments automatically.
        for provider in rows(c,'SELECT u.id FROM users u LEFT JOIN pandit_codes pc ON pc.pandit_id=u.id WHERE u.role IN ("pandit","admin") AND pc.pandit_id IS NULL'):
            assign_pandit_code(c,provider['id'])
        configured_key=env('RAZORPAY_KEY_ID')
        if not STAGING and valid_gateway_key(configured_key) and not one(c,'SELECT id FROM payments WHERE method="online"'):
            c.execute('UPDATE payment_settings SET gateway_key=? WHERE id=1 AND gateway_key=?',(configured_key,''))
        c.execute('INSERT OR IGNORE INTO site_profile(id) VALUES(1)')
        removed = None
        if STAGING and not PRELAUNCH:
            removed = clear_staging_fixtures(c)
            c.execute('UPDATE payment_settings SET allow_offline=0 WHERE id=1')
        elif not STAGING:
            if one(c,'SELECT id FROM users WHERE demo=1 OR email LIKE ? OR email LIKE ?',('%@example.test','%@vedora.demo')):
                raise RuntimeError('Production requires a clean database; test accounts are present.')
            if not multi_pandit() and not one(c,'SELECT id FROM users WHERE role="admin"') and len(env('OWNER_SETUP_TOKEN'))<32:
                raise RuntimeError('Configure a private OWNER_SETUP_TOKEN (32+ characters) for verified owner registration.')
    if removed is not None:
        logging.getLogger('vedora.cleanup').warning('Staging fixture cleanup committed; removed row counts: %s',removed)


def generate_pandit_code():
    alphabet='23456789ABCDEFGHJKMNPQRSTUVWXYZ'
    return 'VD'+''.join(secrets.choice(alphabet) for _ in range(8))

def assign_pandit_code(c,pandit_id):
    while True:
        code=generate_pandit_code()
        if c.execute('INSERT INTO pandit_codes(pandit_id,code) VALUES(?,?) ON CONFLICT(code) DO NOTHING',(pandit_id,code)).rowcount:
            return

def account_user(c,r):
    user=public_user(r)
    if r['role'] in ('pandit','admin'):
        code=one(c,'SELECT code FROM pandit_codes WHERE pandit_id=?',(r['id'],))['code']
        user['pandit_code']=code[:2]+'-'+code[2:6]+'-'+code[6:]
    return user

def add_user(c,id,name,email,mobile,pw,role,city='',specialty='',bio='',price=0,public_call=0,notify=0,demo=0):
    c.execute('INSERT INTO users(id,name,email,phone,pw,role,city,specialty,bio,price,public_call,notify,demo,created) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)',(id,name,email,mobile,password_hash(pw),role,city,specialty,bio,price,public_call,notify,demo,now()))
    if role in ('pandit','admin'):assign_pandit_code(c,id)

def me(req,c,roles=None,optional=False):
    token=req.cookies.get('vedora_session','')
    r=one(c,'SELECT u.* FROM users u JOIN sessions s ON s.user_id=u.id WHERE s.token=? AND s.expires>? AND u.active=1',(hashlib.sha256(token.encode()).hexdigest(),now())) if token else None
    if not r:
        if optional:return None
        fail(401,'Please sign in first.')
    if roles and r['role'] not in roles: fail(403,'You do not have access to this action.')
    return r

def login_response(c,r):
    token=secrets.token_urlsafe(32)
    c.execute('DELETE FROM push_devices WHERE session_hash IN (SELECT token FROM sessions WHERE expires<=?)',(now(),))
    c.execute('DELETE FROM sessions WHERE expires<=?',(now(),))
    c.execute('INSERT INTO sessions VALUES(?,?,?)',(hashlib.sha256(token.encode()).hexdigest(),r['id'],now()+7*86400))
    res=JSONResponse({'user':account_user(c,r)}); res.set_cookie('vedora_session',token,max_age=7*86400,httponly=True,secure=SECURE_COOKIE,samesite='strict',path='/'); return res

def site_owner(c):
    return one(c,'SELECT * FROM users WHERE role="admin" AND active=1 ORDER BY created LIMIT 1')

def settings(c): return dict(one(c,'SELECT * FROM payment_settings WHERE id=1'))
def merchant_settings(c,provider):
    if provider is None or provider['role']=='admin':return settings(c)
    saved=one(c,'SELECT * FROM provider_payments WHERE provider_id=?',(provider['id'],))
    if saved:return {**dict(saved),'gateway_key':''}
    return {'upi_id':'','merchant_name':provider['name'],'qr':'','advance_percent':30,'allow_offline':0,'gateway_key':''}

def session_provider(c,user):
    if not user or user['role']!='customer':return user
    return one(c,'SELECT p.* FROM users p JOIN customer_pandits l ON p.id=l.pandit_id WHERE l.customer_id=? AND p.active=1',(user['id'],))

def order_provider(c,id):
    # A missing mapping identifies an order created by the original single merchant.
    return one(c,'SELECT u.* FROM users u JOIN order_providers p ON p.provider_id=u.id WHERE p.order_id=?',(id,))

def merchant_products(c,provider,active=True):
    if provider and provider['role']=='pandit':
        predicate='l.provider_id=?'
        args=(provider['id'],)
    else:
        predicate='l.product_id IS NULL'
        args=()
    if active:predicate+=' AND p.active=1'
    return rows(c,'SELECT p.*,i.image FROM products p LEFT JOIN product_images i ON i.product_id=p.id LEFT JOIN product_providers l ON l.product_id=p.id WHERE '+predicate+' ORDER BY p.name',args)

def valid_gateway_key(key):
    return bool(re.fullmatch(r'rzp_(test|live)_[A-Za-z0-9]{5,64}',key or ''))
def online_enabled(cfg=None):
    if STAGING: return False
    configured_key=env('RAZORPAY_KEY_ID')
    selected=(cfg or {}).get('gateway_key',configured_key)
    return bool(valid_gateway_key(configured_key) and selected==configured_key and env('RAZORPAY_KEY_SECRET') and env('RAZORPAY_WEBHOOK_SECRET'))
def payment_config(c,provider=None):
    cfg=merchant_settings(c,provider)
    return {'online':online_enabled(cfg),'key':cfg['gateway_key'] if online_enabled(cfg) else '', 'gateway_test':cfg['gateway_key'].startswith('rzp_test_'), 'manual':bool(cfg['upi_id'] or cfg['qr']), 'upi_id':cfg['upi_id'],'merchant_name':cfg['merchant_name'],'has_qr':bool(cfg['qr']),'advance_percent':cfg['advance_percent'],'offline':bool(cfg['allow_offline'])}
def paid_total(c,id):return one(c,'SELECT coalesce(sum(amount),0) n FROM payments WHERE order_id=? AND status="paid"',(id,))['n']
def payment_detail(p):
    return {k:p[k] for k in ('id','method','amount','status','created','expires','reference','upi_id','merchant_name','qr','gateway_order')}
def order_detail(c,o):
    d={k:o[k] for k in ('id','kind','status','mode','total','created','expires','address','slot_id')}
    paid=paid_total(c,o['id']); d['paid']=paid;d['balance']=max(0,o['total']-paid)
    d['payment_status']='refund_review' if o['status']=='refund_required' else ('paid' if paid>=o['total'] else 'partially_paid' if paid else 'unpaid')
    d['payments']=[payment_detail(p) for p in c.execute('SELECT * FROM payments WHERE order_id=? ORDER BY created DESC,rowid DESC',(o['id'],))]
    if o['slot_id']:
        st=one(c,'SELECT s.start,s.end,u.name AS pandit,u.id AS pandit_id FROM slots s JOIN users u ON u.id=s.pandit_id WHERE s.id=?',(o['slot_id'],))
        d['appointment']=dict(st) if st else None
    d['can_cancel']=can_cancel(c,o)
    if not paid and d['payments']:
        state=d['payments'][0]['status']
        if state in ('pending','review','creating'):d['payment_status']='pending'
        elif state in ('rejected','failed','expired'):d['payment_status']='failed'
    d['items']=rows(c,'SELECT product_id,name,price,qty FROM items WHERE order_id=?',(o['id'],))
    return d

def app_alert(c,user_id,event_key,kind,title,body,reference=''):
    if not user_id:return
    alert_id=uid()
    inserted=c.execute('INSERT OR IGNORE INTO app_notifications(id,user_id,event_key,kind,title,body,reference,created) VALUES(?,?,?,?,?,?,?,?)',(alert_id,user_id,event_key,kind,title,body,reference,now())).rowcount
    if not inserted or STAGING or not push_configured():return
    devices=rows(c,'SELECT d.id FROM push_devices d JOIN sessions s ON s.token=d.session_hash AND s.user_id=d.user_id JOIN users u ON u.id=d.user_id WHERE d.user_id=? AND s.expires>? AND u.active=1',(user_id,now()))
    for d in devices:
        eid='push:'+alert_id+':'+d['id']
        # Event labels and non-private summaries are displayed; conversation content stays private.
        payload={'id':eid,'device_id':d['id'],'user_id':user_id,'alert_id':alert_id}
        c.execute('INSERT OR IGNORE INTO outbox(id,event_id,channel,payload,next_attempt) VALUES(?,?,?,?,?)',(uid(),eid,'push',json.dumps(payload),now()))

def order_alert(c,o,event,detail=''):
    title,body={
        'created':('Order awaiting payment','A reservation was created. Check its current status before paying.'),
        'confirmed':('Booking confirmed' if o['kind']=='appointment' else 'Product order confirmed','Your order is confirmed. View the paid amount and balance in the app.'),
        'expired':('Reservation expired','The reservation expired and reserved availability or stock has been released.'),
        'cancelled':('Order cancelled','The order was cancelled. View its status in the app.'),
        'payment_received':('Payment verified','The server verified a payment. See the current paid amount and balance.'),
        'payment_review':('UPI reference submitted','A bank transaction reference awaits verification.'),
        'payment_rejected':('Payment reference rejected','Check the order before trying to pay again.'),
        'refund_review':('Payment needs review','A payment requires manual review. Do not pay again until resolved.'),
        'reminder':('Upcoming puja appointment','Your confirmed appointment is within 24 hours. Review the appointment details.'),
    }[event]
    key='order:'+o['id']+':'+event+(':'+detail if detail else '')
    app_alert(c,o['user_id'],key,'order',title,body,o['id'])
    owner=order_provider(c,o['id']) or site_owner(c)
    if owner and owner['id']!=o['user_id']:
        app_alert(c,owner['id'],key,'order',title,body,o['id'])
    if o['slot_id']:
        slot=one(c,'SELECT pandit_id FROM slots WHERE id=?',(o['slot_id'],))
        if slot and (not owner or slot['pandit_id']!=owner['id']):
            app_alert(c,slot['pandit_id'],key,'order',title,body,o['id'])

def queue_reminders(c):
    if STAGING:return
    for o in rows(c,'SELECT o.* FROM orders o JOIN slots s ON s.id=o.slot_id WHERE o.status=? AND s.start>? AND s.start<=? AND NOT EXISTS(SELECT 1 FROM app_notifications n WHERE n.user_id=o.user_id AND n.event_key=(? || o.id || ?)) LIMIT 100',('confirmed',now(),now()+86400,'order:',':reminder')):
        order_alert(c,o,'reminder')

def enqueue(c,o,event):
    d=order_detail(c,o); d.pop('payments',None); user=one(c,'SELECT name,demo FROM users WHERE id=?',(o['user_id'],)); d['customer_name']=user['name']; d['phone']=o['phone']; d['notification_consent']=bool(o['notify']); d['demo']=bool(user['demo'])
    eid=event+':'+o['id']; payload={'id':eid,'event':event,'created_at':now(),'data':d}
    channels=['webhook'] if env('OUTBOUND_WEBHOOK_URL') and env('OUTBOUND_WEBHOOK_SECRET') else []
    if o['notify'] and not user['demo']:
        if env('ENABLE_PAID_SMS')=='1':channels.append('sms')
        if env('ENABLE_PAID_WHATSAPP')=='1':channels.append('whatsapp')
    for ch in channels:
        c.execute('INSERT OR IGNORE INTO outbox(id,event_id,channel,payload,next_attempt) VALUES(?,?,?,?,?)',(uid(),eid,ch,json.dumps(payload),now()))

def release(c,o,status='expired'):
    if o['status']!='pending':return
    if o['slot_id']: c.execute('UPDATE slots SET reserved_by=NULL WHERE id=? AND reserved_by=?',(o['slot_id'],o['id']))
    for i in rows(c,'SELECT product_id,qty FROM items WHERE order_id=?',(o['id'],)):
        c.execute('UPDATE products SET stock=stock+? WHERE id=?',(i['qty'],i['product_id']))
    c.execute('UPDATE orders SET status=? WHERE id=?',(status,o['id']))
    c.execute('UPDATE payments SET status="expired" WHERE order_id=? AND status IN ("creating","pending","review")',(o['id'],))
    order_alert(c,o,'expired' if status=='expired' else 'cancelled')

def expire(c):
    if PRELAUNCH:return
    for o in c.execute('SELECT * FROM orders WHERE status="pending" AND expires<=?',(now(),)).fetchall():release(c,o)
    c.execute('UPDATE payments SET status="expired" WHERE status IN ("creating","pending","review") AND expires<=?',(now(),))

def confirm(c,o,payment_id=None):
    if o['status']=='confirmed':return
    if o['status']!='pending':return
    c.execute('UPDATE orders SET status="confirmed",expires=NULL,payment_id=? WHERE id=?',(payment_id,o['id']))
    order_alert(c,o,'confirmed')
    enqueue(c,one(c,'SELECT * FROM orders WHERE id=?',(o['id'],)), 'appointment.confirmed' if o['kind']=='appointment' else 'product.order.confirmed')

def record_payment(c,p,external_id=None):
    if p['status']=='paid':return
    if p['status']=='refund_review':return
    o=one(c,'SELECT * FROM orders WHERE id=?',(p['order_id'],))
    if o['status']=='pending' and o['expires']<=now():release(c,o);o=one(c,'SELECT * FROM orders WHERE id=?',(o['id'],))
    # A late or excess payment is retained for manual refund review, never assigned to a second customer.
    if o['status'] not in ('pending','confirmed') or paid_total(c,o['id'])+p['amount']>o['total']:
        c.execute('UPDATE payments SET status="refund_review",gateway_payment=? WHERE id=?',(external_id,p['id']))
        if o['status']!='confirmed':c.execute('UPDATE orders SET status="refund_required" WHERE id=?',(o['id'],))
        order_alert(c,o,'refund_review',p['id'])
        enqueue(c,one(c,'SELECT * FROM orders WHERE id=?',(o['id'],)),'payment.refund_review');return
    c.execute('UPDATE payments SET status="paid",gateway_payment=? WHERE id=?',(external_id,p['id']))
    order_alert(c,o,'payment_received',p['id'])
    if o['status']=='pending':confirm(c,o,external_id)
    else:enqueue(c,one(c,'SELECT * FROM orders WHERE id=?',(o['id'],)),'payment.balance.received')

def accept_capture(c,p):
    pay=one(c,'SELECT * FROM payments WHERE gateway_order=?',(p.get('order_id'),))
    if not pay:return False
    if p.get('status')!='captured' or p.get('currency')!='INR' or p.get('amount')!=pay['amount'] or not p.get('id'):fail(400,'Payment details do not match the order.')
    if pay['gateway_payment'] and pay['gateway_payment']!=p['id']:fail(409,'Different payment already recorded.')
    record_payment(c,pay,p['id']);return True

def start_payment(c,o,mode,choice,cfg):
    if mode not in ('online','manual'):fail(400,'Choose a payment method.')
    if mode=='online' and not online_enabled(cfg):fail(503,'Online payment is not configured.')
    if mode=='manual' and not (cfg['upi_id'] or cfg['qr']):fail(503,'Direct UPI payment is not configured.')
    if o['status'] not in ('pending','confirmed'):fail(409,'This order is no longer payable.')
    if one(c,'SELECT id FROM payments WHERE order_id=? AND status IN ("creating","pending","review")',(o['id'],)):fail(409,'A payment is already in progress. View your order.')
    balance=o['total']-paid_total(c,o['id'])
    if balance<=0:fail(409,'This order is already paid.')
    amount=balance
    if choice=='advance' and balance==o['total']:
        amount=min(balance,max(100,(balance*cfg['advance_percent']+99)//100))
    expires=o['expires'] if o['status']=='pending' else now()+HOLD
    id=uid()
    c.execute('INSERT INTO payments(id,order_id,method,amount,status,created,expires,upi_id,merchant_name,qr) VALUES(?,?,?,?,?,?,?,?,?,?)',(id,o['id'],mode,amount,'creating' if mode=='online' else 'pending',now(),expires,cfg['upi_id'] if mode=='manual' else '',cfg['merchant_name'],cfg['qr'] if mode=='manual' else ''))
    return dict(one(c,'SELECT * FROM payments WHERE id=?',(id,)))

def payment_response(pay,cfg,customer):
    if pay['method']=='manual':return {'id':pay['order_id'],'status':'pending','manual':payment_detail(pay)}
    try:
        res=requests.post('https://api.razorpay.com/v1/orders',auth=(cfg['gateway_key'],env('RAZORPAY_KEY_SECRET')),json={'amount':pay['amount'],'currency':'INR','receipt':pay['id'],'notes':{'vedora_order':pay['order_id']}},timeout=12);res.raise_for_status();ro=res.json()['id']
    except Exception:
        with transaction(True) as c:
            c.execute('UPDATE payments SET status="failed" WHERE id=?',(pay['id'],));o=one(c,'SELECT * FROM orders WHERE id=?',(pay['order_id'],));release(c,o,'cancelled')
        fail(502,'Payment gateway unavailable. Try again.')
    with transaction(True) as c:
        c.execute('UPDATE payments SET gateway_order=?,status=CASE WHEN status="creating" THEN "pending" ELSE status END WHERE id=?',(ro,pay['id']))
    return {'id':pay['order_id'],'status':'pending','payment_id':pay['id'],'checkout':{'key':cfg['gateway_key'],'order_id':ro,'amount':pay['amount'],'currency':'INR','name':'Vedora','prefill':customer}}

def deliver(ch,payload):
    if STAGING: return False, 'Staging: no external message or webhook sent'
    if ch=='push':
        if not push_configured():return False,'Firebase credentials not configured'
        with transaction() as c:
            device=one(c,'SELECT d.token, EXISTS(SELECT 1 FROM push_call_capabilities pc WHERE pc.device_id=d.id) AS native_calls FROM push_devices d JOIN sessions s ON s.token=d.session_hash AND s.user_id=d.user_id JOIN users u ON u.id=d.user_id WHERE d.id=? AND d.user_id=? AND s.expires>? AND u.active=1',(payload['device_id'],payload['user_id'],now()))
        if not device:return False,'skip: device or session no longer active'
        with transaction() as c:
            alert=one(c,'SELECT title,body,event_key,created FROM app_notifications WHERE id=? AND user_id=?',(payload['alert_id'],payload['user_id']))
        if not alert:return False,'skip: alert no longer available'
        call_id=alert['event_key'][5:] if alert['event_key'].startswith('call:') else ''
        if call_id:
            with transaction() as c:
                call=one(c,'SELECT state,created FROM chat_calls WHERE id=? AND callee_id=?',(call_id,payload['user_id']))
            if not call or call['state']!='ringing' or call['created']+75<=now():return False,'skip: call no longer ringing'
        if device['native_calls']:
            accepted=push_send(device['token'],payload['alert_id'],alert['title'],alert['body'],native_calls=True,call_id=call_id,expires_at=alert['created']+75)
        else:
            accepted=push_send(device['token'],payload['alert_id'],alert['title'],alert['body'])
        if not accepted:
            with transaction(True) as c:c.execute('DELETE FROM push_devices WHERE id=? AND token=?',(payload['device_id'],device['token']))
            return False,'skip: Firebase unregistered device'
        return True,''
    if ch=='sms' and env('ENABLE_PAID_SMS')!='1':return False,'skip: paid SMS disabled'
    if ch=='whatsapp' and env('ENABLE_PAID_WHATSAPP')!='1':return False,'skip: paid WhatsApp disabled'
    d=payload['data']; event=payload['event']
    if ch=='webhook':
        url,secret=env('OUTBOUND_WEBHOOK_URL'),env('OUTBOUND_WEBHOOK_SECRET')
        if not url or not secret:return False,'Webhook URL/signing secret not configured'
        if not url.startswith('https://'):raise RuntimeError('Webhook must use HTTPS')
        raw=json.dumps(payload,separators=(',',':')).encode(); signature=hmac.new(secret.encode(),raw,hashlib.sha256).hexdigest()
        requests.post(url,data=raw,headers={'Content-Type':'application/json','X-Vedora-Signature':signature,'X-Vedora-Event-Id':payload['id']},timeout=10).raise_for_status(); return True,''
    sid,token=env('TWILIO_ACCOUNT_SID'),env('TWILIO_AUTH_TOKEN')
    sender=env('TWILIO_SMS_FROM') if ch=='sms' else env('TWILIO_WHATSAPP_FROM')
    if not sid or not token or not sender:return False,f'{ch} credentials not configured'
    if event=='payment.refund_review':return True,'' # exception is handled by admin, no misleading confirmation
    ref=d['id'][:8].upper()
    if d.get('appointment'):
        a=d['appointment']; service='Appointment with '+a['pandit']; date=datetime.fromtimestamp(a['start'],IST).strftime('%d %b %Y, %I:%M %p IST')
    else:service='Puja box order'; date='Order placed'
    body=f'Vedora: {service} confirmed. {date}. Paid INR {d["paid"]/100:.2f}; balance INR {d["balance"]/100:.2f}. Reference {ref}.'
    if event=='payment.balance.received':body=f'Vedora: balance payment received for {ref}. Outstanding INR {d["balance"]/100:.2f}.'
    data={'From':sender,'To':d['phone'],'Body':body}
    if ch=='whatsapp':
        content=env('TWILIO_WHATSAPP_TEMPLATE_SID')
        if not content:return False,'Approved WhatsApp template SID not configured'
        data={'From':sender if sender.startswith('whatsapp:') else 'whatsapp:'+sender,'To':'whatsapp:'+d['phone'],'ContentSid':content,'ContentVariables':json.dumps({'1':d['customer_name'],'2':service,'3':date,'4':ref})}
    requests.post(f'https://api.twilio.com/2010-04-01/Accounts/{quote(sid,safe="")}/Messages.json',auth=(sid,token),data=data,timeout=10).raise_for_status(); return True,''

def process_outbox():
    with transaction(True) as c:
        expire(c)
        c.execute('UPDATE outbox SET status="pending" WHERE status="sending" AND next_attempt<=?',(now(),))
        job=one(c,'SELECT * FROM outbox WHERE status="pending" AND next_attempt<=? ORDER BY next_attempt LIMIT 1',(now(),))
        if not job:return
        c.execute('UPDATE outbox SET status="sending",next_attempt=? WHERE id=?',(now()+90,job['id']))
    try:
        sent,reason=deliver(job['channel'],json.loads(job['payload']))
        with transaction(True) as c:
            c.execute('UPDATE outbox SET status=?,last_error=?,next_attempt=?,attempts=attempts+? WHERE id=?',('sent' if sent else 'skipped' if reason.startswith('skip:') else 'pending',reason,now()+300,1 if sent else 0,job['id']))
    except Exception as e:
        # Avoid logging credentials or recipient info from provider response.
        attempts=job['attempts']+1
        with transaction(True) as c:
            c.execute('UPDATE outbox SET status=?,last_error=?,attempts=?,next_attempt=? WHERE id=?',('failed' if attempts>=8 else 'pending',type(e).__name__,attempts,now()+min(3600,30*2**attempts),job['id']))

def worker():
    last_reminder_check=0
    while not STOP.is_set():
        try:
            process_outbox()
            if time.monotonic()-last_reminder_check>=60:
                with transaction(True) as c:queue_reminders(c)
                last_reminder_check=time.monotonic()
        except Exception:pass
        STOP.wait(2)

@asynccontextmanager
async def lifespan(app):
    init_db()
    if DATABASE_URL:
        install_live(DATABASE_URL)
        if not PRELAUNCH:broker.start(DATABASE_URL)
    t=None
    if not PRELAUNCH:
        STOP.clear(); t=threading.Thread(target=worker,daemon=True);t.start()
    try:
        yield
    finally:
        STOP.set();broker.close()
        if t:t.join(timeout=12)

app=FastAPI(title='Vedora',lifespan=lifespan)
@app.middleware('http')
async def security(req,call_next):
    owner_onboarding_write = (req.method=='POST' and req.url.path=='/api/owner/register' and prelaunch_owner_onboarding())
    account_write = (accounts_only() and req.method == 'POST'
                     and req.url.path in ('/register','/api/register','/api/customer/pandit','/api/customer/login','/api/pandit/login','/api/login'))
    if STAGING and not account_write and req.method not in ('GET','HEAD','OPTIONS') and req.url.path!='/api/logout' and not owner_onboarding_write:
        return JSONResponse({'detail':'This application is read-only before production activation.' if PRELAUNCH else 'This empty preview is read-only. Registration and live transactions require production activation.'},status_code=403,headers={'Cache-Control':'no-store'})
    if PRELAUNCH and req.method in ('GET','HEAD') and not (accounts_only() and req.url.path=='/api/pandit/customers') and req.url.path not in ('/healthz','/api/config','/api/release-readiness','/api/owner/setup','/api/me','/api/site','/api/products','/api/pandits','/api/app-version') and req.url.path.startswith('/api/'):
        return JSONResponse({'detail':'This application is read-only before production activation.'},status_code=503,headers={'Cache-Control':'no-store'})
    if req.method not in ('GET','HEAD','OPTIONS') and req.url.path!='/api/razorpay/webhook':
        origin=req.headers.get('origin')
        # Same-origin browser requests only; command-line clients have no Origin.
        allowed=env('PUBLIC_ORIGIN') or env('RENDER_EXTERNAL_URL') or str(req.base_url).rstrip('/')
        if origin and origin!=allowed:return JSONResponse({'detail':'Cross-origin request rejected.'},status_code=403)
        if req.headers.get('sec-fetch-site')=='cross-site':return JSONResponse({'detail':'Cross-site request rejected.'},status_code=403)
    res=await call_next(req)
    res.headers['X-Content-Type-Options']='nosniff';res.headers['Referrer-Policy']='strict-origin-when-cross-origin';res.headers['X-Frame-Options']='DENY'
    if req.url.path.startswith('/api/'):res.headers['Cache-Control']='no-store'
    return res

@app.get('/api/config')
def config(req:Request):
    with transaction() as c:return {**payment_config(c,session_provider(c,me(req,c,optional=True))),'accounts_only':accounts_only(),'demo':DEMO,'staging':STAGING,'push_ready':not STAGING and push_configured(),'paid_sms':not STAGING and env('ENABLE_PAID_SMS')=='1','paid_whatsapp':not STAGING and env('ENABLE_PAID_WHATSAPP')=='1','support_phone':'' if STAGING else env('SUPPORT_PHONE'),'support_whatsapp':'' if STAGING else env('SUPPORT_WHATSAPP')}
def linked_pandit(c,customer_id):
    return one(c,'SELECT p.id,p.name,p.city,p.specialty,p.bio,p.price,p.active,CASE WHEN p.public_call=1 THEN p.phone ELSE NULL END AS phone FROM customer_pandits link JOIN users p ON p.id=link.pandit_id WHERE link.customer_id=?',(customer_id,))

def link_pandit(c,customer_id,code):
    normalized=re.sub(r'[-\s]','',code).upper()
    match=one(c,'SELECT pandit_id FROM pandit_codes WHERE code=?',(normalized,))
    if match:code=match['pandit_id']
    existing=linked_pandit(c,customer_id)
    if existing:
        if existing['id']==code:return
        fail(409,'This account already belongs to a Pandit.')
    if not one(c,'SELECT id FROM users WHERE id=? AND role IN ("admin","pandit") AND active=1',(code,)):
        fail(400,'Enter the code shared by your Pandit.')
    c.execute('INSERT INTO customer_pandits(customer_id,pandit_id) VALUES(?,?)',(customer_id,code))
    app_alert(c,code,'link:'+customer_id,'customer','New customer','A customer linked their account to you.',customer_id)

@app.post('/api/customer/pandit')
def choose_pandit(req:Request,data:dict):
    with transaction(True) as c:
        customer=me(req,c,('customer',))
        link_pandit(c,customer['id'],field(data,'pandit_id',1,64))
        return {'ok':True}

@app.get('/api/pandit/customers')
def my_customers(req:Request):
    with transaction() as c:
        provider=me(req,c,('pandit','admin'))
        return rows(c,'SELECT u.id,u.name,u.email,u.role FROM customer_pandits link JOIN users u ON u.id=link.customer_id WHERE link.pandit_id=? AND u.active=1 ORDER BY u.name,u.id',(provider['id'],))

@app.post('/api/customer/profile')
def customer_profile(req:Request,data:dict):
    with transaction(True) as c:
        user=me(req,c,('customer',))
        c.execute('UPDATE users SET name=?,phone=? WHERE id=?',(field(data,'name',2,80),phone(data.get('phone')),user['id']))
        return {'ok':True}

@app.get('/api/me')
def get_me(req:Request):
    with transaction() as c:
        r=me(req,c,optional=True)
        if not r:return {'user':None}
        user=account_user(c,r)
        if r['role']=='customer':
            provider=linked_pandit(c,r['id'])
            user['pandit']=dict(provider) if provider else None
        return {'user':user}
@app.post('/api/register')
def register(data:dict):
    role=data.get('role','customer')
    if STAGING and not accounts_only():fail(403,'Registration is unavailable in the empty preview.')
    if role not in ('customer','pandit'):fail(403,'Only customer and Pandit accounts can self-register.')
    name=field(data,'name',2,80);email=field(data,'email',5,150).lower();pw=field(data,'password',8,128);mobile=phone(data.get('phone'))
    if not re.fullmatch(r'[^\s@]+@[^\s@]+\.[^\s@]+',email):fail(400,'Enter a valid email.')
    id=uid()
    with transaction(True) as c:
        if one(c,'SELECT id FROM users WHERE email=?',(email,)):fail(409,'This email is already registered.')
        add_user(c,id,name,email,mobile,pw,role,notify=int(data.get('notify') is True))
        if role=='customer':link_pandit(c,id,field(data,'pandit_id',1,64))
        return login_response(c,one(c,'SELECT * FROM users WHERE id=?',(id,)))
def registration_page(message='', status=200, complete=False):
    template=(ROOT/'static'/'register.html').read_text(encoding='utf-8')
    return HTMLResponse(template.replace('__MESSAGE__',escape(message))
                        .replace('__FORM_HIDDEN__','hidden' if complete else ''),
                        status_code=status,headers={'Cache-Control':'no-store'})

@app.get('/register')
def registration_form():
    if STAGING and not accounts_only():
        return registration_page('Registration is closed in this preview.',403,True)
    return registration_page()

@app.post('/register')
async def register_from_form(req:Request):
    if req.headers.get('content-type','').split(';')[0]!='application/x-www-form-urlencoded':
        return registration_page('Please submit the registration form.',415)
    body=bytearray()
    async for chunk in req.stream():
        if len(body)+len(chunk)>8192:
            return registration_page('The form is too large.',413)
        body.extend(chunk)
    try:
        fields=dict(parse_qsl(body.decode(),max_num_fields=12))
        result=await run_in_threadpool(register,fields)
    except HTTPException as exc:
        return registration_page(str(exc.detail),exc.status_code)
    except ValueError:
        return registration_page('Invalid form data.',400)
    response=registration_page('Your account is ready. You are signed in.',complete=True)
    response.headers['set-cookie']=result.headers['set-cookie']
    return response

@app.post('/api/pandit/login')
def pandit_login(data:dict):
    with transaction(True) as c:
        r=one(c,'SELECT * FROM users WHERE email=? AND role IN ("pandit","admin") AND active=1',(field(data,'email',3,150).lower(),))
        if not r or (accounts_only() and r['role']=='admin') or not password_ok(field(data,'password',1,128),r['pw']):fail(401,'Incorrect Pandit email or password.')
        return login_response(c,r)

@app.post('/api/login')
def login(data:dict):
    email=field(data,'email',3,150).lower();pw=field(data,'password',1,128)
    with transaction(True) as c:
        r=one(c,'SELECT * FROM users WHERE email=? AND active=1',(email,))
        if not r or (accounts_only() and r['role']=='admin') or not password_ok(pw,r['pw']):fail(401,'Incorrect email or password.')
        return login_response(c,r)
@app.post('/api/logout')
def logout(req:Request):
    with transaction(True) as c:
        session_hash=hashlib.sha256(req.cookies.get('vedora_session','').encode()).hexdigest()
        c.execute('DELETE FROM push_devices WHERE session_hash=?',(session_hash,))
        c.execute('DELETE FROM sessions WHERE token=?',(session_hash,))
    res=JSONResponse({'ok':True});res.delete_cookie('vedora_session',path='/');return res
def service_prices(c,provider):
    names=[v.strip() for v in re.split(r'[,;\n]',provider['specialty']) if v.strip()]
    overrides={r['name']:r['price'] for r in rows(c,'SELECT name,price FROM ceremony_prices WHERE provider_id=?',(provider['id'],))}
    return {name:overrides.get(name,provider['price']) for name in names}

@app.get('/api/pandit/prices')
def read_prices(req:Request):
    with transaction() as c:return service_prices(c,me(req,c,('pandit','admin')))

@app.put('/api/pandit/prices')
def update_prices(req:Request,data:dict):
    with transaction(True) as c:
        provider=me(req,c,('pandit','admin'));current=service_prices(c,provider)
        if set(data)!=set(current):fail(409,'Ceremonies changed. Reopen pricing.')
        for name,value in data.items():
            price=money(value)*100
            if not 100<=price<=10000000:fail(400,'Enter a fee between 1 and 100000 rupees.')
            c.execute('INSERT INTO ceremony_prices VALUES(?,?,?) ON CONFLICT(provider_id,name) DO UPDATE SET price=excluded.price',(provider['id'],name,price))
        return {'ok':True}

@app.get('/api/pandits')
def pandits(req:Request):
    with transaction(True) as c:
        u=me(req,c,optional=True)
        if u and u['role']=='customer':
            provider=linked_pandit(c,u['id'])
            if not provider or not provider['active']:return []
            entry=dict(provider)
            entry['service_prices']=service_prices(c,provider)
            entry['free_slots']=one(c,'SELECT count(*) n FROM slots WHERE pandit_id=? AND start>? AND reserved_by IS NULL',(entry['id'],now()))['n']
            return [entry]
        if PRELAUNCH:return []
        expire(c)
        return rows(c,'SELECT u.id,u.name,u.city,u.specialty,u.bio,u.price,u.demo,CASE WHEN u.public_call=1 THEN u.phone ELSE NULL END AS phone,(SELECT count(*) FROM slots s WHERE s.pandit_id=u.id AND s.start>? AND s.reserved_by IS NULL) AS free_slots FROM users u WHERE u.role IN ("pandit","admin") AND u.active=1 AND u.price>0 ORDER BY CASE WHEN u.role="admin" THEN 0 ELSE 1 END,u.name',(now(),))
DURATIONS=(15,30,45,60,90,120,180)
def rule_slots(c,provider,duration):
    rule=one(c,'SELECT * FROM availability_rules WHERE pandit_id=?',(provider,))
    if not rule:return []
    days=json.loads(rule['days']);today=datetime.now(IST).date()
    result=[]
    occupied=rows(c,'SELECT start,end FROM slots WHERE pandit_id=? AND reserved_by IS NOT NULL AND end>?',(provider,now()))
    for offset in range(30):
        date=today+timedelta(days=offset)
        if date.weekday() not in days:continue
        midnight=datetime.combine(date,datetime.min.time(),tzinfo=IST)
        for minute in range(rule['opening'],rule['closing']-duration+1,15):
            start=int((midnight+timedelta(minutes=minute)).timestamp());end=start+duration*60
            if start<=now() or any(x['start']<end and x['end']>start for x in occupied):continue
            result.append({'id':f'rule:{start}:{duration}','start':start,'end':end})
    return result

@app.get('/api/pandit/availability')
def get_availability(req:Request):
    with transaction() as c:
        u=me(req,c,('pandit','admin'))
        rule=one(c,'SELECT * FROM availability_rules WHERE pandit_id=?',(u['id'],))
        return {'days':json.loads(rule['days']),'opening':rule['opening'],'closing':rule['closing']} if rule else {}

@app.put('/api/pandit/availability')
def put_availability(req:Request,data:dict):
    days=data.get('days');opening=data.get('opening');closing=data.get('closing')
    if not isinstance(days,list) or not days or any(type(d)!=int or d not in range(7) for d in days) or type(opening)!=int or type(closing)!=int or not 0<=opening<closing<=1440:fail(400,'Choose valid working days and hours.')
    with transaction(True) as c:
        u=me(req,c,('pandit','admin'))
        c.execute('INSERT INTO availability_rules(pandit_id,days,opening,closing) VALUES(?,?,?,?) ON CONFLICT(pandit_id) DO UPDATE SET days=excluded.days,opening=excluded.opening,closing=excluded.closing',(u['id'],json.dumps(sorted(set(days))),opening,closing))
    return {'ok':True}

@app.get('/api/pandits/{id}/slots')
def slots(id:str,req:Request,duration:int=60):
    if duration not in DURATIONS:fail(400,'Unsupported appointment duration.')
    with transaction(True) as c:
        customer=me(req,c,optional=True)
        if customer and customer['role']=='customer':
            provider=linked_pandit(c,customer['id'])
            if not provider or provider['id']!=id:return []
        expire(c)
        if one(c,'SELECT pandit_id FROM availability_rules WHERE pandit_id=?',(id,)):
            active=one(c,'SELECT id FROM users WHERE id=? AND active=1 AND price>0 AND role IN ("pandit","admin")',(id,))
            return rule_slots(c,id,duration) if active else []
        return rows(c,'SELECT s.id,s.start,s.end FROM slots s JOIN users u ON u.id=s.pandit_id WHERE s.pandit_id=? AND s.start>? AND s.reserved_by IS NULL AND u.active=1 AND u.role IN ("pandit","admin") AND u.price>0 ORDER BY s.start',(id,now()))
@app.get('/api/products')
def products(req:Request):
    if PRELAUNCH:return []
    with transaction(True) as c:
        expire(c);user=me(req,c,optional=True);provider=session_provider(c,user)
        if user and not provider:return []
        return merchant_products(c,provider)
@app.get('/api/pandit/dashboard')
def pandit_dashboard(req:Request):
    with transaction(True) as c:
        u=me(req,c,('pandit','admin'));expire(c)
        ss=rows(c,'SELECT s.*,o.status,u.id AS user_id,u.name AS customer,u.phone AS customer_phone FROM slots s LEFT JOIN orders o ON o.id=s.reserved_by LEFT JOIN customer_pandits link ON link.customer_id=o.user_id AND link.pandit_id=s.pandit_id LEFT JOIN users u ON u.id=link.customer_id WHERE s.pandit_id=? AND s.end>? ORDER BY s.start',(u['id'],now()-86400*7))
        for s in ss:
            if s['status']!='confirmed':s['customer']=None;s['customer_phone']=None
        # Legacy appointment histories keep their original provider; legacy payments stay with the original merchant.
        bookings=rows(c,'SELECT o.* FROM orders o LEFT JOIN order_providers m ON m.order_id=o.id LEFT JOIN slots s ON s.id=o.slot_id WHERE m.provider_id=? OR (m.order_id IS NULL AND (s.pandit_id=? OR (s.id IS NULL AND ?=1))) ORDER BY o.created DESC LIMIT 200',(u['id'],u['id'],int(u['role']=='admin')))
        metrics=one(c,'SELECT COUNT(CASE WHEN o.kind="appointment" AND o.status="confirmed" THEN 1 END) AS bookings,COALESCE(SUM((SELECT COALESCE(SUM(amount),0) FROM payments WHERE order_id=o.id AND status="paid")),0) AS paid FROM orders o LEFT JOIN order_providers m ON m.order_id=o.id WHERE m.provider_id=? OR (m.order_id IS NULL AND ?=1)',(u['id'],int(u['role']=='admin')))
        reviews=rows(c,'SELECT p.id,p.amount,p.reference,p.status,u.name AS customer FROM payments p LEFT JOIN order_providers m ON m.order_id=p.order_id JOIN orders o ON o.id=p.order_id JOIN users u ON u.id=o.user_id WHERE (m.provider_id=? OR (m.order_id IS NULL AND ?=1)) AND p.method="manual" AND p.reference IS NOT NULL ORDER BY p.created DESC',(u['id'],int(u['role']=='admin')))
        orders=[order_detail(c,o) for o in bookings]
        for order in orders:
            order['start']=(order.get('appointment') or {}).get('start')
            order.pop('payments')
            if order['status']!='confirmed':
                order.pop('address')
        return {'products':merchant_products(c,u,False),'metrics':dict(metrics),'manual_payments':reviews,'slots':ss,'orders':orders,'profile':{k:u[k] for k in ('name','city','specialty','bio','price','public_call')}}
@app.post('/api/pandit/slots')
@app.post('/api/owner/slots')
def add_slot(req:Request,data:dict):
    return save_slot(req,data,None)

@app.put('/api/pandit/slots/{id}')
@app.put('/api/owner/slots/{id}')
def edit_slot(req:Request,id:str,data:dict):
    return save_slot(req,data,id)

def save_slot(req,data,id):
    try:
        dt=datetime.fromisoformat(field(data,'start',16,40));dt=dt.replace(tzinfo=IST) if dt.tzinfo is None else dt
        start=int(dt.timestamp());duration=money(data.get('duration',60))
    except (ValueError,OverflowError):fail(400,'Invalid date and time.')
    end=start+duration*60
    if start<=now() or start>now()+366*86400 or duration not in (15,30,45,60,90,120,180):fail(400,'Choose a future date and supported duration.')
    with transaction(True) as c:
        u=owner_account(req,c) if req.url.path.startswith('/api/owner/') else me(req,c,('pandit',));expire(c)
        if one(c,'SELECT id FROM slots WHERE pandit_id=? AND start<? AND end>? AND id<>?',(u['id'],end,start,id or '')):fail(409,'This time overlaps an existing slot.')
        if id:
            updated=c.execute('UPDATE slots SET start=?,end=? WHERE id=? AND pandit_id=? AND reserved_by IS NULL AND NOT EXISTS(SELECT 1 FROM orders WHERE slot_id=slots.id)',(start,end,id,u['id']))
            if not updated.rowcount:fail(409,'This slot cannot be edited.')
            return {'ok':True}
        c.execute('INSERT INTO slots VALUES(?,?,?,?,NULL)',(uid(),u['id'],start,end));return {'ok':True}
@app.delete('/api/pandit/slots/{id}')
def delete_slot(req:Request,id:str):
    with transaction(True) as c:
        u=me(req,c,('pandit',));expire(c)
        if not c.execute('DELETE FROM slots WHERE id=? AND pandit_id=? AND reserved_by IS NULL AND NOT EXISTS(SELECT 1 FROM orders WHERE slot_id=slots.id)',(id,u['id'])).rowcount:fail(409,'Slot is reserved or has booking history.')
        return {'ok':True}
def occurrence_time(first,frequency,index):
    if frequency=='monthly':
        import calendar
        month=first.month-1+index
        year=first.year+month//12
        month=month%12+1
        return first.replace(year=year,month=month,day=min(first.day,calendar.monthrange(year,month)[1]))
    return first+timedelta(days=index*{'once':1,'daily':1,'alternate':2,'weekly':7}[frequency])

@app.post('/api/appointment-series')
def create_appointment_series(req:Request,data:dict):
    if STAGING or PRELAUNCH:fail(403,'Live appointments are not available here.')
    frequency=data.get('frequency','once');count=data.get('count',1);duration=data.get('duration',60)
    if frequency not in ('once','daily','alternate','weekly','monthly') or type(count)!=int or not 1<=count<=30 or (frequency=='once' and count!=1) or type(duration)!=int or duration not in DURATIONS:fail(400,'Choose a valid repeat schedule and duration.')
    try:
        first=datetime.fromisoformat(field(data,'start',16,40));first=first.replace(tzinfo=IST) if first.tzinfo is None else first.astimezone(IST)
    except (ValueError,OverflowError):fail(400,'Invalid appointment time.')
    venue=field(data,'venue',10,300);ceremony=field(data,'ceremony',2,80);notes=str(data.get('notes','')).strip()[:120]
    address=(ceremony+' | '+venue+(' | '+notes if notes else ''))[:500]
    with transaction(True) as c:
        u=me(req,c,('customer','pandit','admin'));expire(c)
        if u['role']=='customer':
            customer=u;provider=session_provider(c,u)
        else:
            provider=u
            customer=one(c,'SELECT cu.* FROM users cu JOIN customer_pandits l ON l.customer_id=cu.id WHERE cu.id=? AND l.pandit_id=? AND cu.active=1 AND cu.role=?',(field(data,'customer_id',1,64),u['id'],'customer'))
        if not customer or not provider or not provider['active']:fail(404,'Linked customer or Pandit not found.')
        if not merchant_settings(c,provider)['allow_offline']:fail(400,'Enable pay later before creating unpaid repeat or manual appointments.')
        fees=service_prices(c,provider)
        if ceremony not in fees or fees[ceremony]<100:fail(400,'Choose a published ceremony with a valid price.')
        total=fees[ceremony]
        if data.get('expected_unit_total') is not None and data['expected_unit_total']!=total:fail(409,'The service price changed. Reopen booking.')
        rule=one(c,'SELECT * FROM availability_rules WHERE pandit_id=?',(provider['id'],))
        series=uid();ids=[]
        c.execute('INSERT INTO appointment_series VALUES(?,?,?,?,?)',(series,provider['id'],customer['id'],frequency,now()))
        for i in range(count):
            dt=occurrence_time(first,frequency,i);start=int(dt.timestamp());end=start+duration*60
            if start<=now() or end>now()+366*86400:fail(400,'Choose appointments within the next year.')
            if one(c,'SELECT id FROM slots WHERE pandit_id=? AND reserved_by IS NOT NULL AND start<? AND end>?',(provider['id'],end,start)):fail(409,'Unavailable appointment: '+dt.strftime('%d %b %Y %H:%M')+' IST. No bookings were created.')
            existing=one(c,'SELECT id,end,reserved_by FROM slots WHERE pandit_id=? AND start=?',(provider['id'],start))
            if existing and (existing['end']!=end or existing['reserved_by']):fail(409,'The selected duration conflicts with an existing slot.')
            if u['role']=='customer':
                if rule:
                    minute=dt.hour*60+dt.minute
                    if dt.second or dt.microsecond or dt.weekday() not in json.loads(rule['days']) or minute<rule['opening'] or minute+duration>rule['closing'] or (minute-rule['opening'])%15:fail(409,'An occurrence falls outside the available hours.')
                elif not existing:fail(409,'No published slot for '+dt.strftime('%d %b %Y %H:%M')+' IST.')
            slot_id=existing['id'] if existing else uid()
            if not existing:c.execute('INSERT INTO slots VALUES(?,?,?,?,NULL)',(slot_id,provider['id'],start,end))
            oid=uid()
            if not c.execute('UPDATE slots SET reserved_by=? WHERE id=? AND reserved_by IS NULL',(oid,slot_id)).rowcount:fail(409,'Appointment is no longer available.')
            c.execute('INSERT INTO orders(id,user_id,kind,slot_id,status,mode,total,expires,created,phone,notify,address) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)',(oid,customer['id'],'appointment',slot_id,'pending','offline',total,min(now()+HOLD,start),now(),customer['phone'],int(bool(customer['notify'])),address))
            c.execute('INSERT INTO order_providers VALUES(?,?)',(oid,provider['id']))
            c.execute('INSERT INTO appointment_series_orders VALUES(?,?)',(series,oid))
            confirm(c,one(c,'SELECT * FROM orders WHERE id=?',(oid,)))
            ids.append(oid)
        return {'id':series,'orders':ids,'count':len(ids),'status':'confirmed','payment_status':'unpaid'}

@app.get('/api/appointment-series')
def list_appointment_series(req:Request):
    with transaction() as c:
        u=me(req,c,('customer','pandit','admin'))
        return rows(c,'SELECT s.*,cu.name AS customer,(SELECT COUNT(*) FROM appointment_series_orders a JOIN orders o ON o.id=a.order_id WHERE a.series_id=s.id AND o.status=?) AS remaining FROM appointment_series s JOIN users cu ON cu.id=s.customer_id WHERE s.customer_id=? OR s.provider_id=? ORDER BY s.created DESC',('confirmed',u['id'],u['id']))

@app.post('/api/appointment-series/{id}/cancel')
def cancel_appointment_series(req:Request,id:str):
    with transaction(True) as c:
        u=me(req,c,('customer','pandit','admin'))
        series=one(c,'SELECT * FROM appointment_series WHERE id=? AND (customer_id=? OR provider_id=?)',(id,u['id'],u['id']))
        if not series:fail(404,'Booking series not found.')
        bookings=rows(c,'SELECT o.* FROM orders o JOIN appointment_series_orders a ON a.order_id=o.id JOIN slots s ON s.id=o.slot_id WHERE a.series_id=? AND o.status=? AND s.start>?',(id,'confirmed',now()))
        cancelled=0
        for o in bookings:
            if not can_cancel(c,o):continue
            c.execute('UPDATE slots SET reserved_by=NULL WHERE id=? AND reserved_by=?',(o['slot_id'],o['id']))
            c.execute('UPDATE orders SET status=? WHERE id=?',('cancelled',o['id']))
            order_alert(c,o,'cancelled');enqueue(c,one(c,'SELECT * FROM orders WHERE id=?',(o['id'],)),'cancelled');cancelled+=1
        return {'cancelled':cancelled,'retained':len(bookings)-cancelled}

@app.post('/api/orders')
def create_order(req:Request,data:dict):
    kind=data.get('kind');mode=data.get('mode','offline')
    if STAGING:
        if mode!='offline': fail(400,'Staging only: no money is collected.')
        data={**data, 'address':'Fictional staging address; no shipping.', 'venue':'Fictional preview venue', 'notes':'', 'notify':False}
    if kind not in ('appointment','product') or mode not in ('offline','online','manual'):fail(400,'Invalid order type.')
    id=uid();created=now();hold_until=created+HOLD
    with transaction(True) as c:
        u=me(req,c,('customer',));expire(c);merchant=session_provider(c,u)
        if not merchant:fail(409,'Link an active Pandit before ordering.')
        cfg=merchant_settings(c,merchant);slot_id=None;total=0;items=[];address=''
        if mode=='offline' and not cfg['allow_offline']:fail(400,'Pay later is not enabled.')
        if kind=='appointment':
            slot_id=field(data,'slot_id',1,64)
            if slot_id.startswith('rule:'):
                try:
                    _,start_text,duration_text=slot_id.split(':');start=int(start_text);duration=int(duration_text)
                except ValueError:fail(400,'Invalid appointment slot.')
                if duration not in DURATIONS or not any(x['id']==slot_id for x in rule_slots(c,merchant['id'],duration)):fail(409,'This time is no longer available.')
                end=start+duration*60
                existing=one(c,'SELECT id,end,reserved_by FROM slots WHERE pandit_id=? AND start=?',(merchant['id'],start))
                if existing:
                    if existing['reserved_by'] or existing['end']!=end:fail(409,'Choose another appointment time.')
                    slot_id=existing['id']
                else:
                    slot_id=uid();c.execute('INSERT INTO slots VALUES(?,?,?,?,NULL)',(slot_id,merchant['id'],start,end))
            s=one(c,'SELECT s.*,u.price,u.active,u.role FROM slots s JOIN users u ON u.id=s.pandit_id WHERE s.id=? AND s.start>?',(slot_id,created))
            if not s or s['role'] not in ('pandit','admin') or s['price']<=0 or s['reserved_by'] or not s['active']:fail(409,'This slot is no longer available. Choose another time.')
            provider=linked_pandit(c,u['id'])
            if not provider or provider['id']!=s['pandit_id']:fail(403,'Choose a slot with your linked Pandit.')
            if one(c,'SELECT id FROM slots WHERE pandit_id=? AND id<>? AND reserved_by IS NOT NULL AND start<? AND end>?',(s['pandit_id'],slot_id,s['end'],s['start'])):fail(409,'This time overlaps a reserved appointment.')
            total=s['price']
            ceremony=field(data,'ceremony',2,80) if data.get('ceremony') else 'Personal appointment'
            if data.get('ceremony'):
                fees=service_prices(c,merchant)
                if ceremony not in fees:fail(409,'This ceremony is no longer offered.')
                total=fees[ceremony]
            venue=field(data,'venue',10,300) if data.get('venue') else ''
            if not STAGING and not venue:fail(400,'Enter the ceremony address.')
            notes=str(data.get('notes','')).strip()[:120]
            address=(ceremony+' | '+venue+(' | '+notes if notes else ''))[:500]
            hold_until=min(hold_until,s['start'])
            if not c.execute('UPDATE slots SET reserved_by=? WHERE id=? AND reserved_by IS NULL',(id,slot_id)).rowcount:fail(409,'This slot is no longer available. Choose another time.')
        else:
            address=field(data,'address',10,500);raw=data.get('items')
            if not isinstance(raw,list) or not 1<=len(raw)<=30:fail(400,'Your cart is empty or too large.')
            quantities={}
            for i in raw:
                if not isinstance(i,dict):fail(400,'Invalid cart.')
                p=field(i,'product_id',1,64);q=money(i.get('qty',0));quantities[p]=quantities.get(p,0)+q
                if q<1 or quantities[p]>100:fail(400,'Invalid quantity.')
            for pid,q in quantities.items():
                p=one(c,'SELECT * FROM products WHERE id=? AND active=1',(pid,))
                owner=one(c,'SELECT provider_id FROM product_providers WHERE product_id=?',(pid,))
                if (owner and owner['provider_id']!=merchant['id']) or (not owner and merchant['role']!='admin'):fail(404,'Product unavailable from your Pandit.')
                if not p or p['stock']<q:fail(409,'A puja box is out of stock. Update your cart.')
                c.execute('UPDATE products SET stock=stock-? WHERE id=?',(q,pid));total+=p['price']*q;items.append((id,pid,p['name'],p['price'],q))
        if data.get('expected_total') is not None and money(data['expected_total'])!=total:fail(409,'The price has changed. Review the latest amount before paying.')
        if total<100:fail(400,'Invalid order amount.')
        c.execute('INSERT INTO orders(id,user_id,kind,slot_id,status,mode,total,expires,created,phone,notify,address) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)',(id,u['id'],kind,slot_id,'pending',mode,total,hold_until,created,u['phone'],int(data.get('notify',bool(u['notify'])) is True),address))
        c.execute('INSERT INTO order_providers VALUES(?,?)',(id,merchant['id']))
        c.executemany('INSERT INTO items VALUES(?,?,?,?,?)',items)
        o=one(c,'SELECT * FROM orders WHERE id=?',(id,))
        if mode=='offline':confirm(c,o);return {'id':id,'status':'confirmed'}
        pay=start_payment(c,o,mode,data.get('payment_choice','full'),cfg)
        order_alert(c,o,'created')
        customer={'name':u['name'],'email':u['email'],'contact':u['phone']}
    return payment_response(pay,cfg,customer)
@app.get('/api/orders')
def my_orders(req:Request):
    with transaction(True) as c:
        u=me(req,c,('customer',));expire(c);return [order_detail(c,o) for o in c.execute('SELECT * FROM orders WHERE user_id=? ORDER BY created DESC',(u['id'],)).fetchall()]
@app.get('/api/orders/{id}')
def get_order(req:Request,id:str):
    with transaction(True) as c:
        u=me(req,c,('customer',));expire(c);o=one(c,'SELECT * FROM orders WHERE id=? AND user_id=?',(id,u['id']))
        if not o:fail(404,'Order not found.')
        return order_detail(c,o)
@app.post('/api/orders/{id}/cancel')
def cancel_booking(req:Request,id:str):
    with transaction(True) as c:
        user=me(req,c,('customer',));expire(c)
        order=one(c,'SELECT * FROM orders WHERE id=? AND user_id=? AND kind="appointment"',(id,user['id']))
        if not order:fail(404,'Booking not found.')
        if order['status']=='cancelled':return {'ok':True}
        if not can_cancel(c,order):fail(409,'Cancellation is unavailable for this booking.')
        c.execute('UPDATE slots SET reserved_by=NULL WHERE id=? AND reserved_by=?',(order['slot_id'],id))
        c.execute('UPDATE orders SET status="cancelled" WHERE id=?',(id,))
        order_alert(c,order,'cancelled');enqueue(c,one(c,'SELECT * FROM orders WHERE id=?',(id,)),'cancelled')
        return {'ok':True}

def can_cancel(c,order):
    if order['kind']!='appointment' or order['status'] not in ('pending','confirmed') or order['mode']!='offline':return False
    if one(c,'SELECT id FROM payments WHERE order_id=?',(order['id'],)):return False
    slot=one(c,'SELECT start FROM slots WHERE id=? AND reserved_by=?',(order['slot_id'],order['id']))
    hours=max(0,int(env('CANCELLATION_NOTICE_HOURS') or '24'))
    return bool(slot and slot['start']>now()+hours*3600)

@app.post('/api/orders/{id}/pay')
def pay_order(req:Request,id:str,data:dict):
    with transaction(True) as c:
        u=me(req,c,('customer',));expire(c);o=one(c,'SELECT * FROM orders WHERE id=? AND user_id=?',(id,u['id']))
        if not o:fail(404,'Order not found.')
        cfg=merchant_settings(c,order_provider(c,id));pay=start_payment(c,o,data.get('mode'),'full',cfg);customer={'name':u['name'],'email':u['email'],'contact':u['phone']}
    return payment_response(pay,cfg,customer)
@app.post('/api/orders/{id}/manual/{pid}')
def manual_submit(req:Request,id:str,pid:str,data:dict):
    ref=field(data,'reference',6,80).upper()
    if not re.fullmatch(r'[A-Z0-9-]+',ref):fail(400,'Enter the UPI transaction reference.')
    with transaction(True) as c:
        u=me(req,c,('customer',));expire(c);o=one(c,'SELECT * FROM orders WHERE id=? AND user_id=?',(id,u['id']));p=one(c,'SELECT * FROM payments WHERE id=? AND order_id=? AND method="manual"',(pid,id))
        if not o or not p:fail(404,'Payment not found.')
        if p['status']!='pending':fail(409,'Payment no longer accepts a reference.')
        if one(c,'SELECT id FROM payments WHERE reference=?',(ref,)):fail(409,'This reference has already been submitted.')
        end=now()+24*3600
        if o['slot_id'] and o['status']=='pending':end=min(end,one(c,'SELECT start FROM slots WHERE id=?',(o['slot_id'],))['start'])
        c.execute('UPDATE payments SET reference=?,status="review",expires=? WHERE id=?',(ref,end,pid))
        order_alert(c,o,'payment_review',pid)
        if o['status']=='pending':c.execute('UPDATE orders SET expires=? WHERE id=?',(end,id))
        return order_detail(c,one(c,'SELECT * FROM orders WHERE id=?',(id,)))
@app.post('/api/orders/{id}/verify')
def verify(req:Request,id:str,data:dict):
    pid=field(data,'razorpay_payment_id',1,100);rid=field(data,'razorpay_order_id',1,100);sig=field(data,'razorpay_signature',1,128)
    with transaction() as c:
        u=me(req,c,('customer',));o=one(c,'SELECT * FROM orders WHERE id=? AND user_id=?',(id,u['id']));pay=one(c,'SELECT * FROM payments WHERE order_id=? AND gateway_order=?',(id,rid));cfg=settings(c)
        if not o or not pay:fail(404,'Payment order not found.')
    expected=hmac.new(env('RAZORPAY_KEY_SECRET').encode(),(rid+'|'+pid).encode(),hashlib.sha256).hexdigest()
    if not online_enabled(cfg) or not hmac.compare_digest(expected,sig):fail(400,'Invalid payment signature.')
    try:
        r=requests.get('https://api.razorpay.com/v1/payments/'+quote(pid,safe=''),auth=(cfg['gateway_key'],env('RAZORPAY_KEY_SECRET')),timeout=10);r.raise_for_status();p=r.json()
    except Exception:fail(502,'Payment verification is pending. Check your orders shortly.')
    if p.get('status')=='captured':
        with transaction(True) as c:accept_capture(c,p)
    return get_order(req,id)
@app.post('/api/razorpay/webhook')
async def razorpay_webhook(req:Request):
    if STAGING: fail(403,'Live webhooks disabled in staging.')
    raw=await req.body();secret=env('RAZORPAY_WEBHOOK_SECRET')
    if not secret or not hmac.compare_digest(hmac.new(secret.encode(),raw,hashlib.sha256).hexdigest(),req.headers.get('X-Razorpay-Signature','')):fail(400,'Invalid webhook signature.')
    try:payload=json.loads(raw)
    except ValueError:fail(400,'Invalid JSON.')
    if payload.get('event')=='payment.captured':
        p=payload.get('payload',{}).get('payment',{}).get('entity',{})
        with transaction(True) as c:accept_capture(c,p)
    return {'ok':True}
@app.post('/api/chat/start')
def chat_start(req:Request,data:dict):
    pid=field(data,'pandit_id',1,64)
    with transaction(True) as c:
        u=me(req,c,('customer',))
        p=one(c,'SELECT id FROM users WHERE id=? AND active=1 AND (role="admin" OR (role="pandit" AND price>0))',(pid,))
        provider=linked_pandit(c,u['id'])
        if not p or not provider or provider['id']!=pid:fail(404,'Pandit not available.')
        c.execute('INSERT OR IGNORE INTO chats VALUES(?,?,?,?)',(uid(),u['id'],pid,now()));return {'id':one(c,'SELECT id FROM chats WHERE customer_id=? AND pandit_id=?',(u['id'],pid))['id']}
@app.get('/api/chats')
def chats(req:Request):
    with transaction() as c:
        u=me(req,c,('customer','pandit','admin'))
        if u['role']=='admin' and site_owner(c):u=site_owner(c)
        return rows(c,'SELECT ch.id,CASE WHEN ch.customer_id=? THEN p.name ELSE cu.name END AS name,(SELECT body FROM messages m WHERE m.chat_id=ch.id ORDER BY created DESC,rowid DESC LIMIT 1) AS latest FROM chats ch JOIN customer_pandits link ON link.customer_id=ch.customer_id AND link.pandit_id=ch.pandit_id JOIN users cu ON cu.id=ch.customer_id JOIN users p ON p.id=ch.pandit_id WHERE ch.customer_id=? OR ch.pandit_id=? ORDER BY ch.created DESC',(u['id'],u['id'],u['id']))
def chat_access(c,req,id):
    u=me(req,c,('customer','pandit','admin'))
    owner=site_owner(c)
    if u['role']=='admin' and owner and owner['id']!=u['id']:
        u=owner
    if not one(c,'SELECT ch.id FROM chats ch JOIN customer_pandits link ON link.customer_id=ch.customer_id AND link.pandit_id=ch.pandit_id WHERE ch.id=? AND (ch.customer_id=? OR ch.pandit_id=?)',(id,u['id'],u['id'])):fail(404,'Conversation not found.')
    return u
@app.get('/api/chats/{id}')
def messages(req:Request,id:str):
    with transaction() as c:
        u=chat_access(c,req,id);return rows(c,'SELECT m.id,m.body,m.created,m.sender_id=? AS mine,a.filename,a.mime,e.edited_at FROM messages m LEFT JOIN chat_attachments a ON a.message_id=m.id LEFT JOIN chat_message_edits e ON e.message_id=m.id WHERE m.chat_id=? ORDER BY m.created,m.rowid LIMIT 500',(u['id'],id))
@app.post('/api/chats/{id}')
def send_message(req:Request,id:str,data:dict):
    body=field(data,'body',1,2000)
    if STAGING and body not in ('Namaste, is this slot available?', 'Yes, the slot is available.', 'What is included in the puja?', 'Thank you.'): fail(400,'Please use one of the fictional sample messages in staging.')
    with transaction(True) as c:
        u=chat_access(c,req,id);mid=uid()
        c.execute('INSERT INTO messages VALUES(?,?,?,?,?)',(mid,id,u['id'],body,now()))
        chat=one(c,'SELECT customer_id,pandit_id FROM chats WHERE id=?',(id,))
        recipient=chat['pandit_id'] if chat['customer_id']==u['id'] else chat['customer_id']
        app_alert(c,recipient,'message:'+mid,'chat','New message from '+str(u['name'])[:80],' '.join(body.split())[:180],id)
        return {'ok':True}
@app.put('/api/chats/{id}/messages/{mid}')
def edit_message(req:Request,id:str,mid:str,data:dict):
    body=field(data,'body',1,2000)
    if STAGING and body not in ('Namaste, is this slot available?', 'Yes, the slot is available.', 'What is included in the puja?', 'Thank you.'):fail(400,'Use a sample message in staging.')
    with transaction(True) as c:
        u=chat_access(c,req,id)
        if not one(c,'SELECT id FROM messages WHERE id=? AND chat_id=? AND sender_id=?',(mid,id,u['id'])):fail(404,'Message not found.')
        if one(c,'SELECT message_id FROM chat_attachments WHERE message_id=?',(mid,)):fail(400,'Attachments cannot be edited.')
        c.execute('UPDATE messages SET body=? WHERE id=?',(body,mid))
        c.execute('INSERT INTO chat_message_edits VALUES(?,?) ON CONFLICT(message_id) DO UPDATE SET edited_at=excluded.edited_at',(mid,now()))
    return {'ok':True}

def call_access(c,req,call_id):
    call=one(c,'SELECT * FROM chat_calls WHERE id=?',(call_id,))
    if not call:fail(404,'Call not found.')
    u=chat_access(c,req,call['chat_id'])
    if u['id'] not in (call['caller_id'],call['callee_id']):fail(404,'Call not found.')
    return u,dict(call)

def clean_call(c,call):
    age=now()-call['updated']
    if (call['state']=='ringing' and age>75) or (call['state']=='accepted' and age>4*3600):
        c.execute('UPDATE chat_calls SET state=?,updated=?,offer=?,answer=? WHERE id=?',('ended',now(),'','',call['id']))
        return {**call,'state':'ended','offer':'','answer':''}
    return call

@app.get('/api/calls/config')
def call_config(req:Request):
    with transaction() as c:u=me(req,c,('customer','pandit','admin'))
    servers=[{'urls':['stun:stun.l.google.com:19302']}]
    url=env('VEDORA_TURN_URL');secret=env('VEDORA_TURN_SECRET')
    if url and secret and url.startswith(('turn:','turns:')):
        username=str(now()+3600)+':'+u['id']
        credential=base64.b64encode(hmac.new(secret.encode(),username.encode(),hashlib.sha1).digest()).decode()
        servers.append({'urls':[url],'username':username,'credential':credential})
    return {'iceServers':servers,'relay_configured':len(servers)>1}

@app.get('/api/calls/incoming')
def incoming_calls(req:Request):
    with transaction() as c:
        u=me(req,c,('customer','pandit','admin'))
        return rows(c,'SELECT a.id,a.chat_id,a.video,a.created,u.name FROM chat_calls a JOIN users u ON u.id=a.caller_id JOIN chats ch ON ch.id=a.chat_id JOIN customer_pandits l ON l.customer_id=ch.customer_id AND l.pandit_id=ch.pandit_id WHERE a.callee_id=? AND a.state=? AND a.created>? ORDER BY a.created DESC LIMIT 5',(u['id'],'ringing',now()-75))

@app.post('/api/chats/{id}/calls')
def start_call(req:Request,id:str,data:dict):
    if STAGING or PRELAUNCH:fail(403,'Live calls are not enabled in preview.')
    offer=field(data,'offer',20,65536)
    if not offer.startswith('v=0'):fail(400,'Invalid call offer.')
    with transaction(True) as c:
        u=chat_access(c,req,id)
        chat=one(c,'SELECT customer_id,pandit_id FROM chats WHERE id=?',(id,))
        other=chat['pandit_id'] if chat['customer_id']==u['id'] else chat['customer_id']
        if not one(c,'SELECT id FROM users WHERE id=? AND active=1',(other,)):fail(404,'Contact unavailable.')
        for row in rows(c,'SELECT * FROM chat_calls WHERE state IN (?,?) AND (caller_id IN (?,?) OR callee_id IN (?,?))',('ringing','accepted',u['id'],other,u['id'],other)):
            if clean_call(c,row)['state'] in ('ringing','accepted'):fail(409,'A call is already in progress.')
        call_id=uid();video=int(data.get('video') is True)
        c.execute('INSERT INTO chat_calls VALUES(?,?,?,?,?,?,?,?,?,?)',(call_id,id,u['id'],other,video,'ringing',offer,'',now(),now()))
        app_alert(c,other,'call:'+call_id,'chat',('Incoming video call from ' if video else 'Incoming voice call from ')+str(u['name'])[:80],'Tap to open Vedora and answer.',id)
        return {'id':call_id,'state':'ringing'}

@app.get('/api/calls/{id}')
def get_call(req:Request,id:str):
    with transaction(True) as c:
        u,call=call_access(c,req,id);call=clean_call(c,call)
        return {'id':id,'video':bool(call['video']),'state':call['state'],'offer':call['offer'] if u['id']==call['callee_id'] and call['state']=='ringing' else '', 'answer':call['answer'] if u['id']==call['caller_id'] and call['state']=='accepted' else ''}

@app.post('/api/calls/{id}/answer')
def answer_call(req:Request,id:str,data:dict):
    answer=field(data,'answer',20,65536)
    if not answer.startswith('v=0'):fail(400,'Invalid call answer.')
    with transaction(True) as c:
        u,call=call_access(c,req,id);call=clean_call(c,call)
        if u['id']!=call['callee_id'] or call['state']!='ringing':fail(409,'Call is no longer ringing.')
        c.execute('UPDATE chat_calls SET state=?,answer=?,updated=? WHERE id=?',('accepted',answer,now(),id))
        return {'state':'accepted'}

@app.post('/api/calls/{id}/end')
def end_call(req:Request,id:str,data:dict):
    with transaction(True) as c:
        u,call=call_access(c,req,id)
        if call['state'] in ('ringing','accepted'):
            state='declined' if call['state']=='ringing' and u['id']==call['callee_id'] else 'ended'
            c.execute('UPDATE chat_calls SET state=?,updated=?,offer=?,answer=? WHERE id=?',(state,now(),'','',id))
        return {'ok':True}

@app.post('/api/chats/{id}/attachments')
def send_attachment(req:Request,id:str,data:dict):
    if STAGING:fail(403,'Attachments are disabled in staging.')
    filename=field(data,'filename',1,120)
    if any(x in filename for x in ('/','\\','\r','\n')):fail(400,'Invalid filename.')
    encoded=field(data,'content',4,6990510)
    try:raw=base64.b64decode(encoded,validate=True)
    except (ValueError,TypeError):fail(400,'Invalid attachment.')
    if not 0<len(raw)<=5*1024*1024:fail(400,'Attachments must be under 5 MB.')
    if raw.startswith(b'%PDF-'):mime='application/pdf'
    elif raw.startswith(b'\x89PNG\r\n\x1a\n'):mime='image/png'
    elif raw.startswith(b'\xff\xd8\xff'):mime='image/jpeg'
    elif filename.lower().endswith('.m4a') and len(raw)>12 and raw[4:8]==b'ftyp':mime='audio/mp4'
    else:fail(400,'Only PDF, PNG, JPEG and M4A voice notes are supported.')
    with transaction(True) as c:
        u=chat_access(c,req,id);mid=uid()
        c.execute('INSERT INTO messages VALUES(?,?,?,?,?)',(mid,id,u['id'],'Attachment: '+filename,now()))
        c.execute('INSERT INTO chat_attachments VALUES(?,?,?,?)',(mid,filename,mime,encoded))
        chat=one(c,'SELECT customer_id,pandit_id FROM chats WHERE id=?',(id,))
        recipient=chat['pandit_id'] if chat['customer_id']==u['id'] else chat['customer_id']
        app_alert(c,recipient,'message:'+mid,'chat',('Voice message from ' if mime=='audio/mp4' else 'Photo from ' if mime.startswith('image/') else 'PDF from ')+str(u['name'])[:80],'Tap to view in Vedora.',id)
    return {'ok':True,'id':mid}

@app.get('/api/chats/{id}/attachments/{mid}')
def get_attachment(req:Request,id:str,mid:str):
    with transaction() as c:
        chat_access(c,req,id)
        item=one(c,'SELECT a.filename,a.mime,a.content FROM chat_attachments a JOIN messages m ON m.id=a.message_id WHERE m.chat_id=? AND m.id=?',(id,mid))
        if not item:fail(404,'Attachment not found.')
        return dict(item)

@app.get('/api/notifications')
def notification_inbox(req:Request):
    with transaction() as c:
        u=me(req,c,('admin','customer','pandit'))
        data=rows(c,'SELECT id,kind,title,body,reference,created,read_at FROM app_notifications WHERE user_id=? ORDER BY created DESC,id DESC LIMIT 100',(u['id'],))
        unread=one(c,'SELECT count(*) n FROM app_notifications WHERE user_id=? AND read_at IS NULL',(u['id'],))['n']
        return {'items':data,'unread':unread}

@app.post('/api/notifications/read')
def notification_read(req:Request,data:dict):
    with transaction(True) as c:
        u=me(req,c,('admin','customer','pandit'))
        if data.get('all') is True:
            c.execute('UPDATE app_notifications SET read_at=? WHERE user_id=? AND read_at IS NULL',(now(),u['id']))
        else:
            id=field(data,'id',1,64)
            if not one(c,'SELECT id FROM app_notifications WHERE id=? AND user_id=?',(id,u['id'])):fail(404,'Notification not found.')
            c.execute('UPDATE app_notifications SET read_at=? WHERE id=? AND user_id=? AND read_at IS NULL',(now(),id,u['id']))
        return {'ok':True}

@app.post('/api/push/register')
def push_register(req:Request,data:dict):
    if not push_configured():fail(503,'Firebase push delivery is not configured.')
    token=field(data,'token',20,4096)
    if not re.fullmatch(r'[A-Za-z0-9_:\-]+',token):fail(400,'Invalid device token.')
    session_hash=hashlib.sha256(req.cookies.get('vedora_session','').encode()).hexdigest()
    with transaction(True) as c:
        u=me(req,c,('admin','customer','pandit'))
        if data.get('account_id')!=u['id']:fail(409,'Account has changed. Register this device again.')
        existing=one(c,'SELECT id,user_id,session_hash FROM push_devices WHERE token=?',(token,))
        if existing and existing['user_id']==u['id'] and existing['session_hash']==session_hash:
            c.execute('UPDATE push_devices SET updated=? WHERE id=?',(now(),existing['id']))
        else:
            c.execute('DELETE FROM push_devices WHERE token=? OR session_hash=?',(token,session_hash))
            c.execute('INSERT INTO push_devices(id,user_id,session_hash,token,updated) VALUES(?,?,?,?,?)',(uid(),u['id'],session_hash,token,now()))
        device=one(c,'SELECT id FROM push_devices WHERE token=? AND user_id=?',(token,u['id']))
        c.execute('DELETE FROM push_call_capabilities WHERE device_id=?',(device['id'],))
        if data.get('native_calls') is True:
            c.execute('INSERT INTO push_call_capabilities(device_id) VALUES(?)',(device['id'],))
        return {'ok':True}

@app.post('/api/push/test')
def push_test(req:Request):
    if STAGING or not push_configured():fail(503,'Production push is unavailable.')
    session_hash=hashlib.sha256(req.cookies.get('vedora_session','').encode()).hexdigest()
    with transaction(True) as c:
        u=me(req,c,('admin','customer','pandit'))
        device=one(c,'SELECT id FROM push_devices WHERE user_id=? AND session_hash=?',(u['id'],session_hash))
        if not device:fail(409,'Enable phone notifications on this device first.')
        key='push-test:'+device['id']
        if one(c,'SELECT id FROM app_notifications WHERE user_id=? AND kind=? AND created>?',(u['id'],key,now()-60)):fail(429,'Please wait one minute before testing again.')
        alert_id=uid()
        c.execute('INSERT INTO app_notifications(id,user_id,event_key,kind,title,body,reference,created) VALUES(?,?,?,?,?,?,?,?)',(alert_id,u['id'],alert_id,key,'Test notification','Your Vedora phone notification test.','',now()))
        eid='push:'+alert_id+':'+device['id']
        payload={'id':eid,'device_id':device['id'],'user_id':u['id'],'alert_id':alert_id}
        c.execute('INSERT INTO outbox(id,event_id,channel,payload,next_attempt) VALUES(?,?,?,?,?)',(uid(),eid,'push',json.dumps(payload),now()))
    return {'queued':True,'alert_id':alert_id}

@app.post('/api/push/unregister')
def push_unregister(req:Request):
    session_hash=hashlib.sha256(req.cookies.get('vedora_session','').encode()).hexdigest()
    with transaction(True) as c:
        u=me(req,c,('admin','customer','pandit'))
        c.execute('DELETE FROM push_devices WHERE user_id=? AND session_hash=?',(u['id'],session_hash))
        return {'ok':True}

@app.get('/api/admin')
def admin(req:Request):
    with transaction(True) as c:
        me(req,c,('admin',));expire(c)
        os_=rows(c,'SELECT o.id,o.kind,o.status,o.mode,o.total,o.created,u.name AS customer,(SELECT coalesce(sum(amount),0) FROM payments WHERE order_id=o.id AND status="paid") AS paid,o.payment_id,s.start,p.name AS pandit FROM orders o JOIN users u ON u.id=o.user_id LEFT JOIN slots s ON s.id=o.slot_id LEFT JOIN users p ON p.id=s.pandit_id ORDER BY o.created DESC LIMIT 200')
        return {'orders':os_,'refund_reviews':rows(c,'SELECT id,order_id,method,amount,reference,gateway_payment,status FROM payments WHERE status="refund_review" ORDER BY created DESC'),'manual_payments':rows(c,'SELECT p.id,p.order_id,p.amount,p.reference,p.status,p.created,u.name AS customer FROM payments p JOIN orders o ON o.id=p.order_id JOIN users u ON u.id=o.user_id WHERE p.method="manual" AND p.reference IS NOT NULL ORDER BY p.created DESC'),'products':rows(c,'SELECT * FROM products ORDER BY name'),'users':rows(c,'SELECT id,name,email,role,city,active,demo FROM users WHERE role!="admin" ORDER BY created DESC'),'notifications':rows(c,'SELECT id,event_id,channel,status,attempts,last_error FROM outbox ORDER BY rowid DESC LIMIT 100'),'metrics':{'bookings':one(c,'SELECT count(*) n FROM orders WHERE kind="appointment" AND status="confirmed"')['n'],'product_orders':one(c,'SELECT count(*) n FROM orders WHERE kind="product" AND status="confirmed"')['n'],'pandits':one(c,'SELECT count(*) n FROM users WHERE role="pandit" AND active=1')['n'],'paid':one(c,'SELECT coalesce(sum(amount),0) n FROM payments WHERE status="paid"')['n']}}
@app.get('/api/admin/payment-settings')
def admin_payment_settings(req:Request):
    with transaction() as c:
        provider=me(req,c,('pandit','admin'));return {**merchant_settings(c,provider),'gateway_secrets_configured':bool(env('RAZORPAY_KEY_SECRET') and env('RAZORPAY_WEBHOOK_SECRET'))}
@app.post('/api/admin/payment-settings')
def save_payment_settings(req:Request,data:dict):
    if STAGING: fail(403,'Real payment configuration is disabled in staging.')
    key=str(data.get('gateway_key','')).strip();upi=str(data.get('upi_id','')).strip();name=field(data,'merchant_name',2,80);advance=money(data.get('advance_percent',30))
    if key and not re.fullmatch(r'rzp_(test|live)_[A-Za-z0-9]{5,64}',key):fail(400,'Enter a valid Razorpay Key ID.')
    if upi and not re.fullmatch(r'[A-Za-z0-9._-]{2,100}@[A-Za-z0-9._-]{2,50}',upi):fail(400,'Enter a valid UPI ID.')
    if not 1<=advance<=99:fail(400,'Advance must be 1 to 99 percent.')
    with transaction(True) as c:
        provider=me(req,c,('pandit','admin'));expire(c);old=merchant_settings(c,provider);qr=old['qr']
        if provider['role']=='pandit' and key:fail(400,'Online gateway belongs to the platform merchant.')
        if key and key!=env('RAZORPAY_KEY_ID'):fail(400,'The Razorpay Key ID must match the server merchant configuration.')
        if key!=old['gateway_key'] and one(c,'SELECT id FROM payments WHERE method="online" AND status IN ("creating","pending")'):fail(409,'Wait for pending gateway payments before changing the key.')
        if data.get('remove_qr') is True:qr=''
        if data.get('qr'):
            try:
                encoded=str(data['qr']);
                if len(encoded)>2_700_000:raise ValueError()
                raw=base64.b64decode(encoded.split(',',1)[1],validate=True)
                if len(raw)>2_000_000:raise ValueError()
                im=Image.open(io.BytesIO(raw))
                if im.format not in ('PNG','JPEG','WEBP') or im.width*im.height>16_000_000:raise ValueError()
                im.thumbnail((1024,1024));buf=io.BytesIO();im.convert('RGB').save(buf,format='PNG');qr='data:image/png;base64,'+base64.b64encode(buf.getvalue()).decode()
            except Exception:fail(400,'Upload a PNG, JPG or WebP QR image under 2 MB.')
        if provider['role']=='pandit':
            c.execute('INSERT INTO provider_payments VALUES(?,?,?,?,?,?) ON CONFLICT(provider_id) DO UPDATE SET upi_id=excluded.upi_id,merchant_name=excluded.merchant_name,qr=excluded.qr,advance_percent=excluded.advance_percent,allow_offline=excluded.allow_offline',(provider['id'],upi,name,qr,advance,int(data.get('allow_offline') is True)))
            return {'ok':True,**payment_config(c,provider)}
        c.execute('UPDATE payment_settings SET gateway_key=?,upi_id=?,merchant_name=?,qr=?,advance_percent=?,allow_offline=? WHERE id=1',(key,upi,name,qr,advance,int(data.get('allow_offline') is True)))
        return {'ok':True,**payment_config(c)}
@app.get('/api/payment-qr')
def payment_qr(req:Request):
    from fastapi.responses import Response
    with transaction() as c:
        qr=merchant_settings(c,session_provider(c,me(req,c,optional=True)))['qr']
        if not qr:fail(404,'No QR configured.')
        return Response(base64.b64decode(qr.split(',',1)[1]),media_type='image/png',headers={'Cache-Control':'no-store'})
@app.post('/api/admin/payments/{id}/review')
def review_payment(req:Request,id:str,data:dict):
    with transaction(True) as c:
        reviewer=me(req,c,('pandit','admin'));expire(c);p=one(c,'SELECT * FROM payments WHERE id=? AND method="manual"',(id,))
        if not p or p['status'] not in ('review','expired') or not p['reference']:fail(409,'No submitted payment awaiting review.')
        o=one(c,'SELECT * FROM orders WHERE id=?',(p['order_id'],))
        merchant=order_provider(c,o['id'])
        if (merchant and merchant['id']!=reviewer['id']) or (not merchant and reviewer['role']!='admin'):fail(403,'This payment belongs to another merchant.')
        if data.get('approve') is True:
            if data.get('bank_verified') is not True:fail(400,'Verify the amount and reference in your bank first.')
            record_payment(c,p)
        else:
            c.execute('UPDATE payments SET status="rejected" WHERE id=?',(id,));release(c,o,'cancelled')
            order_alert(c,o,'payment_rejected',id)
        return {'ok':True}

@app.post('/api/admin/products')
def save_product(req:Request,data:dict):
    name=field(data,'name',2,100);desc=field(data,'description',2,250);contents=field(data,'contents',2,500);price=money(data.get('price'))*100;stock=money(data.get('stock'))
    if not 100<=price<=100000000 or not 0<=stock<=1000000:fail(400,'Invalid price or stock.')
    id=str(data.get('id') or uid());art=data.get('art','puja');art=art if art in ('puja','satya','griha','ganesh','havan') else 'puja'
    with transaction(True) as c:
        merchant=me(req,c,('pandit','admin'));expire(c)
        existing=one(c,'SELECT id FROM products WHERE id=?',(id,))
        if existing:
            owner=one(c,'SELECT provider_id FROM product_providers WHERE product_id=?',(id,))
            if (owner and owner['provider_id']!=merchant['id']) or (not owner and merchant['role']!='admin'):fail(403,'Product belongs to another merchant.')
        if existing and one(c,'SELECT i.order_id FROM items i JOIN orders o ON o.id=i.order_id WHERE i.product_id=? AND o.status="pending"',(id,)):fail(409,'Wait for pending checkout reservations before editing this product.')
        c.execute('INSERT INTO products VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,description=excluded.description,contents=excluded.contents,price=excluded.price,stock=excluded.stock,art=excluded.art,active=excluded.active',(id,name,desc,contents,price,stock,art,int(data.get('active',True) is True)))
        if not existing and merchant['role']=='pandit':c.execute('INSERT INTO product_providers VALUES(?,?)',(id,merchant['id']))
        if data.get('image'):
            try:
                encoded=field(data,'image',1,2800000)
                raw=base64.b64decode(encoded,validate=True)
                if len(raw)>2000000:raise ValueError()
                image=Image.open(io.BytesIO(raw))
                if image.format not in ('PNG','JPEG','WEBP') or image.width*image.height>16000000:raise ValueError()
                image.thumbnail((360,360))
                buf=io.BytesIO();image.convert('RGB').save(buf,format='JPEG',quality=76)
                c.execute('INSERT INTO product_images VALUES(?,?) ON CONFLICT(product_id) DO UPDATE SET image=excluded.image',(id,base64.b64encode(buf.getvalue()).decode()))
            except (ValueError,OSError,Image.DecompressionBombError):fail(400,'Choose a JPEG, PNG or WebP under 2 MB.')
        return {'ok':True}
@app.post('/api/admin/users/{id}')
def toggle_user(req:Request,id:str,data:dict):
    with transaction(True) as c:
        me(req,c,('admin',));c.execute('UPDATE users SET active=? WHERE id=? AND role!="admin"',(int(data.get('active') is True),id));return {'ok':True}
@app.post('/api/admin/notifications/{id}/retry')
def retry(req:Request,id:str):
    with transaction(True) as c:
        me(req,c,('admin',));c.execute('UPDATE outbox SET status="pending",next_attempt=?,attempts=0 WHERE id=? AND status="failed"',(now(),id));return {'ok':True}


@app.get('/api/site')
def public_site(req:Request):
    with transaction() as c:
        user=me(req,c,optional=True)
        if user and user['role']=='customer':
            provider=linked_pandit(c,user['id'])
            return {**dict(provider),'ready':True,'photo':False} if provider else {'ready':False,'name':'Vedora'}
        if PRELAUNCH:return {'ready':False,'name':'Vedora'}
        u=site_owner(c)
        if not u:return {'ready':False,'name':'Vedora'}
        profile=one(c,'SELECT photo FROM site_profile WHERE id=1')
        return {'ready':True,'name':u['name'],'city':u['city'],'specialty':u['specialty'],'bio':u['bio'],'photo':bool(profile and profile['photo']),'phone':u['phone'] if u['public_call'] else ''}

@app.get('/api/site/photo')
def public_photo():
    from fastapi.responses import Response
    with transaction() as c:
        r=one(c,'SELECT photo FROM site_profile WHERE id=1')
        if not r or not r['photo']:fail(404,'No profile photo')
        return Response(base64.b64decode(r['photo']),media_type='image/jpeg',headers={'Cache-Control':'no-store'})

@app.get('/api/owner/setup')
def owner_setup():
    if multi_pandit():return {'available':False,'kyc_ready':False,'offline_review':False,'verification_url':'','identity_methods':[],'prelaunch':PRELAUNCH}
    with transaction() as c:
        ready=(not STAGING or prelaunch_owner_onboarding()) and kyc_configured(env('OWNER_KYC_RECEIPT_SECRET'),env('OWNER_KYC_AUDIENCE'),env('OWNER_KYC_START_URL'),offline=env('OWNER_KYC_MODE')=='offline')
        registered=bool(one(c,'SELECT v.owner_id FROM owner_verification v JOIN users u ON u.id=v.owner_id WHERE u.role="admin" AND u.active=1'))
        available=bool(ready and len(env('OWNER_SETUP_TOKEN'))>=32 and not one(c,'SELECT id FROM users WHERE role="admin"'))
        return {'available':available,'kyc_ready':ready,'offline_review':env('OWNER_KYC_MODE')=='offline','identity_methods':list(ID_METHODS),'verification_url':env('OWNER_KYC_START_URL') if ready else '', 'owner_identity_recorded':registered,'prelaunch':PRELAUNCH}

@app.post('/api/owner/register')
def owner_register(data:dict):
    if multi_pandit():fail(403,'Public platform administrator registration is closed.')
    token=env('OWNER_SETUP_TOKEN')
    if (STAGING and not prelaunch_owner_onboarding()) or len(token)<32 or not hmac.compare_digest(str(data.get('setup_token','')),token):fail(403,'Owner registration requires a private setup invitation.')
    if set(data)-{'setup_token','name','email','password','phone','city','specialty','price','verification_receipt'}:
        fail(400,'Use the authorized identity verification process. Do not send document numbers or images.')
    name=field(data,'name',2,80);email=field(data,'email',5,150).lower();pw=field(data,'password',12,128);mobile=phone(data.get('phone'))
    if not kyc_configured(env('OWNER_KYC_RECEIPT_SECRET'),env('OWNER_KYC_AUDIENCE'),env('OWNER_KYC_START_URL'),offline=env('OWNER_KYC_MODE')=='offline'):
        fail(503,'Identity verification service is not configured.')
    try:
        proof=verify_receipt(data.get('verification_receipt'),secret=env('OWNER_KYC_RECEIPT_SECRET'),audience=env('OWNER_KYC_AUDIENCE'),name=name,email=email)
    except ValueError as exc:fail(400,str(exc))
    if not re.fullmatch(r'[^\s@]+@[^\s@]+\.[^\s@]+',email):fail(400,'Enter a valid email address.')
    city=field(data,'city',2,100);specialty=field(data,'specialty',2,160);price=money(data.get('price',0))*100
    if not 100<=price<=10000000:fail(400,'Invalid appointment fee.')
    with transaction(True) as c:
        if one(c,'SELECT id FROM users WHERE role="admin"'):fail(409,'This private site already has an owner.')
        id=uid();add_user(c,id,name,email,mobile,pw,'admin',city,specialty,'',price)
        c.execute('INSERT INTO owner_verification(owner_id,method,consent_at,verified_at,receipt_hash) VALUES(?,?,?,?,?)',(id,proof['method'],proof['consent_at'],proof['verified_at'],proof['receipt_hash']))
        return login_response(c,one(c,'SELECT * FROM users WHERE id=?',(id,)))

@app.post('/api/owner/login')
def owner_login(data:dict):
    email=field(data,'email',3,150).lower();pw=field(data,'password',1,128)
    with transaction(True) as c:
        r=one(c,'SELECT * FROM users WHERE email=? AND role="admin" AND active=1',(email,))
        if not r or not password_ok(pw,r['pw']):fail(401,'Incorrect owner email or password.')
        return login_response(c,r)

@app.post('/api/customer/login')
def customer_login(data:dict):
    email=field(data,'email',3,150).lower();pw=field(data,'password',1,128)
    with transaction(True) as c:
        r=one(c,'SELECT * FROM users WHERE email=? AND role="customer" AND active=1',(email,))
        if not r or not password_ok(pw,r['pw']):fail(401,'Incorrect customer email or password.')
        return login_response(c,r)

def owner_account(req,c):
    me(req,c,('admin',))
    owner=site_owner(c)
    if not owner:fail(409,'Owner profile is not ready.')
    return owner

@app.get('/api/pandit/profile')
def pandit_profile(req:Request):
    with transaction() as c:
        u=me(req,c,('pandit',))
        return {k:u[k] for k in ('name','city','specialty','bio','price','phone','public_call')}

@app.post('/api/pandit/profile')
def pandit_update(req:Request,data:dict):
    name=field(data,'name',2,80);city=field(data,'city',2,100);specialty=field(data,'specialty',2,160);price=money(data.get('price'))*100
    if not 100<=price<=10000000:fail(400,'Invalid appointment fee.')
    with transaction(True) as c:
        u=me(req,c,('pandit',))
        c.execute('UPDATE users SET name=?,city=?,specialty=?,bio=?,price=?,phone=?,public_call=? WHERE id=?',(name,city,specialty,str(data.get('bio',''))[:500],price,phone(data.get('phone')),int(data.get('public_call') is True),u['id']))
        return {'ok':True}

@app.get('/api/owner/profile')
def owner_profile(req:Request):
    with transaction() as c:
        u=owner_account(req,c);r=one(c,'SELECT photo FROM site_profile WHERE id=1')
        return {**{k:u[k] for k in ('name','city','specialty','bio','price','phone','public_call')},'photo':bool(r and r['photo'])}

@app.post('/api/owner/profile')
def owner_update(req:Request,data:dict):
    name=field(data,'name',2,80);city=field(data,'city',2,100);specialty=field(data,'specialty',2,160);price=money(data.get('price'))*100
    if not 100<=price<=10000000:fail(400,'Invalid appointment fee.')
    with transaction(True) as c:
        u=owner_account(req,c)
        mobile=u['phone'] if STAGING else phone(data.get('phone'))
        if STAGING and any(len(str(data.get(k,'')))>160 for k in ('name','city','specialty')):fail(400,'Invalid preview details.')
        c.execute('UPDATE users SET name=?,city=?,specialty=?,bio=?,price=?,phone=?,public_call=? WHERE id=?',(name,city,specialty,str(data.get('bio',''))[:500],price,mobile,int(not STAGING and data.get('public_call') is True),u['id']))
        if data.get('remove_photo') is True:c.execute('UPDATE site_profile SET photo=? WHERE id=1',('',))
        if data.get('photo'):
            if STAGING:fail(403,'Profile photo upload is disabled in the public preview.')
            try:
                encoded=str(data['photo'])
                if len(encoded)>2700000:raise ValueError()
                raw=base64.b64decode(encoded.split(',',1)[1],validate=True)
                if len(raw)>2000000:raise ValueError()
                im=Image.open(io.BytesIO(raw))
                if im.format not in ('PNG','JPEG','WEBP') or im.width*im.height>16000000:raise ValueError()
                im.thumbnail((1200,1200));out=io.BytesIO();im.convert('RGB').save(out,format='JPEG',quality=85)
                c.execute('UPDATE site_profile SET photo=? WHERE id=1',(base64.b64encode(out.getvalue()).decode(),))
            except (ValueError, OSError, IndexError):fail(400,'Use a PNG, JPEG or WebP image under 2 MB.')
        return {'ok':True}

@app.get('/api/owner/calendar')
def owner_calendar(req:Request):
    with transaction(True) as c:
        u=owner_account(req,c);expire(c)
        return rows(c,'SELECT s.*,o.status,u.name AS customer FROM slots s LEFT JOIN orders o ON o.id=s.reserved_by LEFT JOIN customer_pandits link ON link.customer_id=o.user_id AND link.pandit_id=s.pandit_id LEFT JOIN users u ON u.id=link.customer_id WHERE s.pandit_id=? AND s.end>? ORDER BY s.start',(u['id'],now()-86400*7))

@app.delete('/api/owner/slots/{id}')
def owner_delete_slot(req:Request,id:str):
    with transaction(True) as c:
        u=owner_account(req,c);expire(c)
        if not c.execute('DELETE FROM slots WHERE id=? AND pandit_id=? AND reserved_by IS NULL AND NOT EXISTS(SELECT 1 FROM orders WHERE slot_id=slots.id)',(id,u['id'])).rowcount:fail(409,'This slot is booked or has booking history.')
        return {'ok':True}

@app.get('/owner')
def owner_page():
    return web_page('owner.html')


@app.get('/api/live')
async def live_events(req:Request):
    if not DATABASE_URL or not broker.connected:fail(503,'Live connection temporarily unavailable.')
    if req.headers.get('sec-fetch-site')=='cross-site':fail(403,'Cross-site request rejected.')
    def identity():
        with transaction() as c:
            u=me(req,c,optional=True)
            return (u['id'],u['role']) if u else (None,None)
    uid_,role=await asyncio.to_thread(identity)
    q=broker.register(uid_,role)
    if q is None:fail(503,'Live connection capacity reached.')
    async def events():
        try:
            yield 'retry: 2500\nevent: ready\ndata: '+json.dumps({'version':UI_VERSION})+'\n\n'
            deadline=time.monotonic()+75
            while time.monotonic()<deadline and not await req.is_disconnected():
                try:
                    await asyncio.wait_for(q.get(),timeout=12)
                    yield 'event: change\ndata: {}\n\n'
                except asyncio.TimeoutError:
                    if not broker.connected:break
                    yield ': heartbeat\n\n'
        finally:broker.remove(q)
    return StreamingResponse(events(),media_type='text/event-stream',headers={'Cache-Control':'no-store','X-Accel-Buffering':'no'})

@app.get('/api/release-readiness')
def release_readiness():
    with transaction() as c:
        owner=site_owner(c)
        recorded=bool(owner and one(c,'SELECT owner_id FROM owner_verification WHERE owner_id=?',(owner['id'],)))
        return {'multi_pandit':multi_pandit(),'live_connected':broker.connected,'merchant_scoped_checkout':bool(multi_pandit() and not STAGING),'public_admin_registration':False,'verified_owner':bool(not STAGING and recorded),'owner_identity_recorded':recorded,'secure_cookies':SECURE_COOKIE,'firebase_credentials_configured':push_configured(),'database_confirmation_recorded':env('PRODUCTION_DATABASE_CONFIRMED')=='1','production_database_confirmed':bool(not STAGING and DATABASE_URL and env('PRODUCTION_DATABASE_CONFIRMED')=='1')}

@app.get('/api/app-version')
def app_version(audience:str='customer'):
    if audience not in ('customer','pandit'):fail(400,'Unknown app.')
    prefix='CUSTOMER' if audience=='customer' else 'PANDIT'
    try:
        n=int(env(prefix+'_LATEST_VERSION_CODE'));url=env(prefix+'_STORE_URL');u=urlparse(url);host=u.hostname or ''
        if n<1 or u.scheme!='https' or u.username or u.password or not (host=='uptodown.com' or host.endswith('.uptodown.com') or host=='play.google.com'):raise ValueError()
    except (ValueError,TypeError):n=None;url=''
    # Only published production releases with both signed APKs and checksums qualify.
    import urllib.request
    try:
        request=urllib.request.Request('https://api.github.com/repos/AMANMISHRA1511/vendora/releases?per_page=30',headers={'Accept':'application/vnd.github+json','User-Agent':'Vedora-update-check'})
        with urllib.request.urlopen(request,timeout=5) as response:
            releases=json.load(response)
        for release in releases:
            tag=release.get('tag_name','')
            match=re.fullmatch(r'production-([0-9a-f]{12})-v([0-9]+)',tag)
            if not match or release.get('draft') or release.get('prerelease'):continue
            code=int(match.group(2))
            assets={a.get('name') for a in release.get('assets',[]) if a.get('state')=='uploaded' and a.get('size',0)>0}
            required={f'Vedora-{app}-release.apk{suffix}' for app in ('customer','pandit') for suffix in ('','.sha256')}
            if required.issubset(assets) and (n is None or code>n):
                n=code;url=f'https://github.com/AMANMISHRA1511/vendora/releases/download/{tag}/Vedora-{audience}-release.apk'
    except (OSError,ValueError,TypeError,KeyError):
        if n is None:fail(503,'Update service temporarily unavailable.')
    return {'ui_version':UI_VERSION,'native_version_code':n,'store_url':url}

def web_page(filename):
    body=(ROOT/'static'/filename).read_text(encoding='utf-8').replace('__UI_VERSION__',UI_VERSION)
    return HTMLResponse(body,headers={'Cache-Control':'no-store, max-age=0'})

@app.get('/owner-onboarding')
def owner_onboarding_page():
    if not PRELAUNCH or env('STAGING_MODE')=='1' or env('DEMO_MODE')=='1':fail(404,'Not available.')
    return HTMLResponse((ROOT/'static'/'owner-onboarding.html').read_text(encoding='utf-8'),
        headers={'Cache-Control':'no-store','X-Robots-Tag':'noindex, nofollow','Content-Security-Policy':"default-src 'none'; style-src 'self'; script-src 'self'; connect-src 'self'; form-action 'none'; base-uri 'none'; frame-ancestors 'none'"})

@app.get('/healthz')
def health():
    with transaction() as c:
        one(c,'SELECT 1 AS ready')
        result={'status':'ok','database':'postgresql' if DATABASE_URL else 'sqlite','staging':STAGING,'prelaunch':PRELAUNCH}
        if STAGING and not PRELAUNCH:
            result['empty_preview']=not any(staging_counts(c).values())
            result['preview_record_counts']=staging_counts(c)
        return result

app.mount('/static',StaticFiles(directory=ROOT/'static'),name='static')
@app.get('/')
def homepage():return web_page('index.html')
@app.get('/manifest.webmanifest')
def manifest():return FileResponse(ROOT/'static'/'manifest.webmanifest',media_type='application/manifest+json')
@app.get('/sw.js')
def service_worker():return FileResponse(ROOT/'static'/'sw.js',media_type='application/javascript',headers={'Cache-Control':'no-cache'})
