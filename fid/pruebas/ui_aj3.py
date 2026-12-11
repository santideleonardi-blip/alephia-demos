import asyncio
from playwright.async_api import async_playwright
B='http://localhost:8790';S='/tmp/fidt/shots/'
async def main():
  async with async_playwright() as p:
    br=await p.chromium.launch();errs=[]
    d=await br.new_page(viewport={'width':1100,'height':900});d.on('pageerror',lambda e:errs.append(str(e)))
    await d.goto(B+'/fid/panel.html');await d.wait_for_timeout(400);await d.fill('#lg-mail','duena@barberia.com');await d.fill('#lg-pw','Prueba1234');await d.click('#lg-go');await d.wait_for_timeout(1500)
    await d.locator('input[data-up=portada]').set_input_files('/tmp/fidt/portada.jpg');await d.wait_for_timeout(500)
    z=d.locator('.aj-zm input');await z.fill(await z.get_attribute('min'));await d.wait_for_timeout(200)
    await d.locator('.aj .in').screenshot(path=S+'aj3-editor.png')
    await d.click('.aj [data-ok]');await d.wait_for_timeout(1500);print(await d.locator('#toast').inner_text())
    for vp,t in (({'width':390,'height':844},'cel'),({'width':1100,'height':800},'pc')):
      c=await br.new_page(viewport=vp);c.on('pageerror',lambda e:errs.append(str(e)))
      await c.goto(B+'/r/barberia-navaja');await c.wait_for_timeout(1500);await c.screenshot(path=S+f'aj3-cliente-{t}.png')
    await br.close();print('ERR',errs)
asyncio.run(main())
