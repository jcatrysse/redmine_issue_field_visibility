// Exports and totals of an issue list over projects where the user has
// different roles (data: seed.rb, users mixed and mixed-nl). Walks from the
// project list to the saved query, the CSV dialog, the PDF, the Atom feed, the
// issue page and My page; to-do lists too where that plugin is installed.
// Runs in any browser and size: RMP_BROWSER, RMP_WIDTH, RMP_SCHEME=dark,
// RMP_LABEL (prefix of the screenshots), next to what .codex/e2e.sh sets.
import { createRequire } from 'node:module';
import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';

const require = createRequire(execSync('npm root -g').toString().trim() + '/');
const playwright = require('playwright');

const BASE = process.env.RMP_URL || 'http://127.0.0.1:3000';
const OUT = process.env.RMP_E2E_OUT || 'docs/e2e';
const PASSWORD = process.env.RMP_USER_PASSWORD || process.env.RMP_ADMIN_PASSWORD || 'Redmine7Test!';
const BROWSER = process.env.RMP_BROWSER || 'chromium';
const WIDTH = Number(process.env.RMP_WIDTH || 1366);
const LABEL = `${process.env.RMP_LABEL || 'issue-exports'}-${BROWSER}-${WIDTH}`;
const QUERY = 'E2E exports';

fs.mkdirSync(OUT, { recursive: true });
const browser = await playwright[BROWSER].launch();
const problems = [];
let page, user;
let checks = 0;

function expect(what, actual, wanted) {
  checks += 1;
  const [a, w] = [JSON.stringify(actual), JSON.stringify(wanted)];
  if (a !== w) problems.push(`${user}: ${what}: ${a}, expected ${w}`);
}

async function shot(name) {
  await page.waitForLoadState('load');
  await page.screenshot({ path: path.join(OUT, `${LABEL}-${user}-${name}.png`), fullPage: false });
}

