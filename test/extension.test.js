import assert from 'node:assert/strict';
import { access, readFile } from 'node:fs/promises';
import test from 'node:test';
import { classvivaUrl, mergeClassvivaTasks, parseDeadline, parseQuiz, syncClassviva } from '../extension/adapters/classviva.js';
import { read } from '../extension/adapters/common.js';

test('扩展声明的后台、弹窗和作答页资源都可加载', async () => {
  const base = new URL('../extension/', import.meta.url);
  const manifest = JSON.parse(await readFile(new URL('manifest.json', base), 'utf8'));
  const popup = await readFile(new URL(manifest.action.default_popup, base), 'utf8');
  const assets = [manifest.background.service_worker,
    ...manifest.content_scripts.flatMap(script => [...script.js, ...script.css]),
    ...Array.from(popup.matchAll(/(?:src|href)="([^"]+)"/g), match => match[1])];
  await Promise.all(assets.map(path => access(new URL(path, base))));
});

test('扩展截止时间按东八区解析中文上下午夜、英文时制及 24 小时制', () => {
  for (const [time, hour] of [['下午 3:30', 15], ['下午12:30', 12], ['上午12:30', 0],
    ['3:30 下午', 15], ['3:30pm', 15], ['3:30 AM', 3], ['15:30', 15]]) {
    assert.equal(parseDeadline('2026年11月20日 ' + time), Date.UTC(2026, 10, 20, hour - 8, 30), time);
  }
  for (const time of ['下午 13:30', '24:30', '10:60', '00:30 pm']) {
    assert.equal(parseDeadline('2026年11月20日 ' + time), null, time);
  }
});

test('扩展以已选课程接口为准，区分空列表和暂时读取失败', async context => {
  const dashboard = '<script>M.cfg = {"sesskey": "FixtureKey123"};</script>';
  const coursePage = '<main>Course fixture</main>';
  const title = '高等数学';
  const course = new URL('/course/view.php?id=17', classvivaUrl).href;
  const quiz = new URL('/mod/quiz/view.php?id=21', classvivaUrl).href;
  const quizLink = {
    textContent: '单元练习 测验',
    getAttribute: () => quiz,
    querySelector: () => null,
    closest: () => ({ querySelectorAll: () => [] })
  };
  const logout = 'a[href*="/login/logout.php"]';
  const documents = new Map([
    [dashboard, { body: { id: 'page-my-index' }, querySelector: selector => selector === logout ? {} : null }],
    [title, { body: { textContent: title }, querySelector: () => null }],
    [coursePage, {
      body: { id: 'page-course-view-topics' },
      querySelector: selector => [logout, '[role="main"]'].includes(selector) ? {} : null,
      querySelectorAll: () => [quizLink]
    }]
  ]);
  const originalParser = Object.getOwnPropertyDescriptor(globalThis, 'DOMParser');
  Object.defineProperty(globalThis, 'DOMParser', {
    configurable: true,
    value: class {
      parseFromString(source) { return documents.get(source); }
    }
  });
  context.after(() => {
    if (originalParser) Object.defineProperty(globalThis, 'DOMParser', originalParser);
    else Reflect.deleteProperty(globalThis, 'DOMParser');
  });
  let enrolled = null;
  context.mock.method(globalThis, 'fetch', async (input, options) => {
    const url = new URL(input);
    assert.equal(options.credentials, 'include');
    if (url.href === classvivaUrl) return new Response(dashboard);
    if (url.href === course) return new Response(coursePage);
    if (url.href === quiz) return new Response('', { status: 503 });
    assert.equal(url.pathname, '/lib/ajax/service.php');
    assert.equal(url.searchParams.get('sesskey'), 'FixtureKey123');
    assert.equal(options.method, 'POST');
    const [query] = JSON.parse(options.body);
    assert.equal(query.methodname, url.searchParams.get('info'));
    assert.equal(query.args.classification, 'all');
    if (!enrolled) return new Response('', { status: 503 });
    return Response.json([{ error: false, data: { courses: enrolled } }]);
  });
  await assert.rejects(syncClassviva(), /HTTP 503/);
  enrolled = [];
  assert.deepEqual(await syncClassviva(), { tasks: [], failedCourses: [], status: 'ok', message: '' });

  enrolled = [{ id: 17, fullname: title }];
  const partial = await syncClassviva();
  assert.equal(partial.status, 'partial');
  assert.equal(partial.tasks[0].url, quiz);
  assert.equal(partial.tasks[0].stale, true);
  const prior = { ...partial.tasks[0], due: Date.now() + 3600000, state: 'below', score: 8, maximum: 10 };
  assert.deepEqual(mergeClassvivaTasks(partial, [prior]), [prior]);
});

test('扩展保留失败课程的旧提醒，成功同步后按新作业和成绩更新', () => {
  const due = Date.now() + 3600000;
  const previous = [
    { id: '21', courseId: '17', course: '高等数学', due, state: 'below', score: 8, maximum: 10 },
    { id: '22', courseId: '17', course: '高等数学', due, state: 'pending' },
    { id: '23', courseId: '18', course: '高等数学', due, state: 'pending' }
  ];
  const refreshed = { ...previous[0], state: 'full', score: 10 };
  assert.deepEqual(mergeClassvivaTasks({
    tasks: [refreshed],
    failedCourses: [{ id: '18', title: '高等数学' }]
  }, previous), [refreshed, { ...previous[2], stale: true }]);
  assert.deepEqual(mergeClassvivaTasks({ tasks: [], failedCourses: [] }, previous), []);
});

test('扩展角标计入状态待确认的临期作业，过期后移除', async context => {
  const day = 24 * 60 * 60 * 1000;
  const base = Date.UTC(2026, 10, 29);
  let now = base;
  let badge;
  let when;
  let changed;
  const event = { addListener() {} };
  context.mock.method(Date, 'now', () => now);
  const previous = Object.getOwnPropertyDescriptor(globalThis, 'chrome');
  context.after(() => {
    if (previous) Object.defineProperty(globalThis, 'chrome', previous);
    else Reflect.deleteProperty(globalThis, 'chrome');
  });
  Object.defineProperty(globalThis, 'chrome', { configurable: true, value: {
    runtime: { onInstalled: event, onStartup: event },
    storage: {
      local: { get: async () => ({ tasks: [
        { state: 'unknown', due: base + 1000 },
        { state: 'full', due: base + 1000 },
        { state: 'unknown', due: base + day + 5000 },
        { state: 'pending', due: base - 1000 },
        { state: 'unknown', due: null }
      ] }) },
      onChanged: { addListener(listener) { changed = listener; } }
    },
    alarms: {
      onAlarm: event,
      async create(name, schedule) { when = schedule.when; },
      async clear() { when = undefined; }
    },
    action: { async setBadgeText({ text }) { badge = text; } }
  } });
  await import('../extension/background.js');
  await changed({ tasks: {} }, 'local');
  assert.equal(badge, '1');
  assert.equal(when, base + 1000);
  now = base + 1000;
  await changed({ tasks: {} }, 'local');
  assert.equal(badge, '');
  assert.equal(when, base + 5000);
  now = base + 5000;
  await changed({ tasks: {} }, 'local');
  assert.equal(badge, '1');
  assert.equal(when, base + day + 5000);
});

test('扩展不把 HTTP 403 当成登录失效', async context => {
  let status = 403;
  context.mock.method(globalThis, 'fetch', async () => new Response('', { status }));
  await assert.rejects(read(classvivaUrl), { code: 'error', message: /HTTP 403/ });
  status = 401;
  await assert.rejects(read(classvivaUrl), { code: 'login' });
});

test('扩展导入主应用快照，保留超星和 U校园且丢弃凭据与链接', async () => {
  const { readAppSnapshot, reminderTasks } = await import('../extension/snapshot.js');
  const due = Date.UTC(2026, 11, 1);
  const snapshot = readAppSnapshot(JSON.stringify({format: 'StudyAlarm.extension-snapshot', version: 1,
    generated: due, tasks: [
      { site: 'chaoxing', state: 'pending', title: '章节测验', due, url: 'https://example.invalid/private' },
      { site: 'unipus', state: 'unknown', title: '必修练习', due, password: 'fixture-secret' },
      { site: 'classviva', state: 'below', title: '数学作业', due }
    ] }));
  assert.deepEqual(reminderTasks({ appSnapshot: snapshot, tasks: [] }).map(task => task.site), ['chaoxing', 'unipus']);
  assert.equal(reminderTasks({ appSnapshot: snapshot }).length, 3);
  assert.doesNotMatch(JSON.stringify(snapshot), /fixture-secret|private/);
});

test('扩展识别 Classviva 的最终成绩整句', async context => {
  const main = {
    querySelector() { return null; },
    querySelectorAll() { return [{ textContent: '您这次测验的最终成绩是9.00/9.00。' }]; }
  };
  const previous = Object.getOwnPropertyDescriptor(globalThis, 'DOMParser');
  context.after(() => {
    if (previous) Object.defineProperty(globalThis, 'DOMParser', previous);
    else Reflect.deleteProperty(globalThis, 'DOMParser');
  });
  Object.defineProperty(globalThis, 'DOMParser', {
    configurable: true,
    value: class {
      parseFromString() {
        return {
          body: { id: 'page-mod-quiz-view' },
          querySelectorAll: () => [],
          querySelector: selector => selector === '[role="main"]' || selector.includes('/login/logout.php') ? main : null
        };
      }
    }
  });
  assert.deepEqual(parseQuiz('', { id: 'fixture', due: null }), {
    id: 'fixture', due: null, state: 'full', score: 9, maximum: 9
  });
});
