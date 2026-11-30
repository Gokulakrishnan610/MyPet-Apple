const { chromium } = require('playwright-core');
const { lookup } = require('node:dns/promises');
const { isIP } = require('node:net');

function publicURL(input) {
  try {
    const url = new URL(input);
    const host = url.hostname.replace(/\.$/, '');
    if (!['https:', 'http:'].includes(url.protocol) || url.username || url.password ||
        (url.port && !['80', '443'].includes(url.port)) || !host.includes('.') || isIP(host) ||
        /\.(?:local|localhost|internal|home|lan)$/i.test(host)) return null;
    return url;
  } catch {
    return null;
  }
}

function publicIP(address) {
  if (isIP(address) === 6) return /^[23]/i.test(address);
  const [first, second] = address.split('.').map(Number);
  return first > 0 && first < 224 && ![10, 127].includes(first) &&
    !(first === 100 && second >= 64 && second <= 127) &&
    !(first === 169 && second === 254) &&
    !(first === 172 && second >= 16 && second <= 31) &&
    !(first === 192 && [0, 168].includes(second)) &&
    !(first === 198 && [18, 19].includes(second));
}

async function protect(context) {
  const hosts = new Map();
  async function allowed(url) {
    if (!url) return false;
    if (!hosts.has(url.hostname)) {
      hosts.set(url.hostname, lookup(url.hostname, { all: true })
        .then(addresses => addresses.length > 0 && addresses.every(({ address }) => publicIP(address)))
        .catch(() => false));
    }
    return hosts.get(url.hostname);
  }
  await context.route('**/*', async route => {
    if (route.request().resourceType() !== 'document') return route.abort();
    let url = publicURL(route.request().url());
    try {
      for (let redirects = 0; redirects < 4 && await allowed(url); redirects++) {
        const response = await route.fetch({ url: url.href, maxRedirects: 0, timeout: 7000 });
        const location = response.headers().location;
        if (response.status() < 300 || response.status() >= 400 || !location) {
          return await route.fulfill({ response });
        }
        await response.dispose();
        url = publicURL(new URL(location, url));
      }
    } catch {
      // A refused, timed out, or unsafe navigation stays isolated from the user's browser.
    }
    return route.abort();
  });
  await context.routeWebSocket('**/*', socket => socket.close());
}

async function open(page, url) {
  const response = await page.goto(url.href, { waitUntil: 'domcontentloaded', timeout: 8000 });
  if (!response?.ok()) throw new Error(`The website returned HTTP ${response?.status() ?? 'unknown'}.`);
  return response;
}

async function search(page, query) {
  const address = new URL('https://www.bing.com/search?format=rss&mkt=en-US&setlang=en-US');
  address.searchParams.set('q', query);
  const response = await open(page, address);
  const rows = await page.evaluate(xml => {
    const feed = new DOMParser().parseFromString(xml, 'application/xml');
    const value = (item, key, limit) => item.querySelector(key)?.textContent.trim().slice(0, limit) || '';
    return [...feed.querySelectorAll('item')].slice(0, 12).map(item => ({
      url: value(item, 'link', 1200),
      title: value(item, 'title', 180),
      snippet: value(item, 'description', 230),
    }));
  }, await response.text());

  const results = [];
  const seen = new Set();
  for (const row of rows) {
    const url = publicURL(row.url);
    if (!url || !row.title || seen.has(url.href) || url.href.length > 1500) continue;
    seen.add(url.href);
    results.push({ ...row, url: url.href });
    if (results.length === 8) break;
  }
  if (!results.length) throw new Error('The public search feed returned no usable results.');
  return results;
}

async function read(page, address, query) {
  await open(page, address);
  const body = await page.evaluate(() => {
    const main = document.querySelector('main, [role="main"], article') || document.body;
    const paragraphs = [...main.querySelectorAll('h1, h2, h3, p, li, tr, dd')].slice(0, 150);
    return (paragraphs.length ? paragraphs.map(element => element.innerText) : main.innerText.split('\n'))
      .map(text => text.trim()).filter(text => text.length > 15).slice(0, 90);
  });
  const words = [...new Set((query.toLowerCase().match(/[\p{L}\p{N}]{3,}/gu) || []))].slice(0, 12);
  const ranked = body.map((text, index) => ({
    text, index,
    score: words.filter(word => text.toLowerCase().includes(word)).length,
  })).sort((a, b) => b.score - a.score || a.index - b.index);
  const final = publicURL(page.url());
  if (!final) throw new Error('The page redirected outside public websites.');
  return {
    url: final.href,
    title: (await page.title()).slice(0, 220),
    excerpt: ranked.slice(0, 7).sort((a, b) => a.index - b.index).map(row => row.text).join('\n').slice(0, 950),
  };
}

async function run() {
  const [operation, value, query = ''] = process.argv.slice(2);
  const address = operation === 'read' ? publicURL(value) : null;
  if (!(operation === 'search' && value?.trim() && value.length <= 500) && !address) {
    throw new Error('Provide a public website URL or a search query.');
  }
  const browser = await chromium.launch({ channel: 'chrome', headless: true, chromiumSandbox: true, timeout: 7000 });
  try {
    const context = await browser.newContext({ acceptDownloads: false, serviceWorkers: 'block', javaScriptEnabled: false });
    await protect(context);
    const page = await context.newPage();
    if (address) return [await read(page, address, query)];
    return await search(page, value);
  } finally {
    await browser.close();
  }
}

run().then(results => process.stdout.write(JSON.stringify({ results }))).catch(error => {
  process.stdout.write(JSON.stringify({ error: String(error.message).split('\n')[0].slice(0, 250) }));
});
