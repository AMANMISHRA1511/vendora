"""Database-committed change signals. Events never contain business data."""
import asyncio
import json
import logging
import threading
import psycopg

LOG = logging.getLogger("vedora.live")
TABLES = ('products','slots','site_profile','payment_settings','users','orders','payments','chats','messages','outbox','app_notifications','provider_payments','product_images','ceremony_prices','customer_pandits')
CHANNEL = 'vedora_live_v1'
SQL = """
CREATE OR REPLACE FUNCTION vedora_signal_v1() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  r jsonb;
  scope text := 'owner';
  cid text := NULL;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF to_jsonb(OLD) = to_jsonb(NEW) THEN RETURN NEW; END IF;
  END IF;
  IF TG_OP = 'DELETE' THEN r := to_jsonb(OLD); ELSE r := to_jsonb(NEW); END IF;
  IF TG_TABLE_NAME IN ('products','slots','site_profile','payment_settings','provider_payments','product_images','ceremony_prices') THEN
    scope := 'public';
  ELSIF TG_TABLE_NAME = 'customer_pandits' THEN cid := r->>'pandit_id';
  ELSIF TG_TABLE_NAME = 'users' THEN
    IF r->>'role' IN ('admin','pandit') THEN scope := 'public';
    ELSE cid := r->>'id'; END IF;
  ELSIF TG_TABLE_NAME IN ('orders','app_notifications') THEN cid := r->>'user_id';
  ELSIF TG_TABLE_NAME = 'payments' THEN
    SELECT user_id INTO cid FROM orders WHERE id = r->>'order_id';
  ELSIF TG_TABLE_NAME = 'chats' THEN cid := r->>'customer_id';
  ELSIF TG_TABLE_NAME = 'messages' THEN
    SELECT customer_id INTO cid FROM chats WHERE id = r->>'chat_id';
  END IF;
  PERFORM pg_notify('vedora_live_v1',json_build_object('scope',scope,'customer',cid)::text);
  IF TG_OP='DELETE' THEN RETURN OLD; ELSE RETURN NEW; END IF;
END
$$;
"""

def install(dsn):
    with psycopg.connect(dsn, connect_timeout=10) as c:
        c.execute('SELECT pg_advisory_xact_lock(%s)', (1717058107,))
        c.execute(SQL)
        for table in TABLES:
            c.execute(f'DROP TRIGGER IF EXISTS vedora_signal_v1 ON {table}')
            c.execute(f'CREATE TRIGGER vedora_signal_v1 AFTER INSERT OR UPDATE OR DELETE ON {table} FOR EACH ROW EXECUTE FUNCTION vedora_signal_v1()')

def permitted(event, uid, role):
    return event.get('scope') == 'public' or role == 'admin' or (role in ('customer','pandit') and bool(uid) and event.get('customer') == uid)

class Broker:
    def __init__(self):
        self.lock=threading.Lock()
        self.clients={}
        self.stop=threading.Event()
        self.connected=False
        self.thread=None

    def start(self,dsn):
        self.stop.clear()
        self.thread=threading.Thread(target=self.listen,args=(dsn,),daemon=True)
        self.thread.start()

    def close(self):
        self.stop.set()
        if self.thread:self.thread.join(timeout=5)

    def register(self,uid,role):
        with self.lock:
            if len(self.clients)>=100:return None
            q=asyncio.Queue(maxsize=1)
            self.clients[q]=(asyncio.get_running_loop(),uid,role)
            return q

    def remove(self,q):
        with self.lock:self.clients.pop(q,None)

    @staticmethod
    def push(q):
        if not q.full():q.put_nowait(True)

    def broadcast(self,event=None):
        with self.lock:clients=list(self.clients.items())
        for q,(loop,uid,role) in clients:
            if event is None or permitted(event,uid,role):
                try:loop.call_soon_threadsafe(self.push,q)
                except RuntimeError:pass

    def listen(self,dsn):
        while not self.stop.is_set():
            try:
                with psycopg.connect(dsn,autocommit=True,connect_timeout=10) as c:
                    c.execute('LISTEN '+CHANNEL)
                    self.connected=True
                    self.broadcast()
                    while not self.stop.is_set():
                        for notice in c.notifies(timeout=3):
                            if self.stop.is_set():break
                            try:self.broadcast(json.loads(notice.payload))
                            except (ValueError,TypeError,AttributeError):pass
            except Exception:
                LOG.warning('Live listener disconnected; retrying')
            finally:self.connected=False
            self.stop.wait(2)

broker=Broker()
