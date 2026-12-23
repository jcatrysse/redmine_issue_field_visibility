// The value of a hidden field in the other places that show or use it: the
// spent time list with its CSV and report, the activity page and feed, the
// search, and the filters, groups and order of the issue list (data: seed.rb, users
// mixed and mixed-nl). Every page is reached from the menus. Runs in any
// browser and size, see ../support/walk.mjs.
import { BASE, page, expect, shot, login, follow, save, csv, finish } from '../support/walk.mjs';

const HIDDEN = 'E2E export hidden', VISIBLE = 'E2E export visible';
const has = (text, value) => text.includes(value);

async function menu(name, project) {
  await follow(page.locator('a.projects'));
  if (project) await follow(page.locator('#projects-index a.project, table.projects td.name a', { hasText: project }));
  await follow(page.locator(`#main-menu a.${name}, .flyout-menu a.${name}`));
}

async function open(fieldset) {
  if (await page.locator(`fieldset#${fieldset}.collapsed`).count()) await page.locator(`fieldset#${fieldset} > legend`).click();
}

async function apply() {
  await page.locator('#query_form_with_buttons p.buttons a.icon-checked, #query_form .buttons a.icon-checked').first().click();
  await page.waitForLoadState('load');
  expect('no error in the query', await page.locator('#errorExplanation, .flash.error').count(), 0);
}

// Redmine remembers the last filters of the session
async function clear() {
  await page.locator('#content .buttons a.icon-reload').first().click();
  await page.waitForLoadState('load');
}

async function addFilter(field, operator, values = []) {
  await open('filters');
  await page.selectOption('#add_filter_select', field);
  await page.selectOption(`[id="operators_${field}"]`, operator);
  for (const [i, value] of values.entries()) {
    const input = page.locator(`[id="tr_${field}"] [name="v[${field}][]"]`).filter({ visible: true }).nth(i);
    if (await input.evaluate(e => e.tagName) === 'SELECT') await input.selectOption({ label: value });
    else await input.fill(value);
  }
}

async function addColumns(names) {
  await open('options');
  await page.locator('#available_c').selectOption(names);
  await page.locator('button.move-right').click();
}

async function timeEntries(hidden) {
  await menu('time-entries');
  await clear();
  await addColumns(['issue.category', 'issue.fixed_version']);
  await shot('time-options');
  await addFilter('comments', '~', ['E2E values']);
  await apply();
  const cell = async text => (await page.locator('table.time-entries tr.time-entry', { hasText: text }).locator('td.issue-category').innerText()).trim();
  expect('time entries', await page.locator('table.time-entries tr.time-entry').count(), 3);
  expect('time entry in e2e-first, category', await cell(HIDDEN), hidden ? '' : 'E2E category');
  expect('time entry in e2e-second, category', await cell(VISIBLE), 'E2E second category');
  await page.locator('td.issue-category').first().scrollIntoViewIfNeeded();
  await shot('time-list');

  await page.locator('.other-formats a.csv').click();
  const dialog = page.locator('#csv-export-form');
  await dialog.waitFor({ state: 'visible' });
  await dialog.locator('input[value=all_inline]').check();
  await dialog.locator('select[name=encoding]').selectOption('UTF-8');
  const rows = csv(await save(() => dialog.locator('input[type=submit]').click()));
  expect('time CSV, rows', rows.length, 4);
  expect('time CSV, hidden category', has(rows.join('|'), 'E2E category'), !hidden);
  expect('time CSV, visible category', has(rows.join('|'), 'E2E second category'), true);

  await page.locator('#content .tabs a').nth(1).click();
  await page.waitForLoadState('load');
  await page.selectOption('#criterias', 'category');
  await page.locator('#time-report').waitFor();
  const report = (await page.locator('#time-report tbody tr').allInnerTexts()).map(t => t.split(/\s*\t\s*/)[0].trim());
  expect('time report, rows', report.length, hidden ? 3 : 4);
  expect('time report, hidden category', report.includes('E2E category'), !hidden);
  expect('time report, visible category', report.includes('E2E second category'), true);
  await page.locator('#time-report').scrollIntoViewIfNeeded();
  await shot('time-report');
  await page.locator('.other-formats a.csv').click();
  const data = csv(await save(() => page.locator('#csv-export-button').click())).join('|');
  expect('time report CSV, hidden category', has(data, 'E2E category'), !hidden);
  expect('time report CSV, visible category', has(data, 'E2E second category'), true);

  await page.locator('#content .tabs a').first().click();
  await page.locator('table.time-entries tr.time-entry', { hasText: HIDDEN }).locator('td.issue a').click();
  await page.waitForLoadState('load');
  expect('issue of a time entry opens', has(await page.locator('#content').innerText(), HIDDEN), true);

  await menu('time-entries', 'E2E first project');
  await clear();
  await open('options');
  expect('e2e-first alone offers the category column', await page.locator('#available_c option[value="issue.category"]').count(), hidden ? 0 : 1);
  await addFilter('comments', '~', ['No such comment']);
  expect('e2e-first alone offers the category filter', await page.locator('#add_filter_select option[value="issue.category_id"]').count(), hidden ? 0 : 1);
  await apply();
  expect('no time entries', await page.locator('p.nodata').count(), 1);
  await shot('time-empty');
}

