import { CLASSVIVA, clean, html, mapRequests, read, SiteError } from "./common.js";

export const classvivaUrl = `${CLASSVIVA}/my/`;

function link(anchor, pathname) {
  try {
    const url = new URL(anchor.getAttribute("href"), CLASSVIVA);
    const id = url.searchParams.get("id");
    if (url.origin === CLASSVIVA && url.pathname === pathname && /^\d+$/.test(id ?? "")) {
      return { id, url: `${CLASSVIVA}${pathname}?id=${id}` };
    }
  } catch {}
  return null;
}

function signedIn(document) {
  if (!document.querySelector('a[href*="/login/logout.php"]')) {
    throw new SiteError("请在当前浏览器登录 Classviva 后重试。", "login");
  }
}

async function enrolledCourses(text) {
  const document = html(text);
  signedIn(document);
  if (document.body.id !== "page-my-index") throw new SiteError("无法识别 Classviva 课程面板。");
  const sessionKey = text.match(/"sesskey"\s*:\s*"([a-z0-9]+)"/i)?.[1];
  if (!sessionKey) throw new SiteError("暂时无法读取 Classviva 已选课程。");
  const method = "core_course_get_enrolled_courses_by_timeline_classification";
  const url = new URL("/lib/ajax/service.php", CLASSVIVA);
  url.search = new URLSearchParams({ sesskey: sessionKey, info: method });
  const courses = new Map();
  const limit = 30;
  let offset = 0;
  while (offset < 300) {
    const payload = await read(url, {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Requested-With": "XMLHttpRequest" },
      body: JSON.stringify([{
        index: 0,
        methodname: method,
        args: {
          classification: "all",
          limit, offset, sort: "fullname",
          customfieldname: "", customfieldvalue: "",
          requiredfields: ["id", "fullname", "shortname", "showcoursecategory", "showshortname", "visible", "enddate"]
        }
      }])
    });
    let message;
    try {
      const result = JSON.parse(payload);
      if (Array.isArray(result)) message = result[0];
    } catch {}
    if (["invalidsesskey", "requireloginerror", "notloggedin"].includes(message?.exception?.errorcode)) {
      throw new SiteError("Classviva 登录状态已失效，请先登录原站。", "login");
    }
    const rows = message?.data?.courses;
    if (message?.error !== false || !Array.isArray(rows)) {
      throw new SiteError("Classviva 返回了不可用的课程列表。");
    }
    for (const row of rows) {
      const id = String(row?.id ?? "");
      const title = typeof row?.fullname === "string" ? clean(html(row.fullname).body.textContent) : "";
      if (!/^\d+$/.test(id) || !title) throw new SiteError("Classviva 返回了不完整的课程数据。");
      courses.set(id, { id, title, url: `${CLASSVIVA}/course/view.php?id=${id}` });
    }
    if (rows.length < limit) return [...courses.values()];
    const next = message.data.nextoffset;
    offset = Number.isInteger(next) && next > offset ? next : offset + rows.length;
  }
  throw new SiteError("Classviva 已选课程列表超过可读取范围。");
}

const monthNames = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];

export function parseDeadline(value) {
  const text = clean(value).replace(/[,，]/g, " ");
  const numeric = text.match(/(\d{4})\s*(?:年|-|\/)\s*(\d{1,2})\s*(?:月|-|\/)\s*(\d{1,2})(?:日)?/);
  const english = text.match(/(\d{1,2})\s+([a-z]{3,9})\s+(\d{4})/i)
    || text.match(/([a-z]{3,9})\s+(\d{1,2})\s+(\d{4})/i);
  let year, month, day;
  if (numeric) {
    [, year, month, day] = numeric;
  } else if (english) {
    year = english[3];
    const dayFirst = /^\d/.test(english[1]);
    day = english[dayFirst ? 1 : 2];
    month = monthNames.indexOf(english[dayFirst ? 2 : 1].slice(0, 3).toLowerCase()) + 1;
  } else {
    return null;
  }
  const time = text.match(/(上午|下午)?\s*\b(\d{1,2}):(\d{2})(?!\d)\s*([ap]m\b|上午|下午)?/i);
  if (!time || month < 1 || month > 12 || day < 1 || day > 31) return null;
  const meridiem = (time[1] || time[4])?.toLowerCase();
  let hour = Number(time[2]);
  const minute = Number(time[3]);
  if (hour > 23 || minute > 59) return null;
  if (meridiem) {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (["pm", "下午"].includes(meridiem) ? 12 : 0);
  }
  const timestamp = Date.UTC(year, month - 1, day, hour - 8, minute);
  const date = new Date(timestamp + 8 * 3600000);
  return date.getUTCDate() === Number(day) ? timestamp : null;
}

