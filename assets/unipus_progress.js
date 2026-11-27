(() => {
  const home = 'https://uai.unipus.cn';
  const content = 'https://ucontent.unipus.cn';
  if (window.origin !== home || window.studyAlarmUnipusProgress) return;

  const catalogPath = '/api/cmgt/course/getHomeCourseListByStudent';
  const detailPath = '/api/tla/courseStudy/courseDetail';
  const coursePath = /^\/course\/api\/course\/([^/]+)\/default\/?$/;
  const directoryPath = /^\/app\/cmgt\/resource-detail\/([a-zA-Z0-9][a-zA-Z0-9_-]{0,79})$/;
  const courseId = /^course-v[23]:[\w+.-]{1,200}$/;
  const progressPath = /^\/course\/api\/v2\/course_progress\/([^/]+)\/(?:([^/]+)\/)?[^/]+\/[\w.-]+\/?$/;
  let catalog;
  const directories = new Map();
  const bindings = new Map();

  function route(address, method) {
    try {
      const url = new URL(address, document.baseURI);
      const verb = String(method).toUpperCase();
      const page = location.pathname;
      const directory = page.match(directoryPath);
      if (verb === 'POST' && directory && url.origin === home && url.pathname === detailPath) {
        return {kind: 'binding', page, resource: directory[1]};
      }
      if (verb !== 'GET') return null;
      if (url.origin === home && url.pathname === catalogPath) return {kind: 'catalog'};
      const match = url.origin === content && url.pathname.match(progressPath);
      if (match && directory) {
        return {kind: match[2] ? 'unit' : 'overview', page, course: decodeURIComponent(match[1]), unit: match[2]};
      }
      const courseMatch = url.origin === content && url.pathname.match(coursePath);
      if (courseMatch && directory) {
        return {kind: 'tree', page, course: decodeURIComponent(courseMatch[1])};
      }
    } catch {}
    return null;
  }

  function rememberBinding(target, status, body) {
    if (status !== 200 || typeof body !== 'string' || body.length > 10000) return;
    try {
      const {courseResourceId, resourceId, courseInstanceId} = JSON.parse(body);
      if (String(courseResourceId) !== target.resource ||
          typeof resourceId !== 'string' || !courseId.test(resourceId) ||
          typeof courseInstanceId !== 'string' || !courseId.test(courseInstanceId)) return;
      if (!bindings.has(target.page)) bindings.set(target.page, new Map());
      const courses = bindings.get(target.page);
      if (!courses.has(resourceId)) courses.set(resourceId, new Set());
      courses.get(resourceId).add(courseInstanceId);
    } catch {}
  }

  function remember(target, status, value) {
    const record = { status, value };
    if (target.kind === 'catalog') {
      catalog = record;
    } else {
      if (!directories.has(target.page)) directories.set(target.page, new Map());
      const courses = directories.get(target.page);
      if (!courses.has(target.course)) courses.set(target.course, new Map());
      courses.get(target.course).set(target.kind === 'unit' ? `unit:${target.unit}` : target.kind, record);
    }
  }

  const opened = new WeakMap();
  const { open, send } = XMLHttpRequest.prototype;
  XMLHttpRequest.prototype.open = function (method, address) {
    const result = Reflect.apply(open, this, arguments);
    opened.set(this, route(address, method));
    return result;
  };
  XMLHttpRequest.prototype.send = function (body) {
    const target = opened.get(this);
    if (target) this.addEventListener('load', () => {
      if (target.kind === 'binding') {
        rememberBinding(target, this.status, body);
        return;
      }
      let value;
      try {
        value = this.responseType === 'json' ? this.response : JSON.parse(this.responseText);
      } catch {}
      remember(target, this.status, value);
    }, { once: true });
    return Reflect.apply(send, this, arguments);
  };

  const fetchPage = window.fetch;
  window.fetch = function (input, options) {
    const target = route(input?.url || input, options?.method || input?.method || 'GET');
    let body;
    if (target?.kind === 'binding') {
      body = options?.body;
      if (body == null && input instanceof Request) {
        try { body = input.clone().text().catch(() => null); } catch {}
      }
    }
    const pending = Reflect.apply(fetchPage, this, arguments);
    if (target) pending.then(response => {
      if (target.kind === 'binding') {
        Promise.resolve(body).then(text => rememberBinding(target, response.status, text));
        return;
      }
      response.clone().json().then(
        value => remember(target, response.status, value),
        () => remember(target, response.status),
      );
    }).catch(() => {});
    return pending;
  };

  window.studyAlarmUnipusProgress = (kind, course, unit) => {
    if (kind === 'catalog') return catalog;
    const page = location.pathname;
    const courses = directories.get(page);
    const binding = bindings.get(page)?.get(course);
    if (binding?.size > 1) return {unmatched: true};
    const runtime = binding?.size === 1 ? binding.values().next().value : course;
    const record = courses?.get(runtime)?.get(kind === 'unit' ? `unit:${unit}` : kind) ??
      (kind === 'tree' ? courses?.get(course)?.get('tree') : null);
    if (!record) {
      return courses?.size && !courses.has(runtime) ? {unmatched: true} : null;
    }
    const reported = record?.value?.rt?.tutorialId;
    if (kind !== 'tree' && typeof reported === 'string' && reported && reported !== runtime) {
      return {unmatched: true};
    }
    return record;
  };
})();
