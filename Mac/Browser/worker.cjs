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

const STORES = {
  'amazon.in': q => `https://www.amazon.in/s?k=${encodeURIComponent(q)}`,
  'amazon.com': q => `https://www.amazon.com/s?k=${encodeURIComponent(q)}`,
  'amazon.co.uk': q => `https://www.amazon.co.uk/s?k=${encodeURIComponent(q)}`,
  'flipkart.com': q => `https://www.flipkart.com/search?q=${encodeURIComponent(q)}`,
};

// Store pages load as a normal browser visit (stores reject re-fetched pages), but only for that store's own
// address. Scripts, images, other sites and websockets stay blocked.
async function storeOnly(context, store) {
  const allowed = host => host === store || host === 'www.' + store;
  await context.route('**/*', route => {
    const request = route.request();
    let host = '';
    try { host = new URL(request.url()).hostname; } catch {}
    return request.resourceType() === 'document' && request.url().startsWith('https://') && allowed(host)
      ? route.continue() : route.abort();
  });
  await context.routeWebSocket('**/*', socket => socket.close());
}

// Stores often redirect or re-render once after load; reading during that throws, so wait and read again.
async function settledEvaluate(page, fn, arg) {
  for (let attempt = 0; ; attempt++) {
    try { return await page.evaluate(fn, arg); }
    catch (error) {
      if (attempt >= 2 || !/Execution context was destroyed|navigation/i.test(error.message)) throw error;
      await page.waitForLoadState('domcontentloaded', { timeout: 8000 }).catch(() => {});
      await page.waitForTimeout(800);
    }
  }
}

// Reads product names, prices and ratings from a store's public search page. Nothing is bought or added to a cart.
async function shop(page, query, store) {
  const host = store.replace(/^www\./, '');
  try {
    await open(page, new URL(STORES[host](query)));
  } catch (error) {
    // Stores sometimes answer 503 to a burst of visits. Wait briefly and try once more.
    if (!/HTTP 503/.test(error.message)) throw error;
    await page.waitForTimeout(2500);
    try { await open(page, new URL(STORES[host](query))); }
    catch { throw new Error(`STORE_BUSY: ${host} is limiting visits right now.`); }
  }
  if (new URL(page.url()).hostname.replace(/^www\./, '') !== host) throw new Error(`${host} redirected somewhere else, so NOVA stopped.`);
  const amazon = host.startsWith('amazon');
  try {
    await page.waitForSelector(amazon ? '[data-component-type="s-search-result"]' : 'a[href*="/p/itm"]', { timeout: 6000 });
  } catch {
    const text = await settledEvaluate(page, () => document.body?.innerText || '');
    if (/rush hour|service unavailable|try again in a short while/i.test(text)) {
      throw new Error(`STORE_BUSY: ${host} is limiting visits right now.`);
    }
    if (/captcha|not a robot|automated access|unusual traffic/i.test(text) || !text.trim()) {
      throw new Error(`STORE_BUSY: ${host} asked for a robot check, so NOVA stopped.`);
    }
    throw new Error(`${host} did not show any products for that search.`);
  }
  const rows = await settledEvaluate(page, ({ amazon, host }) => {
    const out = [];
    if (amazon) {
      for (const card of document.querySelectorAll('[data-component-type="s-search-result"]')) {
        const asin = card.getAttribute('data-asin');
        const recipe = card.querySelector('[data-cy="title-recipe"]')?.innerText || '';
        const sponsored = /Sponsored/i.test(recipe) || !!card.querySelector('.puis-sponsored-label-text');
        const heads = [...card.querySelectorAll('h2')].map(h => h.innerText.trim()).filter(Boolean);
        const title = (heads.length ? heads.join(' ') : recipe)
          .split('\n').map(s => s.trim())
          .filter(s => s && !/^Sponsored$|seeing this ad|Let us know/i.test(s)).join(' ');
        const price = card.querySelector('.a-price:not(.a-text-price) .a-offscreen')?.textContent?.trim();
        const rating = card.querySelector('.a-icon-alt')?.textContent?.match(/[0-9.]+/)?.[0];
        if (asin && title && price) out.push({ title: title.slice(0, 160), price, rating, sponsored, url: `https://www.${host}/dp/${asin}` });
        if (out.length >= 16) break;
      }
    } else {
      const seen = new Set();
      for (const a of document.querySelectorAll('a[href*="/p/itm"]')) {
        const href = a.getAttribute('href').split('?')[0];
        if (seen.has(href)) continue;
        let card = a;
        for (let i = 0; i < 6 && card.parentElement && !/₹/.test(card.innerText); i++) card = card.parentElement;
        const lines = card.innerText.split('\n').map(s => s.trim()).filter(Boolean);
        const price = lines.find(l => /^₹[0-9,]+$/.test(l));
        const title = a.getAttribute('title') || lines.find(l => l.length > 12 && !/₹|% ?off|ratings?|reviews?/i.test(l));
        const rating = lines.find(l => /^[0-5](\.[0-9])?$/.test(l));
        if (price && title && !out.some(row => row.title.slice(0, 45) === title.slice(0, 45) && row.price === price)) { seen.add(href); out.push({ title: title.slice(0, 160), price, rating, sponsored: false, url: 'https://www.flipkart.com' + href }); }
        if (out.length >= 16) break;
      }
    }
    return out;
  }, { amazon, host });
  // Prefer listings that actually match the words the user asked for, and real results over adverts.
  const words = [...new Set((query.toLowerCase().match(/[\p{L}\p{N}]{2,}/gu) || []))];
  const score = row => words.filter(word => row.title.toLowerCase().includes(word)).length / Math.max(1, words.length);
  const ranked = rows.map(row => ({ ...row, match: score(row) }))
    .filter(row => row.match >= 0.5)
    .sort((a, b) => (a.sponsored - b.sponsored) || (b.match - a.match));
  if (!ranked.length) throw new Error(`No ${host} listing clearly matched “${query}”. Try the exact product name.`);
  return ranked.slice(0, 6).map(row => ({
    url: row.url, title: row.title, store: host, price: row.price,
    rating: row.rating || undefined, snippet: row.sponsored ? 'Sponsored' : undefined,
  }));
}

