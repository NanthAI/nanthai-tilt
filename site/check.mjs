import fs from 'node:fs'
import assert from 'node:assert/strict'
import { chromium } from 'playwright'
import sharp from 'sharp'
import {languages,codes,local,pageFile} from './languages.mjs'
import { macFile, macHash, macPath, storeLive, storeUrl, storeButton } from './release.mjs'
import {canonicalUrls, key, submit} from './indexnow.mjs'
import {createHash} from 'node:crypto'
assert.equal(createHash('sha256').update(fs.readFileSync('dist'+macPath)).digest('hex'),macHash)
assert.deepEqual(fs.readdirSync('dist/downloads'),[macFile])
assert(fs.readFileSync('dist/_headers','utf8').includes('Content-Disposition: attachment; filename="'+macFile+'"'))
const origin='https://tilt.nanthai.tech'
const read=f=>fs.readFileSync('dist/'+f,'utf8')
const sitemap=read('sitemap.xml')
const pages=[...sitemap.matchAll(/<loc>(.*?)<\/loc>/g)].map(m=>new URL(m[1]).pathname)
assert.equal(languages.en.tag, 'en')
assert.equal(read(key+'.txt'), key)
for (const file of [...codes.map(c=>local(c,'/llms.txt')), '/'+key+'.txt']) {
  assert(read('_headers').includes(file+'\n  X-Robots-Tag: noindex, follow\n'))
}
assert.deepEqual(canonicalUrls(sitemap), pages.map(path=>origin+path))
assert.throws(()=>canonicalUrls('<loc>https://example.org/</loc>'))
assert.throws(()=>canonicalUrls(''))
const simulate = live => async (url,options)=>{
  if(url===origin+'/sitemap.xml') return new Response(live)
  if(url===origin+'/'+key+'.txt') return new Response(key)
  assert.equal(url,'https://api.indexnow.org/indexnow')
  assert.equal(options.method,'POST')
  assert.deepEqual(JSON.parse(options.body).urlList,pages.map(path=>origin+path))
  return new Response(null,{status:202})
}
await assert.rejects(submit(sitemap,simulate('stale')), /does not match/)
assert.deepEqual(await submit(sitemap,simulate(sitemap)), {status:202,count:pages.length})
const resolve=url=>{
 const {pathname}=new URL(url)
 return 'dist/'+(pages.includes(pathname)?pageFile(pathname):pathname.slice(1))
}
const routes=['/', '/guides','/privacy',...fs.readdirSync('guides').filter(f=>f.endsWith('.json')).map(f=>'/guides/'+f.slice(0,-5))]
assert.deepEqual(pages.toSorted(),codes.flatMap(c=>routes.map(route=>local(c,route))).sort())
assert(read('robots.txt').includes('Sitemap: '+origin+'/sitemap.xml'))
const copy=code=>JSON.parse(fs.readFileSync('locales/'+code+'.json','utf8'))
for(const code of codes){
 const home=local(code,'/')
 const og=await sharp('dist'+home+'social.png').metadata()
 assert.equal(og.width,1200)
 assert.equal(og.height,630)
 const motion=fs.existsSync('dist'+home+'motion/')?home+'motion/':'/motion/'
 const images=fs.existsSync('dist'+home+'pad.webp')?home:'/'
 const story=read(pageFile(home))
 assert(story.includes('href="'+macPath+'" download="'+macFile+'"'))
 assert(story.includes(storeButton(code,copy(code))))
 assert.equal(story.includes(storeUrl),storeLive)
 assert(storeButton(code,copy(code),true).includes('href="'+storeUrl+'"'))
 assert(fs.readFileSync('assets/app-store/'+code+'.svg','utf8').includes('Download_on_the_App_Store_Badge'))
 assert(story.includes('data-path="'+motion+'"'))
 for(const id of [0,40,76,'type','keys','write']) assert(story.includes('src="'+motion+id+'.webp?'))
 assert(read(pageFile(home+'guides/iphone-duo-trackpad-gestures')).includes('src="'+images+'pad.webp"'))
 for(const [name,start,end] of [['open',1,39],['turn',41,75]]){
   const bundle=JSON.parse(read(motion.slice(1)+name+'.json'))
   for(let i=start;i<=end;i++)assert.equal(Buffer.from(bundle[i],'base64').toString('ascii',8,12),'WEBP')
 }
 const missing=read(pageFile(home+'404'))
 assert(missing.includes(copy(code).missing))
 assert(missing.includes('name="robots" content="noindex"'))
 const llms=read(home.slice(1)+'llms.txt')
 for(const route of routes) assert(llms.includes('('+origin+local(code,route)+')'))
}
const browser=await chromium.launch()
try {
 const p=await browser.newPage({reducedMotion:'reduce'})
 const errors=[]
 p.on('console',m=>{if(['error','warning'].includes(m.type()))errors.push(m.text())})
 p.on('pageerror',e=>errors.push(e.message))
 await p.route('**/*',r=>{
   const url=r.request().url()
   if(!url.startsWith(origin+'/')||!fs.existsSync(resolve(url))){errors.push(url);return r.abort()}
   return r.fulfill({path:resolve(url)})
 })
 const titles=new Set()
 for(const code of codes) for(const base of routes) {
   const route=local(code,base)
   const home=local(code,'/')
   const t=copy(code)
   const labels=t.controls.map(c=>c.label)
   await p.goto(origin+route)
   assert.equal(await p.locator('link[rel=canonical]').getAttribute('href'),origin+route)
   assert.equal(await p.locator('h1').count(),1)
   assert(await p.locator('meta[name=description]').getAttribute('content'))
   titles.add(await p.title())
   assert.equal(await p.locator('html').getAttribute('lang'),languages[code].tag)
   assert.equal(await p.locator('meta[property="og:locale"]').getAttribute('content'),languages[code].og)
   assert.equal(await p.locator('meta[property="og:image"]').getAttribute('content'),origin+home+'social.png')
   assert.equal(await p.locator('.languages a[aria-current]').getAttribute('href'),route)
   const actual=await p.locator('link[rel=alternate]').evaluateAll(ls=>ls.map(l=>[l.hreflang,l.href]))
   const expected=codes.map(c=>[languages[c].tag,origin+local(c,base)])
   assert.deepEqual(await p.locator('.languages a').evaluateAll(ls=>ls.map(l=>[l.hreflang,l.href])),expected)
   expected.push(['x-default',origin+base])
   assert.deepEqual(actual,expected)
   const entry=sitemap.split('<loc>'+origin+route+'</loc>')[1].split('</url>')[0]
   for(const [lang,url] of expected)assert(entry.includes('hreflang="'+lang+'" href="'+url+'"'))
   if(base.startsWith('/guides/')||base==='/') {
     const [graph,second,faq]=JSON.parse(await p.locator('script[type="application/ld+json"]').textContent())
     assert.equal(graph.inLanguage,languages[code].tag)
     assert.equal(graph.url||graph.mainEntityOfPage,origin+route)
     if(base==='/') {
       assert.equal(second['@type'],'SoftwareApplication')
       assert.equal(second.operatingSystem,'macOS 15+, iOS 27.1+')
       assert.equal(second.inLanguage,languages[code].tag)
       assert.equal(faq['@type'],'FAQPage')
       assert.equal(faq.inLanguage,languages[code].tag)
       const visible=await p.locator('#faq details').evaluateAll(rows=>rows.map(row=>[
         row.querySelector('summary').textContent,row.querySelector('p').firstChild.textContent.trim()
       ]))
       assert.equal(visible.length,9)
       assert.deepEqual(faq.mainEntity,visible.map(([name,text])=>({
         '@type':'Question',name,acceptedAnswer:{'@type':'Answer',text}
       })))
     } else assert.equal(second.itemListElement[1].item,origin+home+'guides')
   }
   if(base==='/guides')assert.equal(await p.locator('.index .row').count(),routes.length-3)
   if(base==='/'||base==='/guides/pair-iphone-duo-with-mac'){
     assert.equal(await p.locator('.downloads .download').getAttribute('href'),macPath)
     assert.equal(await p.locator('.downloads .app-store').count(),Number(storeLive))
     if(storeLive) await p.locator('.app-store img').evaluate(el=>el.decode())
   }
   const internal=await p.locator('a[href^="/"]:not([hreflang])').evaluateAll(ns=>ns.map(a=>a.pathname))
   for(const link of internal)assert(link===macPath||routes.some(base=>local(code,base)===link),route+' to '+link)
   assert(!/undefined|\{(mode|count)\}/.test(await p.content()),route)
   const links=await p.locator('a,img,link[href]').evaluateAll(ns=>ns.map(x=>x.href||x.src))
   for(const url of links)if(url.startsWith(origin+'/'))assert(fs.existsSync(resolve(url)),url)
   for (const width of base==='/'?[1440,1024,768,740,390,320]:[1366,360]){
     await p.setViewportSize({width,height:900})
     await p.evaluate(()=>document.fonts.ready)
     assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'overflow '+route+' '+width)
     if(base==='/'){
       if(process.env.TILT_QA)await p.screenshot({path:process.env.TILT_QA+'/'+code+'-'+width+'.png',fullPage:true})
       for (const name of [...labels.slice(1),labels[0]]){
         await p.getByRole('tab',{name,exact:true}).click()
         const panel=p.getByRole('tabpanel')
         assert.equal(await panel.locator('h3').textContent(),name)
         await panel.locator('img').evaluate(el=>el.decode())
       }
       await p.getByRole('tab',{name:labels[0]}).press('ArrowRight')
       assert.equal(await p.getByRole('tabpanel').locator('h3').textContent(),labels[1])
       await p.keyboard.press('Home'); await p.keyboard.press('ArrowRight')
       await p.locator('#faq summary').first().click()
       assert(await p.locator('details[open] p').first().isVisible())
       await p.locator('#faq summary').first().click()
       await p.evaluate(()=>scrollTo({top:0,behavior:'instant'}))
     }
   }
 }
 assert.equal(titles.size,pages.length)
 for(const code of codes){
   const home=local(code,'/')
   const t=copy(code)
   const labels=t.controls.map(c=>c.label)
   await p.emulateMedia({reducedMotion:'reduce'})
   await p.goto(origin+home)
   assert.equal(await p.locator('a.primary').textContent(),t.explore+' ↓')
   assert.equal(await p.locator('.stage').isVisible(),false)
   await p.locator('.play').click()
   await p.waitForSelector('.hotspots:visible')
   await p.emulateMedia({reducedMotion:'no-preference'})
   await p.goto(origin+home)
   assert.equal(await p.locator('a.primary').textContent(),t.scroll+' ↓')
   console.log('Testing animated controls in '+code)
   const sizes=code==='en'?[[390,844],[320,640],[740,880],[768,1024],[1440,900],[1024,720],[951,520],[668,375]]:[[390,844],[1440,900]]
   for(const [width,height] of sizes) {
     await p.setViewportSize({width,height})
     await p.evaluate(()=>scrollTo({top:0,behavior:'instant'}))
     const pose=async (id,label)=>{
       await p.waitForFunction(id=>{const img=document.querySelector('.stage img');return img.complete&&img.naturalWidth&&img.src.includes('/motion/'+id+'.webp')},id,{timeout:2500}).catch(async e=>{console.log(width,id,await p.evaluate(()=>[scrollY,document.querySelector('.stage img').src.slice(0,100),document.querySelector('#controls').getBoundingClientRect().top,document.querySelector('.wide').getBoundingClientRect().top,document.querySelector('[aria-selected=true]').textContent]));throw e})
       if(label && process.env.TILT_QA)await p.screenshot({path:process.env.TILT_QA+'/'+code+'-'+width+label+'.png'})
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
     assert.equal(await p.locator('.stage img').getAttribute('alt'),t.modeAlt.replace('{mode}',labels[1]))
     await p.getByRole('tab',{name:labels[2],exact:true}).click()
     await pose('keys')
     await p.getByRole('tab',{name:labels[2],exact:true}).press('ArrowRight')
     await pose('write')
     await p.getByRole('tab',{name:labels[0],exact:true}).click()
     await pose('40')
     await p.evaluate(()=>document.querySelector('.wide').scrollIntoView({block:'end',behavior:'instant'}))
     await pose(76,'wide')
     await p.evaluate(()=>document.querySelector('#controls').scrollIntoView({behavior:'instant'}))
     await pose(40)
     await p.evaluate(()=>scrollTo({top:0,behavior:'instant'}))
     await pose(0)
   }
 }
 assert.deepEqual(errors,[])
 const basic = await browser.newPage({javaScriptEnabled:false})
 await basic.route(origin+'/**',r=>r.fulfill({path:resolve(r.request().url())}))
 for(const code of codes){
   await basic.goto(origin+local(code,'/'))
   assert.equal(await basic.locator('.mode:visible').count(),4)
   await basic.locator('.actions a').last().click()
   await basic.locator('.languages summary').click()
   const next=codes[(codes.indexOf(code)+1)%codes.length]
   await basic.locator('.languages a[hreflang="'+languages[next].tag+'"]').click()
   assert.equal(basic.url(),origin+local(next,'/guides/pair-iphone-duo-with-mac'))
   assert.equal(await basic.locator('html').getAttribute('lang'),languages[next].tag)
 }
 console.log(pages.length+' pages checked across five languages, 8 animated sizes, 6 static widths, 2 guide widths, scroll in both directions, on-device controls, keyboard navigation, reduced motion and no-JS fallback passed')
} finally { await browser.close() }
