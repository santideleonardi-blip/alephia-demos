import asyncio
from playwright.async_api import async_playwright
B='http://localhost:8790';S='/tmp/fidt/shots/';errs=[]
async def main():
  async with async_playwright() as p:
    br=await p.chromium.launch();d=await (await br.new_context(viewport={'width':1100,'height':900})).new_page();d.on('pageerror',lambda e:errs.append(str(e)))
    await d.goto(B+'/fid/panel.html');await d.wait_for_timeout(400);await d.fill('#lg-mail','duena@barberia.com');await d.fill('#lg-pw','Prueba1234');await d.click('#lg-go');await d.wait_for_timeout(1200)
    print('lista:',await d.locator('#cl-res .cl').count())
    await d.fill('#cl-q','luc');await d.wait_for_timeout(700);print('busca luc:',await d.locator('#cl-res .cl').count(),(await d.locator('#cl-res .who').first.inner_text()).replace('\n',' | '))
    await d.fill('#cl-q','2222');await d.wait_for_timeout(700);print('busca 2222:',(await d.locator('#cl-res .who').first.inner_text()).replace('\n',' | '))
    await d.click('[data-editar]');await d.wait_for_timeout(300);await d.locator('#cl-res').screenshot(path=S+'duena-editar.png')
    await d.fill('form.cl-ed [name=t]','351 400-1111');await d.click('form.cl-ed button.dk');await d.wait_for_timeout(600);print('tel repetido:',await d.locator('#toast').inner_text())
    await d.fill('form.cl-ed [name=n]','Martín Ríos Vega');await d.fill('form.cl-ed [name=t]','351 400 3333');await d.click('form.cl-ed button.dk');await d.wait_for_timeout(700);print('guardar:',await d.locator('#toast').inner_text())
    await d.fill('#cl-q','');await d.wait_for_timeout(700);print('tras editar:',[x.replace('\n',' | ') for x in await d.locator('#cl-res .who').all_inner_texts()])
    await d.locator('#cl-res .cl:has-text("Lucía") [data-editar]').click();await d.wait_for_timeout(300)
    await d.click('[data-borrar]');await d.click('[data-borrar]');await d.wait_for_timeout(1200);print('tras borrar:',[x.replace('\n',' | ') for x in await d.locator('#cl-res .who').all_inner_texts()])
    await br.close()
  print('ERRORES',errs)
asyncio.run(main())
