# Recorre la página de reservas: servicios, adicionales, profesional, día y hora, datos, confirmado, cambiar y cancelar.
import asyncio, sys
from playwright.async_api import async_playwright
B = 'http://localhost:8790'; S = '/tmp/fidt/shots/'; errs = []
W = int(sys.argv[1]) if len(sys.argv) > 1 else 390

async def main():
  async with async_playwright() as p:
    br = await p.chromium.launch(executable_path='/usr/bin/google-chrome')
    ctx = await br.new_context(viewport={'width': W, 'height': 860}, device_scale_factor=1)
    a = await ctx.new_page(); a.on('pageerror', lambda e: errs.append(str(e))); a.on('console', lambda m: m.type == 'error' and errs.append(m.text))
    await a.goto(B + '/turnos/estetica-muestra'); await a.wait_for_timeout(800)
    await a.screenshot(path=S + f'r1-servicios-{W}.png', full_page=True)
    await a.click('[data-cat="Uñas"]'); await a.wait_for_timeout(200)
    await a.click('[data-srv]'); await a.wait_for_timeout(200)
    await a.click('[data-cat=""]'); await a.wait_for_timeout(200)
    await a.screenshot(path=S + f'r2-elegido-{W}.png')
    await a.locator('[data-seguir]').last.click() if W < 900 else await a.locator('.side [data-seguir]').click()
    await a.wait_for_timeout(500); await a.screenshot(path=S + f'r3-extras-{W}.png')
    await a.click('[data-ext]'); await a.wait_for_timeout(200)
    await a.locator('[data-seguir]:visible').first.click(); await a.wait_for_timeout(500)
    await a.screenshot(path=S + f'r4-prof-{W}.png')
    await a.click('[data-prof]:nth-of-type(2)'); await a.wait_for_timeout(200)
    await a.locator('[data-seguir]:visible').first.click(); await a.wait_for_timeout(1200)
    await a.screenshot(path=S + f'r5-cuando-{W}.png', full_page=True)
    await a.locator('[data-hora]').nth(2).click(); await a.wait_for_timeout(300)
    await a.locator('[data-seguir]:visible').first.click(); await a.wait_for_timeout(500)
    await a.fill('input[name=n]', 'Lucía Pérez'); await a.fill('input[name=t]', '351 555 1234'); await a.check('input[name=ok]')
    await a.screenshot(path=S + f'r6-datos-{W}.png', full_page=True)
    await a.click('#b-ok'); await a.wait_for_timeout(1200)
    await a.screenshot(path=S + f'r7-ok-{W}.png', full_page=True)
    # volver a entrar: ve su turno guardado
    await a.goto(B + '/turnos/estetica-muestra'); await a.wait_for_timeout(800)
    await a.screenshot(path=S + f'r8-vuelve-{W}.png')
    await a.click('[data-ver]'); await a.wait_for_timeout(800)
    await a.click('#b-cancelar'); await a.click('#b-cancelar'); await a.wait_for_timeout(800)
    await a.screenshot(path=S + f'r9-cancelado-{W}.png', full_page=True)
    await br.close()
  print('ERRORES', errs)
asyncio.run(main())
