import asyncio
from playwright.async_api import async_playwright
B='http://localhost:8790';S='/tmp/fidt/shots/';errs=[]
async def main():
  async with async_playwright() as p:
    br=await p.chromium.launch();a=await br.new_page(viewport={'width':1200,'height':900})
    a.on('pageerror',lambda e:errs.append(str(e)));a.on('console',lambda m:errs.append(m.text) if m.type=='error' else None)
    await a.goto(B+'/fid/alephia.html');await a.wait_for_timeout(500)
    await a.fill('#lg-mail','santi@alephia.dev');await a.fill('#lg-pw','Prueba1234');await a.click('#lg-go');await a.wait_for_timeout(900)
    # nuevo Base
    await a.click('#b-new');f=a.locator('#f-ed')
    await f.locator('[name=nombre]').fill('Kiosco Sol')
    await a.click('label:has(input[name=plan][value=base])')
    await f.locator('[name=review]').fill('https://g.page/r/kioscosol/review')
    print('base -> destino',await f.locator('[name=destino]').input_value(),'precio',repr(await f.locator('[name=precio]').input_value()),'modo',await f.locator('input[name=modo]:checked').get_attribute('value'))
    await a.screenshot(path=S+'plan-nuevo-base.png',full_page=True)
    await a.click('#b-ok');await a.wait_for_timeout(900);print('toast',await a.locator('#toast').inner_text())
    if await a.locator('#b-cn').count(): await a.click('#b-cn')
    await a.wait_for_timeout(300)
    # editar a Pro
    row=a.locator('.arow:has-text("Kiosco Sol")');print('chip:',await row.locator('.chip').first.inner_text())
    await row.locator('button:has-text("Editar")').click();f=a.locator('#f-ed')
    await a.click('label:has(input[name=plan][value=pro])')
    await f.locator('[name=b_ig]').check();await f.locator('[name=ig_user]').fill('https://www.instagram.com/kiosco.sol/?hl=es')
    print('pro -> destino',await f.locator('[name=destino]').input_value(),'precio',await f.locator('[name=precio]').input_value(),'modo',await f.locator('input[name=modo]:checked').get_attribute('value'))
    await f.locator('[name=premio]').fill('Un alfajor')
    await a.click('#b-ok');await a.wait_for_timeout(900);print('toast',await a.locator('#toast').inner_text())
    await a.click('.filt button[data-f=pro]');await a.wait_for_timeout(200)
    print('filtro pro:',[x.split('\n')[0] for x in await a.locator('.arow .nm b').all_inner_texts()])
    await a.click('.filt button[data-f=base]');await a.wait_for_timeout(200);print('filtro base:',await a.locator('.arow').count())
    await a.click('.filt button[data-f=todos]');await a.screenshot(path=S+'plan-lista.png',full_page=True)
    await br.close()
  print('ERR',errs)
asyncio.run(main())
