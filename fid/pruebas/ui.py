import asyncio
from playwright.async_api import async_playwright
B='http://localhost:8790';S='/tmp/fidt/shots/'
errs=[]
def watch(pg,name):
  pg.on('pageerror',lambda e:errs.append(name+': '+str(e)))
  pg.on('console',lambda m:errs.append(name+' console: '+m.text) if m.type=='error' else None)
async def login(pg,mail):
  await pg.fill('#lg-mail',mail);await pg.fill('#lg-pw','Prueba1234');await pg.click('#lg-go');await pg.wait_for_timeout(700)
async def main():
  async with async_playwright() as p:
    br=await p.chromium.launch()
    async def ctx(w=1200,h=900,mob=False):
      c=await br.new_context(viewport={'width':w,'height':h},timezone_id='America/Argentina/Cordoba',is_mobile=mob,has_touch=mob);return c
    # 1 admin
    ca=await ctx();a=await ca.new_page();watch(a,'admin');await a.goto(B+'/fid/alephia.html');await a.wait_for_timeout(500)
    await login(a,'santi@alephia.dev');await a.screenshot(path=S+'adm-vacio.png')
    print('admin vacío:',await a.locator('.empty').inner_text())
    await a.click('#b-new');f=a.locator('#f-ed')
    await f.locator('[name=nombre]').fill('Barbería Navaja');await f.locator('[name=rubro]').fill('Barbería')
    print('slug auto:',await f.locator('[name=slug]').input_value())
    await f.locator('[name=review]').fill('https://g.page/r/navaja/review')
    await f.locator('[name=b_ig]').check();await f.locator('[name=ig_user]').fill('barberia.navaja')
    await f.locator('[name=b_wa]').check();await f.locator('[name=wa_num]').fill('351 555-0101')
    await a.click('label:has(input[value=puntos])');await f.locator('[name=precio]').fill('25000');await f.locator('[name=email]').fill('duena@barberia.com');await f.locator('[name=emoji]').fill('✂️')
    await a.screenshot(path=S+'adm-nuevo.png',full_page=True)
    await a.click('#b-ok');await a.wait_for_timeout(800);print('qr:',await a.locator('.q svg').count(),await a.locator('.lnk').inner_text());await a.screenshot(path=S+'adm-qr.png');await a.click('#b-cn')
    await a.click('#b-new');f=a.locator('#f-ed')
    await f.locator('[name=nombre]').fill('Café Molienda');await f.locator('[name=review]').fill('https://g.page/r/molienda/review')
    await f.locator('[name=b_wifi]').check();await f.locator('[name=wf_red]').fill('Molienda-Clientes');await f.locator('[name=wf_clave]').fill('cafecito2026')
    await a.click('label:has(input[value=sellos])');await f.locator('[name=premio]').fill('Un café con medialuna');await f.locator('[name=email]').fill('nuevo@cafe.com')
    await a.click('#b-ok');await a.wait_for_timeout(800);await a.click('#b-cn');await a.wait_for_timeout(300)
    await a.screenshot(path=S+'adm-lista.png',full_page=True)
    print('filas:',await a.locator('.arow').count())
    # 2 dueña
    cd=await ctx();d=await cd.new_page();watch(d,'dueña');await d.goto(B+'/fid/panel.html');await d.wait_for_timeout(400);await login(d,'duena@barberia.com');await d.wait_for_timeout(400)
    print('dueña ve:',await d.locator('.pnl-hd h1').inner_text())
    for i in range(3): await d.click('#b-adds')
    rows=d.locator('#srvs .prow')
    for i,(n,pt) in enumerate([('Corte','15'),('Barba','8'),('Corte + barba','20')]):
      await rows.nth(i).locator('input').nth(0).fill(n);await rows.nth(i).locator('input').nth(1).fill(pt)
    await d.click('#b-addp');r=d.locator('#prems .prow').last;await r.locator('input').nth(0).fill('30');await r.locator('input').nth(1).fill('Lavado de regalo')
    await d.fill('[name=maxPts]','60');await d.click('#f-cfg button.dk');await d.wait_for_timeout(700)
    print('servicios guardados:',await d.locator('#srvs .prow').count())
    for n,pn in [('Fede','1111'),('Leo','1112')]:
      await d.fill('#f-emp [name=n]',n);await d.fill('#f-emp [name=p]',pn);await d.click('#f-emp button');await d.wait_for_timeout(600)
    print('empleados:',await d.locator('.emp').count())
    await d.fill('#f-emp [name=n]','Otro');await d.fill('#f-emp [name=p]','1111');await d.click('#f-emp button');await d.wait_for_timeout(500);print('pin repetido:',await d.locator('#toast').inner_text())
    # 3 cliente
    cc=await ctx(390,844,True);c=await cc.new_page();watch(c,'cliente');await c.goto(B+'/r/barberia-navaja');await c.wait_for_timeout(700)
    await c.screenshot(path=S+'cli-alta.png',full_page=True)
    await c.fill('[name=n]','Santi Leo');await c.fill('[name=t]','351 555 1234');await c.check('[name=ok]');await c.click('#f-alta button');await c.wait_for_timeout(700)
    print('cliente:',(await c.locator('.hi h2').inner_text()),'|',await c.locator('.here').inner_text())
    # 4 caja
    ck=await ctx(1000,800);k=await ck.new_page();watch(k,'caja');await k.goto(B+'/caja/barberia-navaja');await k.wait_for_timeout(500)
    for x in '1111': await k.click(f'.pad button[data-k="{x}"]')
    await k.wait_for_timeout(800);print('caja:',(await k.locator('.cl').first.inner_text()).replace('\n',' | '))
    await k.click('[data-srv][data-i="2"]');await k.screenshot(path=S+'caja.png',full_page=True);await k.click('[data-pts]');await k.wait_for_timeout(500)
    print('caja estado:',await k.locator('.stt').first.inner_text())
    await c.wait_for_timeout(3500);await c.screenshot(path=S+'cli-confirmar.png',full_page=True)
    print('conf:',(await c.locator('.conf b').inner_text()))
    await c.click('#b-psi');await c.wait_for_timeout(800);print('puntos:',await c.locator('.pts b').inner_text())
    await k.wait_for_timeout(3500);print('caja tras confirmar:',await k.locator('.stt').first.inner_text())
    # segunda carga y canje
    await k.wait_for_timeout(15500)
    await k.click('[data-srv][data-i="0"]');await k.click('[data-pts]');await c.wait_for_timeout(3500);await c.click('#b-psi');await c.wait_for_timeout(800)
    print('puntos 2:',await c.locator('.pts b').inner_text())
    await k.wait_for_timeout(15500);await k.click('[data-srv][data-i="1"]');await k.click('[data-pts]');await k.wait_for_timeout(500);print('tope:',await k.locator('#toast').inner_text())
    await c.click('[data-canje]');await c.wait_for_timeout(600);print('espera:',await c.locator('.wait').inner_text())
    await k.wait_for_timeout(3500);await k.click('[data-ksi]');await c.wait_for_timeout(3800)
    print('premio modal:',await c.locator('.won').count(),'puntos:',await c.locator('.pts b').inner_text());await c.screenshot(path=S+'cli-premio.png')
    # 5 dueña ve historial
    await d.reload();await d.wait_for_timeout(1200);await d.screenshot(path=S+'duena.png',full_page=True)
    print('historial filas:',await d.locator('.tbl').first.locator('tr').count()-1,'| kpis:',[x.replace('\n',' ') for x in await d.locator('.kpi').all_inner_texts()])
    # 6 quitar empleado Fede → caja se cierra
    await d.locator('.emp:has-text("Fede") button').click();await d.locator('.emp:has-text("Fede") button').click();await d.wait_for_timeout(800)
    await k.wait_for_timeout(3500);print('caja de Fede tras quitarlo, pin pad:',await k.locator('.pad').count())
    # 7 molienda (sellos + wifi) y pausa
    await c.goto(B+'/r/cafe-molienda');await c.wait_for_timeout(600);await c.click('[data-go=wifi]');print('wifi:',await c.locator('#wifi').inner_text());await c.screenshot(path=S+'cli-molienda.png',full_page=True)
    await a.locator('.arow:has-text("Café Molienda") [data-sw]').click();await a.wait_for_timeout(600)
    await c.reload();await c.wait_for_timeout(600);print('pausado:',await c.locator('.closed b').inner_text())
    await a.locator('.arow:has-text("Café Molienda") [data-pay]').click();await a.wait_for_timeout(600);print('pago:',await a.locator('#toast').inner_text())
    await a.screenshot(path=S+'adm-final.png',full_page=True)
    # 8 cliente borra sus datos
    await c.goto(B+'/r/barberia-navaja');await c.wait_for_timeout(600);await c.click('#b-borrar');await c.click('#b-borrar');await c.wait_for_timeout(600);print('tras borrar, form alta:',await c.locator('#f-alta').count())
    # 9 slug inexistente
    await c.goto(B+'/r/no-existe');await c.wait_for_timeout(500);print('no existe:',await c.locator('.closed b').inner_text())
    await br.close()
  print('ERRORES:',errs)
asyncio.run(main())
