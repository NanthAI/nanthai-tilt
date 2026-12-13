import { createHash } from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import sharp from 'sharp'
import { chromium } from 'playwright'
const origin = 'https://tilt.nanthai.tech'
const launch = process.env.TILT_ART || path.join(os.homedir(), 'Desktop/NanthAI/Tilt/Website')
const read = p => fs.readFileSync(p, 'utf8')
const write = (p, s) => fs.writeFileSync('dist/' + p, s)
const esc = s => s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
const guides = Object.fromEntries(fs.readdirSync('guides').filter(f=>f.endsWith('.json')).sort().map(f=>[f.slice(0,-5),JSON.parse(read('guides/'+f))]))
const menu = Object.keys(guides)
const pages = []
const date = '2026-12-13'
const setup = '/guides/pair-iphone-duo-with-mac'
const publisher = {'@type':'Organization',name:'NanthAi',url:'https://nanthai.tech/'}
fs.rmSync('dist',{recursive:true,force:true})
fs.mkdirSync('dist/guides',{recursive:true})
for (const [src,out] of Object.entries({'assets/tilt.svg':'tilt.svg','style.css':'style.css','controls.js':'controls.js','node_modules/geist/dist/fonts/geist-sans/Geist-Variable.woff2':'sans.woff2','node_modules/geist/dist/fonts/geist-mono/GeistMono-Variable.woff2':'mono.woff2','node_modules/geist/LICENSE.txt':'fonts-license.txt'})) fs.copyFileSync(src,'dist/'+out)
// Use the exact App Store exports. Only remove the marketing copy above each device.
const names = ['pad','type','keys','wide','write','macs']
const exports = fs.readdirSync(launch).filter(f=>f.endsWith('.png')).sort()
if(exports.length!==names.length) throw Error("Expected six ordered ButterKit Duo exports in "+launch)
for (const [i,n] of names.entries()) {
  const art = sharp(path.join(launch,exports[i]))
  const {width,height} = await art.metadata()
  if(width!==2007 || height!==2853) throw Error('Expected the iPhone Duo preset')
  const device = await art.extract({left:0,top:760,width,height:height-760}).png().toBuffer()
  await sharp(device).trim({threshold:7}).resize({width:n==='pad'?1320:1080}).webp({quality:93,smartSubsample:true}).toFile('dist/'+n+'.webp')
}
fs.mkdirSync('dist/motion',{recursive:true})
// Keep the final poses independently cacheable. Bundle the intermediate WebPs
// per scroll transition so opening the Duo doesn't require 39 network round trips.
const version = bytes => createHash('sha256').update(bytes).digest('hex').slice(0,12)
const frames = {}
for(const id of [...Array(77).keys(),'type','keys','write']){
  frames[id] = fs.readFileSync(path.join(launch,'../Motion',id+'.webp'))
}
const motionVersion = version(Buffer.concat(Object.values(frames)))
const still = id => `/motion/${id}.webp?v=${motionVersion}`
for(const [name,start,end] of [['open',1,39],['turn',41,75]]) {
  const bundle = {}
  for(let i=start;i<=end;i++)bundle[i] = frames[i].toString('base64')
  write('motion/'+name+'.json',JSON.stringify(bundle))
}
for(const id of [0,40,76,'type','keys','write']){
  fs.copyFileSync(path.join(launch,'../Motion',id+'.webp'),'dist/motion/'+id+'.webp')
}
const logo = '<a class="logo" href="/"><img src="/tilt.svg" alt="" width="54" height="54">Tilt</a>'
const header = `<header>${logo}<nav><a href="/#controls">How it works</a><a href="/guides">Guides</a><a href="/#faq">FAQ</a><a class="studio" href="https://nanthai.tech/">NanthAi ↗</a></nav></header>`
const footer = `<footer>${logo}<span>by <a href="https://nanthai.tech/">NanthAi</a></span><nav><a href="/guides">Guides</a><a href="/privacy">Privacy</a><a href="mailto:support@nanthai.tech">Support</a><a href="https://scribe.nanthai.tech/">Scribe ↗</a><a href="https://nanthai.tech/edge">Edge ↗</a></nav></footer>`
function page(route,title,description,body,schema=[],index=true) {
  const url = origin+route
  if(index)pages.push({url,title,description})
  const graph = schema.map(item=>({'@context':'https://schema.org',...item}))
  write(route==='/'?'index.html':route.slice(1)+'.html',`<!doctype html>
<html lang="en"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)}</title><meta name="description" content="${esc(description)}">
${index?`<link rel="canonical" href="${url}">`:'<meta name="robots" content="noindex">'}
<meta name="theme-color" content="#0a0e14"><link rel="icon" href="/tilt.svg">
<link rel="sitemap" type="application/xml" href="/sitemap.xml">
<meta property="og:title" content="${esc(title)}"><meta property="og:description" content="${esc(description)}">
<meta property="og:site_name" content="NanthAi Tilt"><meta property="og:url" content="${url}">
<meta property="og:type" content="${route.startsWith('/guides/')?'article':'website'}">
<meta property="og:image" content="${origin}/social.png"><meta property="og:image:alt" content="Tilt on a folded iPhone Duo with a Mac above the trackpad">
<meta name="twitter:card" content="summary_large_image"><link rel="preload" href="/sans.woff2" as="font" type="font/woff2" crossorigin>
<link rel="stylesheet" href="/style.css?v=${version(read('style.css'))}">
${graph.length?`<script type="application/ld+json">${JSON.stringify(graph).replaceAll('<','\\u003c')}</script>`:''}
</head><body><a class="skip" href="#main">Skip to content</a>${header}<main id="main">${body}</main>${footer}</body></html>`)
}
const controls = [
  ['Trackpad','pad','Slide a finger to place the Mac pointer, then tap anywhere on the pad. Your hand stays clear of the link you want to click.',[['Tap','Click'],['Two-finger slide','Scroll'],['Two-finger tap','Right-click'],['Hold and slide','Drag']], 'iphone-duo-trackpad-gestures','Try the gestures'],
  ['Keyboard','type','The adaptive keyboard keeps your Mac in view as you type. Slide across the small trackpad under the keys to move the pointer mid-sentence.',[['⌘ + C','Copy'],['⌘ + V','Paste'],['Globe','Compose with iOS'],['Microphone','Dictate a draft']], 'type-and-dictate-on-mac','Explore typing'],
  ['Keys','keys','Switch to the window you need without squeezing a full Mac keyboard onto the screen. Tap a modifier and then the key you want.',[['Mission Control','See open windows'],['App Windows','Find a window in this app'],['Next Space','Switch desktops'],['Arrow keys','Move the insertion point']], 'iphone-duo-trackpad-gestures','Learn the shortcuts'],
  ['Write','write','Dictate a reply with the iPhone keyboard or Scribe. Read it back on the Duo before inserting it into the field you selected on your Mac.',[['Done','Review your text'],['Insert','Send the text to your Mac'],['Return','Press separately'],['Switch Mac','Keep a draft for each Mac']], 'type-and-dictate-on-mac','Learn about dictation']
]
const faq = [
 ['What do I need to use Tilt?','Tilt is coming to iPhone Duo with iOS 27.1 or later and Macs running macOS 15 or later. The Mac needs to be awake, unlocked and sharing. Start with both devices on the same local network.','pair-iphone-duo-with-mac'],
 ['How do I connect my Mac?','In Tilt Mac, allow screen recording and choose Pair a device. Scan the invitation with your Duo, then compare the six digits on both screens. Approve only if they match. Each device starts in view-only mode. To click and type, enable Accessibility and Allow remote control on your Mac.','pair-iphone-duo-with-mac'],
 ['Can I use Tilt away from home?','Yes, with your own Tailscale network. Pair locally first, add the Mac’s Tailscale address and test it from your phone on mobile data. Tilt requires no NanthAi account or public port forwarding.','remote-mac-with-tailscale'],
 ['Can I see a single window or a second display?','Choose a display in Mirror, or allow window sharing on your Mac and pick one window. The window selection crops the picture. Keyboard shortcuts and audio can still reach across apps. Choose Low bandwidth, Balanced or Sharp to suit your connection.','imac-mac-studio-multiple-displays'],
 ['What happens when I open the Duo flat?','In portrait, the controls stay below your Mac. Turn sideways for a full-screen desktop. Slide your finger to move the pointer, pinch to zoom or tap a text field to start typing. The camera button copies the Mac picture to the Duo clipboard.','copy-mac-screenshot-to-iphone'],
 ['Can I hear my Mac?','Sound starts muted. Allow audio in Tilt Mac and tap the speaker on the Duo to listen. Audio can include other apps and your Mac’s speakers stay on. The Duo microphone is available for dictation, not as an audio input for your Mac.','mac-audio-on-iphone-duo'],
 ['Can Tilt wake or unlock my Mac?','Tilt can wake a dark display while the Mac is awake and unlocked. It cannot wake a sleeping computer or sign in for you. Closing the setup window keeps Tilt running in the menu bar. Quitting Tilt ends sharing.','macbook-sleep-and-display-wake'],
 ['Can I connect to more than one Mac?','Pair each Mac once, then switch computers from the name above the picture. The Duo shows one Mac at a time. We’re also developing Mac-to-Mac access.','switch-between-macs'],
 ['Who can connect?','Only devices you approve can connect while sharing is on. The stream is encrypted between devices. Turn on Lock Tilt to require device authentication on the Duo, or revoke a pairing from the Mac.','remote-access-privacy']
]
const rows = slugs => slugs.map(s=>`<a class="row" href="/guides/${s}"><span>${esc(guides[s].title)}</span><span aria-hidden="true">↗</span></a>`).join('')
const desc = 'Use iPhone Duo as a remote Mac screen, keyboard and trackpad. Pair locally or reach your Mac over Tailscale. No NanthAi account required.'
page('/','Control your Mac from iPhone Duo · NanthAi Tilt',desc,`
<div class="story" data-motion="${motionVersion}">
<section class="hero">
  <div class="intro"><h1>Your Mac,<br><em>one fold away.</em></h1>
  <p>Pick a Mac on the cover. Open your iPhone Duo to see its screen, type and move the pointer.</p>
  <div class="actions"><a class="primary" href="#controls">Explore controls ↓</a><a href="${setup}">Setup guide ↗</a></div>
  <small>Coming soon for iPhone Duo and Mac</small><button class="play" hidden>Play unfolding animation ↓</button></div>
  <img class="product" loading="lazy" src="${still(40)}" width="1280" height="1280" alt="A Mac desktop on the upper half of iPhone Duo with Tilt’s trackpad below the fold">
</section>
<div class="stage" hidden>
<div class="device"><img src="${still(0)}" fetchpriority="high" width="1280" height="1280" alt="Tilt’s list of Macs on the closed iPhone Duo">
<div class="hotspots" hidden>${controls.map(([label])=>`<button tabindex="-1" aria-label="Show ${label} on Duo"></button>`).join('')}</div></div>
</div>
<section id="controls"><h2>One screen.<br><em>Four ways to work.</em></h2>
<div class="demo"><p class="try">Tap a control here or on the Duo to try it.</p>
<div class="tabs" hidden>${controls.map(([label,k])=>`<button id="tab-${k}" aria-controls="${k}">${label}</button>`).join('')}</div>
${controls.map(([label,k,body,shortcuts,slug,action])=>`<section class="mode" id="${k}"><img loading="lazy" width="1280" height="1280" src="${still(k==='pad'?40:k)}"  alt="Tilt’s ${label} controls below the Mac desktop"><div><h3>${label}</h3><p>${body}</p>
<dl>${shortcuts.map(([term,def])=>`<dt>${term}</dt><dd>${def}</dd>`).join('')}</dl>
<a class="more" href="/guides/${slug}">${action} ↗</a></div></section>`).join('')}
</div></section>
<section class="wide" id="widescreen"><div><h2>Turn sideways.<br><em>Go full screen.</em></h2>
<p>Give the whole display to your Mac. Slide to move the pointer, tap a link or pinch to read the fine print.</p>
<p>Choose one window to keep a document in focus, or switch displays to see the rest of your desk.</p>
<a class="more" href="/guides/imac-mac-studio-multiple-displays">Choose a display ↗</a></div>
<img src="${still(76)}" loading="lazy" alt="Tilt in full-screen landscape on an open iPhone Duo"></section>
</div><script src="/controls.js?v=${version(read('controls.js'))}"></script>
<section class="shortlist">${[['mac-mini-remote-access','Mac mini','Check a job running at your desk.'],['macbook-sleep-and-display-wake','MacBook','Know what happens when your Mac sleeps.'],['remote-mac-with-tailscale','Tailscale','Reach your Mac from another network.']].map(([slug,name,d])=>`<a href="/guides/${slug}" class="row"><strong>${name}</strong><span>${d}</span><span aria-hidden="true">↗</span></a>`).join('')}
<a class="row" href="/guides"><strong>All guides</strong><span>Browse all ${menu.length} Tilt guides.</span><span aria-hidden="true">↗</span></a></section>
<section id="faq"><h2>FAQ</h2>${faq.map(([q,a,s])=>`<details><summary>${q}</summary><p>${a} <a href="/guides/${s}">Read the guide ↗</a></p></details>`).join('')}</section>`,
[{'@type':'WebSite',url:origin+'/',name:'NanthAi Tilt',publisher},{'@type':'SoftwareApplication',name:'NanthAi Tilt',description:desc,url:origin+'/',applicationCategory:'UtilitiesApplication',operatingSystem:'iOS 27.1 or later, macOS 15 or later',publisher}])
page('/guides','Tilt guides for iPhone Duo and Mac · NanthAi','Pair your Mac, connect over Tailscale and learn how to control a Mac mini, MacBook or iMac from iPhone Duo.',`<div class="index"><small>Tilt · Coming soon</small><h1>Guides</h1>${['Getting started','Controls','Remote access','Troubleshooting'].map(category=>`<h2>${category}</h2>${rows(menu.filter(s=>guides[s].category===category))}`).join('')}</div>`)
for (const [slug,g] of Object.entries(guides)) {
 const route = '/guides/'+slug
 const illustration = {'switch-between-macs':'macs','imac-mac-studio-multiple-displays':'wide','iphone-duo-trackpad-gestures':'pad','type-and-dictate-on-mac':'write','copy-mac-screenshot-to-iphone':'wide','remote-mac-with-tailscale':'macs'}[slug]
 const caption = {macs:'Choose a saved Mac or open Remote access to set up Tailscale.',wide:'In landscape, the Mac fills the Duo. The toolbar stays within reach.',pad:'Slide to move the pointer. Tap to click at its current position.',write:'Review your draft on the Duo before you insert it on your Mac.'}
 const body = g.sections.map(({heading,body,steps})=>`<h2>${esc(heading)}</h2>${body.map(p=>`<p>${esc(p)}</p>`).join('')}${steps?`<ol>${steps.map(p=>`<li>${esc(p)}</li>`).join('')}</ol>`:''}`).join('')
 page(route,g.title+' · NanthAi Tilt',g.description,`<article><a class="more" href="/guides">← All guides</a><small>${esc(g.category)} · Tilt preview</small><h1>${esc(g.title)}</h1><time datetime="${date}">Updated 13 December 2026</time><p class="lead">${esc(g.intro)}</p>${illustration?`<figure><img src="/${illustration}.webp" alt="${caption[illustration]}"><figcaption>${caption[illustration]}</figcaption></figure>`:''}${body}<h2>Related guides</h2>${rows(g.related)}</article>`,
 [{'@type':'Article',headline:g.title,description:g.description,datePublished:date,dateModified:date,mainEntityOfPage:origin+route,image:origin+'/social.png',author:publisher,publisher},
 {'@type':'BreadcrumbList',itemListElement:[['Tilt','/'],['Guides','/guides'],[g.title,route]].map(([name,p],i)=>({'@type':'ListItem',position:i+1,name,item:origin+p}))}])
}
page('/privacy','Privacy · NanthAi Tilt','How Tilt handles your Mac screen, keyboard input, audio and pairing information.',`<article><small>Preview · December 2026</small><h1>Privacy in Tilt</h1>
<p class="lead">Your Mac sends its picture and optional audio to the device you paired. NanthAi doesn’t operate a relay or store your sessions.</p>
<h2>Pairing and access</h2><p>Tilt stores pairing credentials in each device’s Keychain. The Mac advertises its availability locally while sharing. Pairing starts in view-only mode. You decide which device can control your Mac and can remove a pairing at any time. Lock Tilt adds an authentication check on the Duo.</p>
<h2>Screen, sound and input</h2><p>Allowing window selection shares a list of window titles. Selecting a window limits the picture only. Keyboard shortcuts can affect other apps. Audio can include sounds from across the Mac. The screenshot button puts a copy of the current picture on your Duo clipboard.</p>
<p>Drafts stay in memory on the Duo while Tilt runs. Insert sends text to the Mac. Direct typing sends keystrokes as you type. Your chosen keyboard or dictation service can process what you enter under its own privacy policy.</p>
<h2>Networks and this website</h2><p>If you choose Tailscale, its network and relay policies apply. Tilt requires no NanthAi account. Cloudflare hosts this website and processes requests including IP addresses to serve the pages. We use no advertising cookies or analytics scripts here.</p><p>Questions? <a href="mailto:support@nanthai.tech">Contact NanthAi</a>.</p></article>`)
page('/404','Page not found · Tilt','Return to Tilt.',`<article><small>404</small><h1>Page not found</h1><a class="more" href="/">Return to Tilt →</a></article>`,[],false)
write('robots.txt',`User-agent: *\nAllow: /\nSitemap: ${origin}/sitemap.xml\n`)
write('sitemap.xml',`<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${pages.map(({url})=>`<url><loc>${url}</loc><lastmod>${date}</lastmod></url>`).join('\n')}\n</urlset>\n`)
write('llms.txt',`# NanthAi Tilt\n\n> Coming soon. ${desc} The Mac must be awake and unlocked. Mac-to-Mac control is in development.\n\n## Pages\n\n${pages.map(p=>`- [${p.title}](${p.url}) — ${p.description}`).join('\n')}\n`)
write('_headers',`https://nanthai-tilt.pages.dev/*\n  X-Robots-Tag: noindex\nhttps://:branch.nanthai-tilt.pages.dev/*\n  X-Robots-Tag: noindex\n/*\n  X-Content-Type-Options: nosniff\n  Referrer-Policy: strict-origin-when-cross-origin\n  Permissions-Policy: camera=(), microphone=(), geolocation=()\n`)
const browser = await chromium.launch()
try {
  const p=await browser.newPage({viewport:{width:1200,height:630},reducedMotion:'reduce'})
  await p.route(origin+'/**', r => r.fulfill({path:path.resolve('dist',new URL(r.request().url()).pathname.slice(1)||'index.html')})); await p.goto(origin+'/')
  await p.evaluate(()=>{document.querySelector('.story').classList.remove('moving');document.querySelector('.product').loading='eager'})
  await p.addStyleTag({content:'.actions,nav,#controls,.shortlist,#faq,footer,.stage,.wide{display:none!important}header{height:84px;border:0}.hero{height:515px;min-height:0;border:0}.intro{padding-top:0}.product{width:49%;right:0}h1{font-size:76px}'})
  await p.evaluate(()=>Promise.all([document.fonts.ready,document.querySelector('.product').decode()]))
  await p.screenshot({path:'dist/social.png'})
} finally { await browser.close() }
