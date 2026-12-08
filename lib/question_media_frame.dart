const questionMediaPlaybackScript = r'''
(async (element, start, end) => {
  if (!element?.isConnected || !Number.isFinite(start) || start < 0 || start > 86400) return 'unavailable';
  element.scrollIntoView({block: 'center'});
  const active = element.ownerDocument.defaultView.studyAlarmPlayingClip ??= new WeakMap();
  active.get(element)?.();
  element.pause();
  if (element.readyState < 1 && !element.error) {
    element.preload = 'metadata';
    await new Promise(resolve => {
      const finish = () => {
        clearTimeout(timer);
        element.removeEventListener('loadedmetadata', finish);
        element.removeEventListener('error', finish);
        resolve();
      };
      const timer = setTimeout(finish, 2000);
      element.addEventListener('loadedmetadata', finish);
      element.addEventListener('error', finish);
      if (element.readyState >= 1) finish();
    });
  }
  if (element.readyState < 1 || element.error || !element.isConnected ||
      Number.isFinite(element.duration) && start >= element.duration) return 'unavailable';
  try { element.currentTime = start; } catch (_) { return 'unavailable'; }
  if (element.seeking) {
    await new Promise(resolve => {
      const finish = () => {
        clearTimeout(timer);
        element.removeEventListener('seeked', finish);
        resolve();
      };
      const timer = setTimeout(finish, 1200);
      element.addEventListener('seeked', finish);
    });
  }
  if (!element.isConnected || element.seeking || Math.abs(element.currentTime - start) > 0.1) return 'unavailable';
  if (!Number.isFinite(end) || end <= start) return 'located';
  const clear = () => {
    element.removeEventListener('timeupdate', stop);
    element.removeEventListener('ended', clear);
    active.delete(element);
  };
  const stop = () => {
    if (element.currentTime >= end) {
      clear();
      element.pause();
    }
  };
  active.set(element, clear);
  element.addEventListener('timeupdate', stop);
  element.addEventListener('ended', clear);
  try {
    return await Promise.race([element.play().then(() => 'playing'),
      new Promise(resolve => setTimeout(() => resolve('manual'), 1000))]);
  } catch (_) { return 'manual'; }
})
''';