function deadline(container) {
  const dates = container?.querySelectorAll('[data-region="activity-dates"] strong, [data-region="activity-dates"] b') ?? [];
  for (const label of dates) {
    if (/^(closes?|due(?: date)?|关闭(?:时间)?|截止(?:日期|时间)?|结束(?:时间)?)\s*[:：]?\s*$/i.test(clean(label.textContent))) {
      const node = label.parentElement.querySelector("time[datetime]");
      const absolute = node?.getAttribute("datetime");
      if (absolute && /(?:Z|[+-]\d\d:\d\d)$/i.test(absolute) && Number.isFinite(Date.parse(absolute))) {
        return Date.parse(absolute);
      }
      return parseDeadline(label.parentElement.textContent);
    }
  }
  return null;
}

export function parseCourse(text, course) {
  const document = html(text);
  signedIn(document);
  if (!document.body.id.startsWith("page-course-view") || !document.querySelector('[role="main"]')) {
    throw new SiteError("无法识别 Classviva 课程页面。");
  }
  const tasks = new Map();
  for (const anchor of document.querySelectorAll('[role="main"] a[href*="/mod/quiz/view.php"]')) {
    const quiz = link(anchor, "/mod/quiz/view.php");
    const card = anchor.closest('[data-region="activity-card"], li.activity');
    if (!quiz || !card || tasks.has(quiz.id)) continue;
    const title = clean((anchor.querySelector(".instancename") ?? anchor).textContent)
      .replace(/\s*(测验|Quiz)\s*$/i, "").trim();
    if (title) tasks.set(quiz.id, { ...quiz, title, courseId: course.id, course: course.title, due: deadline(card) });
  }
  return [...tasks.values()];
}

function gradePair(text) {
  const pairs = [...text.matchAll(/(-?\d+(?:[.,]\d+)?)\s*(?:\/|out of)\s*(\d+(?:[.,]\d+)?)/gi)];
  const pair = pairs.at(-1);
  if (!pair) return null;
  const score = Number(pair[1].replace(",", "."));
  const maximum = Number(pair[2].replace(",", "."));
  return maximum > 0 ? { score, maximum } : null;
}

