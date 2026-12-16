# Panel de Alephia: pestaña Turnos (crear turnero unido a un cartel) y botón en el cartel
import asyncio
from playwright.async_api import async_playwright
B = 'http://localhost:8790'; S = '/tmp/fidt/shots/'; errs = []
async def main():
  async with async_playwright() as p:
    br = await p.chromium.launch(executable_path='/usr/bin/google-chrome')
    a = await (await br.new_context(viewport={'width': 1200, 'height': 900})).new_page()
    a.on('pageerror', lambda e: errs.append(str(e))); a.on('console', lambda m: m.type == 'error' and errs.append(m.text))
    await a.goto(B + '/fid/alephia.html'); await a.wait_for_timeout(500)
    await a.fill('#lg-mail', 'santi@alephia.dev'); await a.fill('#lg-pw', 'Prueba1234'); await a.click('#lg-go'); await a.wait_for_timeout(1200)
    await a.click('.side [data-tab=turnos]'); await a.wait_for_timeout(500)
    await a.screenshot(path=S + 'a1-turnos.png', full_page=True)
    await a.click('#t-new'); await a.wait_for_timeout(300)
    await a.fill('#f-t input[name=nombre]', 'Barbería Filo'); await a.check('#f-t input[name=ej]')
    await a.screenshot(path=S + 'a2-nuevo.png')
    await a.click('#f-t button.dk'); await a.wait_for_timeout(1000)
    await a.screenshot(path=S + 'a3-lista.png', full_page=True)
    # cartel de Nails Lu (unido): botón Sacá tu turno
    await a.goto(B + '/r/nails-lu'); await a.wait_for_timeout(900)
    await a.screenshot(path=S + 'a4-cartel.png')
    await a.click('[data-go=turnos]'); await a.wait_for_timeout(900)
    print('URL', a.url)
    await br.close()
  print('ERRORES', errs)
asyncio.run(main())
