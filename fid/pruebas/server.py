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
        m = re.match(r'^/storage/v1/object/public/((?:fid|tur)-imagenes)/(.+)$', p)
        if m:
            f = os.path.join('/tmp/fidt/storage', m.group(1), m.group(2))
            if not os.path.isfile(f): return self.send(404, b'no', 'text/plain')
            return self.send(200, open(f,'rb').read(), 'image/jpeg')
        if re.match(r'^/r/[a-z0-9-]+/?$', p): p = '/fid/cartel.html'
        elif re.match(r'^/caja(/[a-z0-9-]+)?/?$', p): p = '/fid/caja.html'
        elif re.match(r'^/turnos/[a-z0-9-]+/?$', p): p = '/tur/reservar.html'
        f = os.path.normpath(ROOT + p)
        if not f.startswith(ROOT) or not os.path.isfile(f): return self.send(404, b'no', 'text/plain')
        ct = {'.html':'text/html; charset=utf-8','.js':'application/javascript','.css':'text/css','.woff2':'font/woff2','.svg':'image/svg+xml','.png':'image/png','.webmanifest':'application/manifest+json'}.get(os.path.splitext(f)[1], 'application/octet-stream')
        self.send(200, open(f, 'rb').read(), ct)

    def do_DELETE(self):
        mb = re.match(r'^/storage/v1/object/((?:fid|tur)-imagenes)', self.path)
        if mb:
            bk = mb.group(1); fnp = 'fid_imagen_permitida' if bk == 'fid-imagenes' else 'tur_imagen_permitida'
            b = self.body(); uid = self.uid(); out = []
            for name in b.get('prefixes', []):
                with conn() as c, c.cursor() as k:
                    k.execute("select set_config('t.uid', %s, true)", (uid or '',)); k.execute('set local role authenticated')
                    k.execute(f"select public.{fnp}(%s)", (name,))
                    if k.fetchone()[0]:
                        k.execute('reset role'); k.execute("delete from storage.objects where bucket_id=%s and name=%s", (bk, name))
                        try: os.remove('/tmp/fidt/storage/' + bk + '/' + name)
                        except OSError: pass
                        out.append({'name': name})
            return self.send(200, out)
        self.send(404)

    def do_PUT(self):
        if self.path.startswith('/auth/v1/user'):
            u = self.uid()
            with conn() as c, c.cursor() as k:
                k.execute('select email from auth.users where id=%s', (u,)); r = k.fetchone()
            return self.send(200, user_json(u, r[0]))
        self.send(404)

    def do_POST(self):
        p = self.path.split('?')[0]
        b = {} if p.startswith('/storage/') else self.body()
        if p == '/auth/v1/token':
            with conn() as c, c.cursor() as k:
                k.execute('select id, email_confirmed_at from auth.users where lower(email)=lower(%s)', (b.get('email',''),)); r = k.fetchone()
            if not r or b.get('password') != 'Prueba1234': return self.send(400, {'error':'invalid_grant','error_description':'Invalid login credentials','msg':'Invalid login credentials'})
            uid = str(r[0])
            return self.send(200, {'access_token':jwt(uid, b['email']),'token_type':'bearer','expires_in':3600,'expires_at':int(time.time())+3600,'refresh_token':'r-'+uid,'user':user_json(uid, b['email'])})
        if p == '/auth/v1/logout': return self.send(204)
        m = re.match(r'^/storage/v1/object/((?:fid|tur)-imagenes)/(.+)$', p)
        if m:
            bk = m.group(1); name = m.group(2); uid = self.uid(); fnp = 'fid_imagen_permitida' if bk == 'fid-imagenes' else 'tur_imagen_permitida'
            n = int(self.headers.get('Content-Length') or 0); data = self.rfile.read(n)
            ct = self.headers.get('Content-Type','')
            if ct.startswith('multipart/form-data'):
                bnd = ct.split('boundary=')[1].encode()
                for part in data.split(b'--' + bnd):
                    if b'filename=' in part or b'Content-Type: image' in part:
                        data = part.split(b'\r\n\r\n',1)[1].rsplit(b'\r\n',1)[0]; break
            try:
                with conn() as c, c.cursor() as k:
                    k.execute('set local role authenticated'); k.execute("select set_config('t.uid', %s, true)", (uid or '',))
                    k.execute(f"select public.{fnp}(%s)", (name,))
                    if not k.fetchone()[0]: return self.send(403, {'message':'new row violates row-level security policy','statusCode':'403','error':'Unauthorized'})
                    k.execute("insert into storage.objects(bucket_id,name) values (%s,%s)", (bk, name))
            except psycopg2.Error as e:
                return self.send(400, {'message': str(e)})
            os.makedirs(os.path.dirname('/tmp/fidt/storage/' + bk + '/' + name), exist_ok=True); open('/tmp/fidt/storage/' + bk + '/' + name, 'wb').write(data)
            return self.send(200, {'Key': bk + '/' + name, 'Id': name})
        if p == '/auth/v1/signup':
            return self.send(200, user_json('00000000-0000-0000-0000-0000000000ff', b.get('email')))
        if p == '/auth/v1/recover': return self.send(200, {})
        m = re.match(r'^/rest/v1/rpc/((?:fid|adm|tur)_[a-z_]+)$', p)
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
