const demo = document.querySelector('.demo')
const tabs = demo.querySelector('.tabs')
const buttons = [...tabs.children]
const panels = [...demo.querySelectorAll('.mode')]
function show(index) {
  buttons.forEach((tab,i) => {
    tab.setAttribute('aria-selected', String(i === index))
    tab.tabIndex = i === index ? 0 : -1
    panels[i].hidden = i !== index
  })
}
tabs.setAttribute('role','tablist')
tabs.setAttribute('aria-label','Tilt controls')
buttons.forEach((tab,i) => {
  tab.setAttribute('role','tab')
  panels[i].setAttribute('role','tabpanel')
  panels[i].setAttribute('aria-labelledby', tab.id)
  panels[i].tabIndex = 0
  tab.addEventListener('click', () => show(i))
  tab.addEventListener('keydown', event => {
    const n = buttons.length
    const index = {ArrowLeft:(i+n-1)%n, ArrowRight:(i+1)%n, Home:0, End:n-1}[event.key]
    if (index === undefined) return
    event.preventDefault()
    show(index)
    buttons[index].focus()
  })
})
show(0)
tabs.hidden = false
demo.classList.add('active')

// Each still and every intermediate hinge angle comes from the same ButterKit model.
const story = document.querySelector('.story')
const stage = story.querySelector('.stage')
const device = stage.querySelector('img')
const hotspots = stage.querySelector('.hotspots')
const chapter = document.querySelector('#controls')
const wide = document.querySelector('#widescreen')
const motion = matchMedia("(prefers-reduced-motion: reduce)")
const compact = matchMedia('(max-width:740px) and (min-height:641px), (max-width:740px) and (aspect-ratio < 5/4)')
const play = story.querySelector('.play')
const stills = [device,...panels.map(p=>p.querySelector('img')),wide.querySelector('img')]
const images = new Map([[0,device.src],[40,stills[1].src],[76,stills[5].src]])
const bundles = new Map()
let frame = 0, requested = false, lastTime = 0

// One request per movement. The stops and tab views are ordinary independent
// images, so a slow or failed transition never takes the controls away.
function prepare(name) {
  if (bundles.has(name)) return
  bundles.set(name,'loading')
  fetch('/motion/'+name+'.json?v='+story.dataset.motion)
    .then(response=>{
      if(!response.ok) throw Error('Unavailable animation')
      return response.json()
    })
    .then(data=>{
      for(const [id,bytes] of Object.entries(data)) images.set(+id,'data:image/webp;base64,'+bytes)
      bundles.set(name,'ready')
    })
    .catch(()=>bundles.set(name,'failed'))
    .finally(schedule)
}

function schedule() {
  if(requested || !story.classList.contains('moving')) return
  requested = true
  requestAnimationFrame(update)
}
function ease(progress) {
  const x = Math.min(1,Math.max(0,progress))
  return x*x*(3-2*x)
}
function update(now) {
  requested = false
  if(!story.classList.contains('moving'))return
  const first = chapter.getBoundingClientRect()
  const last = wide.getBoundingClientRect()
  const height = window.innerHeight
  const small = compact.matches
  const a = small ? (height*1.31-first.top)/(height*.83) : (height*.99-first.top)/(height*.72)
  const b = small ? (height*.92-last.top)/(height*.45) : (height*.79-last.top)/(height*.63)
  const target = Math.round(40*ease(a)+36*ease(b))
  if(target >= 18 || frame >= 18) prepare('turn')
  // A fast swipe or an anchor jump can cross a chapter in one paint.
  // Catch up over several paints without ever changing native scroll position.
  const step = Math.min(2,Math.max(1,Math.round((now-lastTime)/16)))
  lastTime = now
  if(frame !== target) {
    const next = frame + Math.sign(target-frame)*Math.min(step,Math.abs(target-frame))
    const pack = next<40?'open':'turn'
    if(images.has(next)) frame = next
    else if(bundles.get(pack)==='failed') frame = target<20?0:target<58?40:76
    else return
    if(frame !== target && images.has(next))schedule()
  }
  const active = buttons.findIndex(t=>t.getAttribute('aria-selected')==='true')
  const src = frame===40 ? stills[active+1].src : images.get(frame)
  if(device.src!==src) device.src = src
  hotspots.hidden = frame!==40
  device.alt = frame < 21 ? 'Choose a Mac on the iPhone Duo cover' :
    frame < 64 ? 'Tilt in laptop mode with '+(frame===40?buttons[active].textContent:'Trackpad') : 'Tilt in landscape with the Mac desktop filling the display'
}
function enable(on) {
  story.classList.toggle('moving',on)
  stage.hidden = !on
  play.hidden = on
  story.querySelector('a.primary').textContent = on ? 'Scroll to unfold ↓' : 'Explore controls ↓'
  if(on){
    prepare('open')
    for (const el of stills.slice(1)) el.loading = 'eager'
    schedule()
  }
}
for (const [i,hit] of [...hotspots.children].entries()){
  hit.addEventListener('click',()=>{ show(i);schedule() })
}
tabs.addEventListener('click',schedule)
tabs.addEventListener('keydown',schedule)
play.addEventListener('click',()=>{
  enable(true)
  chapter.scrollIntoView({behavior:'smooth'})
})
const syncPreference = () => enable(!motion.matches && !navigator.connection?.saveData)
motion.addEventListener('change',syncPreference)
window.addEventListener('resize',schedule)
window.addEventListener('scroll',schedule,{passive:true})
window.addEventListener('pageshow',schedule)
document.fonts.ready.then(schedule)
syncPreference()