export function parseQuiz(text, task) {
  const document = html(text);
  signedIn(document);
  if (document.body.id !== "page-mod-quiz-view") throw new SiteError("无法识别 Classviva 作业详情。");
  const main = document.querySelector('[role="main"]');
  if (!main) throw new SiteError("Classviva 作业详情缺少内容区。");
  const headings = main.querySelectorAll("h2, h3, h4, #feedback, .quizgradefeedback");
  const overall = /^(?:(?:最高分|最终成绩|综合成绩|成绩|评分|您的成绩|your (?:final )?grade|highest grade|final grade|overall grade)\s*[:：]|您(?:这次|本次)测验的最终成绩\s*(?:是|为|[:：])|your final grade for this quiz\s+(?:is\b|[:：]))/i;
  let grade = [...headings].map(node => clean(node.textContent))
    .filter(value => overall.test(value)).map(gradePair).find(Boolean);
  if (!grade) {
    grade = [...main.querySelectorAll("#feedback h3, .gradingoption h3")]
      .map(node => gradePair(clean(node.textContent))).find(Boolean);
  }
  const attempts = main.querySelector(".quizattemptsummary, .quizattempt table");
  if (!grade && attempts) {
    const headers = [...attempts.querySelectorAll("thead th")];
    const gradeColumn = headers.findIndex(node => /(?:grade|成绩|得分|分数|评分)\s*\/\s*\d/i.test(clean(node.textContent)));
    const maximum = gradeColumn >= 0 ? gradePair(`0 ${clean(headers[gradeColumn].textContent).match(/\/\s*[\d.,]+/)?.[0]}`)?.maximum : null;
    const rows = [...attempts.querySelectorAll("tbody tr")];
    const best = rows.find(row => row.classList.contains("bestrow"));
    const selected = best ?? (rows.length === 1 ? rows[0] : null);
    const value = clean(selected?.cells[gradeColumn]?.textContent);
    if (maximum && /^-?\d+(?:[.,]\d+)?$/.test(value)) grade = { score: Number(value.replace(",", ".")), maximum };
  }
  const due = deadline(document) ?? task.due;
  const linkToAttempt = main.querySelector('a[href*="/mod/quiz/attempt.php"], form[action*="/mod/quiz/attempt.php"]');
  const startForm = main.querySelector('form[action*="/mod/quiz/startattempt.php"]');
  const attemptText = clean(main.querySelector(".quizattempt")?.textContent);
  const inProgress = linkToAttempt || /in progress|进行中|正在进行|继续试答|continue (?:the |your )?(?:last )?attempt/i.test(attemptText);
  const startText = clean(startForm?.textContent);
  const isRetry = /reattempt|re-attempt|again|重新|再次|继续|continue/i.test(startText);
  const state = grade ? (grade.score >= grade.maximum ? "full" : "below")
    : inProgress ? "in_progress"
      : !attempts && !attemptText && startForm && !isRetry ? "pending" : "unknown";
  return { ...task, due, state, score: grade?.score ?? null, maximum: grade?.maximum ?? null };
}

export async function syncClassviva(now = Date.now()) {
  const courses = await enrolledCourses(await read(classvivaUrl));
  const courseResults = await mapRequests(courses, async course => parseCourse(await read(course.url), course));
  const failedCourses = courses.filter((course, index) => courseResults[index].status === "rejected");
  if (courses.length && failedCourses.length === courses.length) throw courseResults[0].reason;
  const candidates = courseResults.flatMap(result => result.status === "fulfilled" ? result.value : []);
  const relevant = [...new Map(candidates.map(task => [task.id, task])).values()]
    .filter(task => task.due === null || task.due > now - 86400000);
  const taskResults = await mapRequests(relevant, async task => parseQuiz(await read(task.url), task));
  let failedTasks = 0;
  const tasks = relevant.map((task, index) => {
    if (taskResults[index].status === "fulfilled") return taskResults[index].value;
    failedTasks += 1;
    return { ...task, state: "unknown", score: null, maximum: null, stale: true };
  });
  const partial = failedCourses.length || failedTasks;
  return {
    tasks,
    failedCourses,
    status: partial ? "partial" : "ok",
    message: partial ? `有 ${failedCourses.length} 门课程和 ${failedTasks} 项作业读取失败，将在下次同步重试。` : ""
  };
}

export function mergeClassvivaTasks({ tasks, failedCourses }, previous) {
  const cached = new Map(previous.map(task => [task.id, task]));
  const found = new Set(tasks.map(task => task.id));
  const retained = previous.filter(task => !found.has(task.id) &&
    failedCourses.some(course => task.courseId ? task.courseId === course.id : task.course === course.title));
  return [
    ...tasks.map(task => {
      const prior = cached.get(task.id);
      if (!task.stale || !prior) return task;
      return {
        ...task,
        due: task.due ?? prior.due,
        state: prior.state,
        score: prior.score,
        maximum: prior.maximum
      };
    }),
    ...retained.map(task => ({ ...task, stale: true }))
  ];
}
