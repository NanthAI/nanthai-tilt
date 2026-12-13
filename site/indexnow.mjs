import {readFileSync} from 'node:fs'
import {setTimeout as pause} from 'node:timers/promises'

export const origin = 'https://tilt.nanthai.tech'
// Public proof of ownership, served as plain text from the root of the site.
export const key = '7d12dd269c40dccb218ff47a0c1d6aaa'

export function canonicalUrls(xml) {
  const urls = new Set()
  for (const [, loc] of xml.matchAll(/<loc>([^<]+)<\/loc>/g)) {
    const url = new URL(loc)
    if (url.origin !== origin || url.username || url.password || url.search || url.hash || url.href !== loc) {
      throw Error('Unexpected canonical URL in Tilt sitemap: ' + loc)
    }
    urls.add(loc)
  }
  if (!urls.size || urls.size > 10000) throw Error('Invalid IndexNow batch size')
  return [...urls]
}

export async function submit(sitemap, request = fetch) {
  const urlList = canonicalUrls(sitemap)
  const keyLocation = origin + '/' + key + '.txt'
  const get = async url => {
    const res = await request(url, {redirect:'error', signal:AbortSignal.timeout(15000)})
    if (!res.ok) throw Error(url + ' returned HTTP ' + res.status)
    return res.text()
  }
  const [liveKey, liveMap] = await Promise.all([get(keyLocation), get(origin + '/sitemap.xml')])
  if (liveKey.trim() !== key || liveMap !== sitemap) throw Error('Production key or sitemap does not match this build')
  const response = await request('https://api.indexnow.org/indexnow', {
    method:'POST', redirect:'error', signal:AbortSignal.timeout(20000),
    headers:{'Content-Type':'application/json; charset=utf-8'},
    body:JSON.stringify({host:new URL(origin).hostname, key, keyLocation, urlList})
  })
  if (![200,202].includes(response.status)) throw Error('IndexNow returned HTTP ' + response.status)
  return {status:response.status, count:urlList.length}
}

if (import.meta.main) {
  const sitemap = readFileSync('dist/sitemap.xml','utf8')
  // Allow Cloudflare to switch the production domain before the first request.
  await pause(3000)
  const {status,count} = await submit(sitemap)
  console.log('IndexNow received ' + count + ' URLs (HTTP ' + status + ').')
}