// --- Full-Chromium browsing with ad/tracker blocking ---

const AD_HOSTS = new Set([
  'doubleclick.net', 'googlesyndication.com', 'googleadservices.com',
  'google-analytics.com', 'googletagmanager.com', 'facebook.net',
  'analytics.google.com', 'adservice.google.com', 'amazon-adsystem.com',
  'ads-twitter.com', 'ads.linkedin.com', 'adsrvr.org',
  'rubiconproject.com', 'pubmatic.com', 'criteo.com', 'outbrain.com',
  'taboola.com', 'moatads.com', 'scorecardresearch.com', 'smartadserver.com',
  'adsymptotic.com', 'adnxs.com', 'serving-sys.com', 'bidswitch.net',
]);

function isAdHost(hostname) {
  const h = hostname.replace(/^www\./, '');
  if (AD_HOSTS.has(h)) return true;
  for (const ad of AD_HOSTS) if (h.endsWith('.' + ad)) return true;
  return false;
}

async function browseProtect(context) {
  await context.route('**/*', async route => {
    const url = new URL(route.request().url());
    if (isAdHost(url.hostname)) return route.abort();
    // Block heavy resources the agent doesn't need
    const type = route.request().resourceType();
    if (['media', 'font', 'websocket', 'manifest', 'eventsource'].includes(type)) return route.abort();
    // For non-document requests on a different host, let images through but block scripts from ad networks
    return route.continue();
  });
  await context.routeWebSocket('**/*', socket => socket.close());
}

async function browse(page, url, query) {
  await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 15000 });
  return page.evaluate((q) => {
    const main = document.querySelector('main, [role="main"], article') || document.body;
    const text = main.innerText.slice(0, 10000);
    const links = [...document.querySelectorAll('a[href]')].slice(0, 40)
      .map(a => ({ text: a.innerText.trim().slice(0, 120), href: a.href }))
      .filter(l => l.text && l.href.startsWith('http'));
    const forms = [...document.querySelectorAll('input, select, textarea, button[type="submit"]')].slice(0, 25).map(el => ({
      tag: el.tagName.toLowerCase(),
      type: el.type || '', name: el.name || el.id || '',
      placeholder: el.placeholder || '', label: el.getAttribute('aria-label') || '',
      isPassword: el.type === 'password' || /password|one-time-code|cc-number|cc-csc/i.test(el.autocomplete || ''),
    }));
    return {
      url: location.href, title: document.title,
      text, links: links.slice(0, 20), forms,
    };
  }, query || '');
}

async function run() {
  const [operation, value, query = ''] = process.argv.slice(2);
  const address = operation === 'read' ? publicURL(value) : (operation === 'browse' ? value : null);
  const store = operation === 'shop' ? query.replace(/^www\./, '') : null;
  if (operation === 'shop' && !(STORES[store] && value?.trim() && value.length <= 200)) {
    throw new Error('Name a product and one of: ' + Object.keys(STORES).join(', ') + '.');
  }
  if (operation === 'browse') {
    if (!value?.startsWith('http')) throw new Error('Provide a full URL starting with http(s)://.');
    const browser = await chromium.launch({ channel: 'chrome', headless: true, chromiumSandbox: true, timeout: 25000 });
    try {
      const context = await browser.newContext({
        acceptDownloads: false, serviceWorkers: 'block', javaScriptEnabled: true,
        locale: 'en-US',
        userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
      });
      await browseProtect(context);
      const page = await context.newPage();
      return [await browse(page, value, query)];
    } finally { await browser.close(); }
  }
  if (!(['search', 'shop'].includes(operation) && value?.trim() && value.length <= 500) && !address) {
    throw new Error('Provide a public website URL or a search query.');
  }
  const browser = await chromium.launch({ channel: 'chrome', headless: true, chromiumSandbox: true, timeout: 25000 });
  try {
    const context = await browser.newContext({
      // Store pages need their own inline scripts to finish; scripts from other files and sites stay blocked.
      acceptDownloads: false, serviceWorkers: 'block', javaScriptEnabled: !!store,
      locale: store === 'amazon.in' || store === 'flipkart.com' ? 'en-IN' : 'en-US',
      userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    });
    if (store) await storeOnly(context, store); else await protect(context);
    const page = await context.newPage();
    if (store) return await shop(page, value, store);
    if (address) return [await read(page, address, query)];
    return await search(page, value);
  } finally {
    await browser.close();
  }
}

run().then(results => process.stdout.write(JSON.stringify({ results }))).catch(error => {
  process.stdout.write(JSON.stringify({ error: String(error.message).split('\n')[0].slice(0, 250) }));
});
