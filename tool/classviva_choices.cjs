const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {JSDOM} = require('jsdom');
const source = readFileSync(require.resolve('../assets/answer.js'), 'utf8');

function page(body) {
  const {window} = new JSDOM(`<form id="responseform"><div class="que"><div class="local_testopaqueqe">
    ${body}</div></div></form>`, {
    url: 'https://classviva.hkust-gz.edu.cn/mod/quiz/attempt.php?attempt=1',
    pretendToBeVisual: true, runScripts: 'outside-only',
  });
  window.Element.prototype.getClientRects = () => [{width: 180, height: 180}];
  for (const prop of ['naturalWidth', 'naturalHeight']) {
    Object.defineProperty(window.HTMLImageElement.prototype, prop, {get: () => 180});
  }
  const answer = window.eval(`(${source})`);
  const call = (operation, answers = []) => answer({operation, answers, site: 'classviva', reportFilled: true});
  return {call, document: window.document};
}

for (const type of ['radio', 'checkbox']) {
  const {call, document} = page(`选择 <input type="checkbox" name="q1:1_:flagged">
    <label><input type="${type}" name="q1:1_AnSwEr0001" value="A">A. 甲</label>
    <label><input type="${type}" name="q1:1_AnSwEr0001" value="B">B. 乙</label>`);
  const fields = call('collect');
  assert.equal(fields.length, 1);
  const [field] = fields;
  assert.equal(field.kind, type === 'radio' ? 'single' : 'multiple');
  assert.deepEqual(Array.from(field.options, o => o.text), ['甲', '乙']);
  const optionSet = field.options.map(o => o.key);
  const optionKeys = type === 'radio' ? [optionSet[1]] : optionSet;
  const draft = {...field, choiceKind: field.kind, optionSet, optionKeys};
  const [edit] = call('fill', [draft]);
  assert.equal(document.querySelectorAll(':checked').length, optionKeys.length);
  assert.equal(call('fill', [draft]).length, 0);
  assert.equal(call('undoFill', [{...draft, previousIndex: edit.previousIndex}]).length, 1);
  assert.equal(document.querySelectorAll(':checked').length, 0);
}

const select = `<p>选图<select name="q1:2_AnSwEr0001"><option>?</option><option>A</option><option>B</option></select></p>`;
const b = `B. <a><img src="b.png"></a>`;
const [picture] = page(`${select}<p>${b}<br>A. <img src="a.png"></p>`).call("collect");
assert.deepEqual(Array.from(picture.options, o => o.text), ['A [题图 1]', 'B [题图 2]']);
assert(picture.options.every((o, i) => picture.media[i].optionImage && o.images[0].key === picture.media[i].key));
const [partial] = page(`${select}<p>${b}</p>`).call("collect");
assert.equal(partial.media[0].optionImage, false);
assert.equal(page('未知控件').call('status').skippedReasons['no-writable-control'], 1);

const dropdown = (n, hint) => `<select name="q1:1_AnSwEr000${n}"><option value="?">${hint}</option><option>A</option><option>B</option></select>`;
for (const hint of ["选择", "请选择", "?", "？"]) {
  const {call} = page(`分类 ${dropdown(1, hint)} ${dropdown(2, hint)}`);
  const fields = call("collect");
  assert.equal(fields.length, 2);
  assert(fields.every(f => !f.sequence && f.options.length === 2));
  const answers = fields.map(f => ({...f, choiceKind: f.kind, optionSet: f.options.map(o => o.key),
    optionKeys: [f.options[0].key]}));
  assert.equal(call("fill", answers).length, 2);
  assert.equal(call("undoFill", answers.map(a => ({...a, previousIndex: 0}))).length, 2);
}
const pairs = page(`一一匹配 ${dropdown(1, "?")} ${dropdown(2, "?")}`);
assert.equal(pairs.call("collect")[0].sequence, true);
assert.equal(pairs.call("worksheet")[1].sequence, true);
const blank = `<input name="q1:1_AnSwEr0001">`;
const broken = page(`混合 ${blank}<select name="q1:1_AnSwEr0002"><option>?</option></select>`);
assert.equal(broken.call("collect").length, 0);
assert.equal(broken.call("status").skipped[0].number, "1");
const pending = page(`计算 <span class="MathJax_Preview">[math]</span>${blank}`);
assert.equal(pending.call("status").waitingForEditor, true);
assert.equal(pending.call("collect").length, 0);
pending.document.querySelector("span").insertAdjacentHTML("afterend", `<script type="math/tex">x^2</script>`);
assert.match(pending.call("collect")[0].prompt, /x\^2/);
for (const [type, count] of [["radio", 8], ["checkbox", 6]]) {
  const {call} = page("选择" + Array.from({length: count}, (_, i) =>
    `<label><input type="${type}" name="q1:1_AnSwEr0001" value="${i}"><script type="math/tex">x^${i}</script></label>`).join(""));
  const [f] = call("collect");
  assert.equal(f.options.length, count);
  assert(f.options.every((o, i) => o.text.includes(`x^${i}`)));
  const optionKeys = f.options.slice(type === "radio" ? -1 : -3).map(o => o.key);
  const [edit] = call("fill", [{...f, choiceKind: f.kind, optionSet: f.options.map(o => o.key), optionKeys}]);
  assert.deepEqual(edit.selection, optionKeys);
}
