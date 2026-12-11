import asyncio
from playwright.async_api import async_playwright
async def main():
  async with async_playwright() as p:
    br=await p.chromium.launch()
    for w in (1440,1200,1000):
      a=await br.new_page(viewport={'width':w,'height':800})
      await a.goto('http://localhost:8790/fid/alephia.html');await a.wait_for_timeout(400)
      await a.fill('#lg-mail','santi@alephia.dev');await a.fill('#lg-pw','Prueba1234');await a.click('#lg-go');await a.wait_for_timeout(1300);await a.click('[data-tab=fidelizacion] >> visible=true');await a.wait_for_timeout(300)
      await a.locator('.arow').first.screenshot(path=f'/tmp/fidt/shots/over-{w}.png')
      # overlap check
      r=await a.evaluate("""()=>[...document.querySelectorAll('.arow')].map(r=>{const n=r.querySelector('.nm small').getBoundingClientRect(),c=r.querySelector('.combo').getBoundingClientRect();return n.right>c.left+1&&n.left<c.left&&!(n.bottom<c.top||n.top>c.bottom)})""")
      print(w,'superpone:',r)
    await br.close()
asyncio.run(main())
