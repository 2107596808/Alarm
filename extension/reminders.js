import { mergeClassvivaTasks, syncClassviva } from './adapters/classviva.js';
import { syncTimetable } from './adapters/gdut.js';
import { errorStatus } from './adapters/common.js';
import { readAppSnapshot, snapshotLimit } from './snapshot.js';

const byId = id => document.getElementById(id);
const store = chrome.storage.local;
const time = new Intl.DateTimeFormat('zh-CN', { timeZone: 'Asia/Shanghai', month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' });
const states = { full: '已满分', below: '未满分', pending: '待完成', in_progress: '进行中', unknown: '状态待确认' };

function render({ schedule, changes = [], tasks }) {
  byId('schedule-status').textContent = schedule ? (changes.length ? '' : '已同步，暂无课表变动。') : '点击同步读取课表。';
  byId('quiz-status').textContent = tasks ? (tasks.length ? '' : '暂无作业。') : '点击同步读取作业。';
  byId('changes').replaceChildren(...changes.map(text => {
    const item = document.createElement('li');
    item.textContent = text;
    return item;
  }));
  byId('quizzes').replaceChildren(...(tasks ?? []).map(task => {
    const item = document.createElement('li');
    const link = document.createElement('a');
    link.href = task.url;
    link.target = '_blank';
    link.rel = 'noopener';
    link.textContent = task.title;
    item.append(link, ' · ' + (states[task.state] || states.unknown));
    if (task.due) item.append(' · ' + time.format(task.due) + ' 截止');
    return item;
  }));
}

async function refreshSchedule() {
  const current = await syncTimetable();
  const { schedule } = await store.get('schedule');
  const previous = schedule?.term === current.term ? schedule.records : {};
  const changes = [];
  for (const [week, lessons] of Object.entries(current.records)) {
    if (previous[week] && JSON.stringify(lessons) !== JSON.stringify(previous[week])) {
      changes.push('第 ' + week + ' 周课表有变动');
    }
  }
  await store.set({ schedule: { ...current, records: { ...previous, ...current.records } }, changes });
  return current.message;
}

async function refreshQuizzes() {
  const result = await syncClassviva();
  const { tasks = [] } = await store.get('tasks');
  await store.set({ tasks: mergeClassvivaTasks(result, tasks) });
  return result.message;
}

const keys = ['schedule', 'changes', 'tasks'];
const siteLabels = { classviva: 'Classviva', chaoxing: '超星', unipus: 'U校园', gdut: '广工教务' };
async function renderSnapshot() {
  const { appSnapshot } = await store.get('appSnapshot');
  byId('snapshot-clear').hidden = !appSnapshot;
  byId('snapshot-status').textContent = appSnapshot
    ? '此快照需重新导入才能更新。' : '在应用「数据与工具」导出，再在这里导入。';
  byId('snapshot-tasks').replaceChildren(...(appSnapshot?.tasks ?? [])
    .filter(task => task.due > Date.now()).sort((left, right) => left.due - right.due).map(task => {
      const row = document.createElement('li');
      row.textContent = `${siteLabels[task.site]} · ${task.title} · ${states[task.state]} · ${time.format(task.due)} 截止`;
      return row;
    }));
}
byId('snapshot-file').addEventListener('change', async ({ target }) => {
  const [file] = target.files;
  if (!file) return;
  try {
    if (file.size > snapshotLimit) throw new Error('too large');
    await store.set({ appSnapshot: readAppSnapshot(await file.text()) });
    await renderSnapshot();
  } catch (_) {
    byId('snapshot-status').textContent = '无法导入。请选用学习台导出的扩展快照（不超过 2 MB）。';
  } finally {
    target.value = '';
  }
});
byId('snapshot-clear').addEventListener('click', async () => {
  await store.remove('appSnapshot');
  await renderSnapshot();
});
byId('refresh').addEventListener('click', async () => {
  byId('refresh').disabled = true;
  try {
    for (const id of ['schedule-status', 'quiz-status']) byId(id).textContent = '正在同步…';
    const results = await Promise.allSettled([refreshSchedule(), refreshQuizzes()]);
    render(await store.get(keys));
    results.forEach((result, index) => {
      const text = result.status === 'fulfilled' ? result.value : errorStatus(result.reason).message;
      if (text) byId(['schedule-status', 'quiz-status'][index]).textContent = text;
    });
  } finally {
    byId('refresh').disabled = false;
  }
});
render(await store.get(keys));
await renderSnapshot();
