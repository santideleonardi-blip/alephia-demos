import asyncio
from playwright.async_api import async_playwright
B='http://localhost:8790';S='/tmp/fidt/shots/';errs=[]
async def main():
  async with async_playwright() as p:
    br=await p.chromium.launch();a=await br.new_page(viewport={'width':390,'height':844});a.on('pageerror',lambda e:errs.append(str(e)))
    await a.goto(B+'/fid/alephia.html');await a.wait_for_timeout(400);await a.evaluate("localStorage.removeItem('adm-tab')")
    await a.fill('#lg-mail','santi@alephia.dev');await a.fill('#lg-pw','Prueba1234');await a.click('#lg-go');await a.wait_for_timeout(1300)
    await a.screenshot(path=S+'hub-resumen-cel.png')
    await a.click('#b-menu');await a.wait_for_timeout(300);await a.screenshot(path=S+'hub-menu-cel.png')
    await a.locator('#drawer [data-tab=padelcheck]').click();await a.wait_for_timeout(300)
    print('cel tab:',await a.locator('.mcur').inner_text(),'| drawer oculto:',await a.locator('#drawer').is_hidden())
    await a.screenshot(path=S+'hub-padel-cel.png')
    await br.close()
  print('ERR',errs)
asyncio.run(main())
