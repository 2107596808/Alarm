import 'dart:convert';

String chaoxingFrameHandlerScript(
  String answerScript,
  String worksheetFlowScript,
  String encodedKey,
) =>
    '''
(() => {
  if (window === window.top || window.studyAlarmAnswerFrameReady) return;
  const trusted = ($_chaoxingFrameOriginScript);
  if (!trusted(location.href)) return;
  const answer = ($answerScript);
  const worksheetFlow = ($worksheetFlowScript);
  const bridge = ($chaoxingFrameBridgeScript);
  const allowed = new Set(['collect', 'worksheet', 'review', 'historicalBank', 'status', 'fill',
    'writeWorksheet', 'worksheetFlow', 'locateQuiz']);
  const bytes = value => Uint8Array.from(atob(value), char => char.charCodeAt(0));
  const subtle = crypto.subtle;
  const verify = subtle.verify.bind(subtle);
  const encoder = new TextEncoder();
  const encode = encoder.encode.bind(encoder);
  const key = subtle.importKey('raw', bytes(${jsonEncode(encodedKey)}),
    {name: 'HMAC', hash: 'SHA-256'}, false, ['verify']).catch(() => null);
  const used = new Map();
  const ancestor = source => {
    for (let frame = window; frame !== frame.parent; frame = frame.parent) {
      if (frame.parent === source) return true;
    }
    return false;
  };
  window.studyAlarmAnswerFrameReady = true;
  window.addEventListener('message', async event => {
    const data = event?.data;
    if (!event.isTrusted || !data || typeof data.studyAlarmAnswerRpc !== 'string' ||
        !/^[0-9a-f-]{36}\$/.test(data.studyAlarmAnswerRpc) ||
        !trusted(event.origin) || !ancestor(event.source) ||
        !Number.isInteger(data.depth) || data.depth < 1 || data.depth > 3 ||
        typeof data.body !== 'string' || typeof data.signature !== 'string') return;
    try {
      const {nonce, expiresAt, payload} = JSON.parse(data.body);
      const now = Date.now();
      if (typeof nonce !== 'string' || !Number.isSafeInteger(expiresAt) ||
          expiresAt < now || expiresAt > now + 5000) return;
      const verificationKey = await key;
      if (!verificationKey ||
          !await verify('HMAC', verificationKey, bytes(data.signature), encode(data.body)) ||
          expiresAt < Date.now() || used.has(nonce)) return;
      for (const [previous, deadline] of used) {
        if (deadline < now) used.delete(previous);
      }
      used.set(nonce, expiresAt);
      const request = JSON.parse(payload);
      if (request.site !== 'chaoxing' || !allowed.has(request.operation)) return;
      const result = await bridge(
        args => answer(args, undefined, worksheetFlow),
        request, data.body, data.signature, data.depth
      );
      event.source.postMessage({
        studyAlarmAnswerRpcReply: data.studyAlarmAnswerRpc,
        result
      }, event.origin);
    } catch (error) {
      event.source.postMessage({
        studyAlarmAnswerRpcReply: data.studyAlarmAnswerRpc,
        error: String(error)
      }, event.origin);
    }
  });
})();
''';

const _chaoxingFrameOriginScript = r'''
value => {
  try {
    const url = new URL(value);
    return url.protocol === 'https:' && !url.port && !url.username &&
      !url.password && (url.hostname === 'chaoxing.com' ||
        url.hostname.endsWith('.chaoxing.com'));
  } catch (_) {
    return false;
  }
}
''';

const chaoxingFrameBridgeScript =
    '''
async function bridge(run, payload, body, signature, depth = 0) {
  const trusted = ($_chaoxingFrameOriginScript);
  const route = payload.flow?.slot?.split('/') ?? [];
  const maxDepth = 3;
  const local = route.length <= depth + 1
    ? run(route.length ? {...payload, flow: {...payload.flow, slot: route[depth]}} : payload)
    : null;
  const visibleFrame = frame => {
    try {
      return frame.isConnected && frame.getClientRects().length > 0 &&
        frame.ownerDocument.defaultView.getComputedStyle(frame).visibility ===
          'visible';
    } catch (_) {
      return false;
    }
  };
  const frames = [];
  const seen = new Set();
  function walk(doc) {
    for (const frame of doc.querySelectorAll('iframe')) {
      if (frames.length >= 16 || seen.size >= 64) break;
      if (seen.has(frame) || !visibleFrame(frame)) continue;
      seen.add(frame);
      let child = null;
      try { child = frame.contentDocument; } catch (_) {}
      if (child) {
        walk(child);
        continue;
      }
      const raw = frame.getAttribute('src') || frame.getAttribute('data-src') || '';
      let url;
      try { url = new URL(raw, doc.baseURI); } catch (_) { continue; }
      if (!trusted(url.href) || !/\\/(?:ananas\\/modules|mooc-ans|knowledge)\\//.test(url.pathname)) continue;
      const slot = frame.studyAlarmQuizSlot ??= crypto.randomUUID();
      if (route.length && route[depth] !== slot) continue;
      frames.push({frame, origin: url.origin, slot});
    }
  }
  if (depth < maxDepth && (!route.length || route.length > depth + 1)) walk(document);
  const probes = frames.map(({frame, origin, slot}) => new Promise(resolve => {
    const nonce = crypto.randomUUID();
    const finish = value => {
      clearTimeout(timer);
      window.removeEventListener('message', receive);
      resolve(value);
    };
    const receive = event => {
      if (!event.isTrusted || event.source !== frame.contentWindow || event.origin !== origin ||
          event.data?.studyAlarmAnswerRpcReply !== nonce) return;
      if (typeof event.data.error === 'string') {
        finish(null);
      } else {
        const result = event.data.result;
        if (payload.operation === 'worksheetFlow' && result?.quiz) {
          result.quiz.slot = slot + '/' + result.quiz.slot;
        }
        finish(result);
      }
    };
    const timer = setTimeout(() => finish(null), 1600 + (maxDepth - depth - 1) * 400);
    window.addEventListener('message', receive);
    frame.contentWindow?.postMessage({
      studyAlarmAnswerRpc: nonce,
      body,
      signature,
      depth: depth + 1
    }, origin);
  }));
  const remote = await Promise.all(probes);
  const localValue = await local;
  const values = [localValue, ...remote].filter(value => value != null);
  if (!values.length) return null;
  const operation = payload.operation;
  if (operation === 'fill') {
    return values.reduce((sum, value) =>
      sum + (typeof value === 'number' && Number.isFinite(value) ? value : 0), 0);
  }
  if (operation === 'locateQuiz') return values.some(value => value === true);
  if (operation === 'worksheetFlow') {
    if (payload.flow?.action) return values.some(value => value === true);
    return values.length === 1 ? values[0] : null;
  }
  if (values.every(Array.isArray)) {
    const unique = new Map();
    for (const row of values.flat()) {
      let key;
      try { key = JSON.stringify(row); } catch (_) { key = String(row); }
      unique.set(key, row);
    }
    return [...unique.values()];
  }
  if (values.every(value => typeof value === 'boolean')) {
    return values.some(Boolean);
  }
  return values[0];
}
''';
