// The hidden fields on the pages of redmine_agile (board, moving a card,
// version planning, charts) and in the issue list with the columns of
// redmine_itil_priority, for a user with every field hidden in E2E first
// project and none in E2E second project (data: seed.rb). Needs both plugins.
// Runs in any browser and size, see ../support/walk.mjs.
import { page, expect, shot, login, follow, finish } from '../support/walk.mjs';

const HIDDEN = 'E2E fields hidden', SHOWN = 'E2E fields shown';
const FIELDS = ['assigned_to', 'category', 'fixed_version', 'start_date', 'due_date', 'estimated_hours', 'description', 'priority'];
const FILTERS = ['assigned_to_id', 'member_of_group', 'assigned_to_role', 'category_id', 'fixed_version_id', 'version_status',
  'start_date', 'due_date', 'estimated_hours', 'description', 'priority_id'];
const card = text => page.locator('.issue-card', { hasText: text });

async function menu(name, project) {
  await follow(page.locator('a.projects'));
  if (project) await follow(page.locator('#projects-index a.project, table.projects td.name a', { hasText: project }));
  await follow(page.locator(`#main-menu a.${name}, .flyout-menu a.${name}`));
}

async function open(fieldset) {
  if (await page.locator(`fieldset#${fieldset}.collapsed`).count()) await page.locator(`fieldset#${fieldset} > legend`).click();
}

async function press(icon) {
  await page.locator(`#query_form .buttons a.${icon}, #query_form_with_buttons .buttons a.${icon}`).first().click();
  await page.waitForLoadState('load');
}

const offered = async (selector, names) => {
  const values = await page.locator(selector).evaluateAll(list => list.map(e => e.value));
  return names.filter(name => values.includes(name)).length;
};

async function values(text) {
  const content = (await card(text).innerText()).replace(/\s+/g, ' ');
  return ['Manager E2E', 'E2E category', 'E2E second category', 'E2E shared', '2031', '7.75', 'Quoted text', 'Immediate'].filter(v => content.includes(v)).length;
}

async function board() {
  await menu('agile', 'E2E first project');
  await press('icon-reload');
  expect('filters offered in e2e-first', await offered('#add_filter_select option', FILTERS), 0);
  await open('options');
  expect('card fields offered in e2e-first', await offered('#options input[name="c[]"]', FIELDS), 0);
  expect('groups offered in e2e-first', await offered('#group_by option', FIELDS), 0);
  await shot('board-first-options');
  expect('card in e2e-first', await values(HIDDEN), 0);

  await menu('agile', 'E2E second project');
  await press('icon-reload');
  await open('options');
  expect('card fields offered in e2e-second', await offered('#options input[name="c[]"]', FIELDS), FIELDS.length);

  await menu('agile');
  await press('icon-reload');
  await open('options');
  for (const field of FIELDS) await page.locator(`#options input[name="c[]"][value="${field}"]`).check();
  await press('icon-checked');
  expect('hidden card on the board of all projects', await values(HIDDEN), 0);
  expect('shown card on the board of all projects', await values(SHOWN), 7);
  await card(HIDDEN).scrollIntoViewIfNeeded();
  await shot('board-all');

  await open('options');
  await page.selectOption('#group_by', 'assigned_to');
  await press('icon-checked');
  expect('grouped by assignee, hidden card', await card(HIDDEN).count(), 0);
  expect('grouped by assignee, shown card', await card(SHOWN).count(), 1);
  await card(SHOWN).scrollIntoViewIfNeeded();
  await shot('board-grouped');
  await press('icon-reload');
  await open('filters');
  await page.selectOption('#add_filter_select', 'due_date');
  await page.selectOption('#operators_due_date', '*');
  await press('icon-checked');
  expect('any due date, hidden card', await card(HIDDEN).count(), 0);
  expect('any due date, shown card', await card(SHOWN).count(), 1);
  await press('icon-reload');
}

