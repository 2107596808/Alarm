// Show the saved deadline only when the page identifies the same quiz activity.
(() => {
  const courseModule = new URLSearchParams(location.search).get('cmid') ||
    document.body.className.match(/(?:^|\s)cmid-(\d+)(?:\s|$)/)?.[1];
  const form = document.querySelector('form#responseform');
  if (!courseModule || !form) return;
  const note = document.createElement('aside');
  note.className = 'study-alarm-deadline';
  const formatter = new Intl.DateTimeFormat('zh-CN', { timeZone: 'Asia/Shanghai', dateStyle: 'medium', timeStyle: 'short' });
  function display(tasks = []) {
    const task = tasks.find(item => item.id === courseModule);
    if (!task?.due) { note.remove(); return; }
    note.textContent = '作业截止（北京时间） ' + formatter.format(task.due);
    form.before(note);
  }
  chrome.storage.local.get('tasks').then(({ tasks }) => display(tasks));
  chrome.storage.onChanged.addListener((changes, area) => {
    if (area === 'local' && changes.tasks) display(changes.tasks.newValue);
  });
})();
