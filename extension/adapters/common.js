export const GDUT = "https://jxfw.gdut.edu.cn";
export const CLASSVIVA = "https://classviva.hkust-gz.edu.cn";

export class SiteError extends Error {
  constructor(message, code = "error") {
    super(message);
    this.code = code;
  }
}

export function clean(value) {
  return (value ?? "").replace(/\s+/g, " ").trim();
}

export async function read(url, options = {}) {
  const response = await fetch(url, {
    ...options,
    credentials: "include",
    redirect: "manual",
    cache: "no-store",
    signal: AbortSignal.timeout(12000)
  });
  if (response.type === "opaqueredirect" || response.status === 401) {
    throw new SiteError("请在当前浏览器打开原站，确认已登录并具备访问权限。", "login");
  }
  if (response.status === 403) throw new SiteError("原站拒绝访问（HTTP 403），请核对权限或稍后重试。");
  if (!response.ok) throw new SiteError(`原站返回 HTTP ${response.status}。`);
  const bytes = await response.arrayBuffer();
  const charset = response.headers.get("content-type")?.match(/charset\s*=\s*["']?([\w-]+)/i)?.[1];
  const metaCharset = new TextDecoder().decode(bytes.slice(0, 4096))
    .match(/<meta\b[^>]*charset\s*=\s*["']?([\w-]+)/i)?.[1];
  return new TextDecoder(charset ?? metaCharset ?? "utf-8").decode(bytes);
}

export function html(text) {
  const document = new DOMParser().parseFromString(text, "text/html");
  if (document.querySelector('#page-login-index, #loginform, input[type="password"]')) {
    throw new SiteError("请在当前浏览器登录原站后重试。", "login");
  }
  return document;
}

export async function mapRequests(items, worker) {
  const results = [];
  for (let offset = 0; offset < items.length; offset += 3) {
    results.push(...await Promise.allSettled(items.slice(offset, offset + 3).map(worker)));
  }
  return results;
}

export function errorStatus(error) {
  if (error instanceof SiteError) return { status: error.code, message: error.message };
  const timedOut = ["TimeoutError", "AbortError"].includes(error?.name);
  return { status: "error", message: timedOut ? "请求超时，请稍后重试。" : "无法读取原站，请检查网络和站点访问权限。" };
}
