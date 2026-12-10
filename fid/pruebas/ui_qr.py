import asyncio,subprocess
from playwright.async_api import async_playwright
B='http://localhost:8790';S='/tmp/fidt/shots/'
errs=[]
def watch(pg,n): pg.on('pageerror',lambda e:errs.append(n+': '+str(e)))
async def main():
  async with async_playwright() as p:
    br=await p.chromium.launch()
    cc=await br.new_context(viewport={'width':390,'height':844},is_mobile=True,has_touch=True);c=await cc.new_page();watch(c,'cliente')
    await c.goto(B+'/r/barberia-navaja');await c.wait_for_timeout(600)
    await c.fill('[name=n]','Rocío Díaz');await c.fill('[name=t]','3515558888');await c.check('[name=ok]');await c.click('#f-alta button');await c.wait_for_timeout(600)
    await c.click('#b-qr');await c.wait_for_timeout(800)
    cod=(await c.locator('#qcod').inner_text()).replace(' ','');print('código:',cod,'|',await c.locator('#qseg').inner_text())
    await c.screenshot(path=S+'cli-qr.png')
    await c.locator('#qbig').screenshot(path='/tmp/fidt/qr.png')
    subprocess.run(['ffmpeg','-y','-loglevel','error','-loop','1','-i','/tmp/fidt/qr.png','-vf','pad=iw+200:ih+200:100:100:color=white,scale=640:640,format=yuv420p','-t','3','-r','10','/tmp/fidt/qr.y4m'],check=True)
    # caja con cámara simulada que muestra el QR
    br2=await p.chromium.launch(args=['--use-fake-device-for-media-stream','--use-fake-ui-for-media-stream','--use-file-for-fake-video-capture=/tmp/fidt/qr.y4m'])
    kc=await br2.new_context(viewport={'width':430,'height':900},permissions=['camera']);k=await kc.new_page();watch(k,'caja')
    await k.goto(B+'/caja/barberia-navaja');await k.wait_for_timeout(500)
    for x in '1112': await k.click(f'.pad button[data-k="{x}"]')
    await k.wait_for_timeout(800);await k.screenshot(path=S+'caja-boton-scan.png',full_page=True)
    await k.click('#b-scan');await k.wait_for_timeout(3500)
    print('tras escanear:',(await k.locator('#sc-cli').inner_text()).replace('\n',' | '))
    await k.screenshot(path=S+'caja-escaneado.png')
    await k.click('#sc-cli [data-i="0"]');await k.click('#sc-cli [data-i="1"]');await k.click('#b-go');await k.wait_for_timeout(700)
    print('resultado:',(await k.locator('.okbig').inner_text()).replace('\n',' | '));await k.screenshot(path=S+'caja-ok.png')
    await c.wait_for_timeout(3500);print('cliente puntos:',await c.locator('.pts b').inner_text(),'| modal QR abierto:',await c.locator('#qbig').count())
    # mismo código otra vez (tipeado) → no sirve
    await k.click('#b-otro');await k.wait_for_timeout(300);await k.fill('#in-cod',cod);await k.click('#f-cod button');await k.wait_for_timeout(600);print('reusar:',await k.locator('#toast').inner_text())
    # código nuevo tipeado a mano
    await c.click('#b-qr');await c.wait_for_timeout(800);cod2=(await c.locator('#qcod').inner_text()).replace(' ','')
    await k.fill('#in-cod',cod2);await k.click('#f-cod button');await k.wait_for_timeout(600)
    await k.click('#sc-cli [data-i="0"]');await k.click('#b-go');await k.wait_for_timeout(600);print('2da carga:',await k.locator('#toast').inner_text() if await k.locator('.okbig').count()==0 else (await k.locator('.okbig').inner_text()).replace('\n',' | '))
    await k.click('#b-otro');await c.click('#b-qr');await c.wait_for_timeout(800);cod3=(await c.locator('#qcod').inner_text()).replace(' ','')
    await k.fill('#in-cod',cod3);await k.click('#f-cod button');await k.wait_for_timeout(600);await k.click('#sc-cli [data-i="0"]');await k.click('#b-go');await k.wait_for_timeout(600);print('3ra (tope):',await k.locator('#toast').inner_text())
    await br2.close();await br.close()
  print('ERRORES:',errs)
asyncio.run(main())
