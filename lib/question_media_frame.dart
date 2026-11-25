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
  const schoolOrigin = value => {
    try {
      const origin = new URL(value);
      return origin.protocol === 'https:' && origin.hostname.endsWith('.chaoxing.com');
    } catch (_) {
      return false;
    }
  };
  if (window === window.parent || !schoolOrigin(location.origin)) return;
  function urls(values) {
    return [...new Set(values.filter(Boolean).map(value => {
      try { return new URL(value, document.baseURI).href; }
      catch (_) { return ''; }
    }).filter(schoolOrigin))].slice(0, 3);
  }
  function descriptor(element) {
    return {
      kind: element.tagName === 'AUDIO' ? 'audio' : 'video',
      sources: urls([element.currentSrc, element.getAttribute('src'), element.getAttribute('data-src'),
        ...[...element.querySelectorAll('source[src]')].map(source => source.getAttribute('src'))]),
      captions: urls([...element.querySelectorAll('track[src]')]
        .filter(track => ['captions', 'subtitles', ''].includes(track.getAttribute('kind') || ''))
        .sort((a, b) => Number(b.default) - Number(a.default)).map(track => track.getAttribute('src'))),
      referrer: location.origin
    };
  }
  const play = ''' +
    questionMediaPlaybackScript +
    r''';
  window.addEventListener('message', async event => {
    if (event.source !== window.parent || !schoolOrigin(event.origin)) return;
    const nonce = event.data?.studyAlarmMediaProbe || event.data?.studyAlarmMediaSeek;
    if (typeof nonce !== 'string' || !/^[0-9a-f-]{36}$/.test(nonce)) return;
    const players = [...document.querySelectorAll('audio, video')].slice(0, 8);
    if (event.data.studyAlarmMediaProbe) {
      event.source.postMessage({studyAlarmMediaReply: nonce, clips: players.map(descriptor)}, event.origin);
      return;
    }
    const media = players.find(element => JSON.stringify(descriptor(element)) === event.data.clip);
    const result = media ? await play(media, event.data.start, event.data.end) : 'unavailable';
    event.source.postMessage({studyAlarmMediaSeekReply: nonce, result}, event.origin);
  });
})();
''';
