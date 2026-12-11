import asyncio
from playwright.async_api import async_playwright
B='http://localhost:8790';S='/tmp/fidt/shots/';errs=[]
import subprocess
async def login(pg,url,mail):
  await pg.goto(B+url);await pg.wait_for_timeout(500);await pg.fill('#lg-mail',mail);await pg.fill('#lg-pw','Prueba1234');await pg.click('#lg-go');await pg.wait_for_timeout(1200)
async def main():
  async with async_playwright() as p:
    br=await p.chromium.launch()
    a=await br.new_page(viewport={'width':1200,'height':900});a.on('pageerror',lambda e:errs.append(str(e)))
    await login(a,'/fid/alephia.html','santi@alephia.dev')
    print('cobrar:',(await a.locator('.cobrar').inner_text()).replace('\n',' | '))
    print('wa link:',await a.locator('.cobrar a.wa').get_attribute('href') if await a.locator('.cobrar a.wa').count() else None)
    await a.screenshot(path=S+'pago-admin.png')
    d=await br.new_page(viewport={'width':390,'height':844});d.on('pageerror',lambda e:errs.append(str(e)))
    await login(d,'/fid/panel.html','duena@barberia.com')
    print('dueña:',await d.locator('.pago').inner_text());await d.screenshot(path=S+'pago-duena-antes.png')
    subprocess.run(['psql','-h','/tmp/pgf','-p','5433','-U','postgres','-d','fidui','-qc',"update fid.locales set vence=current_date-1 where slug='barberia-navaja'"])
    await d.reload();await d.wait_for_timeout(1500);print('dueña vencido:',await d.locator('.pago').inner_text());print('pausado?',await d.locator('.paused').count())
    await d.screenshot(path=S+'pago-duena-vencido.png')
    # pagar desde la lista para cobrar
    await a.reload();await a.wait_for_timeout(1500)
    await a.locator('.cobrar .cb:has-text("Barbería") .pg').click();await a.wait_for_timeout(900);print('toast:',await a.locator('#toast').inner_text())
    print('cobrar después:',(await a.locator('.cobrar').inner_text()).replace('\n',' | ') if await a.locator('.cobrar').count() else 'sin lista')
    await br.close()
  print('ERR',errs)
asyncio.run(main())
