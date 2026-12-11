import asyncio
from playwright.async_api import async_playwright
B='http://localhost:8790';S='/tmp/fidt/shots/';errs=[]
async def main():
  async with async_playwright() as p:
    br=await p.chromium.launch()
    for vp,tag in (({'width':1100,'height':900},'pc'),({'width':390,'height':800},'cel')):
      d=await (await br.new_context(viewport=vp,has_touch=(tag=='cel'))).new_page();d.on('pageerror',lambda e:errs.append(str(e)))
      await d.goto(B+'/fid/panel.html');await d.wait_for_timeout(400);await d.fill('#lg-mail','duena@barberia.com');await d.fill('#lg-pw','Prueba1234');await d.click('#lg-go');await d.wait_for_timeout(1500)
      await d.locator('input[data-up=portada]').set_input_files('/tmp/fidt/portada.jpg');await d.wait_for_timeout(600)
      fr=d.locator('.aj-fr');print(tag,'modal:',await fr.count())
      await d.screenshot(path=S+f'aj-{tag}-1.png')
      b=await fr.bounding_box()
      await d.locator('.aj-zm input').fill('1.8');await d.wait_for_timeout(200)
      await d.mouse.move(b['x']+b['width']/2,b['y']+b['height']/2);await d.mouse.down();await d.mouse.move(b['x']+b['width']/2+60,b['y']+b['height']/2+40,steps=8);await d.mouse.up()
      await d.wait_for_timeout(200);await d.screenshot(path=S+f'aj-{tag}-2.png')
      await d.click('.aj [data-ok]');await d.wait_for_timeout(1500);print(tag,'toast:',await d.locator('#toast').inner_text())
      # cancelar logo
      await d.locator('input[data-up=logo]').set_input_files('/tmp/fidt/logo.png');await d.wait_for_timeout(500)
      await d.screenshot(path=S+f'aj-{tag}-logo.png');await d.click('.aj [data-x]');await d.wait_for_timeout(300);print(tag,'cancel modal left:',await d.locator('.aj').count())
    await br.close()
  print('ERRORES',errs)
asyncio.run(main())
