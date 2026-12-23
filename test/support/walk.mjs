// What the walks that run in any browser and size share: sign in and collect
// checks, HTTP and script errors, screenshots and downloads.
import { createRequire } from 'node:module';
import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

const require = createRequire(execSync('npm root -g').toString().trim() + '/');
const playwright = require('playwright');

export const BASE = process.env.RMP_URL || 'http://127.0.0.1:3000';
const OUT = process.env.RMP_E2E_OUT || 'docs/e2e';
const PASSWORD = process.env.RMP_USER_PASSWORD || process.env.RMP_ADMIN_PASSWORD || 'Redmine7Test!';
const BROWSER = process.env.RMP_BROWSER || 'chromium';
const WIDTH = Number(process.env.RMP_WIDTH || 1366);
const LABEL = `${process.env.RMP_LABEL || path.basename(process.argv[1], '.mjs')}-${BROWSER}-${WIDTH}`;

fs.mkdirSync(OUT, { recursive: true });
const browser = await playwright[BROWSER].launch();
const problems = [];
export let page, user;
let checks = 0;

export function expect(what, actual, wanted) {
  checks += 1;
  const [a, w] = [JSON.stringify(actual), JSON.stringify(wanted)];
  if (a !== w) problems.push(`${user}: ${what}: ${a}, expected ${w}`);
}

export async function shot(name) {
  await page.waitForLoadState('load');
  await page.screenshot({ path: path.join(OUT, `${LABEL}-${user}-${name}.png`), fullPage: false });
}

export async function login(name) {
  if (page) await page.context().close();
  user = name;
  const context = await browser.newContext({
    viewport: { width: WIDTH, height: 900 }, colorScheme: process.env.RMP_SCHEME || 'light', acceptDownloads: true });
  page = await context.newPage();
  page.on('pageerror', e => problems.push(`${name}: JS ${e.message.split('\n')[0]} on ${page.url()}`));
  page.on('console', m => { if (m.type() === 'error') problems.push(`${name}: console ${m.text().split('\n')[0]} on ${page.url()}`); });
  page.on('response', r => { if (r.status() >= 400) problems.push(`${name}: HTTP ${r.status()} ${r.url()}`); });
  await page.goto(BASE + '/');
  await follow(page.locator('a.login'));
  await page.fill('#username', name);
  await page.fill('#password', PASSWORD);
  await page.click('#login-submit');
  await page.locator('a.logout').waitFor({ state: 'attached' });
}

// Clicks a menu or sidebar link, through the menu button on a narrow screen.
export async function follow(link) {
  const visible = link.filter({ visible: true });
  await link.first().waitFor({ state: 'attached' });
  if (!await visible.count()) await page.click('.mobile-toggle-button');
  // tabs that do not fit are behind the arrow at the end of the menu
  const arrow = page.locator('#main-menu .tab-right:not(.disabled)').filter({ visible: true });
  for (let i = 0; i < 40 && await arrow.count(); i += 1) {
    if (await visible.first().click({ trial: true, timeout: 700 }).then(() => true, () => false)) break;
    await arrow.click();
  }
  await visible.first().click();
  await page.waitForLoadState('load');
}

export async function save(action) {
  const [download] = await Promise.all([page.waitForEvent('download'), action()]);
  return fs.readFileSync(await download.path());
}

export function csv(buffer) {
  const text = buffer.toString('utf8').replace(/^\uFEFF/, '').replace(/\n?$/, '\n');
  const separator = /^[^\n]*;/.test(text) ? ';' : ',';
  const rows = [[]];
  let field = '', quoted = false;
  for (let i = 0; i < text.length; i += 1) {
    const c = text[i];
    if (quoted) {
      if (c !== '"') field += c;
      else if (text[i + 1] === '"') { field += c; i += 1; } else quoted = false;
    } else if (c === '"') quoted = true;
    else if (c === separator || c === '\n') { rows.at(-1).push(field); field = ''; if (c === '\n') rows.push([]); } else field += c;
  }
  return rows.filter(r => r.length);
}

export async function finish() {
  await browser.close();
  console.log(`${LABEL}: ${checks} checks, ${problems.length} problem(s)`);
  problems.forEach(p => console.log(`  - ${p}`));
  process.exit(problems.length ? 1 : 0);
}
