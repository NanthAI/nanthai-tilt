import fs from 'node:fs'
import path from 'node:path'
import {createHash} from 'node:crypto'

export const macFile = 'NanthAi-Tilt-1.0-16.dmg'
export const macPath = '/downloads/' + macFile
export const macHash = 'edf7608da80d906c0281fd1173b3089f0b59dfd8e22f9e268302e2522fcbf836'
export const storeUrl = 'https://apps.apple.com/app/id6846857047'
export const storeLive = process.env.TILT_APP_STORE_LIVE === '1'

export function packageMac(art) {
  // Only publish the pinned DMG. The sibling Release directory also holds private material.
  const source = path.join(process.env.TILT_RELEASE || path.resolve(art, '../Release'), macFile)
  const bytes = fs.readFileSync(source)
  if (createHash('sha256').update(bytes).digest('hex') !== macHash) {
    throw Error('Unexpected Tilt Mac installer checksum. Check the signed release before publishing.')
  }
  fs.mkdirSync('dist/downloads', {recursive:true})
  fs.writeFileSync('dist'+macPath,bytes)
  fs.writeFileSync('dist/_redirects','/download/mac '+macPath+' 302\n')
}

export function storeButton(code, t, live = storeLive) {
  if (!live) return '<span class="soon">'+t.soon+'</span>'
  return '<a class="app-store" href="'+storeUrl+'"><img src="/app-store/'+code+'.svg" alt="'+t.badge+'" height="44"></a>'
}
