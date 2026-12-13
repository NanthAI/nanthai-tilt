export const languages = {
  en: { name: 'English (UK)', tag: 'en-GB', og: 'en_GB' },
  it: { name: 'Italiano', tag: 'it', og: 'it_IT' },
  fr: { name: 'Français', tag: 'fr', og: 'fr_FR' },
  de: { name: 'Deutsch', tag: 'de', og: 'de_DE' },
  ja: { name: '日本語', tag: 'ja', og: 'ja_JP' }
}

export const codes = Object.keys(languages)
export const local = (code, route) => (code === 'en' ? '' : '/' + code) + route
export const pageFile = route => route.slice(1) + (route.endsWith('/') ? 'index.html' : '.html')
