import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';

const source = readFileSync(new URL('../website/site.js', import.meta.url), 'utf8');
const html = readFileSync(new URL('../website/index.html', import.meta.url), 'utf8');
function element(dataset = {}) {
  return { dataset, attributes: {}, handlers: {}, textContent: '',
    setAttribute(name, value) { this.attributes[name] = value; },
    addEventListener(name, callback) { this.handlers[name] = callback; }, focus() { this.focused = true; }
  };
}
async function render(response, reject = false) {
  const ids = Object.fromEntries(['language', 'theme-image', 'theme-panel', 'release-note', 'setup-link'].map(id => [id, element()]));
  const links = [element(), element()];
  const labels = [element(), element()];
  const tabs = [...html.matchAll(/data-theme="([^"]+)"/g)].map(match => element({ theme: match[1] }));
  const translated = [...html.matchAll(/data-i18n="([^"]+)"/g)].map(match => element({ i18n: match[1] }));
  const context = {
    navigator: { language: 'en-US' }, URL, AbortSignal,
    localStorage: { getItem() { return null; }, setItem() {} },
    document: { documentElement: {}, getElementById(id) { return ids[id]; },
      querySelectorAll(selector) { return ({ '[data-i18n]': translated, '[data-release-link]': links, '[data-release-cta]': labels, '[data-theme]': tabs })[selector]; } },
    fetch: async url => {
      assert.equal(url, 'https://api.github.com/repos/prodject/Finderium/releases/latest');
      if (reject) throw new Error('Offline');
      return { status: response.status, ok: response.status === 200, json: async () => response.data };
    }
  };
  vm.runInNewContext(source, context);
  await new Promise(setImmediate);
  assert.ok(translated.every(node => node.textContent.length > 0), 'Every English translation should exist');
  return { ids, links, labels, tabs, context, translated };
}
const repository = 'https://github.com/prodject/Finderium';
const empty = await render({ status: 404 });
assert.ok(empty.links.every(link => link.href === `${repository}/releases`));
assert.equal(empty.labels[0].textContent, 'View releases');
empty.ids.language.handlers.click();
assert.equal(empty.context.document.documentElement.lang, 'ru');
assert.equal(empty.labels[0].textContent, 'Перейти к релизам');
assert.ok(empty.translated.every(node => node.textContent.length > 0), 'Every Russian translation should exist');
empty.tabs[1].handlers.click();
assert.equal(empty.ids['theme-image'].src, 'assets/Combine-themes.png');
assert.equal(empty.ids['theme-panel'].attributes['aria-labelledby'], 'tab-combine');
empty.tabs[1].handlers.keydown({ key: 'ArrowRight', preventDefault() {} });
assert.equal(empty.ids['theme-image'].src, 'assets/theme/Glacier.png');
assert.equal(empty.tabs[2].attributes['aria-selected'], 'true');

for (const tab of empty.tabs.slice(2)) {
  tab.handlers.click();
  assert.ok(empty.ids['theme-image'].src.startsWith('assets/theme/'));
  assert.ok(empty.ids['theme-image'].alt.includes('Finderium'));
}

const data = { tag_name: 'Release-1.34.1', html_url: `${repository}/releases/tag/v1.34.1`, draft: false, prerelease: false,
  assets: [{ name: 'Finderium-1.34.1.dmg', browser_download_url: `${repository}/releases/download/v1.34.1/Finderium-1.34.1.dmg` }] };
const release = await render({ status: 200, data });
assert.equal(release.links[0].href, data.assets[0].browser_download_url);
assert.ok(release.ids['release-note'].textContent.includes('1.34.1'));
const unsafe = await render({ status: 200, data: { ...data, assets: [{ name: 'Finderium-1.34.1.dmg', browser_download_url: 'https://example.com/unsafe.dmg' }] } });
assert.equal(unsafe.links[0].href, data.html_url);
const offline = await render(null, true);
assert.equal(offline.links[0].href, `${repository}/releases/latest`);
console.log('PASS: no-release fallback, latest DMG, safe release URLs, offline fallback, EN/RU and keyboard-accessible gallery');
