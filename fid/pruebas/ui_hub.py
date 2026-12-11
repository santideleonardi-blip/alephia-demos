import asyncio
from playwright.async_api import async_playwright
B='http://localhost:8790';S='/tmp/fidt/shots/';errs=[]
async def main():
  async with async_playwright() as p:
    br=await p.chromium.launch()
    for vp,t in (({'width':1200,'height':900},'pc'),({'width':390,'height':844},'cel')):
      a=await br.new_page(viewport=vp);a.on('pageerror',lambda e:errs.append(str(e)));a.on('console',lambda m:errs.append(m.text) if m.type=='error' else None)
      await a.goto(B+'/fid/alephia.html');await a.wait_for_timeout(400)
      await a.evaluate("localStorage.removeItem('adm-tab')")
      if await a.locator('#lg-mail').is_visible():
        await a.fill('#lg-mail','santi@alephia.dev');await a.fill('#lg-pw','Prueba1234');await a.click('#lg-go')
      else: await a.reload()
      await a.wait_for_timeout(1300)
      await a.screenshot(path=S+f'hub-resumen-{t}.png',full_page=True)
      if t=='cel': continue
      print('cobrar:',(await a.locator('.cobrar').inner_text()).replace('\n',' | '))
      await a.click('.scard[data-ir=padelcheck]');await a.wait_for_timeout(300)
      await a.click('#b-cnew');f=a.locator('#f-cl')
      await f.locator('[name=nombre]').fill('Chateau Padel');await f.locator('[name=precio]').fill('35000');await f.locator('[name=wa]').fill('351 444 5566');await f.locator('[name=notas]').fill('Le mostré la demo el 9/12. Quiere 3 canchas.')
      await a.click('#f-cl button.dk');await a.wait_for_timeout(800);print('toast',await a.locator('#toast').inner_text())
      await a.screenshot(path=S+'hub-padel.png',full_page=True)
      await a.click(".side [data-sis]");f=a.locator('#f-sis');await f.locator('[name=nombre]').fill('Diseño gráfico');await f.locator('[name=emoji]').fill('🎨');await f.locator('[name=planes]').fill('Básica, Completa')
      await a.click('#f-sis button.dk');await a.wait_for_timeout(800);print('tab activo:',await a.locator(".side .snav button.on").inner_text())
      await a.click('#b-cnew');print('opciones plan:',await a.locator('#f-cl [name=plan] option').all_inner_texts());await a.click('#b-ccn')
      await a.click('.side [data-tab=fidelizacion]');await a.wait_for_timeout(300)
      await a.locator('.arow:has-text("Barbería") [data-ed]').click();await a.locator('#f-ed [name=notas]').fill('Paga siempre a fin de mes');await a.click('#b-ok');await a.wait_for_timeout(800)
      print('nota fid:',await a.locator('.arow:has-text("Barbería") .nota').inner_text())
      await a.screenshot(path=S+'hub-fid.png',full_page=True)
      await a.click('.side [data-tab=resumen]');await a.wait_for_timeout(300)
      await a.locator('.cobrar .cb:has-text("Barbería") [data-cpay]').click();await a.wait_for_timeout(900);print('pago toast',await a.locator('#toast').inner_text())
      print('cobrar después:',(await a.locator('.cobrar').inner_text()).replace('\n',' | '))
    await br.close()
  print('ERR',errs)
asyncio.run(main())
