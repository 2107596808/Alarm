const assert = require("node:assert/strict");
const {JSDOM} = require("jsdom");
const fs = require("node:fs");
const load = name => fs.readFileSync(require.resolve(`../assets/${name}.js`), "utf8");
const oral = load("answer").match(/const unipusOral = [^;]+;/)[0];
const flow = eval(`(()=>{${oral}return [(${load("worksheet_flow")}),unipusOral]})()`);
function fixture(material) {
  const {window} = new JSDOM(`<section class="question-abs-question"><div class="abs-direction">Listen first.</div>${material}
    <div class="oral-study-sentence"><div class="sentence-html-container">Question 1</div>
    <div class="ucomp-recorder"><button class="button-record">Record</button></div></div></section>`);
  const doc = window.document;
  const args = {site:"unipus", documents:[{doc}], activeDocument:()=>true, visible:n=>!!n && !n.closest("[hidden]"),
    unipusStatus:()=>({oral:true}), unipusBankScope:()=>"", fingerprint:s=>s, unipusOral:flow[1],
    oralFigures: root => [...root.querySelectorAll(".question-material img")].map(node => ({node, key:node.src, ready:true})),
    worksheetBinding:(_, node)=>({worksheetInstance:node.tagName || "doc"})};
  const call = req=>flow[0](req,args);
  return {doc,call,page:call({})};
}
const pair = fixture(`<div class="audio-origin"><button>First</button><button>Second</button></div>`);
assert(pair.page.tickets["questionAudio:0"] && pair.page.tickets["questionAudio:1"]);
assert.equal(pair.page.recordings[0].prompt,"Question 1");
assert(pair.page.tickets["record:0"]);
const single = fixture(`<audio controls></audio><div class="audio-replay"><audio controls></audio></div>`);
assert.equal(single.page.tickets["questionAudio:0"],"AUDIO");
assert(!single.page.tickets["questionAudio:1"]);
const illustrated = fixture(`<div class="question-material">Look at the chart.<img src="chart.png"></div>`);
assert.match(illustrated.page.instructions, /Look at the chart/);
assert.deepEqual(illustrated.page.oralImages, [{key:"chart.png", ready:true}]);
illustrated.doc.querySelector("img").src = "other.png";
assert.notEqual(illustrated.call({}).version, illustrated.page.version);

// A single mounted question is not the entire two-question exercise.
const staged = fixture(`<audio controls></audio><div class="question-common-course-page"><a class="btn">下一题</a></div>`);
assert(staged.page.tickets.next);
const oldAudio = {key:staged.page.key, action:"questionAudio:0", ticket:staged.page.tickets["questionAudio:0"],
  version:staged.page.version, expiresAt:Date.now()+5000};
staged.doc.querySelector(".sentence-html-container").textContent = "Question 2";
assert.equal(staged.call({}).recordings[0].prompt, "Question 2");
assert.equal(staged.call(oldAudio), false);
staged.doc.querySelector(".button-record").setAttribute("aria-pressed", "true");
assert.deepEqual(Object.keys(staged.call({}).tickets), ["stop:0"]);
const mixed = fixture(`<input type="text"><div class="question-stem">Discuss your findings.</div>`);
assert.match(mixed.page.instructions, /Discuss your findings/);
assert(mixed.page.tickets["record:0"]);
