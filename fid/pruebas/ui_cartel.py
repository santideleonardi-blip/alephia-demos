import asyncio
from playwright.async_api import async_playwright
B='http://localhost:8790';S='/tmp/fidt/shots/';errs=[]
async def main():
  async with async_playwright() as p:
    br=await p.chromium.launch();a=await (await br.new_context(viewport={'width':1200,'height':1000})).new_page();a.on('pageerror',lambda e:errs.append(str(e)))
    await a.goto(B+'/fid/alephia.html');await a.wait_for_timeout(400);await a.fill('#lg-mail','santi@alephia.dev');await a.fill('#lg-pw','Prueba1234');await a.click('#lg-go');await a.wait_for_timeout(1000)
    # darle un color dorado y rubro a la barbería
    await a.locator('.arow:has-text("Barbería Navaja") [data-ed]').click();await a.wait_for_timeout(300)
    await a.evaluate("document.querySelector('[data-c=\"#E2671E\"]').click()");await a.click('#b-ok');await a.wait_for_timeout(800)
    for nombre,f in [('Barbería Navaja','negro'),('Barbería Navaja','blanco'),('Café Molienda','negro'),('Café Molienda','blanco')]:
      await a.locator(f'.arow:has-text("{nombre}") [data-cart]').click();await a.wait_for_timeout(500)
      await a.click(f'.k-op [data-f={f}]');await a.wait_for_timeout(600)
      await a.locator('#k-prev').screenshot(path=S+f'cartel-{nombre.split()[0].lower()}-{f}.png')
      if nombre=='Barbería Navaja' and f=='negro':
        # imprimir: armar #imp y exportar con medios de impresión
        await a.evaluate("window.print=()=>{}");await a.click('#b-imp');await a.wait_for_timeout(500)
        await a.emulate_media(media='print');await a.pdf(path=S+'cartel-impreso.pdf',width='100mm',height='150mm',print_background=True);await a.emulate_media(media='screen')
      await a.click('#b-cn');await a.wait_for_timeout(200)
    await br.close()
  print('ERRORES',errs)
asyncio.run(main())