const questionMediaFrameScript =
    r'''
(() => {
  const unipus = new Set(['ucontent.unipus.cn', 'ucontent.cdn.unipus.cn',
    'ucontent-obs.unipus.cn', 'course.media.unipus.cn']);
  const site = host => host.endsWith('.chaoxing.com') ? 'chaoxing' :
    unipus.has(host) ? 'unipus' :
    host === 'classviva.hkust-gz.edu.cn' ? 'classviva' : '';
  const currentSite = site(location.hostname);
  const chaoxingMediaHost = host => host === 'cldisk.com' || host.endsWith('.cldisk.com');
  const secure = url => url.protocol === 'https:' && !url.port && !url.username && !url.password;
  const schoolOrigin = value => {
    try {
      const origin = new URL(value);
      return secure(origin) && site(origin.hostname) === currentSite;
    } catch (_) {
      return false;
    }
  };
  if (!currentSite || !schoolOrigin(location.origin)) return;
  function urls(values, limit = 3) {
    return [...new Set(values.filter(Boolean).map(value => {
      try { return new URL(value, document.baseURI).href; }
      catch (_) { return ''; }
    }).filter(value => {
      if (schoolOrigin(value)) return true;
      if (!value || currentSite !== 'chaoxing') return false;
      const url = new URL(value);
      return secure(url) && chaoxingMediaHost(url.hostname);
    }))].slice(0, limit);
  }
  const playlist = /\.m(?:3u8|pd)(?:[?#]|$)/i;
  const duration = value => {
    const ms = Math.max(0, Math.round(value * 1000));
    const seconds = Math.floor(ms / 1000);
    return [Math.floor(seconds / 3600), Math.floor(seconds / 60) % 60, seconds % 60]
      .map(part => String(part).padStart(2, '0')).join(':') +
      '.' + String(ms % 1000).padStart(3, '0');
  };
  function captionTracks(element) {
    return [...element.querySelectorAll('track')]
      .filter(track => ['captions', 'subtitles', ''].includes(track.getAttribute('kind') || ''))
      .sort((a, b) => Number(b.default) - Number(a.default));
  }
  function cueText(tracks, element) {
    let best = '';
    const candidates = [...new Set([...tracks.map(track => track.track), ...element.textTracks])];
    for (const track of candidates) {
      if (!track || !['captions', 'subtitles', ''].includes(track.kind)) continue;
      const cues = Array.from(track.cues ?? []).filter(cue =>
        typeof cue.text === 'string' && cue.endTime > cue.startTime && cue.startTime >= 0);
      let text = '';
      for (const cue of cues.slice(0, 1000)) {
        const next = `${duration(cue.startTime)} --> ${duration(cue.endTime)}\n${cue.text.trim()}\n\n`;
        if (text.length + next.length > 22000) break;
        text += next;
      }
      if (text && !best) best = text;
      if (/<v\s/i.test(text)) return text;
    }
    return best;
  }
  function blobSource(element) {
    const uri = element.currentSrc || element.getAttribute('src');
    return uri?.startsWith(`blob:${location.origin}/`) ? uri : '';
  }
  function descriptor(element) {
    const tracks = captionTracks(element);
    const blob = blobSource(element);
    const materials = urls([element.currentSrc, element.getAttribute('src'),
      ...['data-src', 'data-url', 'data-hls', 'data-dash', 'data-playlist'].map(name => element.getAttribute(name)),
      ...[...element.querySelectorAll('source[src]')].map(source => source.getAttribute('src'))]);
    if (blob && !materials.some(url => playlist.test(url)) &&
        document.querySelectorAll('audio, video').length === 1) {
      const seen = urls(performance.getEntriesByType('resource')
        .map(resource => resource.name).filter(url => playlist.test(url)));
      if (seen.length === 1) materials.push(seen[0]);
    }
    return {
      kind: element.tagName === 'AUDIO' ? 'audio' : 'video',
      sources: [...new Set(materials)].slice(0, 3),
      captions: urls(tracks.map(track => track.getAttribute('src'))),
      referrer: location.origin,
      blob, cueText: cueText(tracks, element)
    };
  }
  window.studyAlarmDescribeMedia = descriptor;
  const blobFiles = new Map();
  async function readBlob(source, offset) {
    if (!Number.isSafeInteger(offset) || offset < 0 || ![...document.querySelectorAll('audio, video')]
        .some(element => blobSource(element) === source && !element.mediaKeys)) return null;
    const limit = 48 * 1024 * 1024;
    if (!blobFiles.has(source)) {
      if (blobFiles.size >= 2) return null;
      let pending;
      pending = (async () => {
        try {
          const response = await fetch(source, {signal: AbortSignal.timeout(12000)});
          const size = Number(response.headers.get('content-length'));
          if (!response.ok || size > limit || !response.body) return null;
          const reader = response.body.getReader();
          const chunks = [];
          let total = 0;
          while (true) {
            const {done, value} = await reader.read();
            if (done) break;
            total += value.length;
            if (total > limit) {
              await reader.cancel();
              return null;
            }
            chunks.push(value);
          }
          return new Blob(chunks, {type: response.headers.get('content-type') || ''});
        } catch (_) { return null; }
      })();
      blobFiles.set(source, pending);
      setTimeout(() => {
        if (blobFiles.get(source) === pending) blobFiles.delete(source);
      }, 45000);
    }
    const file = await blobFiles.get(source);
    if (!file || offset >= file.size) {
      blobFiles.delete(source);
      return null;
    }
    const piece = file.slice(offset, offset + 384 * 1024, file.type);
    const data = await new Promise(resolve => {
      const reader = new FileReader();
      reader.onload = () => resolve(String(reader.result).split(',')[1]);
      reader.onerror = () => resolve(null);
      reader.readAsDataURL(piece);
    });
    if (offset + piece.size >= file.size) blobFiles.delete(source);
    return data ? {data, size: file.size, mime: file.type} : null;
  }
  window.studyAlarmReadMediaBlob = readBlob;
  function screenPage(url) {
    return url.pathname === '/mooc-ans/screen/file' ||
      url.hostname === 'pan-yz.chaoxing.com' && url.pathname.startsWith('/screen/v2/file_');
  }
  function documentPageUrls() {
    if (!screenPage(location)) return [];
    return urls([...document.images]
      .filter(image => (image.naturalWidth >= 160 && image.naturalHeight >= 160) ||
        image.hasAttribute('data-src') && !image.closest('button, nav, [role=toolbar]'))
      .map(image => (image.naturalWidth >= 160 ? image.currentSrc : '') ||
        image.getAttribute('data-src') || image.getAttribute('src')), 24);
  }
  window.studyAlarmDocumentPageUrls = documentPageUrls;
  async function viewerPages() {
    if (!location.pathname.startsWith('/ananas/modules/pdf/index')) return documentPageUrls();
    const frame = document.querySelector('iframe#panView[src]');
    const source = frame?.getAttribute('src');
    if (!source) return [];
    const url = new URL(source, location.href);
    if (!schoolOrigin(url.href) || !screenPage(url)) return [];
    if (frame.contentDocument) return frame.contentWindow.studyAlarmDocumentPageUrls?.() ?? [];
    // The school preview can redirect this same-origin URL to its document renderer.
    const origins = new Set([url.origin, 'https://pan-yz.chaoxing.com']);
    const nonce = crypto.randomUUID();
    return new Promise(resolve => {
      const finish = pages => {
        clearTimeout(timer);
        window.removeEventListener('message', receive);
        resolve(pages);
      };
      const receive = event => {
      if (origins.has(event.origin) && event.source === frame.contentWindow &&
            event.data?.studyAlarmMediaReply === nonce && Array.isArray(event.data.pages)) {
          finish(event.data.pages.slice(0, 24));
        }
      };
      const timer = setTimeout(() => finish([]), 500);
      window.addEventListener('message', receive);
      for (const origin of origins) {
        frame.contentWindow?.postMessage({studyAlarmMediaProbe: nonce}, origin);
      }
    });
  }
  const play = ''' +
    questionMediaPlaybackScript +
    r''';
  window.addEventListener('message', async event => {
    if (window === window.parent || !schoolOrigin(event.origin)) return;
    const ancestors = Array.from(location.ancestorOrigins ?? []);
    const fromChapter = event.source === window.top && ancestors.length > 0 &&
      ancestors.every(origin => origin === event.origin);
    if (event.source !== window.parent && !fromChapter) return;
    const nonce = event.data?.studyAlarmMediaProbe || event.data?.studyAlarmMediaSeek ||
      event.data?.studyAlarmMediaBlob;
    if (typeof nonce !== 'string' || !/^[0-9a-f-]{36}$/.test(nonce)) return;
    const players = [...document.querySelectorAll('audio, video')].slice(0, 8);
    if (event.data.studyAlarmMediaProbe) {
      event.source.postMessage({studyAlarmMediaReply: nonce, clips: players.map(descriptor),
        pages: await viewerPages()}, event.origin);
      return;
    }
    if (event.data.studyAlarmMediaBlob) {
      const result = await readBlob(event.data.source, event.data.offset);
      event.source.postMessage({studyAlarmMediaBlobReply: nonce, result}, event.origin);
      return;
    }
    const identity = clip => JSON.stringify([clip.kind, clip.sources, clip.captions, clip.referrer, clip.blob || '']);
    const media = players.find(element => identity(descriptor(element)) === event.data.clip);
    const result = media ? await play(media, event.data.start, event.data.end) : 'unavailable';
    event.source.postMessage({studyAlarmMediaSeekReply: nonce, result}, event.origin);
  });
})();
''';
