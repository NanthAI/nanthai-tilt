# Tilt product site

Run from this directory with Node 24. The static build uses local copies of the fonts, renders the social card with Chromium and writes the site to `dist/`. No application screens or wire credentials belong in Git.

```sh
npm ci --legacy-peer-deps
npx playwright install chromium
npm test
```

The default artwork folder is `~/Desktop/NanthAI/Tilt/Website`. Set `TILT_ART` to its absolute path on a different machine. It should contain the six ordered, undecorated ButterKit App Store exports at 2007 × 2853. The sibling folder `Motion` holds WebP frames 0 to 76, plus type, keys and write. The camera path is saved in `Website/poses.json`. The `Captures` directory contains offscreen SwiftUI captures with fictional desktop content. The companion `Artwork/Source/shoot.sh` takes an absolute repo path and a new output path. It stages a disposable Catalyst app on the Mac and never requires a simulator.

The moving hero follows native scroll. Cover, laptop and landscape rest at frames 0, 40 and 76. The four controls change the laptop view in place. Both landscape and portrait support scrolling. Reduced motion and data saver use static product images with an explicit play option. The build packs intermediate WebPs into two versioned JSON files, one per movement. Without JavaScript all four examples remain readable. Set `TILT_QA` to an existing temporary directory to retain screenshots during tests. The test harness maps public URLs directly to local files.

## Languages and artwork

The English pages use British spelling and a global `en` language tag. They keep their original URLs and serve as the `x-default` fallback. Italian, French, German and Japanese pages use `/it/`, `/fr/`, `/de/` and `/ja/`. The language picker links to the same page without JavaScript. Each language has a social card, a 404 page and an `llms.txt`. The shared sitemap and page headers list all equivalents.

Edit shared page copy in `locales/<code>.json`. English articles in `guides/` define slugs, categories and related links. Each translation in `guides/<code>/` supplies the title, description, introduction and complete sections. The build checks all languages for missing copy, mismatched paragraphs and missing template variables.

For each translation, put the six ordered PNGs in `Website/<code>/` and the 80 WebPs in `Motion/<code>/`. Omit either folder to reuse the corresponding English assets. If a translated folder is present the build expects a complete set. The browser tests exercise equivalent links, translated controls and the no-JavaScript picker in every language.

## Publish

Run `npm run deploy` with an authenticated Cloudflare account from a clean checkout. This tests the site, deploys to the production Pages project, then compares the public IndexNow key and sitemap with the build before submitting only the canonical URLs. Local tests use a simulated submission and previews do not notify search engines. If Cloudflare is still propagating the release or IndexNow fails, retry `npm run indexnow` against the same build without redeploying. Verify the production URL at https://tilt.nanthai.tech/, the canonical URLs in /sitemap.xml and the sitemap line in /robots.txt. Preview hostnames should carry the noindex header. Search Console already has this sitemap under the nanthai.tech domain property.

## Downloads

Place the notarised Mac disk image in `~/Desktop/NanthAI/Tilt/Release` or set `TILT_RELEASE` to its directory. Check Gatekeeper and the stapled ticket before updating the filename and SHA-256 in `release.mjs`. The build copies that one file and fails on a checksum mismatch. Keep release binaries outside Git. The permanent link `https://tilt.nanthai.tech/download/mac` redirects to the current versioned image.

The iPhone release defaults to coming soon. Once the public listing at <https://apps.apple.com/app/id6846857047> works, run `TILT_APP_STORE_LIVE=1 npm run deploy`. Keep the flag enabled on subsequent builds. The original badges in `assets/app-store/` come from [Apple Marketing Tools](https://toolbox.marketingtools.apple.com/) in en-us (US/UK), it-it, fr-fr, de-de and ja-jp. Use the black download badge only when the app is available.
