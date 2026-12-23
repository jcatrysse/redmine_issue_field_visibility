// The issue report of a project (summary, details, CSV) and quoting, for a
// user with every field hidden in E2E first project and none in E2E second
// project (data: seed.rb). Runs in any browser and size, see
// ../support/walk.mjs.
import { page, expect, shot, login, follow, save, csv, finish } from '../support/walk.mjs';

const TEXT = {
  en: { none: 'No data to display', fields: ['Priority', 'Assignee', 'Target version', 'Category'] },
  nl: { none: 'Er zijn geen gegevens om weer te geven', fields: ['Prioriteit', 'Toegewezen aan', 'Versie', 'Categorie'] },
};
const DETAILS = ['priority', 'assigned_to', 'version', 'category'];

async function issues(project) {
  await follow(page.locator('a.projects'));
  await follow(page.locator('#projects-index a.project, table.projects td.name a', { hasText: project }));
  await follow(page.locator('#main-menu a.issues, .flyout-menu a.issues'));
}

async function report() {
  const link = page.locator('a[href$="/issues/report"]');
  if (!await link.filter({ visible: true }).count()) {
    const actions = page.locator('#content .contextual .drdn-trigger').first();
    if (await actions.isVisible()) await actions.click();
  }
  await follow(link);
}

const zoom = detail => page.locator(`a[href$="/issues/report/${detail}"]`);
const table = detail => page.locator(`h3:has(a[href$="/issues/report/${detail}"]) + *`);

async function reports(text, hidden) {
  await issues(hidden ? 'E2E first project' : 'E2E second project');
  await report();
  await shot(`report-${hidden ? 'hidden' : 'shown'}`);
  expect('report by tracker', await table('tracker').locator('tbody tr').count() > 0, true);
  expect('report by author', await table('author').locator('tbody tr').count() > 0, true);
  for (const detail of DETAILS) {
    expect(`report by ${detail}`, (await table(detail).innerText()).trim() === text.none, hidden);
    await follow(zoom(detail));
    expect(`details by ${detail}`, await page.locator('table.issue-report-detailed').count(), hidden ? 0 : 1);
    expect(`details by ${detail}, no data`, await page.locator('#content p i', { hasText: text.none }).count(), hidden ? 1 : 0);
    if (!hidden) {
      await page.locator('.other-formats a.csv').click();
      const dialog = page.locator('#csv-export-form');
      await dialog.waitFor({ state: 'visible' });
      const rows = csv(await save(() => dialog.locator('input[type=submit]').click()));
      expect(`CSV by ${detail}`, rows.length > 1, true);
      expect(`number by ${detail} opens the list`, await countOpensList(), true);
      await issues('E2E second project');
      await report();
      await follow(zoom(detail));
    }
    if (detail === 'assigned_to') await shot(`report-details-${hidden ? 'hidden' : 'shown'}`);
    await page.locator('#content > a[href$="/issues/report"]').click();
    await page.waitForLoadState('load');
  }
}

async function countOpensList() {
  const link = page.locator('table.issue-report-detailed tbody td:last-child a').filter({ hasNotText: /^0$/ }).first();
  const number = Number(await link.innerText());
  await link.click();
  await page.waitForLoadState('load');
  return number > 0 && await page.locator('table.issues tr.issue').count() === number;
}

async function quotes(hidden) {
  const values = hidden ? 'hidden' : 'shown';
  await issues(hidden ? 'E2E first project' : 'E2E second project');
  await page.locator('table.issues td.subject a', { hasText: `E2E fields ${values}` }).click();
  await page.waitForLoadState('load');
  expect('description on the page', (await page.locator('#content').innerText()).includes(`Quoted text, ${values}.`), !hidden);
  const quote = page.locator('div.issue .description a.icon-quote, div.issue .description a.icon-comment, div.issue .description button').filter({ visible: true });
  expect('quote link at the description', await quote.count(), hidden ? 0 : 1);
  const notes = page.locator('#issue_notes');
  if (!hidden) {
    await quote.first().click();
    await notes.waitFor({ state: 'visible' });
    await page.waitForFunction(() => document.querySelector('#issue_notes').value.includes('Quoted text'));
    await notes.scrollIntoViewIfNeeded();
    await shot('quote-description');
    await notes.fill('');
  }
  const note = page.locator('.journal', { hasText: `Note on the ${values} fields.` });
  await note.scrollIntoViewIfNeeded();
  await note.locator('a.icon-quote, a.icon-comment').first().click();
  await page.waitForFunction(() => document.querySelector('#issue_notes').value.includes('Note on the'));
  expect('quoted note', (await notes.inputValue()).includes(`> Note on the ${values} fields.`), true);
  await notes.scrollIntoViewIfNeeded();
  await shot(`quote-note-${values}`);
}

for (const [name, language] of [['restricted', 'en'], ['restricted-nl', 'nl']]) {
  await login(name);
  await reports(TEXT[language], true);
  await reports(TEXT[language], false);
  await quotes(true);
  await quotes(false);
}
await finish();
