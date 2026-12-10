# Servidor de prueba: sirve las páginas y simula Supabase (rpc + auth) contra el Postgres local.
import json, base64, time, os, re, datetime, decimal
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
import psycopg2

ROOT = '/home/claude/alephia-demos'
DSN = 'host=/tmp/pgf port=5433 user=postgres dbname=fidui'
PORT = 8790

def b64(d): return base64.urlsafe_b64encode(json.dumps(d).encode()).decode().rstrip('=')
def jwt(uid, email): return b64({'alg':'HS256','typ':'JWT'}) + '.' + b64({'sub':uid,'email':email,'role':'authenticated','aud':'authenticated','exp':int(time.time())+3600,'iat':int(time.time())}) + '.c2ln'
def sub_of(tok):
    try:
        p = tok.split('.')[1]; p += '=' * (-len(p) % 4); return json.loads(base64.urlsafe_b64decode(p))['sub']
    except Exception: return None

def dflt(o):
    if isinstance(o, (datetime.date, datetime.datetime)): return o.isoformat()
    if isinstance(o, decimal.Decimal): return float(o)
    return str(o)

def conn(): return psycopg2.connect(DSN)

def user_json(uid, email):
    return {'id':uid,'aud':'authenticated','role':'authenticated','email':email,'email_confirmed_at':'2026-01-01T00:00:00Z','app_metadata':{},'user_metadata':{},'created_at':'2026-01-01T00:00:00Z','updated_at':'2026-01-01T00:00:00Z','identities':[]}

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, code, body=b'', ctype='application/json', extra=None):
        if not isinstance(body, bytes): body = json.dumps(body, default=dflt).encode()
        self.send_response(code); self.send_header('Content-Type', ctype); self.send_header('Content-Length', str(len(body)))
        self.send_header('Access-Control-Allow-Origin', '*'); self.send_header('Access-Control-Allow-Headers', '*'); self.send_header('Access-Control-Allow-Methods', '*')
        for k, v in (extra or {}).items(): self.send_header(k, v)
        self.end_headers(); self.wfile.write(body)
    def do_OPTIONS(self): self.send(204)
    def body(self):
        n = int(self.headers.get('Content-Length') or 0); return json.loads(self.rfile.read(n) or b'{}') if n else {}
    def uid(self):
        a = self.headers.get('Authorization', '')
        return sub_of(a[7:]) if a.startswith('Bearer ') else None

    def do_GET(self):
        p = self.path.split('?')[0]
        if p == '/auth/v1/user':
            u = self.uid()
            if not u: return self.send(401, {'message':'no'})
            with conn() as c, c.cursor() as k:
                k.execute('select email from auth.users where id=%s', (u,)); r = k.fetchone()
            return self.send(200, user_json(u, r[0]))
        if p == '/fid/config.js':
            return self.send(200, f"window.FID_CFG={{url:'http://localhost:{PORT}',key:'sb_publishable_test',sitio:'http://localhost:{PORT}'}};".encode(), 'application/javascript')
        if re.match(r'^/r/[a-z0-9-]+/?$', p): p = '/fid/cartel.html'
        elif re.match(r'^/caja/[a-z0-9-]+/?$', p): p = '/fid/caja.html'
        f = os.path.normpath(ROOT + p)
        if not f.startswith(ROOT) or not os.path.isfile(f): return self.send(404, b'no', 'text/plain')
        ct = {'.html':'text/html; charset=utf-8','.js':'application/javascript','.css':'text/css','.woff2':'font/woff2','.svg':'image/svg+xml'}.get(os.path.splitext(f)[1], 'application/octet-stream')
        self.send(200, open(f, 'rb').read(), ct)

    def do_PUT(self):
        if self.path.startswith('/auth/v1/user'):
            u = self.uid()
            with conn() as c, c.cursor() as k:
                k.execute('select email from auth.users where id=%s', (u,)); r = k.fetchone()
            return self.send(200, user_json(u, r[0]))
        self.send(404)

    def do_POST(self):
        p = self.path.split('?')[0]; b = self.body()
        if p == '/auth/v1/token':
            with conn() as c, c.cursor() as k:
                k.execute('select id, email_confirmed_at from auth.users where lower(email)=lower(%s)', (b.get('email',''),)); r = k.fetchone()
            if not r or b.get('password') != 'Prueba1234': return self.send(400, {'error':'invalid_grant','error_description':'Invalid login credentials','msg':'Invalid login credentials'})
            uid = str(r[0])
            return self.send(200, {'access_token':jwt(uid, b['email']),'token_type':'bearer','expires_in':3600,'expires_at':int(time.time())+3600,'refresh_token':'r-'+uid,'user':user_json(uid, b['email'])})
        if p == '/auth/v1/logout': return self.send(204)
        if p == '/auth/v1/signup':
            return self.send(200, user_json('00000000-0000-0000-0000-0000000000ff', b.get('email')))
        if p == '/auth/v1/recover': return self.send(200, {})
        m = re.match(r'^/rest/v1/rpc/(fid_[a-z_]+)$', p)
        if not m: return self.send(404, {'message':'no'})
        fn = m.group(1); uid = self.uid()
        try:
            with conn() as c, c.cursor() as k:
                k.execute("select p.proargnames, p.proargtypes::regtype[]::text[], p.prorettype::regtype::text from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname=%s", (fn,))
                r = k.fetchone()
                if not r: return self.send(404, {'message':'Could not find the function'})
                names, types, ret = r[0] or [], r[1] or [], r[2]
                parts, vals = [], []
                for nme, t in zip(names, types):
                    if nme in b:
                        v = b[nme]
                        parts.append(f'{nme} => %s::{t}'); vals.append(json.dumps(v) if t in ('jsonb','json') else v)
                if uid:
                    k.execute('set local role authenticated'); k.execute("select set_config('t.uid', %s, true)", (uid,))
                else:
                    k.execute('set local role anon')
                k.execute(f"select public.{fn}({', '.join(parts)})" + ('' if ret == 'void' else ''), vals)
                out = k.fetchone()[0] if ret != 'void' else None
            return self.send(200, out)
        except psycopg2.Error as e:
            msg = (e.diag.message_primary if e.diag else str(e)) or str(e)
            return self.send(400, {'message': msg, 'code': e.pgcode})

ThreadingHTTPServer(('127.0.0.1', PORT), H).serve_forever()
