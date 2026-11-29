const sites = new Set(['gdut', 'classviva', 'chaoxing', 'unipus']);
const active = new Set(['pending', 'in_progress', 'below', 'unknown']);
export const snapshotLimit = 2 * 1024 * 1024;

export function readAppSnapshot(raw) {
  const value = JSON.parse(raw);
  if (value?.format !== 'StudyAlarm.extension-snapshot' || value.version !== 1 ||
      !Number.isSafeInteger(value.generated) || !Array.isArray(value.tasks) || value.tasks.length > 2000) {
    throw new Error('不支持的学习台快照。');
  }
  const tasks = value.tasks.map(task => {
    if (!task || !sites.has(task.site) || !active.has(task.state) ||
        typeof task.title !== 'string' || task.title.length > 1000 ||
        !Number.isSafeInteger(task.due) || task.due < 946684800000 || task.due > 4133980800000) {
      throw new Error('快照中有无效的作业记录。');
    }
    return { site: task.site, title: task.title, state: task.state, due: task.due };
  });
  return { generated: value.generated, tasks };
}

export function reminderTasks({ tasks, appSnapshot }) {
  const imported = appSnapshot?.tasks ?? [];
  return tasks == null ? imported : [...tasks, ...imported.filter(task => task.site !== 'classviva')];
}