async function activity(hidden) {
  await menu('activity');
  const text = await page.locator('#activity').innerText();
  expect('activity, issue in e2e-first', has(text, HIDDEN), true);
  expect('activity, hidden description', has(text, 'Hidden export text.'), !hidden);
  expect('activity, visible description', has(text, 'Visible export text.'), true);
  await page.locator('#activity dt', { hasText: HIDDEN }).first().scrollIntoViewIfNeeded();
  await shot('activity');
  const atom = await page.request.get(new URL(await page.locator('.other-formats a.atom').getAttribute('href'), BASE).href);
  expect('activity feed status', atom.status(), 200);
  const feed = await atom.text();
  expect('activity feed, issue in e2e-first', has(feed, HIDDEN), true);
  expect('activity feed, hidden description', has(feed, 'Hidden export text.'), !hidden);
  expect('activity feed, visible description', has(feed, 'Visible export text.'), true);
  await page.locator('#activity dt a', { hasText: HIDDEN }).first().click();
  await page.waitForLoadState('load');
  expect('issue from the activity opens', has(await page.locator('#content').innerText(), HIDDEN), true);
  await menu('activity', 'E2E first project');
  expect('activity of e2e-first, hidden description', has(await page.locator('#activity').innerText(), 'Hidden export text.'), !hidden);
  await shot('activity-project');
}

async function find(words) {
  const quick = page.locator('#q').filter({ visible: true });
  if (!await quick.count()) await page.click('.mobile-toggle-button');
  const box = page.locator('#q, .flyout-menu input[name=q]').filter({ visible: true }).first();
  await box.fill(words);
  await box.press('Enter');
  await page.locator('#search-results-counts, #search-results, p.nodata').first().waitFor({ state: 'attached' });
  return page.locator('#search-results').innerText();
}

async function search(hidden) {
  await menu('issues');
  let text = await find('export text');
  expect('search in descriptions, issue in e2e-first', has(text, HIDDEN), !hidden);
  expect('search in descriptions, issue in e2e-second', has(text, VISIBLE), true);
  await shot('search-description');
  text = await find('export hidden');
  expect('search by subject, issue in e2e-first', has(text, HIDDEN), true);
  expect('search by subject, hidden description', has(text, 'Hidden export text.'), !hidden);
  await shot('search-subject');
  await page.locator('#search-results a', { hasText: HIDDEN }).first().click();
  await page.waitForLoadState('load');
  expect('issue from the search opens', has(await page.locator('#content').innerText(), HIDDEN), true);
  await menu('issues');
  await find('export text');
  await page.locator('#content p.buttons a.icon-list').click();
  await page.waitForLoadState('load');
  const list = await page.locator('#content').innerText();
  expect('search as an issue filter, issue in e2e-first', has(list, HIDDEN), !hidden);
  expect('search as an issue filter, issue in e2e-second', has(list, VISIBLE), true);
}

