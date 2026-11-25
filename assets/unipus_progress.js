(() => {
  const home = 'https://uai.unipus.cn';
  const content = 'https://ucontent.unipus.cn';
  if (window.origin !== home || window.studyAlarmUnipusProgress) return;

  const catalogPath = '/api/cmgt/course/getHomeCourseListByStudent';
  const progressPath = /^\/course\/api\/v2\/course_progress\/([^/]+)\/(?:([^/]+)\/)?[^/]+\/[\w.-]+\/?$/;
  let catalog;
  const directories = new Map();

  function route(address, method) {
    if (String(method).toUpperCase() !== 'GET') return null;
    try {
      const url = new URL(address, document.baseURI);
      if (url.origin === home && url.pathname === catalogPath) return {};
      const match = url.origin === content && url.pathname.match(progressPath);
      if (match && location.pathname.startsWith('/app/cmgt/resource-detail/')) {
        return { page: location.pathname, course: decodeURIComponent(match[1]), unit: match[2] };
      }
    } catch {}
    return null;
  }

  function remember(target, status, value) {
    const record = { status, value };
    if (!target.course) {
      catalog = record;
    } else {
      if (!directories.has(target.page)) directories.set(target.page, new Map());
      const courses = directories.get(target.page);
      if (!courses.has(target.course)) courses.set(target.course, new Map());
      courses.get(target.course).set(target.unit || '', record);
    }
  }

  const opened = new WeakMap();
  const { open, send } = XMLHttpRequest.prototype;
  XMLHttpRequest.prototype.open = function (method, address) {
    const result = Reflect.apply(open, this, arguments);
    opened.set(this, route(address, method));
    return result;
  };
  XMLHttpRequest.prototype.send = function () {
    const target = opened.get(this);
    if (target) this.addEventListener('load', () => {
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
    const pending = Reflect.apply(fetchPage, this, arguments);
    const target = route(input?.url || input, options?.method || input?.method || 'GET');
    if (target) pending.then(response => {
      response.clone().json().then(
        value => remember(target, response.status, value),
        () => remember(target, response.status),
      );
    }).catch(() => {});
    return pending;
  };

  window.studyAlarmUnipusProgress = (course, unit) => {
    if (course == null) return catalog;
    const courses = directories.get(location.pathname);
    const records = courses?.get(course) ||
      (courses?.size === 1 ? courses.values().next().value : null);
    return records?.get(unit || '');
  };
})();
