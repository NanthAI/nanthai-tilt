import { createHash } from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import sharp from 'sharp'
import { chromium } from 'playwright'
import { languages, codes, local, pageFile } from './languages.mjs'
import { macFile, macPath, packageMac, storeButton, storeLive, storeUrl } from './release.mjs'
import { origin, key as indexNowKey } from './indexnow.mjs'
const launch = process.env.TILT_ART || path.join(os.homedir(), 'Desktop/NanthAI/Tilt/Website')
const read = p => fs.readFileSync(p, 'utf8')
const write = (p, s) => fs.writeFileSync('dist/' + p, s)
const esc = s => s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
const json = p => JSON.parse(read(p))
const english = json('locales/en.json')
const originals = Object.fromEntries(fs.readdirSync('guides').filter(f=>f.endsWith('.json')).sort().map(f=>[f.slice(0,-5),json('guides/'+f)]))
const menu = Object.keys(originals)
const pages = []
function checkCopy(source, copy, key) {
  if (typeof source === 'string') {
    if (typeof copy !== 'string' || !copy.trim() || ![...source.matchAll(/{\w+}/g)].every(([token])=>copy.includes(token))) throw Error('Missing translation or variable in '+key)
    return
  }
  if (!copy || Array.isArray(copy)!==Array.isArray(source) || Object.keys(copy).length!==Object.keys(source).length) throw Error('Translation structure mismatch in '+key)
  for(const k of Object.keys(source)) checkCopy(source[k],copy[k],key+'.'+k)
}
const settings = codes.map(code=>{
  const t = json('locales/'+code+'.json')
  checkCopy(english,t,code)
  const guides = {}
  for(const [slug,{category,related,...source}] of Object.entries(originals)){
    const copy = code==='en' ? source : json('guides/'+code+'/'+slug+'.json')
    checkCopy(source,copy,code+'/'+slug)
    guides[slug]={...copy,category:t.categories[english.categories.indexOf(category)],related}
  }
  return {code,t,guides}
})
const date = '2026-12-13'
const publisher = {'@type':'Organization',name:'NanthAi',url:'https://nanthai.tech/'}
fs.rmSync('dist',{recursive:true,force:true})
fs.mkdirSync('dist/guides',{recursive:true})
packageMac(launch)
if (storeLive) fs.cpSync('assets/app-store','dist/app-store',{recursive:true})
for (const [src,out] of Object.entries({'assets/tilt.svg':'tilt.svg','style.css':'style.css','controls.js':'controls.js','node_modules/geist/dist/fonts/geist-sans/Geist-Variable.woff2':'sans.woff2','node_modules/geist/dist/fonts/geist-mono/GeistMono-Variable.woff2':'mono.woff2','node_modules/geist/LICENSE.txt':'fonts-license.txt'})) fs.copyFileSync(src,'dist/'+out)
// Use the exact App Store exports. Only remove the marketing copy above each device.
const names = ['pad','type','keys','wide','write','macs']
const version = bytes => createHash('sha256').update(bytes).digest('hex').slice(0,12)
const motionRoot = path.resolve(launch, '../Motion')
async function artwork(code) {
  const translated = code !== 'en'
  const folder = translated ? path.join(launch,code) : launch
  const framesFolder = translated ? path.join(motionRoot,code) : motionRoot
  const prefix = local(code,'/')
  if(!translated || fs.existsSync(folder)){
    const exports = fs.readdirSync(folder).filter(f=>f.endsWith('.png')).sort()
    if(exports.length!==names.length) throw Error("Expected six ordered ButterKit Duo exports in "+folder)
    for (const [i,n] of names.entries()) {
      const art = sharp(path.join(folder,exports[i]))
      const {width,height} = await art.metadata()
      if(width!==2007 || height!==2853) throw Error('Expected the iPhone Duo preset')
      const device = await art.extract({left:0,top:760,width,height:height-760}).png().toBuffer()
      await sharp(device).trim({threshold:7}).resize({width:n==='pad'?1320:1080}).webp({quality:93,smartSubsample:true}).toFile('dist'+prefix+n+'.webp')
    }
  }
  const images = fs.existsSync(folder) ? prefix : '/'
  if(translated && !fs.existsSync(framesFolder)) return {images, ...englishMotion}
  const motion = prefix+'motion/'
  fs.mkdirSync('dist'+motion,{recursive:true})
  // Keep the final poses independently cacheable. Bundle the intermediate WebPs
  // per scroll transition so opening the Duo doesn't require 39 network round trips.
  const frames = {}
  for(const id of [...Array(77).keys(),'type','keys','write']){
    frames[id] = fs.readFileSync(path.join(framesFolder,id+'.webp'))
  }
  const motionVersion = version(Buffer.concat(Object.values(frames)))
  for(const [name,start,end] of [['open',1,39],['turn',41,75]]) {
    const bundle = {}
    for(let i=start;i<=end;i++)bundle[i] = frames[i].toString('base64')
    write(motion.slice(1)+name+'.json',JSON.stringify(bundle))
  }
  for(const id of [0,40,76,'type','keys','write']){
    fs.copyFileSync(path.join(framesFolder,id+'.webp'),'dist'+motion+id+'.webp')
  }
  return {images,motion,motionVersion}
}
const englishMotion = await artwork('en')
const alternates = route => [...codes.map(code=>[languages[code].tag,origin+local(code,route)]),['x-default',origin+route]]
const modeKeys = ['pad','type','keys','write']
const setup = 'pair-iphone-duo-with-mac'
const displays = 'imac-mac-studio-multiple-displays'
const faqLinks = [setup,setup,'remote-mac-with-tailscale',displays,'copy-mac-screenshot-to-iphone','mac-audio-on-iphone-duo','macbook-sleep-and-display-wake','switch-between-macs','remote-access-privacy']
const features = [['mac-mini-remote-access','Mac mini'],['macbook-sleep-and-display-wake','MacBook'],['remote-mac-with-tailscale','Tailscale']]
const illustrations = {'switch-between-macs':'macs',[displays]:'wide','iphone-duo-trackpad-gestures':'pad','type-and-dictate-on-mac':'write','copy-mac-screenshot-to-iphone':'wide','remote-mac-with-tailscale':'macs'}
const heading = ([first,second]) => esc(first)+'<br><em>'+esc(second)+'</em>'
const paragraphs = lines => lines.map(line=>'<p>'+esc(line)+'</p>').join('')
const stylesheet = version(read('style.css'))
const script = version(read('controls.js'))

