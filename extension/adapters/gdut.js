import { clean, GDUT, html, mapRequests, read, SiteError } from "./common.js";

export const timetableUrl = `${GDUT}/xsgrkbcx!xsgrkbMain.action`;

export function parseTerm(text) {
  const term = html(text).querySelector("#xnxqdm option[selected]");
  const week = text.match(/\bvar\s+val\s*=\s*['"](\d*)['"]\s*\|\|\s*['"](\d+)['"]/)?.slice(1).find(Boolean);
  if (!/^\d+$/.test(term?.value ?? "") || !(Number(week) >= 1 && Number(week) <= 22)) {
    throw new SiteError("无法识别当前学期或教学周。");
  }
  return { term: term.value, label: clean(term.textContent), currentWeek: Number(week) };
}

export function parseWeek(text) {
  let payload;
  try {
    const json = text.replace(/"(?:\\[\s\S]|[^"\\])*"|([{,]\s*)([A-Za-z_]\w*)(?=\s*:)/g,
      (match, prefix, key) => key ? `${prefix}"${key}"` : match);
    payload = JSON.parse(json);
  } catch {
    if (text.trimStart().startsWith("<")) html(text);
    throw new SiteError("课表周数据格式发生变化。");
  }
  if (!Array.isArray(payload) || !Array.isArray(payload[0]) || !Array.isArray(payload[1])) {
    throw new SiteError("课表返回的周数据不完整。");
  }
  const [rows, dates] = payload;
  const days = Object.fromEntries(dates.filter(day => /^[1-7]$/.test(day?.xqmc)
    && /^\d{4}-\d{2}-\d{2}$/.test(day?.rq)).map(day => [day.xqmc, day.rq]));
  if (Object.keys(days).length !== 7 || rows.some(row => !days[row?.xq]
    || typeof row.kcmc !== "string" || typeof row.jcdm !== "string")) {
    throw new SiteError("课表缺少日期、课程名或节次。");
  }
  return rows.map(row => ({
    sourceId: String(row.dgksdm ?? ""),
    courseId: String(row.jxbdm || row.kcdm || row.kcmc),
    title: clean(row.kcmc),
    date: days[row.xq],
    day: Number(row.xq),
    periods: clean(row.jcdm2 || row.jcdm).split(",").map(Number).join(","),
    room: clean(row.jxcdmc),
    teacher: clean(row.teaxms)
  })).sort((a, b) => a.day - b.day || parseInt(a.periods) - parseInt(b.periods) || a.title.localeCompare(b.title, "zh"));
}

export async function syncTimetable() {
  const header = parseTerm(await read(`${GDUT}/xsgrkbcx!getXsgrbkList.action`));
  const length = Math.min(4, 23 - header.currentWeek);
  const weeks = Array.from({ length }, (_, index) => header.currentWeek + index);
  const results = await mapRequests(weeks, async week => {
    const url = new URL("/xsgrkbcx!getKbRq.action", GDUT);
    url.search = new URLSearchParams({ xnxqdm: header.term, zc: String(week) });
    return parseWeek(await read(url));
  });
  const records = {};
  const missing = [];
  results.forEach((result, index) => {
    if (result.status === "fulfilled") records[weeks[index]] = result.value;
    else missing.push(weeks[index]);
  });
  if (missing.length === weeks.length) throw results[0].reason;
  return {
    ...header,
    records,
    missing,
    status: missing.length ? "partial" : "ok",
    message: missing.length ? `第 ${missing.join("、")} 周读取失败，将在下次同步重试。` : ""
  };
}