async function filters(hidden) {
  // [field, operator, values, e2e-first listed while hidden, while shown]
  for (const [field, operator, values, listed, shown] of [
    ['due_date', '*', [], false, true], ['due_date', '!*', [], false, false],
    ['estimated_hours', '>=', ['10'], false, true], ['assigned_to_id', '!', ['Manager E2E'], true, true],
    ['description', '~', ['export text'], false, true]]) {
    await menu('issues');
    await clear();
    await addFilter('subject', '~', ['E2E export']);
    await addFilter(field, operator, values);
    await apply();
    const text = await page.locator('#content').innerText();
    expect(`filter ${field} ${operator}, issue in e2e-first`, has(text, HIDDEN), hidden ? listed : shown);
    if (field !== 'assigned_to_id') expect(`filter ${field} ${operator}, issue in e2e-second`, has(text, VISIBLE), operator !== '!*' && field !== 'estimated_hours');
    if (field === 'due_date') await shot(`filter-${field}-${operator === '*' ? 'any' : 'none'}`);
  }

  await menu('issues');
  await clear();
  await addFilter('subject', '~', ['E2E export']);
  await open('options');
  await page.selectOption('#group_by', 'assigned_to');
  await apply();
  const groups = await page.locator('table.issues tr.group .name').allInnerTexts();
  expect('group by assignee, every group once', new Set(groups).size, groups.length);
  expect('group by assignee, groups', groups.length, hidden ? 2 : 3);
  expect('group by assignee, issue in e2e-first', has(await page.locator('table.issues').innerText(), HIDDEN), !hidden);
  await page.locator('table.issues').scrollIntoViewIfNeeded();
  await shot('group');

  await menu('issues');
  await clear();
  await addFilter('subject', '~', ['E2E export']);
  await addColumns(['due_date']);
  await apply();
  await page.locator('table.issues th.due_date a').click();
  await page.waitForLoadState('load');
  const order = await page.locator('table.issues tr.issue td.subject').allInnerTexts();
  expect('sort by due date, issues', order.length, 4);
  // where an issue without a value goes depends on the database
  if (!hidden) expect('sort by due date, order', order.findIndex(t => has(t, HIDDEN)) < order.findIndex(t => has(t, VISIBLE)), true);
  await page.locator('table.issues').scrollIntoViewIfNeeded();
  await shot('sort');

  await menu('issues', 'E2E first project');
  await open('filters');
  for (const field of ['due_date', 'assigned_to_id', 'member_of_group', 'assigned_to_role']) {
    expect(`e2e-first alone offers the filter ${field}`, await page.locator(`#add_filter_select option[value=${field}]`).count(), hidden ? 0 : 1);
  }
}

for (const [name, hidden] of [['mixed', true], ['mixed-nl', true], ['manager', false], ['admin', false]]) {
  await login(name);
  await timeEntries(hidden);
  await activity(hidden);
  await search(hidden);
  await filters(hidden);
}

// a role that hides the fields in every project of the user
await login('reporter');
await menu('time-entries', 'E2E project');
await open('options');
expect('reporter, category column of the spent time', await page.locator('#available_c option[value="issue.category"]').count(), 0);
await menu('activity', 'E2E project');
expect('reporter, description in the activity', has(await page.locator('#content').innerText(), 'Secret description'), false);
expect('reporter, search in descriptions', has(await find('secret description'), 'E2E assigned issue'), false);
await shot('search-empty');

await finish();