for(const {code,t,guides} of settings) {
  const home = local(code,'/')
  const {tag,og} = languages[code]
  const urlFor = route=>origin+local(code,route)
  fs.mkdirSync('dist'+home+'guides',{recursive:true})
  const {images,motion,motionVersion} = code==='en' ? englishMotion : await artwork(code)
  const still = id => motion+id+'.webp?v='+motionVersion
  const logo = `<a class="logo" href="${home}"><img src="/tilt.svg" alt="" width="54" height="54">Tilt</a>`
  const download = `<a class="download" href="${macPath}" download="${macFile}"><svg aria-hidden="true" width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3v12m-5-5 5 5 5-5M4 16v3a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-3"/></svg>${esc(t.mac)}</a>`
  const downloads = `<div class="downloads">${storeLive?storeButton(code,t)+download:download+storeButton(code,t)}</div>`
  const footer = `<footer>${logo}<span><a href="https://nanthai.tech/">${esc(t.by)}</a></span><nav><a href="${macPath}" download>${esc(t.mac)}</a><a href="${home}guides">${t.guides}</a><a href="${home}privacy">${t.privacyLink}</a><a href="mailto:support@nanthai.tech">${t.support}</a><a href="https://scribe.nanthai.tech/">Scribe ↗</a><a href="https://nanthai.tech/edge">Edge ↗</a></nav></footer>`
  function page(route,title,description,body,schema=[],index=true) {
    const url = urlFor(route)
    if(index)pages.push({code,route,url,title,description})
    const graph = schema.map(item=>({'@context':'https://schema.org',...item}))
    const picker = `<details class="languages"><summary aria-label="${t.language} · ${languages[code].name}">${code.toUpperCase()}</summary><div>${codes.map(c=>`<a href="${local(c,index?route:'/')}" lang="${languages[c].tag}" hreflang="${languages[c].tag}"${c===code&&index?' aria-current="page"':''}>${languages[c].name}</a>`).join('')}</div></details>`
    const header = `<header>${logo}<nav><a href="${home}#controls">${t.how}</a><a href="${home}guides">${t.guides}</a><a href="${home}#faq">${t.faqTitle}</a><a class="studio" href="https://nanthai.tech/">NanthAi ↗</a>${picker}</nav></header>`
    write(pageFile(local(code,route)),`<!doctype html>
<html lang="${tag}"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)}</title><meta name="description" content="${esc(description)}">
${index?`<link rel="canonical" href="${url}">
${alternates(route).map(([lang,href])=>`<link rel="alternate" hreflang="${lang}" href="${href}">`).join('\n')}`:'<meta name="robots" content="noindex">'}
<meta name="theme-color" content="#0a0e14"><link rel="icon" href="/tilt.svg">
<link rel="sitemap" type="application/xml" href="/sitemap.xml">
<meta property="og:title" content="${esc(title)}"><meta property="og:description" content="${esc(description)}">
<meta property="og:site_name" content="NanthAi Tilt"><meta property="og:url" content="${url}">
<meta property="og:locale" content="${og}">
${codes.filter(c=>c!==code).map(c=>`<meta property="og:locale:alternate" content="${languages[c].og}">`).join('\n')}
<meta property="og:type" content="${route.startsWith('/guides/')?'article':'website'}">
<meta property="og:image" content="${urlFor('/social.png')}"><meta property="og:image:alt" content="${esc(t.socialAlt)}">
<meta name="twitter:card" content="summary_large_image"><link rel="preload" href="/sans.woff2" as="font" type="font/woff2" crossorigin>
<link rel="stylesheet" href="/style.css?v=${stylesheet}">
${graph.length?`<script type="application/ld+json">${JSON.stringify(graph).replaceAll('<','\\u003c')}</script>`:''}
</head><body><a class="skip" href="#main">${t.skip}</a>${header}<main id="main">${body}</main>${footer}</body></html>`)
  }
  const rows = slugs => slugs.map(s=>`<a class="row" href="${home}guides/${s}"><span>${esc(guides[s].title)}</span><span aria-hidden="true">↗</span></a>`).join('')
  const modes = t.controls.map((mode,i)=>({
    ...mode,key:modeKeys[i],slug:i%2?'type-and-dictate-on-mac':'iphone-duo-trackpad-gestures'
  }))
  page('/',t.title,t.description,`
<div class="story" data-motion="${motionVersion}" data-path="${motion}">
<section class="hero">
  <div class="intro"><h1>${heading(t.headline)}</h1>
  <p>${esc(t.intro)}</p>
  ${downloads}
  <div class="actions"><a class="primary" href="#controls" data-scroll="${esc(t.scroll)} ↓">${esc(t.explore)} ↓</a><a href="${home}guides/${setup}">${t.setup} ↗</a></div>
  <button class="play" hidden>${t.play} ↓</button></div>
  <img class="product" loading="lazy" src="${still(40)}" width="1280" height="1280" alt="${esc(t.heroAlt)}">
</section>
<div class="stage" hidden>
<div class="device"><img src="${still(0)}" fetchpriority="high" width="1280" height="1280" alt="${esc(t.coverAlt)}">
<div class="hotspots" hidden>${modes.map(({label})=>`<button tabindex="-1" aria-label="${esc(t.showMode.replace('{mode}',label))}"></button>`).join('')}</div></div>
</div>
<section id="controls"><h2>${heading(t.modesTitle)}</h2>
<div class="demo"><p class="try">${esc(t.hint)}</p>
<div class="tabs" aria-label="${esc(t.tabLabel)}" hidden>${modes.map(({label,key})=>`<button id="tab-${key}" aria-controls="${key}">${esc(label)}</button>`).join('')}</div>
${modes.map(({label,key,body,shortcuts,slug,action})=>`<section class="mode" id="${key}"><img loading="lazy" width="1280" height="1280" src="${still(key==='pad'?40:key)}" alt="${esc(t.modeAlt.replace('{mode}',label))}"><div><h3>${esc(label)}</h3><p>${esc(body)}</p>
<dl>${shortcuts.map(([term,def])=>`<dt>${esc(term)}</dt><dd>${esc(def)}</dd>`).join('')}</dl>
<a class="more" href="${home}guides/${slug}">${esc(action)} ↗</a></div></section>`).join('')}
</div></section>
<section class="wide" id="widescreen"><div><h2>${heading(t.wideTitle)}</h2>
${paragraphs(t.wideText)}
<a class="more" href="${home}guides/${displays}">${t.display} ↗</a></div>
<img src="${still(76)}" loading="lazy" alt="${esc(t.wideAlt)}"></section>
</div><script src="/controls.js?v=${script}"></script>
<section class="shortlist">${features.map(([slug,name],i)=>`<a href="${home}guides/${slug}" class="row"><strong>${name}</strong><span>${esc(t.shortlist[i])}</span><span aria-hidden="true">↗</span></a>`).join('')}
<a class="row" href="${home}guides"><strong>${t.all}</strong><span>${esc(t.browse.replace('{count}',menu.length))}</span><span aria-hidden="true">↗</span></a></section>
<section id="faq"><h2>${t.faqTitle}</h2>${t.faq.map(([q,a],i)=>`<details><summary>${esc(q)}</summary><p>${esc(a)} <a href="${home}guides/${faqLinks[i]}">${t.readGuide} ↗</a></p></details>`).join('')}</section>`,
  [{'@type':'WebSite',url:urlFor('/'),inLanguage:tag,name:'NanthAi Tilt',publisher},
   {'@type':'SoftwareApplication',name:'NanthAi Tilt',description:t.description,url:urlFor('/'),inLanguage:tag,applicationCategory:'UtilitiesApplication',operatingSystem:'macOS 15+, iOS 27.1+',downloadUrl:origin+macPath,publisher},
   {'@type':'FAQPage',inLanguage:tag,url:urlFor('/')+'#faq',mainEntity:t.faq.map(([name,text])=>({
     '@type':'Question',name,acceptedAnswer:{'@type':'Answer',text}
   }))}])
  page('/guides',t.guidesTitle,t.guidesDesc,`<div class="index"><small>${t.preview}</small><h1>${t.guides}</h1>${t.categories.map(category=>`<h2>${category}</h2>${rows(menu.filter(s=>guides[s].category===category))}`).join('')}</div>`)
  for (const [slug,g] of Object.entries(guides)) {
    const route = '/guides/'+slug
    const illustration = illustrations[slug]
    const caption = illustration && esc(t.captions[illustration])
    const body = g.sections.map(({heading,body,steps})=>`<h2>${esc(heading)}</h2>${paragraphs(body)}${steps?`<ol>${steps.map(p=>`<li>${esc(p)}</li>`).join('')}</ol>`:''}`).join('')
    page(route,g.title+' · NanthAi Tilt',g.description,`<article><a class="more" href="${home}guides">← ${t.all}</a><small>${esc(g.category)} · ${t.previewLabel}</small><h1>${esc(g.title)}</h1><time datetime="${date}">${t.updated}</time><p class="lead">${esc(g.intro)}</p>${slug===setup?`<div class="install">${downloads}<p>${esc(t.install)}</p></div>`:''}${illustration?`<figure><img src="${images}${illustration}.webp" alt="${caption}"><figcaption>${caption}</figcaption></figure>`:''}${body}<h2>${t.related}</h2>${rows(g.related)}</article>`,
    [{'@type':'Article',inLanguage:tag,headline:g.title,description:g.description,datePublished:date,dateModified:date,mainEntityOfPage:urlFor(route),image:urlFor('/social.png'),author:publisher,publisher},
     {'@type':'BreadcrumbList',itemListElement:[['Tilt','/'],[t.guides,'/guides'],[g.title,route]].map(([name,p],i)=>({'@type':'ListItem',position:i+1,name,item:urlFor(p)}))}])
  }
  const policy = t.privacy
  page('/privacy',policy.title+' · NanthAi Tilt',policy.description,`<article><small>${policy.preview}</small><h1>${policy.title}</h1>
<p class="lead">${esc(policy.intro)}</p>
${policy.sections.map(([heading,...lines])=>`<h2>${esc(heading)}</h2>${paragraphs(lines)}`).join('')}
<p>${policy.questions} <a href="mailto:support@nanthai.tech">${policy.contact}</a></p></article>`)
  page('/404',t.missing+' · Tilt',t.back,`<article><small>404</small><h1>${t.missing}</h1><a class="more" href="${home}">${t.back} →</a></article>`,[],false)
  write(home.slice(1)+'llms.txt',`# NanthAi Tilt\n\n> ${t.description} ${t.limits}\n\n- [${t.mac}](${origin}${macPath}) · macOS 15+\n- iPhone Duo · ${storeLive?storeUrl:t.soon}\n\n## ${t.pages}\n\n${pages.filter(p=>p.code===code).map(p=>`- [${p.title}](${p.url}) — ${p.description}`).join('\n')}\n\n## ${t.language}\n\n${codes.map(c=>`- [${languages[c].name}](${origin}${local(c,'/llms.txt')})`).join('\n')}\n`)
}
write('robots.txt',`User-agent: *\nAllow: /\nSitemap: ${origin}/sitemap.xml\n`)
write('sitemap.xml',`<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">
${pages.map(({url,route})=>`<url><loc>${url}</loc><lastmod>${date}</lastmod>
${alternates(route).map(([lang,href])=>`<xhtml:link rel="alternate" hreflang="${lang}" href="${href}"/>`).join('\n')}</url>`).join('\n')}
</urlset>
`)
write(indexNowKey+'.txt', indexNowKey)
const crawlerFiles = [...codes.map(c=>local(c,'/llms.txt')), '/'+indexNowKey+'.txt']
write('_headers',`${crawlerFiles.map(file=>file+'\n  X-Robots-Tag: noindex, follow\n').join('')}${macPath}\n  Content-Type: application/x-apple-diskimage\n  Content-Disposition: attachment; filename="${macFile}"\n  X-Robots-Tag: noindex\nhttps://nanthai-tilt.pages.dev/*\n  X-Robots-Tag: noindex\nhttps://:branch.nanthai-tilt.pages.dev/*\n  X-Robots-Tag: noindex\n/*\n  X-Content-Type-Options: nosniff\n  Referrer-Policy: strict-origin-when-cross-origin\n  Permissions-Policy: camera=(), microphone=(), geolocation=()\n`)
const browser = await chromium.launch()
try {
  const p=await browser.newPage({viewport:{width:1200,height:630},reducedMotion:'reduce'})
  await p.route(origin+'/**', r => {
    const route = new URL(r.request().url()).pathname
    return r.fulfill({path:path.resolve('dist',route.endsWith('/')?pageFile(route):route.slice(1))})
  })
  for(const code of codes) {
    const home = local(code,'/')
    await p.goto(origin+home)
    await p.evaluate(()=>{document.querySelector('.product').loading='eager'})
    await p.addStyleTag({content:'.actions,.downloads,nav,#controls,.shortlist,#faq,footer,.stage,.wide,.play{display:none!important}header{height:84px;border:0}.hero{height:515px;min-height:0;border:0}.intro{padding:0}.product{width:49%;right:0}h1{font-size:73px}'})
    await p.evaluate(()=>Promise.all([document.fonts.ready,document.querySelector('.product').decode()]))
    await p.screenshot({path:'dist'+home+'social.png'})
  }
} finally { await browser.close() }
