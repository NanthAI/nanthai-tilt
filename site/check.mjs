import fs from 'node:fs'
import assert from 'node:assert/strict'
import { chromium } from 'playwright'
import sharp from 'sharp'
const origin='https://tilt.nanthai.tech'
const read=f=>fs.readFileSync('dist/'+f,'utf8')
const pages=[...read('sitemap.xml').matchAll(/<loc>(.*?)<\/loc>/g)].map(m=>new URL(m[1]).pathname)
const resolve=url=>{
 const {pathname}=new URL(url)
 return 'dist/'+(pathname==='/'?'index.html':pathname.slice(1)+(pages.includes(pathname)?'.html':''))
}
assert.equal(new Set(pages).size, 3+fs.readdirSync('guides').filter(f=>f.endsWith('.json')).length)
assert(read('robots.txt').includes('Sitemap: '+origin+'/sitemap.xml'))
assert(!pages.includes('/404'))
const og=await sharp('dist/social.png').metadata()
assert.equal(og.width,1200)
assert.equal(og.height,630)
const browser=await chromium.launch()
try {
 const p=await browser.newPage({reducedMotion:'reduce'})
 const errors=[]
 p.on('pageerror',e=>errors.push(e.message))
 await p.route('**/*',r=>{
   const url=r.request().url()
   if(!url.startsWith(origin+'/')||!fs.existsSync(resolve(url))){errors.push(url);return r.abort()}
   return r.fulfill({path:resolve(url)})
 })
 const titles=new Set()
 for(const route of pages) {
   await p.goto(origin+route)
   assert.equal(await p.locator('link[rel=canonical]').getAttribute('href'),origin+route)
   assert.equal(await p.locator('h1').count(),1)
   assert(await p.locator('meta[name=description]').getAttribute('content'))
   titles.add(await p.title())
   if(route.startsWith('/guides/')||route==='/')JSON.parse(await p.locator('script[type="application/ld+json"]').textContent())
   const links=await p.locator('a,img,link[href]').evaluateAll(ns=>ns.map(x=>x.href||x.src))
   for(const url of links)if(url.startsWith(origin+'/'))assert(fs.existsSync(resolve(url)),url)
   for (const width of route==='/'?[1440,1024,768,740,390,320]:[1366,360]){
     await p.setViewportSize({width,height:900})
     await p.evaluate(()=>document.fonts.ready)
     assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'overflow '+route+' '+width)
     if(route==='/'){
       if(process.env.TILT_QA)await p.screenshot({path:process.env.TILT_QA+'/'+width+'.png',fullPage:true})
       for (const name of ['Keyboard','Keys','Write','Trackpad']){
         await p.getByRole('tab',{name,exact:true}).click()
         const panel=p.getByRole('tabpanel')
         assert.equal(await panel.locator('h3').textContent(),name)
         await panel.locator('img').evaluate(el=>el.decode())
       }
       await p.getByRole('tab',{name:'Trackpad'}).press('ArrowRight')
       assert.equal(await p.getByRole('tabpanel').locator('h3').textContent(),'Keyboard')
       await p.keyboard.press('Home'); await p.keyboard.press('ArrowRight')
       await p.locator('summary').first().click()
       assert(await p.locator('details[open] p').first().isVisible())
       await p.locator('summary').first().click()
       await p.evaluate(()=>scrollTo({top:0,behavior:'instant'}))
     }
   }
 }
 assert.equal(titles.size,pages.length)
 await p.goto(origin)
 assert.equal(await p.locator('.stage').isVisible(),false)
 await p.locator('.play').click()
 await p.waitForSelector('.hotspots:visible')
 await p.emulateMedia({reducedMotion:'no-preference'})
 await p.goto(origin)
 for(const [width,height] of [[390,844],[320,640],[740,880],[768,1024],[1440,900],[1024,720],[951,520],[668,375]]) {
   await p.setViewportSize({width,height})
   await p.evaluate(()=>scrollTo({top:0,behavior:'instant'}))
   const pose=async (id,label)=>{
     await p.waitForFunction(id=>{const img=document.querySelector('.stage img');return img.complete&&img.naturalWidth&&img.src.includes('/motion/'+id+'.webp')},id,{timeout:2500}).catch(async e=>{console.log(width,id,await p.evaluate(()=>[scrollY,document.querySelector('.stage img').src.slice(0,100),document.querySelector('#controls').getBoundingClientRect().top,document.querySelector('.wide').getBoundingClientRect().top,document.querySelector('[aria-selected=true]').textContent]));throw e})
     if(label && process.env.TILT_QA)await p.screenshot({path:process.env.TILT_QA+'/'+width+label+'.png'})
   }
   await pose(0,'cover')
   await p.evaluate(()=>{
     const img=document.querySelector('.stage img')
     window.framesSeen=new Set()
     const observer=new MutationObserver(()=>{if(img.src.startsWith('data:'))framesSeen.add(img.src)})
     observer.observe(img,{attributes:true,attributeFilter:['src']})
     window.stopTracking=()=>{observer.disconnect();return framesSeen.size}
   })
   assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'story overflow '+width)
   await p.evaluate(()=>{window.settled=new Promise(resolve=>document.addEventListener('scrollend',()=>resolve(true),{once:true}))})
   await p.locator('a.primary').click()
   await p.evaluate(()=>Promise.race([window.settled,new Promise((_,reject)=>setTimeout(()=>reject(Error('scroll timeout')),3000))]))
   await pose(40,'pad')
   assert(await p.evaluate(()=>window.stopTracking())>=12,'missing unfold frames at '+width)
   await p.locator('.hotspots button').nth(1).click()
   await pose('type','type')
   await p.getByRole('tab',{name:'Keys',exact:true}).click()
   await pose('keys')
   await p.getByRole('tab',{name:'Keys',exact:true}).press('ArrowRight')
   await pose('write')
   await p.getByRole('tab',{name:'Trackpad',exact:true}).click()
   await pose('40')
   await p.evaluate(()=>document.querySelector('.wide').scrollIntoView({block:'end',behavior:'instant'}))
   await pose(76,'wide')
   await p.evaluate(()=>document.querySelector('#controls').scrollIntoView({behavior:'instant'}))
   await pose(40)
   await p.evaluate(()=>scrollTo({top:0,behavior:'instant'}))
   await pose(0)
 }
 assert.deepEqual(errors,[])
 const basic = await browser.newPage({javaScriptEnabled:false})
 await basic.route(origin+'/**',r=>r.fulfill({path:resolve(r.request().url())}))
 await basic.goto(origin)
 assert.equal(await basic.locator('.mode:visible').count(),4)
 console.log(pages.length+' pages checked, 8 animated sizes, 6 static widths, 2 guide widths, scroll in both directions, on-device controls, keyboard navigation, reduced motion and no-JS fallback passed')
} finally { await browser.close() }