async function login(name) {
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
async function follow(link) {
  const visible = link.filter({ visible: true });
  await link.first().waitFor({ state: 'attached' });
  if (!await visible.count()) await page.click('.mobile-toggle-button');
  await visible.first().click();
  await page.waitForLoadState('load');
}

async function openQuery(name) {
  await follow(page.locator('a.projects'));
  await follow(page.locator('#main-menu a.issues, .flyout-menu a.issues'));
  await follow(page.locator('ul.queries a', { hasText: new RegExp(`^${name}$`) }));
  expect('page title', await page.locator('#content h2').first().innerText(), name);
}

async function save(action) {
  const [download] = await Promise.all([page.waitForEvent('download'), action()]);
  return fs.readFileSync(await download.path());
}

function csv(buffer) {
  const text = buffer.toString('utf8').replace(/^\uFEFF/, '');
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

// Every value of the rows below, and only those, may be missing in an export.
const SECRET = ['Leaver', 'E2E category', '2031', '12.5', '12,5'];

async function exportCsv({ all = false } = {}) {
  await page.locator('.other-formats a.csv').click();
  const dialog = page.locator('#csv-export-form');
  await dialog.waitFor({ state: 'visible' });
  if (all) {
    await dialog.locator('input[value=all_inline]').check();
    const description = dialog.locator('input[value=description]');
    if (await description.count()) await description.check();
  }
  await dialog.locator('select[name=encoding]').selectOption('UTF-8');
  await shot(all ? 'csv-dialog-all' : 'csv-dialog');
  const data = await save(() => dialog.locator('input[type=submit]').click());
  expect('CSV dialog closed after the export', await dialog.isVisible(), false);
  return csv(data);
}

function pdfText(buffer) {
  const raw = buffer.toString('latin1');
  let text = '';
  for (const m of raw.matchAll(/stream\r?\n([\s\S]*?)endstream/g)) {
    try { text += zlib.inflateSync(Buffer.from(m[1], 'latin1'), { finishFlush: zlib.constants.Z_SYNC_FLUSH }).toString('latin1'); } catch { /* an image or font */ }
  }
  return text.replaceAll('\0', '');
}

const number = s => (s === '' ? '' : Number(s.replace(',', '.').replace(/[^\d.]/g, '')));
const row = (rows, subject) => rows.find(r => r.some(v => v.includes(subject))) || [];

// columns 4 to 9: assignee, category, due date, estimated, remaining, total
async function listCells(subject) {
  const tr = page.locator('table.issues tr.issue', { hasText: subject });
  const cells = [];
  for (const name of ['estimated_hours', 'estimated_remaining_hours', 'total_estimated_hours']) {
    cells.push(number((await tr.locator(`td.${name}`).innerText()).trim()));
  }
  return cells;
}

async function total(scope, name) {
  return number(await page.locator(`${scope} .total-for-${name} .value`).first().innerText());
}

async function checkListAndExports(hidden) {
  const own = hidden ? ['', '', ''] : [12.5, 12.5, 12.5];
  const parent = hidden ? [2, 2, 2] : [2, 2, 42];
  const sum = hidden ? 5.25 : 57.75;
  await openQuery(QUERY);
  expect('list, issue in e2e-first', await listCells('E2E export hidden'), own);
  expect('list, issue in e2e-second', await listCells('E2E export visible'), [3.25, 3.25, 3.25]);
  expect('list, parent issue', await listCells('E2E export parent'), parent);
  expect('list, estimated total', await total('.query-totals', 'estimated-hours'), sum);
  expect('list, remaining total', await total('.query-totals', 'estimated-remaining-hours'), sum);
  const groups = await page.locator('tr.group .total-for-estimated-hours .value').allInnerTexts();
  expect('list, group totals', groups.map(number).sort((a, b) => a - b), hidden ? [0, 5.25] : [5.25, 52.5]);
  await shot('list');

  await page.locator('.other-formats a.csv').click();
  await page.locator('#csv-export-form').waitFor({ state: 'visible' });
  await page.locator('#csv-export-form .buttons a').click();
  expect('CSV dialog closed by cancel', await page.locator('#csv-export-form').isVisible(), false);

  let rows = await exportCsv();
  expect('CSV rows', rows.length, 5);
  expect('CSV, issue in e2e-first', row(rows, 'E2E export hidden').slice(-3).map(number), own);
  expect('CSV, issue in e2e-first, assignee, category, due date set', row(rows, 'E2E export hidden').slice(3, 6).map(v => v !== ''), Array(3).fill(!hidden));
  expect('CSV, issue in e2e-second', row(rows, 'E2E export visible').slice(-3).map(number), [3.25, 3.25, 3.25]);
  expect('CSV, parent issue', row(rows, 'E2E export parent').slice(-3).map(number), parent);

  rows = await exportCsv({ all: true });
  const line = row(rows, 'E2E export hidden').join('|');
  for (const value of [...SECRET.slice(0, 3), 'Hidden export text.']) expect(`CSV, all columns, ${value}`, line.includes(value), !hidden);
  expect('CSV, all columns, visible description', row(rows, 'E2E export visible').join('|').includes('Visible export text.'), true);

  const pdf = pdfText(await save(() => page.locator('.other-formats a.pdf').click()));
  expect('PDF has the list', pdf.includes('E2E export'), true);
  for (const value of ['12.50', '42.00', `: ${57.75}`]) expect(`PDF, ${value}`, pdf.includes(value), !hidden);

  const atom = await page.request.get(new URL(await page.locator('.other-formats a.atom').getAttribute('href'), BASE).href);
  expect('Atom status', atom.status(), 200);
  const feed = await atom.text();
  expect('Atom, visible description', feed.includes('Visible export text.'), true);
  expect('Atom, description in e2e-first', feed.includes('Hidden export text.'), !hidden);
}

await login('mixed');
await checkListAndExports(true);
await page.locator('table.issues td.subject a', { hasText: 'E2E export parent' }).click();
await page.locator('.estimated-hours .value, .estimated_hours .value').first().waitFor({ state: 'attached' });
expect('issue page, no total with the hidden subtask', (await page.locator('#content').innerText()).includes('42.00'), false);
await shot('issue');
await page.goBack();
expect('back on the query', await page.locator('#content h2').first().innerText(), QUERY);

await openQuery('E2E exports without issues');
expect('empty list', await page.locator('#content p.nodata').count(), 1);
await shot('empty');
expect('CSV of an empty list, header only', (await exportCsv()).length, 1);

await follow(page.locator('a.my-page'));
if (!await page.locator('#my-page .mypage-box[id*=issuequery]').count()) {
  await page.selectOption('#block-select', 'issuequery');
  const settings = page.locator('#my-page .mypage-box[id*=issuequery]').first();
  await settings.waitFor();
  await settings.locator('select').first().selectOption({ label: QUERY });
  await settings.locator('input[type=submit]').click();
}
await page.locator('.mypage-box[id*=issuequery] table.issues').first().waitFor();
expect('My page, issue in e2e-first', await listCells('E2E export hidden'), ['', '', '']);
expect('My page, parent issue', await listCells('E2E export parent'), [2, 2, 2]);
await shot('my-page');

await follow(page.locator('a.projects'));
await follow(page.locator('#projects-index a.project, table.projects td.name a', { hasText: 'E2E first project' }));
await follow(page.locator('#main-menu a.issues, .flyout-menu a.issues'));
expect('e2e-first alone does not offer estimated time', await page.locator('option[value=estimated_hours]').count(), 0);

if (process.env.RMP_TODO === '1') {
  await follow(page.locator('a.projects'));
  await follow(page.locator('#projects-index a.project, table.projects td.name a', { hasText: 'E2E second project' }));
  await follow(page.locator('#main-menu a.issue-todo-lists, #main-menu a.issue-todo-list-title, .flyout-menu a[href$=issue_todo_lists], #main-menu a[href$=issue_todo_lists]'));
  await page.locator('#content a', { hasText: QUERY }).first().click();
  const table = page.locator('#issue-todo-list-table');
  await table.waitFor();
  const cells = async subject => (await table.locator('tbody tr', { hasText: subject }).locator('td.estimated_hours, td.estimated_remaining_hours, td.total_estimated_hours').allInnerTexts()).map(v => number(v.trim()));
  expect('to-do list, issue in e2e-first', await cells('E2E export hidden'), ['', '', '']);
  expect('to-do list, parent issue', await cells('E2E export parent'), [2, 2, 2]);
  await shot('todo-list');
  const rows = csv(await save(() => page.locator('.other-formats a.csv').click()));
  expect('to-do CSV, issue in e2e-first', row(rows, 'E2E export hidden').slice(4, 10), ['', '', '', '', '', '']);
  expect('to-do CSV, issue in e2e-second', row(rows, 'E2E export visible').slice(7, 10).map(number), [3.25, 3.25, 3.25]);
  expect('to-do CSV, parent issue', row(rows, 'E2E export parent').slice(7, 10).map(number), [2, 2, 2]);
}

await login('mixed-nl');
await checkListAndExports(true);

for (const name of ['admin', 'manager']) {
  await login(name);
  await checkListAndExports(false);
}

await login('reporter');
await openQuery(QUERY);
expect('reporter, no estimated time column', await page.locator('table.issues th.estimated_hours').count(), 0);
expect('reporter, no totals', await page.locator('.query-totals').count(), 0);
await shot('list');
expect('reporter, CSV header', (await exportCsv())[0].filter(h => /Estimated|Assignee|Category|Due date/.test(h)), []);

await browser.close();
console.log(`${LABEL}: ${checks} checks, ${problems.length} problem(s)`);
problems.forEach(p => console.log(`  - ${p}`));
process.exit(problems.length ? 1 : 0);
