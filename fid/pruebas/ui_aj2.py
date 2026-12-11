import asyncio
from playwright.async_api import async_playwright
async def main():
  async with async_playwright() as p:
    br=await p.chromium.launch();d=await br.new_page(viewport={'width':1100,'height':900});errs=[];d.on('pageerror',lambda e:errs.append(str(e)))
    await d.goto('http://localhost:8790/fid/panel.html');await d.wait_for_timeout(400);await d.fill('#lg-mail','duena@barberia.com');await d.fill('#lg-pw','Prueba1234');await d.click('#lg-go');await d.wait_for_timeout(1500)
    await d.locator('input[data-up=logo]').set_input_files('/tmp/fidt/logoancho.png');await d.wait_for_timeout(500)
    await d.locator('.aj-zm input').fill(await d.locator('.aj-zm input').get_attribute('min'));await d.wait_for_timeout(200)
    await d.locator('.aj .in').screenshot(path='/tmp/fidt/shots/aj-ancho.png');await d.click('.aj [data-ok]');await d.wait_for_timeout(1500)
    print(await d.locator('#toast').inner_text(),errs)
    await br.close()
asyncio.run(main())
