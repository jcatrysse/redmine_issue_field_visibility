// The issues of a version shared between projects where the user has different
// roles (data: seed.rb, version "E2E shared" with one issue in e2e-first and one
// in e2e-second): roadmap, version page, "Issues by", text export, gantt, the
// profile of the assignee and the links to an issue. restricted has every field hidden in
// e2e-first, the target version included, mixed only some; manager sees all.
// Every page is reached from the menus. See ../support/walk.mjs.
import { page, expect, shot, login, follow, save, finish } from '../support/walk.mjs';

const HIDDEN = 'E2E fields hidden', SHOWN = 'E2E fields shown', VERSION = 'E2E shared';
const has = (text, value) => text.includes(value);
const row = subject => page.locator('table.related-issues tr.issue', { hasText: subject });

async function menu(name, project) {
  await follow(page.locator('a.projects'));
  if (project) await follow(page.locator('#projects-index a.project, table.projects td.name a', { hasText: project }));
  await follow(page.locator(`#main-menu a.${name}, .flyout-menu a.${name}`));
}

// The row shows no assignee and no priority where they are hidden.
async function listed(where, subject, { assignee, priority }) {
  expect(`${where}, assignee of ${subject}`, await row(subject).locator('td.assigned_to [title*="Manager E2E"]').count(), assignee ? 1 : 0);
  expect(`${where}, priority of ${subject}`, /priority-/.test(await row(subject).getAttribute('class')), priority);
}

async function roadmap(sees) {
  await menu('roadmap', 'E2E first project');
  const article = page.locator('article', { hasText: VERSION });
  expect('roadmap of e2e-first, version', await article.count(), 1);
  expect('roadmap of e2e-first, issue', await article.locator('tr.issue', { hasText: HIDDEN }).count(), sees.version ? 1 : 0);
  if (sees.version) await listed('roadmap of e2e-first', HIDDEN, sees);
  await article.scrollIntoViewIfNeeded();
  await shot('roadmap-first');
  await menu('roadmap', 'E2E second project');
  expect('roadmap of e2e-second, issue', await row(SHOWN).count(), 1);
  await listed('roadmap of e2e-second', SHOWN, { assignee: true, priority: true });
  await shot('roadmap-second');
  await follow(page.locator('article h3 a', { hasText: VERSION }));
}

async function version(sees) {
  const issues = sees.version ? 2 : 1;
  expect('version, browser title', has(await page.title(), VERSION), true);
  expect('version, menu item', await page.locator('#main-menu a.roadmap.selected, .flyout-menu a.roadmap.selected').count(), 1);
  expect('version, issues', await page.locator('table.related-issues tr.issue').count(), issues);
  expect('version, number of issues', /\d+/.exec(await page.locator('.progress-info').innerText())[0], String(issues));
  if (sees.version) await listed('version', HIDDEN, sees);
  await listed('version', SHOWN, { assignee: true, priority: true });
  const hours = (await page.locator('.time-tracking td.total-hours').allInnerTexts()).slice(0, 2).map(h => h.replace(/[^\d:.,]/g, '').replace(/[.,]/, ':'));
  expect('version, estimated and remaining time', hours.map(h => h.replace(':75', ':45').replace(':50', ':30')), sees.hours ? ['15:30', '15:30'] : ['7:45', '7:45']);
  await shot('version');

  // [criterion, issues counted by it]
  for (const [criterion, counted] of [['assigned_to', sees.assignee && sees.version ? 2 : 1], ['category', sees.category ? 2 : 1],
    ['priority', sees.priority && sees.version ? 2 : 1], ['author', issues], ['tracker', issues]]) {
    await Promise.all([page.waitForResponse(r => r.url().includes('/status_by')), page.selectOption('#status_by_select', criterion)]);
    await page.waitForFunction(c => document.querySelector('#status_by_select')?.value === c, criterion);
    const totals = (await page.locator('#status_by').innerText()).match(/\d+\/\d+/g) || [];
    expect(`issues by ${criterion}`, totals.reduce((sum, t) => sum + Number(t.split('/')[1]), 0), counted);
    if (criterion === 'category') expect('issues by category, hidden category', has(await page.locator('#status_by').innerText(), 'E2E category'), sees.category);
    if (criterion === 'assigned_to') await shot('issues-by');
  }

  const text = (await save(() => page.locator('.other-formats a.text, .other-formats a', { hasText: 'TXT' }).first().click())).toString('utf8');
  expect('text export, issue in e2e-first', has(text, HIDDEN), sees.version);
  expect('text export, issue in e2e-second', has(text, SHOWN), true);

  await row(SHOWN).locator('td.subject a').click();
  await page.waitForLoadState('load');
  expect('issue of the version opens', has(await page.locator('#content').innerText(), SHOWN), true);
}

async function gantt(sees) {
  await menu('gantt', 'E2E first project');
  const subject = page.locator('.issue-subject', { hasText: HIDDEN });
  await subject.waitFor({ state: 'attached' });
  expect('gantt, assignee', await subject.locator('[title*="Manager E2E"]').count(), sees.assignee ? 1 : 0);
  // no link where another plugin asks a permission to open the issue
  expect('gantt, priority', await subject.locator('a[class*=priority-]').count(), sees.priority ? await subject.locator('a.issue').count() : 0);
  expect('gantt, version', await page.locator('.gantt_subjects .version-name', { hasText: VERSION }).count(), sees.version ? 1 : 0);
  await subject.scrollIntoViewIfNeeded();
  await shot('gantt');
}

// The profile counts the assigned issues; redmine_people asks a permission for it.
let all;
async function profile(sees) {
  await menu('roadmap', 'E2E second project');
  await row(SHOWN).locator('td.subject a').click();
  await page.waitForLoadState('load');
  const user = page.locator('div.assigned-to .value a').first();
  if (!await user.count()) return;
  await user.click();
  await page.waitForLoadState('load');
  const counts = page.locator('table.issue-report tbody tr').first();
  if (!await counts.count()) return;
  const total = Number((await counts.locator('td').last().innerText()).trim());
  await counts.locator('td').last().locator('a').click();
  await page.waitForLoadState('load');
  const listedIssues = await page.locator('table.issues tr.issue').count();
  const label = await page.locator('span.items').first().innerText().catch(() => '');
  const number = label ? Number(/\/(\d+)/.exec(label)[1]) : listedIssues;
  expect('assigned issues on the profile, as in the list behind the number', total, number);
  if (sees.assignee) all = total;
  else expect('assigned issues on the profile, fewer than there are', total < all, true);
  await page.goBack();
  await shot('profile');
}

const every = { version: true, assignee: true, priority: true, category: true, hours: true };
for (const [name, sees] of [['manager', every], ['admin', every],
  ['mixed', { version: true, assignee: false, priority: true, category: false, hours: false }],
  ['mixed-nl', { version: true, assignee: false, priority: true, category: false, hours: false }],
  ['restricted', { version: false, assignee: false, priority: false, category: false, hours: false }],
  ['restricted-nl', { version: false, assignee: false, priority: false, category: false, hours: false }]]) {
  await login(name);
  await roadmap(sees);
  await version(sees);
  await gantt(sees);
  await profile(sees);
}

await finish();
