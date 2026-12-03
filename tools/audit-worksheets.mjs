import {createRequire} from 'node:module';
import {mkdir, readFile, readdir, writeFile} from 'node:fs/promises';
import {join, resolve} from 'node:path';

const [harDir] = process.argv.slice(2);
if (!harDir || process.argv.length !== 3) {
  console.error('Usage: node tools/audit-worksheets.mjs <HAR directory>');
  process.exit(2);
}
const require = createRequire(import.meta.url);
const {JSDOM} = require(process.env.ALARM_JSDOM || 'jsdom');
const load = filename => readFile(new URL(filename, import.meta.url), 'utf8');
const answer = await load('../assets/answer.js');
const flow = await load('../assets/worksheet_flow.js');
const cases = [];
const pages = [];
const rules = {
  chaoxing: ['#RightCon .TiMu, #RightCon [itemid][qtype][data]', /\/mooc-ans\/work\/(doHomeWorkNew|selectWorkQuestionYiPiYue)$/],
  classviva: ['#responseform .que:not(.description)', /\/mod\/quiz\/(attempt|review)\.php$/],
  unipus: ['.question-abs-question, .question-common-abs-choice, .question-common-abs-fill-blank, .question-common-abs-textmatch, .question-inputbox, .fill-blank-reply, .uls-sc__question, .uls-bc, .uls-ds, .sequence-view', /\/pc\.html$|^\/course\/api\/v3\/content\//],
};

function redact(text) {
  return String(text ?? '').normalize('NFC')
    .replace(/(?:https?:\/\/|www\.)[^\s<>]+/gi, '[URL]')
    .replace(/\b[\w.%+-]+@[\w.-]+\.[a-z]{2,}\b/gi, '[email]')
    .replace(/(?:bearer\s+|(?:token|cookie|password|sesskey|sessionid|api[-_ ]?key|student[-_ ]?id|学号)\s*[:=：]\s*)[^\s;<>]+/gi, '[redacted]')
    .replace(/\b(?:\d{7,}|[a-f0-9]{24,})\b/gi, '[id]').trim();
}

function visible(node) {
  if (node.closest('[hidden], [aria-hidden=true], script, template')) return false;
  const view = node.ownerDocument.defaultView;
  if (view.getComputedStyle(node).visibility !== 'visible') return false;
  for (let current = node; current; current = current.parentElement) {
    if (view.getComputedStyle(current).display === 'none') return false;
  }
  return true;
}

function originalCounts(document, site) {
  const nodes = [...document.querySelectorAll(rules[site][0])].filter(visible);
  const readingParents = new Set(nodes.flatMap(node => [...node.classList]
    .flatMap(name => name.match(/^readingItem(\d+)$/)?.[1] ?? [])));
  return nodes.filter(node => !nodes.some(other => other !== node && node.contains(other)) &&
    ![node, ...node.querySelectorAll('.readComprehensionQues[data]')].some(parent =>
      parent.matches('.readComprehensionQues') && readingParents.has(parent.getAttribute('data')))).map(node => {
    const count = selector => [...node.querySelectorAll(selector)].filter(control =>
      visible(control) && !control.matches(':disabled, [readonly], [aria-disabled=true]')).length;
    if (site === 'classviva') return count('.local_testopaqueqe input:not([type]), .local_testopaqueqe input[type=text], .local_testopaqueqe input[type=number], select[name]');
    if (site === 'chaoxing') return count('textarea[id^=answer], select') +
      Number(count('[qid][onclick], input[type=radio], input[type=checkbox]') > 0);
    return count('input:not([type=hidden]):not([type=radio]):not([type=checkbox]), textarea, select, .uls-ds__select-trigger, .uls-bc__blank') +
      Number(count('.uls-sc__option, .option-wrap > .option.isNotReview, [role=radio], [role=checkbox]') > 0);
  });
}

async function inspect({site, id, source, url, html, expected, candidates, simulateEditor = false}) {
  const dom = new JSDOM(html, {url, runScripts: 'outside-only'});
  try {
    const {window} = dom;
    Object.defineProperty(window.HTMLElement.prototype, 'innerText', {get() { return this.textContent; }});
    window.Element.prototype.getClientRects = function () { return visible(this) ? [{width: 1, height: 1}] : []; };
    for (const figure of window.document.querySelectorAll('svg[width][height], canvas[width][height]')) {
      const width = Number(figure.getAttribute('width'));
      const height = Number(figure.getAttribute('height'));
      if (width > 0 && height > 0) Object.defineProperties(figure, {
        clientWidth: {value: width}, clientHeight: {value: height},
      });
    }
    const run = window.eval(`(${answer})`);
    const readFlow = window.eval(`(${flow})`);
    const probe = operation => run({site, operation}, undefined, readFlow);
    const deferred = site === 'chaoxing' ? [...window.document.querySelectorAll(
      '#RightCon .blankItemDiv textarea[id^=answerEditor]')].filter(control =>
      !visible(control) && !control.matches(':disabled, [readonly]')) : [];
    if (simulateEditor) {
      window.UE = {instants: deferred.map(control => ({
        key: control.id, body: {}, getContentTxt: () => control.value,
      }))};
    }
    const original = originalCounts(window.document, site);
    const raw = await probe('inspectAssignment');
    const rows = await probe('worksheet');
    const status = await probe('status');
    const flowStatus = await probe('worksheetFlow');
    const inspected = raw.reduce((sum, scope) => sum + scope.questions.length, 0);
    const groups = Map.groupBy(rows, row => row.group);
    const review = /review\.php$|selectWorkQuestionYiPiYue$/.test(new URL(url).pathname);
    const page = {id, source, site, original, inspected, phase: flowStatus?.phase ?? null,
      actions: Object.keys(flowStatus?.tickets ?? {}), groups: [], findings: []};
    if (review && site === 'chaoxing') {
      const reviewData = await probe('review');
      page.review = {
        questions: flowStatus?.rows?.length ?? 0,
        publishedQuestions: Array.isArray(reviewData)
          ? reviewData.reduce((sum, entry) => sum + (entry.questions?.length ?? 0), 0) : 0,
        scoreVisible: Boolean(flowStatus?.score),
      };
    }
    const editable = original.filter(Boolean);
    if (deferred.length) page[simulateEditor ? 'simulatedEditors' : 'waitingForEditor'] = deferred.length;
    if (simulateEditor && rows.length !== deferred.length + editable.reduce((sum, count) => sum + count, 0)) {
      page.findings.push('simulated-editor-count-mismatch');
    }
    if (!review && !status?.optional && editable.length &&
        JSON.stringify(editable) !== JSON.stringify([...groups.values()].map(group => group.length))) {
      page.findings.push('control-count-mismatch');
    }
    if (original.length && original.length !== inspected) page.findings.push('inspection-question-count-mismatch');
    if (expected && (expected.groups !== groups.size || expected.fields !== rows.length)) page.findings.push('fixture-projection-mismatch');
    if (site === 'unipus' && source === 'HAR' && !original.length) page.skipped = 'unrendered-app-shell';
    for (const fields of groups.values()) {
      const row = fields[0];
      const number = page.groups.length + 1;
      const [prompt, ...context] = String(row.prompt ?? '').split('\n题组配套材料：');
      const material = {images: row.media?.length ?? 0, clips: row.clips?.length ?? 0, files: row.files?.length ?? 0};
      const expectedMaterial = expected?.materials?.[number - 1] ?? {};
      for (const [kind, count] of Object.entries(expectedMaterial)) {
        if (material[kind] !== count) page.findings.push(`material-count-mismatch:${number}:${kind}`);
      }
      page.groups.push({fields: fields.length, kinds: fields.map(field => field.kind ?? 'blank'),
        options: fields.map(field => field.options?.length ?? 0), ...material});
      const expectedOptions = expected?.options?.[number - 1];
      if (expectedOptions && JSON.stringify(fields.flatMap(field => field.options?.map(option => option.text) ?? [])) !==
          JSON.stringify(expectedOptions)) page.findings.push(`option-text-mismatch:${number}`);
      const shared = redact(context.join('\n')).slice(0, 2500);
      if (expected?.shared?.[number - 1] && !shared.includes(expected.shared[number - 1])) page.findings.push(`missing-shared-material:${number}`);
      if (!prompt.trim() || /(?:密码|账号|学号|session|login)\s*[:=：]/i.test(row.prompt)) {
        page.findings.push(`semantic-case-omitted:${number}`);
        continue;
      }
      const options = [...new Set(fields.flatMap(field => field.options?.map(option => redact(option.text).slice(0, 160)) ?? []))].slice(0, 16);
      cases.push({id: `${id}:${number}`, site, question: redact(prompt).slice(0, 1800), shared, options,
        material, candidates: candidates ?? {}, expectedEvidence: expected?.evidence?.[number - 1] ?? null});
    }
    pages.push(page);
    return page;
  } finally {
    dom.window.close();
  }
}

for (const filename of (await readdir(harDir)).filter(name => /^(?:i\.mooc|mooc\d*|classviva|ucontent).*\.har$/i.test(name)).sort()) {
  let har;
  try { har = JSON.parse((await readFile(join(harDir, filename), 'utf8')).replace(/^\uFEFF/, '')); }
  catch (error) {
    pages.push({id: filename, source: 'HAR', failed: error.name});
    continue;
  }
  let count = 0;
  for (const {request, response} of har.log.entries) {
    const url = new URL(request.url);
    const site = url.hostname.endsWith('.chaoxing.com') ? 'chaoxing'
      : url.hostname === 'classviva.hkust-gz.edu.cn' ? 'classviva'
        : url.hostname === 'ucontent.unipus.cn' ? 'unipus' : null;
    if (!site || !rules[site][1].test(url.pathname) || request.method !== 'GET' ||
        response.status !== 200 || !response.content?.text) continue;
    const id = `${filename}:${++count}`;
    const {encoding, mimeType, text} = response.content;
    if (!/text\/html/i.test(mimeType)) {
      pages.push({id, source: 'HAR', site, skipped: 'non-rendered-content'});
      continue;
    }
    const html = encoding === 'base64' ? Buffer.from(text, 'base64').toString('utf8') : text;
    try {
      const page = await inspect({id, source: 'HAR', site, url: url.href, html});
      if (page.waitingForEditor && !page.groups.length) {
        await inspect({id: `${id}:editor`, source: 'HAR+simulated-editor', site, url: url.href, html, simulateEditor: true});
      }
    }
    catch (error) { pages.push({id, source: 'HAR', site, failed: error.name}); }
  }
}
for (const fixture of JSON.parse(await load('./worksheet-audit-fixtures.json'))) {
  await inspect({...fixture, source: 'fixture'});
}

function requestFor({site, question, shared, options, material, candidates}) {
  const questions = {
    needsMaterial: {type: 'noul', instructions: 'Does `question` explicitly refer to a separate source such as a passage, recording, picture, video, or handout? Text embedded directly in the question is not a separate source.'},
    readableEvidence: {type: 'noul', instructions: 'Does the text in `shared` contain the specific evidence requested by `question`? An empty string or attachment count is not readable evidence.'},
  };
  if (Object.keys(candidates).length >= 2) {
    questions.anyCandidate = {type: 'noul', instructions: 'Does any text in `candidates` contain the specific evidence requested by `question`?'};
    questions.bestCandidate = {type: 'choice', instructions: 'Which candidate most directly provides the evidence requested by `question`?',
      criteria: Object.fromEntries(Object.keys(candidates).map(name => [name, `The evidence in candidates.${name}`]))};
  }
  return {model: 'jev-latest', state: {site, question, shared, options, material, candidates}, questions};
}

const output = resolve('build/worksheet-jev-audit');
await mkdir(output, {recursive: true});
const jsonl = values => values.map(value => JSON.stringify(value)).join('\n') + '\n';
const requests = cases.map(({id, expectedEvidence, ...details}) => ({id, expectedEvidence, payload: requestFor(details)}));
await writeFile(join(output, 'pages.json'), JSON.stringify(pages, null, 2));
await writeFile(join(output, 'requests.jsonl'), jsonl(requests));
console.log(`${pages.length} pages; ${pages.filter(page => page.skipped).length} not rendered; ${requests.length} semantic cases`);
for (const page of pages.filter(page => page.findings?.length || page.failed)) {
  console.log(`${page.id}: ${(page.findings ?? [page.failed]).join(', ')}`);
}
if (pages.some(page => page.failed || page.findings?.some(finding => !finding.startsWith('semantic-case-omitted:')))) {
  process.exitCode = 1;
}