async function drag(from, column) {
  const [a, b] = [await from.locator('p.name').boundingBox(), await page.locator(`td.issue-status-col[data-id="${column}"]`).boundingBox()];
  await page.mouse.move(a.x + a.width - 4, a.y + a.height + 1);
  await page.mouse.down();
  await page.mouse.move(b.x + b.width / 2, b.y + 20, { steps: 12 });
  const [answer] = await Promise.all([
    page.waitForResponse(r => r.request().method() !== 'GET' && r.url().includes('/agile/board')),
    page.mouse.up(),
  ]);
  return answer;
}

async function move() {
  await menu('agile', 'E2E first project');
  await press('icon-reload');
  const columns = await page.locator('td.issue-status-col').evaluateAll(list => list.slice(0, 2).map(e => e.dataset.id));
  for (const column of [columns[1], columns[0]]) {
    await card(HIDDEN).scrollIntoViewIfNeeded();
    const answer = await drag(card(HIDDEN), column);
    expect('card moved', answer.status(), 200);
    await page.locator(`td.issue-status-col[data-id="${column}"] .issue-card`, { hasText: HIDDEN }).waitFor();
    expect('moved card', await values(HIDDEN), 0);
    if (column === columns[1]) await shot('board-moved');
  }
}

async function planning() {
  await menu('agile-backlog', 'E2E first project');
  expect('version planning of e2e-first, cards', await page.locator('.issue-card').count(), 0);
  await shot('planning-first');
  await menu('agile-backlog', 'E2E second project');
  expect('version planning of e2e-second, card in its version', await page.locator('.version-column', { hasText: 'E2E shared' }).locator('.issue-card', { hasText: SHOWN }).count(), 1);
  await shot('planning-second');
}

async function chart(project) {
  await menu('agile', project);
  await follow(page.locator('a.agile_charts_link'));
  await page.selectOption('#chart', 'burnup_chart');
  await page.selectOption('#chart_unit', 'hours');
  const [answer] = await Promise.all([page.waitForResponse(r => /render_chart.*burnup_chart.*hours|render_chart.*hours.*burnup_chart/.test(r.url())), press('icon-checked')]);
  const data = await answer.json();
  await page.locator('canvas').first().scrollIntoViewIfNeeded();
  await page.waitForTimeout(1200);
  return Math.max(...data.datasets.flatMap(d => d.data));
}

async function issueList() {
  await menu('issues');
  await page.locator('#content .buttons a.icon-reload').first().click();
  await page.waitForLoadState('load');
  await open('options');
  await page.locator('#available_c').selectOption(['impact_id', 'urgency_id']);
  await page.locator('button.move-right').click();
  await press('icon-checked');
  const cell = async text => (await page.locator('table.issues tr.issue', { hasText: text }).locator('td.impact_id, td.urgency_id').allInnerTexts()).filter(t => t.trim()).length;
  expect('impact and urgency of the issue in e2e-first', await cell(HIDDEN), 0);
  expect('impact and urgency of the issue in e2e-second', await cell(SHOWN), 2);
  await page.locator('td.impact_id').first().scrollIntoViewIfNeeded();
  await shot('issues-impact');
  await menu('issues', 'E2E first project');
  await open('options');
  expect('impact and urgency offered in e2e-first', await offered('#available_c option, #add_filter_select option', ['impact_id', 'urgency_id']), 0);
  await page.locator('table.issues td.subject a', { hasText: HIDDEN }).click();
  await page.waitForLoadState('load');
  await page.locator('#content a.icon-edit').filter({ visible: true }).first().click();
  await page.locator('#issue_notes').waitFor({ state: 'visible' });
  expect('impact and urgency in the form', await page.locator('select#issue_impact_id, select#issue_urgency_id').count(), 0);
  await page.locator('#issue_subject').scrollIntoViewIfNeeded();
  await shot('issue-form');
}

for (const name of ['restricted', 'restricted-nl']) {
  await login(name);
  await board();
  await move();
  await planning();
  expect('burnup chart in hours of e2e-first', await chart('E2E first project'), 0);
  await shot('chart-first');
  expect('burnup chart in hours of e2e-second', await chart('E2E second project') > 0, true);
  await shot('chart-second');
  await issueList();
}
await finish();
