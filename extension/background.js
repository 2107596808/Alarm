import { reminderTasks } from './snapshot.js';

const day = 24 * 60 * 60 * 1000;

async function updateBadge() {
  const tasks = reminderTasks(await chrome.storage.local.get(['tasks', 'appSnapshot']));
  const now = Date.now();
  const active = tasks.filter(task => Number.isFinite(task.due) && task.due > now &&
    ['pending', 'in_progress', 'below', 'unknown'].includes(task.state));
  const upcoming = active.filter(task => task.due - now <= day);
  await chrome.action.setBadgeText({ text: upcoming.length ? String(upcoming.length) : '' });
  const next = Math.min(...active.map(task => task.due - now > day ? task.due - day : task.due));
  if (Number.isFinite(next)) await chrome.alarms.create('next-deadline', { when: next });
  else await chrome.alarms.clear('next-deadline');
}

chrome.runtime.onInstalled.addListener(updateBadge);
chrome.runtime.onStartup.addListener(updateBadge);
chrome.alarms.onAlarm.addListener(alarm => {
  if (alarm.name === 'next-deadline') return updateBadge();
});
chrome.storage.onChanged.addListener((changes, area) => {
  if (area === 'local' && (changes.tasks || changes.appSnapshot)) return updateBadge();
});
