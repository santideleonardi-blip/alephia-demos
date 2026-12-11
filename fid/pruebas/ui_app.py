import asyncio
from playwright.async_api import async_playwright
B='http://localhost:8790'
async def main():
  async with async_playwright() as p:
    br=await p.chromium.launch()
    ctx=await br.new_context(viewport={'width':1100,'height':800})
    for u in ['/fid/alephia.html','/fid/panel.html','/caja/barberia-navaja']:
      pg=await ctx.new_page();errs=[];pg.on('pageerror',lambda e:errs.append(str(e)))
      await pg.goto(B+u);await pg.wait_for_timeout(1500)
      cdp=await ctx.new_cdp_session(pg)
      r=await cdp.send('Page.getInstallabilityErrors')
      m=await cdp.send('Page.getAppManifest')
      print(u,'| errores instalación:',[e['errorId'] for e in r['installabilityErrors']],'| manifest errores:',m.get('errors'),'| js:',errs)
    # caja sin local vuelve al último
    pg=await ctx.new_page();await pg.goto(B+'/caja');await pg.wait_for_timeout(800);print('/caja →',pg.url)
    await br.close()
asyncio.run(main())
