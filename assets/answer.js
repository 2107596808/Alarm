({ operation, site, answers, imageKey, marker, includeFilled = false, targetQuizKey, historyQuizKey, quizInstance, reviewToken, preferResource = false, skipImageOverlay = false, reportFilled = false, playback, blobRead, fieldIds, flow, videoTask, videoView, deadline, expectedTask }, playClip, worksheetFlow) => {
  const schoolHost = document.location.hostname;
  if (document.location.protocol !== "https:") return [];
  if (site === "classviva" && schoolHost !== "classviva.hkust-gz.edu.cn") return [];
  if (site === "chaoxing" && !schoolHost.endsWith(".chaoxing.com")) return [];
  if (site === "unipus" && schoolHost !== "ucontent.unipus.cn") return [];

  if (site === 'classviva' && operation === 'quizAttempts') {
    const view = '/mod/quiz/view.php';
    const read = doc => doc.body?.id === 'page-mod-quiz-view'
      ? doc.querySelector('[role=main]')?.outerHTML ?? null : null;
    if (location.pathname === view) return read(document);
    if (!['/mod/quiz/attempt.php', '/mod/quiz/summary.php', '/mod/quiz/review.php']
      .includes(location.pathname)) return null;
    const bodyModule = [...(document.body?.classList ?? [])]
      .find(name => /^cmid-\d+$/.test(name))?.slice(5);
    const module = new URL(location.href).searchParams.get('cmid') || bodyModule;
    if (!/^\d{1,20}$/.test(module ?? '') || (bodyModule && bodyModule !== module)) return null;
    return (async () => {
      const response = await fetch(`${view}?id=${module}`, {
        credentials: 'same-origin', cache: 'no-store', redirect: 'error'
      });
      if (!response.ok) return null;
      return read(new DOMParser().parseFromString(await response.text(), 'text/html'));
    })();
  }

  if (site === 'classviva' && ['quizLanding', 'beginQuiz'].includes(operation)) {
    if (location.pathname !== '/mod/quiz/view.php' ||
        document.body?.id !== 'page-mod-quiz-view') return null;
    const main = document.querySelector('[role=main]');
    if (!main) return null;
    const actions = [...main.querySelectorAll('a[href], form[action] button, form[action] input[type=submit]')]
      .filter(node => {
        if (!visible(node) || node.disabled) return false;
        try {
          const url = new URL(node.tagName === 'A' ? node.href : node.form?.action);
          return url.origin === location.origin && url.pathname === '/mod/quiz/' +
            (node.tagName === 'A' ? 'attempt.php' : 'startattempt.php');
        } catch (_) { return false; }
      });
    const action = actions.length === 1 ? actions[0] : null;
    if (operation === 'beginQuiz') {
      if (!action) return false;
      action.click();
      return true;
    }
    const reviews = [...main.querySelectorAll('a[href*="/mod/quiz/review.php"]')]
      .filter(visible).map(node => new URL(node.href)).filter(url =>
        url.origin === location.origin && url.pathname === '/mod/quiz/review.php' &&
        /^\d{1,20}$/.test(url.searchParams.get('attempt') ?? ''));
    reviews.sort((left, right) => Number(right.searchParams.get('attempt')) - Number(left.searchParams.get('attempt')));
    return {
      title: (main.querySelector('h1')?.textContent || document.title).trim().slice(0, 200),
      information: [...main.querySelectorAll('#intro, .quizinfo, .quizgradefeedback')]
        .filter(visible).map(node => node.innerText.trim()).filter(Boolean).join('\n\n').slice(0, 4000),
      action: action ? (action.textContent || action.value || '').trim().slice(0, 100) : '',
      review: reviews[0]?.href ?? ''
    };
  }

  const historicalBank = operation === 'historicalBank';
  const unipusBankRead = operation === 'unipusBankRead';
  const worksheet = historicalBank || unipusBankRead || operation === 'worksheet' || operation === 'writeWorksheet' || operation === 'worksheetFlow';
  const overlayId = `alarm-question-image-${marker}`;
  if (operation === "closeImage") {
    document.getElementById(overlayId)?.remove();
    return null;
  }

  const documents = [];
  const skipped = [];
  const skippedReasons = new Map();
  function recordSkipped(reason, context = {}) {
    const question = context.question;
    const record = {
      reason,
      ...(context.trail ? {trail: context.trail} : {}),
      ...(context.number ? {number: context.number} : {}),
      ...(Number.isInteger(context.index) ? {index: context.index} : {}),
      ...(question ? {
        questionId: question.getAttribute('data-questionid') || question.getAttribute('data-question-id') ||
          question.getAttribute('data') || question.id || ''
      } : {}),
      ...(context.detail ? {detail: String(context.detail).slice(0, 240)} : {})
    };
    const duplicate = skipped.some(item => JSON.stringify(item) === JSON.stringify(record));
    if (!duplicate) skipped.push(record);
    skippedReasons.set(reason, (skippedReasons.get(reason) || 0) + (duplicate ? 0 : 1));
  }
  function skippedFor(trail) {
    return skipped.filter(item => !item.trail || !trail || item.trail === trail ||
      item.reason === 'iframes-truncated');
  }
  function skippedReasonCounts(records) {
    return Object.fromEntries(records.reduce((counts, item) => {
      counts.set(item.reason, (counts.get(item.reason) || 0) + 1);
      return counts;
    }, new Map()));
  }
  let iframeTruncated = false;
  function visit(doc, trail) {
    if (documents.length >= 32) {
      iframeTruncated = true;
      return;
    }
    documents.push({ doc, trail });
    [...doc.querySelectorAll("iframe")].forEach((frame, index) => {
      try {
        const child = frame.contentDocument;
        if (visible(frame) && child?.location?.origin === document.location.origin) {
          visit(child, `${trail}.${index}`);
        }
      } catch (_) {}
    });
  }
  visit(document, "root");
  if (iframeTruncated) recordSkipped('iframes-truncated', {trail: 'root', detail: 'iframe document limit 32'});

  function visible(element) {
    return !!element?.isConnected && !!element.getClientRects().length &&
      element.ownerDocument.defaultView.getComputedStyle(element).visibility === "visible";
  }

  function activeDocument(doc) {
    for (let owner = doc; owner !== document;) {
      const frame = owner.defaultView?.frameElement;
      if (!visible(frame) || frame.contentDocument !== owner) return false;
      owner = frame.ownerDocument;
    }
    return true;
  }

  function worksheetBinding(doc, scope) {
    const oralImage = site === 'unipus' && operation === 'image' && imageKey?.startsWith('oral:');
    if (!scope || (!worksheet && !oralImage)) return {};
    const tokens = doc.studyAlarmWorksheetTokens ??= new WeakMap();
    if (!tokens.has(scope)) tokens.set(scope, crypto.randomUUID());
    const address = doc.location.href;
    return {
      worksheetInstance: `${tokens.get(scope)}:${fingerprint(address)}`,
      worksheetActive: () => scope.isConnected && activeDocument(doc) && doc.location.href === address
    };
  }

  const excluded = ".outcome, .feedback, .validation, .MathJax_Preview, .MathJax, " +
    ".MathJax_SVG, .mjx-chtml, .MathJax_Display, mjx-container, [aria-hidden=true], noscript, " +
    ".comp-abs-input > .placeholder, .audio-control-wave-time, " +
    ".audio-control-bar :is(.startTime, .endTime, .playSpeed, .rateSelect)" +
    (unipusBankRead ? ', .component-analysis, .reference-wrapper, .uls-ds__reference, .uls-bc__reference' : '');
  const unipusAudioBar = ".u-ls-audio-bar";
  const mediaPlayers = `audio, video, .video-js, ${unipusAudioBar}`;
  const imageExclusions = `${excluded}, ${unipusAudioBar}, .blankItemDiv, button, .questionflagimage`;
  const figures = 'img, svg, canvas';
  const renderedFont = '.font-cxsecret';
  const textExclusions = `input, textarea, select, button, script, style, ${excluded}`;

  function textNodes(root) {
    const nodes = [];
    const walker = root.ownerDocument.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    for (let node = walker.nextNode(); node; node = walker.nextNode()) nodes.push(node);
    return nodes;
  }

  function renderedTextNodes(root) {
    if (site !== 'chaoxing' || !root || root.matches(figures)) return [];
    const candidates = root.closest(renderedFont) ? [root] :
      [...root.querySelectorAll(renderedFont)].filter(node => !node.parentElement.closest(renderedFont));
    return candidates.filter(node => visible(node) && !node.closest(textExclusions) &&
      textNodes(node).some(text => text.data.trim() &&
        !text.parentElement.closest(textExclusions) && visible(text.parentElement)));
  }

  function figureSize(figure) {
    if (figure.tagName === 'IMG') return [figure.naturalWidth, figure.naturalHeight];
    if (figure.tagName === 'CANVAS') return [figure.width, figure.height];
    const bounds = figure.viewBox?.baseVal ?? figure.getBoundingClientRect();
    return bounds.width && bounds.height ? [bounds.width, bounds.height] :
      [figure.clientWidth, figure.clientHeight];
  }
  function figureElement(figure) {
    return !figure.closest(imageExclusions) && (figure.tagName === 'IMG' ||
      figure.clientWidth >= 24 && figure.clientHeight >= 24);
  }

  function keepTex(root) {
    const annotation = 'annotation[encoding="application/x-tex"]';
    root.querySelectorAll('mjx-container, .katex').forEach(container => {
      if (!root.contains(container)) return;
      const tex = container.querySelector(annotation)?.textContent.trim();
      if (!tex) return;
      const delimiter = container.matches('[display=true], .katex-display .katex') ? '$$' : '$';
      container.replaceWith(root.ownerDocument.createTextNode(` ${delimiter}${tex}${delimiter} `));
    });
    root.querySelectorAll(`script[type^="math/tex"], ${annotation}`).forEach(math => {
      const tex = math.textContent.trim();
      const delimiter = /mode\s*=\s*display/i.test(math.getAttribute('type') || '') ? '$$' : '$';
      if (tex) math.replaceWith(root.ownerDocument.createTextNode(` ${delimiter}${tex}${delimiter} `));
    });
  }

  function questionText(fields, nodes, images, hasClips, optionRows) {
    const mediaText = media => media.matches('video') ||
      media.matches('.video-js') && !media.querySelector('audio')
      ? ' [视频题干] ' : ' [音频题干] ';
    function imageText(image) {
      const number = images.indexOf(image) + 1;
      const alt = (image.getAttribute("alt") || "").trim().slice(0, 160);
      return number ? ` [题图 ${number}${alt ? `：${alt}` : ""}] ` : "";
    }
    const parts = nodes.filter(Boolean).map(node => {
      if (node.matches(figures)) return imageText(node).trim();
      if (node.matches(mediaPlayers)) return mediaText(node).trim();
      const clone = node.cloneNode(true);
      const rows = optionRows.filter(row => node.contains(row));
      const copiedRows = [];
      if (rows.length) {
        const descendants = [...node.querySelectorAll("*")];
        const copied = clone.querySelectorAll("*");
        for (const row of rows) copiedRows.push(copied[descendants.indexOf(row)]);
      }
      const doc = clone.ownerDocument;
      const rendered = renderedTextNodes(node).filter(root => images.includes(root));
      if (rendered.length) {
        const originals = textNodes(node);
        const copies = textNodes(clone);
        const inserted = new Set();
        originals.forEach((text, index) => {
          if (!text.data.trim() || text.parentElement.closest(textExclusions) ||
              !visible(text.parentElement)) return;
          const root = rendered.find(candidate => candidate.contains(text));
          if (!root) return;
          copies[index].data = inserted.has(root) ? '' :
            ` [题图 ${images.indexOf(root) + 1}：原站显示的文字] `;
          inserted.add(root);
        });
      }
      const fieldSelector = "input, textarea, select, .drag-blank-fill, .uls-bc__blank-slot, .uls-ds__blank-slot";
      const originalsFields = [...node.querySelectorAll(fieldSelector)];
      clone.querySelectorAll(fieldSelector).forEach((field, position) => {
        const index = fields.indexOf(originalsFields[position]);
        if (index < 0) return;
        const marker = doc.createTextNode(` 【第 ${index + 1} 空】 `);
        const label = site === 'classviva' && field.closest('label');
        if (label && copiedRows.includes(label)) label.before(marker);
        else field.replaceWith(marker);
      });
      const originals = [...node.querySelectorAll(figures)];
      clone.querySelectorAll(figures).forEach((image, index) => {
        image.replaceWith(doc.createTextNode(imageText(originals[index])));
      });
      keepTex(clone);
      for (const row of copiedRows) row?.remove();
      clone.querySelectorAll(`input, textarea, select, button, script, style, ${excluded}`)
        .forEach(element => element.remove());
      clone.querySelectorAll(mediaPlayers).forEach(media => {
        if (clone.contains(media)) media.replaceWith(doc.createTextNode(mediaText(media)));
      });
      return clone.textContent.replace(/\s+/g, " ").trim();
    }).filter(Boolean);
    const text = [...new Set(parts)].join("\n");
    return text.length > 18000 ? `${text.slice(0, 18000)}\n[页面文字超长，后续内容未读取]` :
      text || (hasClips ? "[音视频题干]" : "");
  }

  function fingerprint(source, radix = 36) {
    let hash = 2166136261;
    for (let index = 0; index < source.length; index++) {
      hash = Math.imul(hash ^ source.charCodeAt(index), 16777619);
    }
    return (hash >>> 0).toString(radix);
  }

  function stableImageUrl(image, doc = image.ownerDocument) {
    const raw = image.currentSrc || image.src || image.getAttribute?.('src') || '';
    if (!raw) return image.getAttribute?.('alt')?.trim() || '';
    try {
      const uri = new URL(raw, doc.location.href);
      if (uri.protocol === 'data:' || uri.protocol === 'blob:') {
        return `${uri.protocol}:${image.getAttribute?.('alt')?.trim() || ''}`;
      }
      uri.search = '';
      uri.hash = '';
      return uri.href;
    } catch (_) {
      return raw.replace(/[?#].*$/, '');
    }
  }

  const fileSuffix = /\.(mp3|mp4|mpeg|mpga|m4a|wav|webm|ogg|flac|mov|m3u8|mpd)(?:[?#]|$)/i;
  const playerFrames = 'iframe[src], iframe[data-src], iframe[data-module], iframe[module], iframe[class*=audio], iframe[class*=video]';
  const documentViewers = 'iframe[src*="/ananas/modules/pdf/index"]';
  const workPages = new Set(['/mooc-ans/work/doHomeWorkNew', '/mooc-ans/work/selectWorkQuestionYiPiYue']);
  const workModulePath = '/ananas/modules/work/';
  const workFrames = `iframe.ans-work-module, iframe[module="work"], iframe[src*="${workModulePath}"], iframe[src*="/mooc-ans/work/"]`;
  const mediaExclusions = excluded + ', .blankItemDiv, .edui-editor';
  const frameResults = window.studyAlarmMediaFrames ??= new WeakMap();
  const choiceRows = '.Zy_ulTop > li, .Zy_ulBottom > li, .answerList > li';
  const readingChoiceLabels = '.answerBg, .answerLabel, .option-label, .num_option, .num_option_dx';
  const unipusMediaHosts = new Set(['ucontent.unipus.cn', 'ucontent.cdn.unipus.cn',
    'ucontent-obs.unipus.cn', 'course.media.unipus.cn']);
  const chaoxingMediaHosts = new Set(['s2.cldisk.com', 's3.cldisk.com']);
  function mediaUrl(element, value) {
    if (!value) return '';
    try {
      const uri = new URL(value, element.ownerDocument.baseURI);
      const host = site === 'unipus' ? unipusMediaHosts.has(uri.hostname) :
        site === 'classviva' ? uri.hostname === schoolHost :
        uri.hostname.endsWith('.chaoxing.com') || chaoxingMediaHosts.has(uri.hostname);
      return uri.protocol === 'https:' && !uri.username && !uri.password && !uri.port && host ? uri.href : '';
    } catch (_) {
      return '';
    }
  }
  function sources(element, values) {
    return [...new Set(values.map(value => mediaUrl(element, value)).filter(Boolean))].slice(0, 3);
  }
  function playerType(frame) {
    const source = frame.getAttribute('src') || frame.getAttribute('data-src') || '';
    const type = `${frame.getAttribute('data-module') || ''} ${frame.getAttribute('module') || ''} ${frame.className}`;
    if (/(?:insert|\/|\b|-)audio(?:\/|\b|-)/i.test(source + ' ' + type)) return 'audio';
    if (/(?:insert|\/|\b|-)video(?:\/|\b|-)/i.test(source + ' ' + type)) return 'video';
    return null;
  }
  if (operation === 'chapterVideoTasks' && site === 'chaoxing') {
    const tokens = window.studyAlarmChapterVideos ??= new WeakMap();
    const unifiedStyle = 'study-alarm-chapter-video-style';
    const pathAttribute = 'data-study-alarm-video-path';
    const paneAttribute = 'data-study-alarm-video-pane';
    const viewState = 'studyAlarmChapterVideoView';
    const clearUnifiedView = doc => {
      const targets = new Set(window[viewState]?.documents ?? []);
      if (doc) targets.add(doc);
      for (const target of targets) {
        target.documentElement?.removeAttribute('data-study-alarm-chapter-video');
        target.getElementById(unifiedStyle)?.remove();
        for (const node of target.querySelectorAll(`[${pathAttribute}], [${paneAttribute}]`)) {
          node.removeAttribute(pathAttribute);
          node.removeAttribute(paneAttribute);
        }
      }
      delete window[viewState];
    };
    const isolateDocument = (owner, node) => {
      owner.documentElement.setAttribute('data-study-alarm-chapter-video', 'true');
      const style = owner.createElement('style');
      style.id = unifiedStyle;
      style.textContent = `
        html[data-study-alarm-chapter-video],
        html[data-study-alarm-chapter-video] body {
          margin: 0 !important;
          padding: 0 !important;
          width: 100% !important;
          min-width: 0 !important;
          max-width: none !important;
          min-height: 0 !important;
          background: #111 !important;
          overflow: hidden !important;
        }
        html[data-study-alarm-chapter-video] body > :not([${pathAttribute}]) {
          display: none !important;
        }
        html[data-study-alarm-chapter-video] [${pathAttribute}]:not([${paneAttribute}]) {
          display: block !important;
          width: 100% !important;
          min-width: 0 !important;
          max-width: none !important;
          margin: 0 !important;
          padding: 0 !important;
          background: #111 !important;
        }
        html[data-study-alarm-chapter-video] [${pathAttribute}]:not([${paneAttribute}]) > :not([${pathAttribute}]) {
          display: none !important;
        }
        html[data-study-alarm-chapter-video] [${paneAttribute}] {
          display: block !important;
          visibility: visible !important;
          width: 100% !important;
          min-width: 0 !important;
          max-width: none !important;
          margin: 0 auto !important;
          padding: 0 !important;
          box-sizing: border-box !important;
          background: #111 !important;
        }
        html[data-study-alarm-chapter-video] [${paneAttribute}] > iframe,
        html[data-study-alarm-chapter-video] iframe[${paneAttribute}] {
          display: block !important;
          width: 100% !important;
          height: min(72vh, 720px) !important;
          min-height: 240px !important;
          border: 0 !important;
        }
      `;
      (owner.head ?? owner.documentElement).append(style);
      node.setAttribute(paneAttribute, 'true');
      node.setAttribute(pathAttribute, 'true');
      for (let parent = node.parentElement; parent && parent !== owner.body; parent = parent.parentElement) {
        parent.setAttribute(pathAttribute, 'true');
      }
    };
    const showUnifiedView = (doc, block) => {
      clearUnifiedView(doc);
      const chain = [];
      let owner = doc;
      let node = block;
      for (;;) {
        chain.push(owner);
        isolateDocument(owner, node);
        const frame = owner.defaultView?.frameElement;
        if (!frame?.ownerDocument) break;
        owner = frame.ownerDocument;
        node = frame;
      }
      window[viewState] = {documents: chain};
      block.scrollIntoView({block: 'start'});
    };
    const tasks = [];
    for (const {doc} of documents) {
      if (!/\/knowledge\/cards\/?$/.test(doc.location.pathname) || !activeDocument(doc)) continue;
      for (const frame of doc.querySelectorAll('.ans-attach-ct > iframe')) {
        const block = frame.parentElement;
        const source = mediaUrl(frame, frame.getAttribute('src'));
        const badge = block.querySelector(':scope > .ans-job-icon');
        if (!visible(frame) || !source || !visible(badge) ||
            !new URL(source).pathname.startsWith('/ananas/modules/video/')) continue;
        let token = tokens.get(frame);
        if (!token || token.source !== source || token.page !== doc.location.href) {
          token = {source, page: doc.location.href, id: crypto.randomUUID()};
          tokens.set(frame, token);
        }
        if (videoTask === token.id) {
          if (videoView === 'restore') clearUnifiedView(doc);
          else if (videoView === 'unified') showUnifiedView(doc, block);
          else block.scrollIntoView({block: 'start'});
          return true;
        }
        tasks.push({id: token.id, completed: block.classList.contains('ans-job-finished')});
      }
    }
    return videoTask ? false : tasks;
  }
  function clip(element) {
    const descriptor = element.ownerDocument.defaultView.studyAlarmDescribeMedia;
    if (descriptor && element.matches('audio, video')) return descriptor(element);
    const kind = element.tagName === 'AUDIO' || /\.(mp3|m4a|wav|mpga|ogg|flac)(?:[?#]|$)/i.test((element.getAttribute('href') || element.getAttribute('src') || element.getAttribute('data') || '')) ? 'audio' : 'video';
    return {
      kind,
      sources: sources(element, [element.currentSrc, element.getAttribute('src'), element.getAttribute('href'),
        element.getAttribute('data-src'), element.getAttribute('data'), ...[...element.querySelectorAll('source')].map(node => node.getAttribute('src'))]),
      captions: sources(element, [...element.querySelectorAll('track[src]')]
        .filter(track => ['captions', 'subtitles', ''].includes(track.getAttribute('kind') || ''))
        .sort((a, b) => Number(b.default) - Number(a.default)).map(track => track.getAttribute('src'))),
      referrer: element.ownerDocument.location.origin
    };
  }
  const clipIdentity = clip => JSON.stringify([
    clip.kind, clip.sources, clip.captions, clip.referrer, clip.blob || ''
  ]);
  function clipElements(node) {
    const selector = 'audio, video, a[href], embed[src], object[data]';
    return [...(node.matches?.(selector) ? [node] : []), ...node.querySelectorAll(selector)].filter(element =>
      !element.closest(mediaExclusions) && (visible(element) || (element.tagName === 'AUDIO' &&
        visible(element.parentElement?.closest('.u-ls-audio-bar, .uls-directions__audio, .question-pc-audio, .uls-sc__material-audio') ?? element.parentElement))) &&
      (element.matches('audio, video') || fileSuffix.test(element.getAttribute('href') || element.getAttribute('src') || element.getAttribute('data') || '')));
  }
  function questionClipTargets(question, shared = false) {
    if (!question) return [];
    const belongs = element => !shared || !element.closest('.TiMu');
    const clips = clipElements(question).filter(belongs).map(element => ({clip: clip(element), element}));
    const frames = question.matches?.(playerFrames) ? [question, ...question.querySelectorAll(playerFrames)] :
      [...question.querySelectorAll(playerFrames)];
    for (const frame of frames) {
      if (!belongs(frame) || frame.closest(mediaExclusions) || !visible(frame)) continue;
      const source = frame.getAttribute('src');
      const loaded = frameResults.get(frame);
      const inner = frame.contentDocument;
      const contained = inner && inner !== frame.ownerDocument ? clipElements(inner) : [];
      if (contained.length) clips.push(...contained.map(element => ({clip: clip(element), element, frame})));
      else if (loaded && loaded.source === source && loaded.clips.length) clips.push(...loaded.clips.map(clip => ({clip, frame})));
      else if (playerType(frame)) clips.push({clip: {kind: playerType(frame), sources: [], captions: [], referrer: mediaUrl(frame, source)}, frame});
    }
    return [...new Map(clips.map(target => [clipIdentity(target.clip), target])).values()].slice(0, 8);
  }
  const questionClips = (question, shared) => questionClipTargets(question, shared).map(target => target.clip);

  const mediaInstruction = /(?:\blisten\s+to\b|\bwatch\s+(?:(?:the|a|this)\s+(?:video|clip|recording)|again)\b|\b(?:video|recording|conversation)\s+(?:above|again)\b|听(?:力|对话|录音|音频)|观看(?:视频|短片)|(?:根据|结合)(?:录音|音频|视频))/i;
  const mediaSubject = /\b(?:speakers?|interview(?:er|ee)?|dialogue|conversation|recording|video|narrator)\b|\b(?:man|woman|boy|girl|they)\s+(?:say|says|said|respond|reply|ask|tell|mention|suggest)\b|说话人|对话|独白|讲述者|旁白/i;
  const videoInstruction = /\bwatch\b|\bvideo\b|观看|视频|短片/i;
  const aboveTable = /\b(?:(?:above|preceding)\s+table|table\s+above)\b|上表|上方表格/i;
  const introducesTable = /\b(?:following\s+table|table\s+below)\b|下表|下方表格/i;
  const readingContext = /\b(?:passage|text\s+[ab]|reading|transcript|lyrics?|(?:above|following)\s+(?:text|table|figure|chart)|according\s+to\s+(?:the\s+)?text)\b|根据(?:课文|材料|下文|上文|上图|表格|歌词)/i;

  function documentScreen(frame) {
    const url = mediaUrl(frame, frame.getAttribute('src'));
    return frame.id === 'panView' && url && new URL(url).pathname === '/mooc-ans/screen/file';
  }

  const documentSuffix = /\.(?:pdf|docx?|pptx?|txt|md)(?:[?#]|$)/i;
  const documentLinks = 'a[href], embed[src], object[data], iframe[src], iframe[data-src]';
  function linkedDocuments(nodes) {
    const files = [];
    for (const node of nodes.filter(Boolean)) {
      const elements = [...(node.matches(documentLinks) ? [node] : []), ...node.querySelectorAll(documentLinks)];
      for (const element of elements) {
        if (!visible(element) || element.closest(mediaExclusions)) continue;
        const source = mediaUrl(element, element.getAttribute('href') || element.getAttribute('data') ||
          element.getAttribute('src') || element.getAttribute('data-src'));
        if (!source) continue;
        let title = (element.getAttribute('title') || element.getAttribute('aria-label') ||
          element.textContent || '').trim().slice(0, 160);
        if (/^https?:\/\//i.test(title)) title = '';
        const formatHint = element.getAttribute('download') || new URL(source).searchParams.get('filename') || title;
        if (!documentSuffix.test(source) && !documentSuffix.test(formatHint) &&
            element.getAttribute('type') !== 'application/pdf') continue;
        files.push({source, title: title || '原站文档', referrer: element.ownerDocument.location.origin});
      }
    }
    return [...new Map(files.map(file => [file.source, file])).values()].slice(0, 8);
  }

  function chapterDocuments(nodes) {
    return nodes.filter(Boolean).flatMap(node =>
      [...(node.matches(documentViewers) ? [node] : []), ...node.querySelectorAll(documentViewers)])
      .filter(visible).map(frame => {
        const viewer = frame.contentDocument;
        const screen = viewer?.querySelector('iframe#panView');
        const results = frameResults.get(frame);
        let pages = results?.source === frame.getAttribute('src') ? results.pages : [];
        if (screen && visible(screen) && documentScreen(screen)) {
          const loaded = frameResults.get(screen);
          const candidates = screen.contentDocument
            ? screen.contentWindow.studyAlarmDocumentPageUrls?.()
            : loaded?.source === screen.getAttribute('src') ? loaded.pages : pages;
          pages = [...new Set((candidates ?? []).map(source => mediaUrl(screen, source)).filter(Boolean))];
        }
        const files = viewer?.body ? linkedDocuments([viewer.body]) : [];
        return {
          identity: fingerprint(frame.getAttribute('objectid') || frame.src),
          pages, files,
        };
      });
  }

  function chapterMaterials(doc) {
    let block = doc.defaultView.frameElement;
    while (block?.ownerDocument.location.pathname.startsWith(workModulePath)) {
      block = block.ownerDocument.defaultView.frameElement;
    }
    if (!block) return {targets: [], nodes: [], instruction: '', references: [], trailingReferences: [], previousQuiz: null};
    while (block.parentElement && block.parentElement !== block.ownerDocument.body &&
           [...block.parentElement.children].every(child => child === block || child.matches('.ans-job-icon'))) {
      block = block.parentElement;
    }
    const nearby = [];
    let previousQuiz = null;
    for (let sibling = block.previousElementSibling; sibling && nearby.length < 16; sibling = sibling.previousElementSibling) {
      if (sibling.matches('h1,h2,h3,hr')) break;
      if (sibling.matches(workFrames) || sibling.querySelector(workFrames)) {
        if (visible(sibling)) previousQuiz = sibling;
        break;
      }
      if (visible(sibling)) nearby.unshift(sibling);
    }
    // A chapter can place the quiz's shared handout directly after its work attachment.
    const trailingReferences = [];
    if (/\/knowledge\/cards\/?$/.test(block.ownerDocument.location.pathname)) {
      for (let sibling = block.nextElementSibling, count = 0; sibling && count < 16;
           sibling = sibling.nextElementSibling, count++) {
        if (!visible(sibling)) continue;
        const boundary = `${workFrames}, h1, h2, h3, hr`;
        if (sibling.matches(boundary) || sibling.querySelector(boundary)) break;
        const references = chapterDocuments([sibling]);
        if (!references.length && (sibling.textContent.trim() ||
            sibling.matches(figures) || sibling.querySelector(figures) || sibling.querySelector('iframe'))) break;
        trailingReferences.push(...references);
      }
    }
    const targets = [...new Map(nearby.flatMap(node => questionClipTargets(node))
      .map(target => [clipIdentity(target.clip), target])).values()].slice(0, 8);
    return {targets, nodes: nearby, instruction: nearby.map(node => node.textContent).join(' '),
      references: chapterDocuments(nearby), trailingReferences, previousQuiz};
  }

  function precedingQuizTable(block) {
    if (!block) return null;
    const candidates = [];
    for (const {doc} of documents) {
      if (!workPages.has(doc.location.pathname)) continue;
      let frame = doc.defaultView.frameElement;
      while (frame && frame.ownerDocument !== block.ownerDocument) {
        frame = frame.ownerDocument.defaultView.frameElement;
      }
      if (!frame || !block.contains(frame)) continue;
      for (const stem of doc.querySelectorAll('#RightCon .TiMu .Zy_TItle')) {
        if (!visible(stem) || !introducesTable.test(stem.textContent)) continue;
        const tables = [...stem.querySelectorAll('table')].filter(visible);
        candidates.push(...(tables.length ? tables :
          [...stem.querySelectorAll(figures)].filter(image => visible(image) && figureElement(image))));
      }
    }
    return candidates.length === 1 ? candidates[0] : null;
  }

  function sharedQuestionTargets(form, questions) {
    const assigned = new Map();
    const targets = questionClipTargets(form, true);
    for (const target of targets) {
      let block = target.frame ?? target.element;
      while (block.parentElement !== form &&
             !questions.some(question => block.parentElement.contains(question))) {
        block = block.parentElement;
      }
      const scope = block.parentElement;
      let instruction = block.textContent;
      for (let previous = block.previousSibling; previous; previous = previous.previousSibling) {
        if (questions.some(question => previous.contains(question))) break;
        if (previous.nodeType === 3 || previous.nodeType === 1 && visible(previous)) {
          instruction = previous.textContent + " " + instruction;
        }
      }
      let first = null;
      for (let next = block.nextElementSibling; next; next = next.nextElementSibling) {
        const members = questions.filter(question => next.contains(question));
        if (!members.length) {
          if (first && visible(next) && (next.textContent.trim() ||
              targets.some(other => next.contains(other.frame ?? other.element)))) break;
          continue;
        }
        first ??= next;
        const grouped = next === first ||
          scope !== form && first.matches(".TiMu") && next.matches(".TiMu");
        for (const question of members) {
          const stem = question.querySelector(".Zy_TItle, :scope > p");
          if (mediaInstruction.test(stem?.textContent || "") || grouped && mediaInstruction.test(instruction)) {
            if (!assigned.has(question)) assigned.set(question, []);
            assigned.get(question).push(target);
          }
        }
      }
    }
    return assigned;
  }

  function prepareMediaFrames() {
    const frames = documents.flatMap(({doc}) => [...doc.querySelectorAll('iframe[src]')])
      .filter(frame => frame.matches(documentViewers) || !frame.contentDocument &&
        (frame.closest('#RightCon') || playerType(frame) || documentScreen(frame)))
      .filter(frame => !frame.closest(mediaExclusions) && visible(frame) && mediaUrl(frame, frame.getAttribute('src')));
    return Promise.all(frames.slice(0, 24).map(frame => new Promise(resolve => {
      const source = frame.getAttribute('src');
      const origin = new URL(mediaUrl(frame, source)).origin;
      const nonce = crypto.randomUUID();
      frameResults.delete(frame);
      const finish = () => {
        window.removeEventListener('message', receive);
        clearTimeout(timer);
        resolve();
      };
      const receive = event => {
        if (event.source !== frame.contentWindow || event.origin !== origin ||
            event.data?.studyAlarmMediaReply !== nonce || !Array.isArray(event.data.clips)) return;
        const pages = Array.isArray(event.data.pages) ? event.data.pages
          .filter(page => typeof page === 'string').slice(0, 24) : [];
        frameResults.set(frame, {source, clips: event.data.clips.slice(0, 8), pages});
        finish();
      };
      window.addEventListener('message', receive);
      const timer = setTimeout(finish, 850);
      frame.contentWindow?.postMessage({studyAlarmMediaProbe: nonce}, origin);
    }))).then(() => true);
  }
  if (operation === 'prepareMedia' && site !== 'unipus') return prepareMediaFrames();

  function questionDetails(fields, nodes, group, clips = [], options = [], extra = [], references = []) {
    const optionRows = options.map(option => option.row);
    const optionImages = [...options].sort((a, b) => a.key < b.key ? -1 : a.key > b.key ? 1 : 0)
      .flatMap(option => [...option.images, ...renderedTextNodes(option.row)]);
    const optionImageNodes = new Set(optionImages);
    const collect = nodes => nodes.filter(Boolean).flatMap(node =>
      [...(node.matches(figures) ? [node] : []), ...node.querySelectorAll(figures)].filter(image =>
        figureElement(image) && visible(image) && !optionRows.some(row => row.contains(image)))
        .concat(renderedTextNodes(node).filter(text => !optionRows.some(row => row.contains(text)))));
    const localImages = new Set([...collect(nodes), ...optionImages]);
    const shared = collect(extra);
    const images = [...new Set([...localImages, ...shared])];
    const media = images.map((image, index) => {
      if (!image.matches(figures)) return {
        key: `${group}:rendered:${index}:${fingerprint(image.textContent)}`,
        ready: visible(image), sharedMaterial: !localImages.has(image),
        optionImage: optionImageNodes.has(image)
      };
      const [width, height] = figureSize(image);
      const markup = image.tagName === 'IMG' ? image.currentSrc || image.getAttribute('src') :
        image.outerHTML.slice(0, 100000);
      return {
        key: `${group}:${index}:${fingerprint(markup || '')}-${width}x${height}`,
        ready: visible(image) && (image.tagName !== 'IMG' || image.complete) && width > 0 && height > 0,
        sharedMaterial: !localImages.has(image),
        optionImage: optionImageNodes.has(image)
      };
    });
    const directFiles = linkedDocuments([...nodes, ...extra]);
    const files = [...new Map([
      ...directFiles, ...references.flatMap(reference => reference.files)
    ].map(file => [file.source, file])).values()].slice(0, 8);
    const documentPages = [];
    const prompt = questionText(fields, nodes, images, clips.length > 0, optionRows);
    const context = questionText([], extra, images, false, optionRows);
    const clipKeys = clips.map(clip => fingerprint(clipIdentity(clip)));
    // A PDF viewer can add preview pages or a download link while the worksheet is open.
    const worksheetContent = worksheet && site === 'chaoxing' && references.length
      ? [prompt, context, media.map(image => image.key), clipKeys,
          directFiles.map(file => file.source), references.map(reference => reference.identity),
          options.map(option => option.key).sort()]
      : undefined;
    const pageLabels = references.flatMap((reference, ordinal) => {
      const pages = reference.pages.length ? reference.pages : reference.files.length ? [] : [''];
      return pages.map((source, index) => {
        const number = media.length + 1;
        documentPages.push(source);
        media.push({
          key: `${group}:document:${reference.identity}:${index}:${fingerprint(source)}`,
          ready: !!source, documentPage: true
        });
        return `配套文档${references.length > 1 ? ` ${ordinal + 1} · ` : ''}第 ${index + 1} 页：[题图 ${number}]`;
      });
    });
    return {
      prompt: [prompt, context && `题组配套材料：${context}`, ...pageLabels].filter(Boolean).join('\n'),
      group, images, documentPages, media, clips, files,
      ...(worksheet ? {bankIdentity: bankQuestionIdentity(fields, nodes, extra, optionRows, clips, files, references)} : {}),
      worksheetContent,
      mediaKey: [...media.map(({key}) => key), ...clipKeys,
        ...files.map(file => fingerprint(file.source))].join('|')
    };
  }

  const bankDecorations = 'i.fl, .newZy_TItle, .component-analysis, .analysisBx, .newAnswerBx, .correctAnswerBx, ' +
    '.myAnswerBx, .myAnswer, .answerScore, .CorrectOrNot, .reference-wrapper, .uls-ds__reference, .uls-bc__reference, ' +
    '.marking_dui, .marking_cuo, .marking_bandui, [hidden]';
  function bankText(value) {
    return value.normalize('NFC').replace(/[\u200b\u2060\ufeff]/g, '')
      .replace(/\s+/g, ' ').trim();
  }

  function bankAsset(raw, doc) {
    if (!raw) return '';
    try {
      const uri = new URL(raw, doc?.location.href);
      if (uri.protocol === 'data:') return uri.href.length <= 65536 ? uri.href : '';
      if (uri.protocol !== 'https:' || uri.username || uri.password) return '';
      uri.hash = '';
      for (const name of [...uri.searchParams.keys()]) {
        if (/^(?:token|signature|sign|expires|auth_key|x-amz-[a-z-]+)$/i.test(name)) uri.searchParams.delete(name);
      }
      uri.searchParams.sort();
      return uri.href;
    } catch (_) {
      return '';
    }
  }

  function bankContent(node, omitted = [], fields = []) {
    if (!node) return '';
    const clone = node.cloneNode(true);
    const originals = [node, ...node.querySelectorAll('*')];
    const copies = [clone, ...clone.querySelectorAll('*')];
    let incomplete = false;
    originals.forEach((original, index) => {
      const copy = copies[index];
      if (original !== node && !clone.contains(copy)) return;
      const field = fields.indexOf(original);
      if (field >= 0) {
        if (site !== 'chaoxing' || original.matches('.drag-blank-fill')) {
          copy.replaceWith(` 【第 ${field + 1} 空】 `);
        } else copy.remove();
      } else if (omitted.includes(original) || original.matches(`${bankDecorations}, ${mediaPlayers}, iframe, input, select, textarea, button`) ||
          original.matches(excluded) && !original.matches('mjx-container')) {
        if (original === node) clone.replaceChildren();
        else copy.remove();
      } else if (original.matches('img')) {
        const asset = bankAsset(original.getAttribute('src') || original.currentSrc, node.ownerDocument);
        if (!asset) incomplete = true;
        copy.replaceWith(` [图:${asset}] `);
        if (original === node && !incomplete) clone.textContent = `[图:${asset}]`;
      } else if (original.matches('svg, canvas') && !original.closest(`${excluded}, .katex`)) {
        incomplete = true;
      } else if (index && original.matches('br,p,div,li,td,th')) {
        copy.before(' ');
        copy.after(' ');
      }
    });
    keepTex(clone);
    clone.querySelectorAll(`script, style, ${excluded}`).forEach(item => item.remove());
    return incomplete ? null : bankText(clone.textContent.replace(/\s*[（(]\s*\d+(?:\.\d+)?\s*分\s*[）)]\s*$/, ''));
  }

  function bankQuestionIdentity(fields, nodes, extra, options, clips, files, references) {
    const stem = nodes.filter(Boolean).map(node => bankContent(node, options, fields));
    const context = extra.map(node => bankContent(node, options));
    const media = [...new Set(clips.map(clip => JSON.stringify([
      clip.kind, [...new Set(clip.sources.map(source => bankAsset(source)).filter(Boolean))].sort()
    ])))].sort().map(value => JSON.parse(value));
    const documents = [...new Set(files.map(file => bankAsset(file.source)))];
    if (stem.includes(null) || context.includes(null) || media.some(([, sources]) => !sources.length) ||
        documents.includes('') || references.some(reference => !reference.files.length)) return '';
    const prompt = stem.filter(Boolean).join(' ');
    const material = [...new Set(context.filter(Boolean))].join(' ');
    if (!prompt || prompt.length > 18000 || material.length > 18000 ||
        !material && !media.length && !documents.length && (
          /\b(?:according to|based on|refer to)\b.{0,40}\b(?:text|passage|article|material|table|figure)\b|\b(?:above|previous|preceding)\s+(?:text|passage|material|table|figure)\b|(?:根据|结合)(?:课文|原文|上文|材料|上图|表格)/i.test(prompt) && prompt.length < 260 ||
          mediaInstruction.test(prompt))) return '';
    return JSON.stringify([prompt, material, media, documents.sort()]);
  }

  function materialBlocks(nodes) {
    return nodes.filter(node => !node.matches('h1,h2,h3,hr,button') &&
      (node.matches(figures) || node.querySelector(figures) || linkedDocuments([node]).length ||
        /^(?:transcript|video script|audio script|讲稿|字幕)\s*[:：]?\s*\S/i.test(node.textContent.trim()) ||
        node.textContent.trim().length >= 55));
  }

  function formMaterial(form, question) {
    const blocks = [];
    for (let row = question; row?.parentElement && row !== form; row = row.parentElement) {
      const nestedGroup = row === question && row.parentElement !== form &&
        [...row.parentElement.children].filter(child => child.matches('.TiMu')).length > 1;
      for (let before = row.previousElementSibling; before && blocks.length < 10; before = before.previousElementSibling) {
        if (nestedGroup && before.matches('.TiMu')) continue;
        if (before.matches('.TiMu,h1,h2,h3,hr') || before.querySelector('.TiMu')) break;
        if (visible(before)) blocks.unshift(before);
      }
    }
    return materialBlocks(blocks);
  }

  const missingMedia = text => ({
    kind: videoInstruction.test(text) ? 'video' : 'audio',
    sources: [], captions: [], referrer: location.origin
  });

  function quizKey(doc) {
    const params = new URLSearchParams(doc.location.search);
    const value = (names, valid = /^\d{1,20}$/) => names.map(name =>
      params.get(name) || doc.querySelector(`input[name="${name}"]`)?.value
    ).find(candidate => valid.test(candidate || "")) || "";
    const parts = [
      value(["courseId", "courseid"]), value(["classId", "clazzid", "clazzId"]),
      value(["knowledgeid", "knowledgeId", "chapterId"]),
      value(["oldWorkId", "workId"]) ||
        value(["oldWorkId", "workId"], /^[0-9a-f]{32}$/)
    ];
    return parts.every(Boolean) ? parts.join(":") : "";
  }

  function matchesQuiz(doc) {
    if (quizInstance && doc.studyAlarmQuiz?.id !== quizInstance) return false;
    if (!targetQuizKey) return true;
    const key = quizKey(doc);
    if (key === targetQuizKey) return true;
    const [course, clazz, chapter, work] = targetQuizKey.split(":");
    if (!/^(?:\d{1,20}|[0-9a-f]{32})$/.test(work || "") ||
        !key.startsWith(`${course}:${clazz}:${chapter}:`)) return false;
    const params = new URLSearchParams(doc.location.search);
    return ["oldWorkId", "workId"].some(name =>
      params.get(name) === work || doc.querySelector(`input[name="${name}"]`)?.value === work);
  }

  function visibleQuizDocuments({all = false} = {}) {
    const quizzes = documents.filter(({doc}) => workPages.has(doc.location.pathname) &&
      visible(doc.querySelector('#RightCon')) && matchesQuiz(doc));
    if (all || targetQuizKey || quizzes.length < 2) return quizzes;
    function visibleHeight(doc) {
      let frame = doc.defaultView.frameElement;
      const panel = doc.querySelector('#RightCon').getBoundingClientRect();
      let top = Math.max(0, panel.top), bottom = Math.min(doc.defaultView.innerHeight, panel.bottom);
      while (frame) {
        const bounds = frame.getBoundingClientRect();
        const view = frame.ownerDocument.defaultView;
        const viewport = view.visualViewport;
        const viewportTop = viewport?.offsetTop ?? 0;
        const viewportBottom = viewportTop + (viewport?.height ?? view.innerHeight);
        top = Math.max(viewportTop, top + bounds.top);
        bottom = Math.min(viewportBottom, bounds.bottom, bottom + bounds.top);
        frame = frame.ownerDocument.defaultView.frameElement;
      }
      return Math.max(0, bottom - top);
    }
    return quizzes.map(quiz => ({quiz, height: visibleHeight(quiz.doc)}))
      .filter(item => item.height > 0)
      .sort((left, right) => right.height - left.height)
      .slice(0, 1).map(item => item.quiz);
  }

  if (operation === 'locateQuiz') {
    if (site !== 'chaoxing' || !targetQuizKey) return false;
    const quiz = visibleQuizDocuments()[0]?.doc;
    if (!quiz) return false;
    quiz.defaultView.frameElement?.scrollIntoView({block: 'start', behavior: 'instant'});
    quiz.querySelector('#RightCon').scrollIntoView({block: 'start', behavior: 'instant'});
    return true;
  }

  const readingQuestionId = /^(?:\d{1,20}|[0-9a-f]{8,40}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})$/i;

  function readingItem(node) {
    const id = node.getAttribute('data');
    const parentIds = [...node.classList].flatMap(name => name.match(/^readingItem(\d{1,20})$/)?.[1] ?? []);
    if (!readingQuestionId.test(id ?? '') || parentIds.length !== 1 || id === parentIds[0] ||
        !node.hasAttribute('itemid') || !/^[0-4]$/.test(node.getAttribute('qtype') ?? '')) return null;
    const selector = `.readComprehensionQues[data="${parentIds[0]}"]`;
    const enclosing = node.parentElement?.closest(selector);
    const root = node.closest('form#form1, #ZyBottom, #recordDetail, #RightCon');
    const matches = enclosing ? [enclosing] : [...(root?.querySelectorAll(selector) ?? [])];
    if (matches.length !== 1) return null;
    return {parent: matches[0].closest('.TiMu') ?? matches[0], id};
  }

  function chaoxingOwner(node, boundary) {
    for (let parent = node; parent && parent !== boundary; parent = parent.parentElement) {
      if (parent.matches('.TiMu, .readComprehensionQues, [itemid][qtype][data]')) return parent;
    }
    return null;
  }

  function ownedQuestionNodes(question, selector) {
    return [...question.querySelectorAll(selector)].filter(node =>
      chaoxingOwner(node, question.parentElement) === question);
  }

  function chaoxingQuestions(container) {
    const nodes = [...(container?.querySelectorAll('.TiMu, [itemid][qtype][data]') ?? [])];
    const items = new Map(nodes.filter(node => node.hasAttribute('itemid')).map(node => [node, readingItem(node)]));
    const parents = new Set([...items.values()].filter(Boolean).map(item => item.parent));
    return nodes.filter(node => visible(node) && !node.matches('.readComprehensionQues') &&
      !parents.has(node) && (node.matches('.TiMu') || items.get(node)));
  }

  function readingStem(question) {
    const title = ownedQuestionNodes(question, '.Zy_TItle, .qtContent').find(visible);
    let nodes = title ? [title] : ownedQuestionNodes(question, ':scope > p');
    const wrapper = question.parentElement;
    const reading = readingItem(question);
    if (reading && question.matches('ul[itemid][qtype][data]') &&
        wrapper?.matches('.readCompreHensionItem') &&
        wrapper.querySelectorAll('[itemid][qtype][data]').length === 1) {
      const marker = [...wrapper.children].find(node => node.matches('.newZy_TItle'));
      const start = marker ? [...wrapper.children].indexOf(marker) :
        [...wrapper.children].indexOf(question);
      const before = [...wrapper.children].slice(start);
      const end = before.findIndex((node, index) => {
        if (index === 0) return false;
        return node.matches('.readCompreHensionItem') ||
          [...node.querySelectorAll('.newZy_TItle')].some(title =>
            /^(?:\(\d+\)|（\d+）|\d+[.)、．])/.test(title.textContent.trim()));
      });
      if (end > 0) before.length = end;
      const context = before.filter(node =>
        !node.matches('input, button, script, style, ul, ol') &&
        !node.querySelector('[qid], input:not([type=hidden]), select, textarea'));
      if (context.length) nodes = [...nodes.slice(0, title ? 1 : 0), ...context];
    }
    return nodes.filter(node => visible(node) &&
      !node.matches('.correctAnswer, .rightAnswer, .standardAnswer, .myAnswer, .analysis'));
  }

  function readingEmphasis(passage) {
    return [...new Set(passage.flatMap(node => [...node.querySelectorAll('strong, b, u, mark')]
      .filter(mark => visible(mark) && !mark.closest(bankDecorations))
      .map(mark => bankText(mark.textContent))
      .filter(text => text && text.length <= 120)))].slice(0, 12);
  }

  function readingClick(node, id) {
    return node.getAttribute('qid') === id &&
      /^\s*(?:return\s+)?(?:addChoice|addMultipleChoice)\s*\(\s*this\s*\)\s*;?\s*$/.test(node.getAttribute('onclick') ?? '');
  }

  function questionIdentity(question) {
    const reading = readingItem(question);
    const size = question.querySelector('input[name^="tiankongsize"]')?.name;
    const questionId = reading?.id || size?.match(/^tiankongsize(\d+)$/)?.[1] ||
      question.closest('[id^="question"]')?.id.match(/^question(\d+)$/)?.[1] ||
      question.querySelector('input[name^="answertype"]')?.name.match(/^answertype(\d+)$/)?.[1] ||
      question.getAttribute('data-questionid') ||
      question.getAttribute('data-question-id') ||
      question.getAttribute("data") || "";
    const titled = question.querySelector('.Zy_TItle');
    const stems = reading ? [...readingStem(reading.parent), ...readingStem(question)] :
      titled ? [titled] : [...question.querySelectorAll(':scope > p')]
      .filter(node => !node.matches('.correctAnswer, .rightAnswer, .standardAnswer, .myAnswer, .analysis'));
    if (!(reading ? readingQuestionId : /^\d+$/).test(questionId) || !stems.length) return {};
    const copies = stems.map(stem => {
      const clone = stem.cloneNode(true);
      clone.querySelectorAll('i.fl, .newZy_TItle, script, style').forEach(node => node.remove());
      clone.querySelectorAll('.drag-blank-fill').forEach(node => node.replaceWith(' ___ '));
      return clone;
    });
    const stemText = () => copies.map(clone => clone.textContent).join(' ')
      .replace(/[（(]\s*\d+(?:\.\d+)?\s*分\s*[）)]/g, '')
      .replace(/\s+/g, ' ').trim();
    const text = stemText();
    for (const copy of copies) {
      for (const block of copy.querySelectorAll('br, p, div, li, td, th')) {
        block.before(' ');
        block.after(' ');
      }
    }
    const images = stems.flatMap(stem => [...stem.querySelectorAll('img')])
      .map(image => stableImageUrl(image, question.ownerDocument)).filter(Boolean);
    if (!text && !images.length) return {};
    const signature = value => fingerprint(JSON.stringify([value, images]), 16).padStart(8, '0');
    return {
      questionId,
      questionSignature: signature(text),
      questionStemSignature: signature(stemText().normalize('NFC'))
    };
  }

  function blankNumber(number) {
    if (!number) return null;
    if (/^\d+$/.test(number)) return Number(number);
    const digits = "零一二三四五六七八九";
    const parts = number.split("十");
    if (parts.length === 1) return digits.indexOf(number);
    if (parts.length !== 2) return null;
    const tens = parts[0] ? digits.indexOf(parts[0]) : 1;
    const units = parts[1] ? digits.indexOf(parts[1]) : 0;
    return tens > 0 && units >= 0 ? tens * 10 + units : null;
  }

  const correctNodes = '.correctAnswer, .rightAnswer, .standardAnswer';
  const publishedLabel = /^(?:正确选项|正确答案|参考答案|标准答案|correct answer)\s*[:：]?\s*/i;
  const numberedBlank = /(?:^|[\r\n]+)[^\S\r\n]*(?:第\s*([一二三四五六七八九十\d]+)\s*空\s*[:：]?|[（(]\s*(\d{1,3})\s*[)）]\s*[:：]?)[^\S\r\n]*/g;

  function publishedText(node) {
    return (node.innerText || '').replace(/\s+/g, ' ').trim();
  }

  function visibleAnswerNodes(question) {
    return [...question.querySelectorAll(correctNodes)].filter(node => visible(node) &&
      !node.closest('.myAnswer, .myAnswerBx, .analysis, .analysisBx, [hidden], [aria-hidden=true]') &&
      ![...node.querySelectorAll(correctNodes)].some(visible));
  }

  function publishedFill(question, nodes, single) {
    const wrappers = [...question.querySelectorAll('.correctAnswerBx')].filter(node =>
      visible(node) && !node.closest('.myAnswer, .myAnswerBx, .analysis, .analysisBx, [hidden], [aria-hidden=true]') &&
      !node.querySelector(`${correctNodes}, [hidden], [aria-hidden=true]`));
    const sources = [...nodes, ...wrappers];
    const rows = sources.flatMap(node => {
      const text = (node.innerText || '').trim().replace(publishedLabel, '');
      const matches = [...text.matchAll(numberedBlank)];
      if (matches[0]?.index !== 0) return [];
      return matches.flatMap((match, index) => {
        const number = blankNumber(match[1] || match[2]);
        const end = matches[index + 1]?.index ?? text.length;
        const value = text.slice(match.index + match[0].length, end).replace(/\s+/g, ' ').trim();
        return number >= 1 && number <= 100 && value ? [{number, value}] : [];
      });
    });
    if (!rows.length && single) {
      const counts = [...question.querySelectorAll('.myAllAnswerBx .myAnswerBx, .myAnswerBx .myAnswer')].filter(visible);
      const values = [...new Set(sources.map(publishedText).filter(text => publishedLabel.test(text))
        .map(text => text.replace(publishedLabel, '')).filter(Boolean))];
      if (counts.length <= 1 && values.length === 1) rows.push({number: 1, value: values[0]});
    }
    const unique = new Map();
    const conflicts = new Set();
    for (const {number, value} of rows) {
      const values = [...new Set(value.split(/[;；]/).map(part => part.trim())
        .filter(part => part && part.length <= 1200))];
      if (!values.length) continue;
      if (unique.has(number) && JSON.stringify(unique.get(number)) !== JSON.stringify(values)) conflicts.add(number);
      unique.set(number, values);
    }
    return [...unique].filter(([number]) => !conflicts.has(number)).map(([number, values]) => ({number, values}));
  }

  function reviewChoiceOptions(question) {
    const reading = readingItem(question);
    const rows = ownedQuestionNodes(question, choiceRows).filter(row => visible(row) &&
      !row.closest(`.correctAnswerBx, .myAnswerBx, .myAnswer, .analysis, ${correctNodes}`));
    if (!rows.length) {
      for (const input of question.querySelectorAll('input[type=radio], input[type=checkbox]')) {
        if (chaoxingOwner(input, question.parentElement) !== question || input.closest('.newAnswerBx, .correctAnswerBx, .myAnswerBx')) continue;
        const row = [...input.labels].find(label => question.contains(label) && visible(label)) ||
          input.closest('li, .answerList, .option, [role=radio], [role=checkbox]');
        if (row && visible(row) && !rows.includes(row)) rows.push(row);
      }
    }
    return rows.map((row, index) => choiceOption(row, String.fromCharCode(65 + index),
      reading ? readingChoiceLabels : undefined));
  }

  function publishedChoice(question, kind, options = reviewChoiceOptions(question), allowGradedSelection = false) {
    const nodes = visibleAnswerNodes(question);
    const wrappers = [...question.querySelectorAll('.correctAnswerBx')].filter(node =>
      visible(node) && !node.closest('[hidden], [aria-hidden=true]'));
    const answerTexts = (candidates, labelled) => candidates.flatMap(node => {
      const text = publishedText(node);
      const answer = publishedLabel.test(text) ? text.replace(publishedLabel, '') : labelled ? text : '';
      return answer && answer.length <= 1200 ? [answer] : [];
    });
    const labelled = answerTexts(nodes, false);
    const wrapped = answerTexts(wrappers, false);
    const direct = answerTexts(nodes, true);
    const graded = [];
    if (allowGradedSelection && !labelled.length && !wrapped.length && !direct.length) {
      for (const box of question.querySelectorAll('.myAnswerBx')) {
        if (![...box.querySelectorAll('.marking_dui')].some(visible)) continue;
        const text = publishedText(box.querySelector('.myAnswer') ?? box);
        const own = text.match(/^(?:我的答案|学生答案|作答答案)\s*[:：]\s*(.+)$/);
        if (own) graded.push(own[1]);
      }
    }
    const texts = new Set(labelled.length ? labelled : wrapped.length ? wrapped : direct.length ? direct : graded);
    if (texts.size !== 1) return null;
    const [text] = texts;
    if (options.length < 2 || options.length > 26 ||
        options.some(option => !option.text && !option.images.length) ||
        new Set(options.map(option => option.reviewKey)).size !== options.length) return {text};
    const boolean = value => {
      if (/^(?:正确|对|true|√)$/i.test(value)) return true;
      if (/^(?:错误|错|false|×|✗)$/i.test(value)) return false;
      return null;
    };
    const labels = text.normalize('NFKC').replace(/[\s,，、;；]+/g, '').toUpperCase();
    let selected;
    if (kind === 'boolean' && boolean(text) !== null) {
      selected = options.filter(option => boolean(option.text) === boolean(text));
    } else if (/^[A-Z]{1,26}$/.test(labels) &&
        [...labels].every(label => options.filter(option => option.label === label).length === 1)) {
      selected = options.filter(option => labels.includes(option.label));
      if (selected.length !== labels.length) return {text};
    } else {
      selected = options.filter(option => option.text === text);
    }
    if (!selected.length || (kind !== 'multiple' && selected.length !== 1)) return {text};
    return {
      text: selected.map(option => [option.label, option.text].filter(Boolean).join('. ')).join('；').slice(0, 1200),
      options: options.map(option => option.reviewKey),
      selected: selected.map(option => option.reviewKey)
    };
  }

  const reviewPath = '/mooc-ans/work/selectWorkQuestionYiPiYue';
  const historyPath = '/mooc-ans/work/record-list';
  const editPath = '/mooc-ans/work/doHomeWorkNew';
  const retryControls = 'a, button, input[type=button], [role=button], [onclick]';
  function retryControl(node) {
    const label = (node.tagName === 'INPUT' ? node.value : node.innerText || node.textContent || '').replace(/\s/g, '');
    return visible(node) && !node.matches(':disabled, [aria-disabled=true]') &&
      !/(?:disabled|disable)/i.test(node.className) &&
      (/^(?:重做|重新作答|重新答题|再做一次)$/.test(label) ||
        /^(?:return\s+)?redoTest\s*\(/.test(node.getAttribute('onclick')?.trim() || ''));
  }

  function publishedQuestions(panel) {
    return chaoxingQuestions(panel).flatMap(question => {
      const identity = questionIdentity(question);
      if (!identity.questionId) return [];
      const {type, label, normalized} = chaoxingQuestionType(question);
      const fill = normalized === 'blank' || type === 2 || /填空|完型|完形/.test(label);
      const kind = fill ? null : normalized === 'boolean' ? 'boolean'
        : normalized === 'multiple' ? 'multiple'
        : normalized === 'single' ? 'single' : null;
      const choice = kind ? publishedChoice(question, kind) : null;
      const fields = kind ? [] : publishedFill(question, visibleAnswerNodes(question), fill);
      return fields.length || choice ? [{ ...identity, answers: fields, choice }] : [];
    });
  }

  function historyReviewPanel(doc) {
    if (doc.location.pathname !== historyPath || !historyQuizKey) return null;
    if (!/^\d{1,20}:\d{1,20}:\d{1,20}:(?:\d{1,20}|[0-9a-f]{32})$/.test(historyQuizKey)) return null;
    const [course, clazz, , work] = historyQuizKey.split(':');
    const params = new URLSearchParams(doc.location.search);
    if (params.get('courseId') !== course || params.get('classId') !== clazz ||
        params.get('workId') !== work) return null;
    const panel = doc.querySelector('#recordDetail');
    return visible(panel) ? panel : null;
  }

  function readHistoryReview(doc) {
    const panel = historyReviewPanel(doc);
    if (!panel) return null;
    const questions = publishedQuestions(panel);
    if (!questions.length) return null;
    return {
      quizKey: historyQuizKey,
      title: doc.querySelector('.viewHead .headName')?.textContent.trim().slice(0, 180) || "",
      questions
    };
  }

  function readPublishedReview(doc) {
    const panel = doc.querySelector("#RightCon");
    const key = quizKey(doc);
    if (!workPages.has(doc.location.pathname) || !key || !visible(panel)) return null;
    const attempt = [...panel.querySelectorAll(".ans_number")].filter(visible)
      .map(node => Number(node.textContent.match(/第\s*(\d+)\s*次作答/)?.[1] || 0))
      .filter(number => number > 0 && number <= 100);
    const text = panel.innerText || "";
    const remaining = text.match(/(?:剩余|还可)(?:作答|重做)?(?:次数)?\s*[:：]?\s*(\d+)\s*次/);
    const retryAvailable = [...panel.querySelectorAll(retryControls)].some(retryControl);
    const questions = doc.location.pathname === reviewPath ? publishedQuestions(panel) : [];
    return {
      quizKey: key,
      title: panel.querySelector(".ceyan_name h3")?.textContent.trim().slice(0, 180) || "",
      attempt: attempt.length ? Math.max(...attempt) : null,
      remaining: remaining ? Number(remaining[1]) : null,
      retryAvailable,
      questions
    };
  }

  function chaoxingBankReview(doc) {
    const history = doc.location.pathname === historyPath;
    if (!history && doc.location.pathname !== reviewPath) return null;
    const scope = history ? historyQuizKey : quizKey(doc);
    const panel = history ? historyReviewPanel(doc) : doc.querySelector('#RightCon');
    if (!scope || !visible(panel)) return null;
    const values = selector => [...panel.querySelectorAll(selector)].filter(visible);
    const headings = values('.ceyan_name, .DividerBox, .viewBx_tit, .viewMenuTit');
    const pending = headings.some(node => /待批阅|未批阅|批阅中/.test(node.innerText));
    const scores = values('.DividerBox .achievement, .ceyan_name .achievement, .viewBx_tit .achievement')
      .map(node => node.innerText.trim().match(/^(?:本次成绩\s*|本次得分\s*)?(\d+(?:\.\d+)?)\s*分?$/)?.[1]);
    const maximums = headings.flatMap(node => [...node.innerText.matchAll(/满分\s*[:：]?\s*(\d+(?:\.\d+)?)/g)])
      .map(match => Number(match[1]));
    const attempt = history
      ? headings.some(node => /第\s*[1-9]\d*\s*次作答/.test(node.innerText))
      : /^\d{1,20}$/.test(new URLSearchParams(doc.location.search).get('workAnswerId') ||
        doc.querySelector('input#workAnswerId')?.value || '');
    const questions = values('.TiMu');
    if (!questions.length) return null;
    const uniqueMaximums = new Set(maximums);
    const counts = headings.flatMap(node => [...node.innerText.matchAll(/题量\s*[:：]?\s*(\d+)/g)])
      .map(match => Number(match[1]));
    const grade = !pending && attempt && scores.length === 1 && scores[0] &&
      uniqueMaximums.size === 1 && maximums[0] > 0 &&
      counts.every(count => count === questions.length)
      ? Number(scores[0]) === maximums[0] && !values(
        '.myAnswerBx .marking_cuo, .myAnswerBx .marking_bandui, .CorrectOrNot .marking_cuo, .CorrectOrNot .marking_bandui'
      ).length ? 'full' : 'incomplete' : 'unknown';
    return {scope, panel, grade};
  }

  function reviewedText(question) {
    const boxes = [...question.querySelectorAll('.myAnswerBx')].filter(visible);
    const rows = boxes.flatMap(box => {
      const answer = box.querySelector('.myAnswer');
      if (!visible(answer) || ![...box.querySelectorAll('.marking_dui')].some(visible)) return [];
      const text = answer.innerText.trim();
      const match = text.match(/^第\s*([一二三四五六七八九十\d]+)\s*空\s*[:：]?\s*([\s\S]+)$/);
      return match ? [{number: blankNumber(match[1]), value: match[2].trim()}] : [];
    });
    const published = publishedFill(question, visibleAnswerNodes(question), true);
    const verified = rows.length ? rows : published.flatMap(({number, values}) =>
      values.length === 1 ? [{number, value: values[0]}] : []);
    if (!verified.length || (published.length && published.length !== verified.length)) return [];
    const numbers = verified.slice().sort((left, right) => left.number - right.number);
    return numbers.every(({number, value}, index) => number === index + 1 && value && value.length <= 1200) &&
      (!published.length || published.every(({number, values}) => values.includes(numbers[number - 1]?.value)))
      ? numbers.map(row => row.value) : [];
  }

  if (operation === "review") {
    if (site !== 'chaoxing') return [];
    if (location.pathname === historyPath) return [readHistoryReview(document)].filter(Boolean);
    return visibleQuizDocuments().map(({doc}) => readPublishedReview(doc)).filter(Boolean);
  }

  function quizState(doc) {
    return doc.studyAlarmQuiz ??= {id: crypto.randomUUID(), touched: new WeakSet(), filled: new Set()};
  }

  function quizPage(doc) {
    const key = quizKey(doc);
    if (!key) return null;
    const frame = doc.defaultView.frameElement;
    const slot = frame ? frame.studyAlarmQuizSlot ??= crypto.randomUUID() : 'main';
    return {quizKey: key, instance: quizState(doc).id, slot};
  }

  if (operation === 'watchReview') {
    if (site !== 'chaoxing' || window !== window.top || window.studyAlarmWatchingReviews) return false;
    window.studyAlarmWatchingReviews = true;
    const watched = new Map();
    const report = (...rows) => {
      const bridge = window.flutter_inappwebview;
      if (typeof bridge?.callHandler !== 'function') return false;
      bridge.callHandler('studyAlarmChaoxingReview', reviewToken, ...rows)?.catch(() => {});
      return true;
    };
    let timer;
    const schedule = () => {
      timer ??= setTimeout(() => {
        timer = null;
        scan();
      }, 75);
    };
    function watch(doc) {
      const previous = {review: '', editChanged: true, confirmingRedo: false, events: new AbortController()};
      const {signal} = previous.events;
      const observer = new MutationObserver(records => {
        const quiz = workPages.has(doc.location?.pathname) ||
          doc === document && doc.location.pathname === historyPath;
        const hasFrame = node => node?.nodeType === 1 && (node.matches('iframe') || node.querySelector('iframe'));
        if (quiz) previous.editChanged = true;
        if (quiz || records.some(record => record.type === 'attributes'
          ? hasFrame(record.target)
          : [...record.addedNodes, ...record.removedNodes].some(hasFrame))) schedule();
      });
      observer.observe(doc, {
        subtree: true, childList: true, characterData: true, attributes: true,
        attributeFilter: ['class', 'style', 'hidden', 'aria-hidden', 'src', 'readonly', 'disabled', 'contenteditable']
      });
      previous.observer = observer;
      doc.addEventListener('load', event => {
        if (event.target.tagName !== 'IFRAME') return;
        previous.editChanged = true;
        scan();
      }, {capture: true, signal});
      doc.addEventListener('scroll', schedule, {passive: true, signal});
      doc.addEventListener('click', event => {
        const node = event.target.closest?.(retryControls);
        if (doc.location.pathname === reviewPath) {
          const redo = node?.closest('#RightCon') && retryControl(node);
          const confirmed = previous.confirmingRedo && event.target.closest?.('#workpop #popok');
          previous.confirmingRedo = redo && !!doc.querySelector('#workpop #popok');
          if (confirmed || redo && !previous.confirmingRedo) {
            const page = quizPage(doc);
            if (page) report('redo', page, readPublishedReview(doc));
          }
        }
        if (event.isTrusted && doc.location.pathname === editPath) {
          const option = event.target.closest?.(`${choiceRows}, [qid][onclick]`);
          const question = option && chaoxingOwner(option, doc.querySelector('#RightCon'));
          if (question) quizState(doc).touched.add(question);
        }
      }, {capture: true, signal});
      for (const name of ['input', 'change']) {
        doc.addEventListener(name, event => {
          if (!event.isTrusted) return;
          const target = event.target;
          const question = target.closest?.('#RightCon') && chaoxingOwner(target, target.closest('#RightCon'));
          if (question && doc.location.pathname === editPath) {
            quizState(doc).touched.add(target.matches('textarea') ? target : question);
          } else if (target.closest?.('[contenteditable]')) {
            const editor = doc.defaultView.frameElement?.closest('#RightCon .TiMu');
            if (editor?.ownerDocument.location.pathname === editPath) {
              quizState(editor.ownerDocument).touched.add(editor);
            }
          }
        }, {capture: true, signal});
      }
      watched.set(doc, previous);
      return previous;
    }
    function scan() {
      documents.length = 0;
      visit(document, 'root');
      const present = new Set();
      const editing = [];
      const activeQuizzes = new Set(visibleQuizDocuments({all: true}).map(({doc}) => doc));
      for (const {doc} of documents) {
        present.add(doc);
        const observed = watched.get(doc) ?? watch(doc);
        const historical = doc === document && doc.location.pathname === historyPath;
        if (historical || doc.location.pathname === reviewPath && activeQuizzes.has(doc)) {
          const review = historical ? readHistoryReview(doc) : readPublishedReview(doc);
          if (!review) continue;
          const snapshot = JSON.stringify(review);
          if (snapshot !== observed.review && report('review', review)) {
            observed.review = snapshot;
          }
        } else if (doc.location.pathname === editPath && observed.editChanged &&
            visible(doc.querySelector('#RightCon form#form1'))) {
          const page = quizPage(doc);
          if (page) {
            observed.editChanged = false;
            editing.push(page);
          }
        }
      }
      for (const [doc, observed] of watched) {
        if (present.has(doc)) continue;
        observed.observer.disconnect();
        observed.events.abort();
        watched.delete(doc);
      }
      if (editing.length) report('edit', editing);
    }
    window.addEventListener('flutterInAppWebViewPlatformReady', schedule, {once: true});
    scan();
    return true;
  }

  function untouchedRetryText(field, editor) {
    const doc = field.ownerDocument;
    const active = doc.activeElement;
    if (field.matches(':disabled, [readonly], :focus') || doc.studyAlarmQuiz.touched.has(field) ||
        active?.matches('iframe') && active.closest('.TiMu') === field.closest('.TiMu')) return false;
    const original = field.defaultValue;
    const current = editor.read();
    if (current === original) return true;
    if (visible(field)) return false;
    const template = doc.createElement('template');
    template.innerHTML = original;
    const normalize = text => text.replace(/\s+/g, ' ').trim();
    return normalize(template.content.textContent) === normalize(current);
  }

  function retryAnswerKey(question, number) {
    return `${question.questionId}:${question.questionSignature}:${number}`;
  }

  async function readRenderedText(root) {
    if (!visible(root)) return null;
    const doc = root.ownerDocument;
    const canvas = doc.createElement('canvas');
    canvas.width = 1120;
    const padding = 24;
    const lineHeight = 48;
    const fontSize = 34;
    const context = canvas.getContext('2d', {alpha: false});
    const runs = textNodes(root).filter(node => node.data.trim() &&
      !node.parentElement.closest(textExclusions) && visible(node.parentElement)).map(node => {
        const style = doc.defaultView.getComputedStyle(node.parentElement);
        return {
          font: `${style.fontStyle} ${style.fontWeight} ${fontSize}px ${style.fontFamily}`,
          text: node.data
        };
      });
    if (!runs.length || runs.reduce((sum, run) => sum + run.text.length, 0) > 7000) return null;
    const fonts = new Map(runs.map(({font}) => [font, '']));
    for (const {font, text} of runs) fonts.set(font, fonts.get(font) + text);
    let fontTimeout;
    try {
      await Promise.race([
        Promise.allSettled([...fonts].map(([font, text]) => doc.fonts.load(font, text))),
        new Promise(resolve => {fontTimeout = setTimeout(resolve, 2200);})
      ]);
    } finally {
      clearTimeout(fontTimeout);
    }
    if (!visible(root)) return null;
    const placements = [];
    let left = padding;
    let baseline = padding + fontSize;
    for (const {font, text} of runs) {
      context.font = font;
      for (const token of text.match(/\s+|[A-Za-z0-9'’]+|./gu) ?? []) {
        const space = /^\s+$/.test(token);
        const value = space ? ' ' : token;
        const width = context.measureText(value).width;
        if (left > padding && left + width > canvas.width - padding) {
          left = padding;
          baseline += lineHeight;
        }
        if (space && left === padding) continue;
        if (width > canvas.width - 2 * padding || baseline + padding > 2400) return null;
        placements.push({font, value, left, baseline});
        left += width;
      }
    }
    if (!placements.length) return null;
    canvas.height = baseline + padding;
    context.fillStyle = '#fff';
    context.fillRect(0, 0, canvas.width, canvas.height);
    context.fillStyle = '#111';
    for (const {font, value, left, baseline} of placements) {
      context.font = font;
      context.fillText(value, left, baseline);
    }
    const data = canvas.toDataURL('image/png');
    return data.length <= 1600000 ? {data} : null;
  }

  async function readImage(image) {
    if (!image.matches(figures)) return readRenderedText(image);
    const [figureWidth, figureHeight] = figureSize(image);
    if (!Number.isInteger(marker) || marker < 0 || marker > 0xffffff || !visible(image) ||
        !figureWidth || !figureHeight || image.tagName === 'IMG' && !image.complete) return null;
    let snapshot = image;
    if (image.localName === 'svg') {
      const copy = image.cloneNode(true);
      copy.setAttribute('xmlns', 'http://www.w3.org/2000/svg');
      copy.setAttribute('width', figureWidth);
      copy.setAttribute('height', figureHeight);
      copy.querySelectorAll('script, foreignObject, iframe, style').forEach(node => node.remove());
      for (const node of [copy, ...copy.querySelectorAll('*')]) {
        for (const attribute of [...node.attributes]) {
          if (/^on/i.test(attribute.name) || /(?:^|:)href$/i.test(attribute.name) &&
              !attribute.value.startsWith('#')) node.removeAttribute(attribute.name);
        }
      }
      const url = URL.createObjectURL(new Blob([new XMLSerializer().serializeToString(copy)], {type: 'image/svg+xml'}));
      try {
        snapshot = new Image();
        snapshot.src = url;
        await snapshot.decode();
      } catch (_) { return null; }
      finally { URL.revokeObjectURL(url); }
    }
    const canvas = document.createElement("canvas");
    const scale = Math.min(1, 1800 / Math.max(figureWidth, figureHeight));
    canvas.width = Math.max(1, Math.round(figureWidth * scale));
    canvas.height = Math.max(1, Math.round(figureHeight * scale));
    const context = canvas.getContext("2d", { alpha: false });
    context.fillStyle = "#fff";
    context.fillRect(0, 0, canvas.width, canvas.height);
    context.drawImage(snapshot, 0, 0, canvas.width, canvas.height);
    try {
      const png = canvas.toDataURL("image/png");
      const data = png.length <= 1600000 ? png : canvas.toDataURL("image/jpeg", 0.92);
      return data.length <= 1600000 ? { data } : null;
    } catch (error) {
      if (error.name !== "SecurityError") return null;
    }
    if (preferResource && image.tagName === 'IMG') return { source: image.currentSrc || image.src };
    if (skipImageOverlay) return null;

    const view = window.visualViewport;
    const width = view?.width ?? window.innerWidth;
    const height = view?.height ?? window.innerHeight;
    const border = 10;
    const fit = Math.min(1, (width - 36) / canvas.width, (height - 36) / canvas.height);
    const showWidth = Math.floor(canvas.width * fit);
    const showHeight = Math.floor(canvas.height * fit);
    if (showWidth < 16 || showHeight < 16) return null;
    const dialog = document.createElement("dialog");
    dialog.id = overlayId;
    dialog.setAttribute("aria-label", "正在读取题图");
    dialog.style.cssText = "all:initial; position:fixed; inset:auto; margin:0; padding:0; border:0;" +
      "z-index:2147483647; max-width:none; max-height:none; overflow:visible;";
    const viewLeft = view?.offsetLeft ?? 0;
    const viewTop = view?.offsetTop ?? 0;
    const color = value => `#${value.toString(16).padStart(6, "0")}`;
    const left = (width - showWidth) / 2 - border;
    const top = (height - showHeight) / 2 - border;
    canvas.style.cssText = `all:initial; display:block; box-sizing:content-box;` +
      `width:${showWidth}px; height:${showHeight}px; border:${border}px solid ${color(marker)};`;
    dialog.style.left = `${viewLeft}px`;
    dialog.style.top = `${viewTop}px`;
    dialog.style.width = `${width}px`;
    dialog.style.height = `${height}px`;
    const mask = marker ^ 0x82b54d;
    dialog.style.backgroundImage = `linear-gradient(90deg, ${color(mask)} 50%, ${color(mask ^ 0xffffff)} 50%)`;
    canvas.style.position = "absolute";
    canvas.style.left = `${Math.floor(left)}px`;
    canvas.style.top = `${Math.floor(top)}px`;
    dialog.append(canvas);
    document.body.append(dialog);
    try {
      dialog.showModal();
      setTimeout(() => dialog.remove(), 15000);
      const area = canvas.getBoundingClientRect();
      const areaWithInset = inset => [
        (area.left - viewLeft + inset) / width,
        (area.top - viewTop + inset) / height,
        (area.right - viewLeft - inset) / width,
        (area.bottom - viewTop - inset) / height
      ];
      return { outer: areaWithInset(1), inner: areaWithInset(border + 1) };
    } catch (_) {
      dialog.remove();
      return null;
    }
  }

  function editorValue(field) {
    const win = field.ownerDocument.defaultView;
    const instance = Object.values(win.UE?.instants || {}).find(editor => editor?.key === field.id ||
      editor?.options?.textarea === field.name || editor?.container?.previousElementSibling === field);
    if (instance?.body && typeof instance.getContentTxt === "function") {
      return {
        empty: () => !(instance.getContentTxt() || "").trim(),
        read: () => instance.getContentTxt() || "",
        write: value => {
          if (!field.isConnected || field.matches(':disabled, [readonly]')) return;
          const safe = field.ownerDocument.createElement("span");
          safe.textContent = value;
          instance.setContent(safe.innerHTML);
          instance.sync();
          instance.fireEvent?.("contentchange");
        }
      };
    }
    if (!visible(field) || field.matches(':disabled, [readonly]')) return null;
    return {
      empty: () => !field.value.trim(),
      read: () => field.value,
      write: value => {
        if (!visible(field) || field.matches(':disabled, [readonly]')) return;
        const prototype = field.tagName === "TEXTAREA"
          ? win.HTMLTextAreaElement.prototype : win.HTMLInputElement.prototype;
        Object.getOwnPropertyDescriptor(prototype, "value").set.call(field, value);
        field.dispatchEvent(new win.Event("input", { bubbles: true }));
        field.dispatchEvent(new win.Event("change", { bubbles: true }));
      }
    };
  }

  function answerEditorValue(field) {
    if (!field.isConnected || field.matches(':disabled, [readonly]')) return null;
    const win = field.ownerDocument.defaultView;
    const instance = Object.values(win.UE?.instants || {}).find(editor => editor?.key === field.id ||
      editor?.options?.textarea === field.name || editor?.container?.previousElementSibling === field);
    if (instance?.body && typeof instance.getContentTxt === "function") {
      if (instance.options?.readonly === true ||
          instance.body.getAttribute?.("contenteditable") === "false") return null;
      return {
        empty: () => !(instance.getContentTxt() || "").trim(),
        read: () => instance.getContentTxt() || "",
        write: value => {
          if (!field.isConnected || field.matches(':disabled, [readonly]')) return;
          const safe = field.ownerDocument.createElement("span");
          safe.textContent = value;
          instance.setContent(safe.innerHTML);
          instance.sync();
          instance.fireEvent?.("contentchange");
          const display = field.parentElement?.previousElementSibling;
          if (display?.classList?.contains("InpDIV")) display.innerHTML = instance.getContent();
        }
      };
    }
    if (!visible(field)) return null;
    return {
      empty: () => !field.value.trim(),
      read: () => field.value,
      write: value => {
        if (!visible(field) || field.matches(':disabled, [readonly]')) return;
        const prototype = win.HTMLTextAreaElement.prototype;
        Object.getOwnPropertyDescriptor(prototype, "value").set.call(field, value);
        field.dispatchEvent(new win.Event("input", { bubbles: true }));
        field.dispatchEvent(new win.Event("change", { bubbles: true }));
      }
    };
  }

  function normalizeQuestionType(label, type = -1) {
    const text = String(label || '').normalize('NFKC').replace(/[\s:：.．、()（）\[\]{}]/g, '').toLowerCase();
    if (type === 20 || /共用选项/.test(text)) return 'shared-options';
    if (/(?:连线|匹配|matching)/i.test(text) || type === 11) return 'matching';
    if (/(?:多选|多项选择|不定项|x型|multiple)/i.test(text) || type === 1) return 'multiple';
    if (/(?:判断|是非|正误|truefalse|boolean)/i.test(text) || type === 3) return 'boolean';
    if (/(?:填空|完型|完形|fill)/i.test(text) || type === 2) return 'blank';
    if (/(?:单选|单项选择|a1|a2|a3|single)/i.test(text) || type === 0) return 'single';
    if (/(?:简答|问答|论述|作文|essay|subjective)/i.test(text) || essayTypes.has(type)) return 'essay';
    return null;
  }

  function chaoxingQuestionType(question) {
    const input = ownedQuestionNodes(question, 'input[id^="answertype"]')[0];
    const data = question.getAttribute('data');
    const raw = readingItem(question) ? question.getAttribute('qtype') :
      input?.value || question.getAttribute('data-type') ||
      (!question.matches('.singleQuesId') && /^\d{1,2}$/.test(data ?? '') ? data : null);
    const type = raw == null || !raw.trim() ? -1 : Number(raw);
    const label = ownedQuestionNodes(question, '.newZy_TItle')[0]?.textContent?.trim() || '';
    return { type, label, normalized: normalizeQuestionType(label, type) };
  }

  function choiceOption(row, fallbackLabel = '', labelSelector = '.answerBg, .answerLabel, .option-label') {
    const markerSelector = row.matches('.Zy_ulTop > li')
      ? `:scope > i:first-child, ${labelSelector}` : labelSelector;
    const mark = row.querySelector(markerSelector);
    const markedLabel = mark?.textContent.trim().toUpperCase().match(/^([A-Z])[.)、．:：）]?$/)?.[1];
    const copy = row.cloneNode(true);
    if (markedLabel) copy.querySelector(markerSelector).remove();
    keepTex(copy);
    copy.querySelectorAll(`input, button, script, style, .answerScore, .correctAnswer, .myAnswer, ${bankDecorations}, ${excluded}`).forEach(node => node.remove());
    const raw = copy.textContent.replace(/\s+/g, ' ').trim();
    const shorthand = raw.match(/^([A-Z]) (?=[TFN]$)/);
    const extraLabel = markedLabel && raw.match(new RegExp(`^${markedLabel}(?:[.．、:：)）]\\s*|(?= [TFN]$) )`, 'i'));
    const prefix = markedLabel ? extraLabel : raw.match(/^([A-Z])[.．、:：)）]\s*/i) ||
      (shorthand?.[1] === fallbackLabel ? shorthand : null);
    const label = markedLabel || prefix?.[1]?.toUpperCase() || fallbackLabel;
    const text = (prefix ? raw.slice(prefix[0].length) : raw).trim();
    const images = [...row.querySelectorAll('img')].filter(image => !image.closest(imageExclusions));
    // Source identity ignores a relabeled/reordered option but includes its images.
    const key = JSON.stringify([text, images.map(image => stableImageUrl(image, row.ownerDocument))]);
    return {text, key, reviewKey: fingerprint(key), label, images, row,
      labelNode: markedLabel ? mark : null, inlinePrefix: prefix?.[0].trim()};
  }

  function selectChoicesFor(question, select, kind = 'single') {
    const options = [...select.options].filter(option => !option.disabled && option.value.trim() &&
      !/^(?:请选择|选择|select|choose)/i.test(option.textContent.trim()));
    if (options.length < 2 || options.length > 26 || select.matches(':disabled, [aria-disabled=true]')) return null;
    const choices = options.map((option, index) => ({
      ...choiceOption(option, String.fromCharCode(65 + index)), control: option
    }));
    return checkedChoices(choices, kind, {
      empty: () => !select.selectedOptions.length || !options.includes(select.selectedOptions[0]),
      selected: () => {
        const selected = choices.find(option => option.control === select.selectedOptions[0]);
        return selected ? [selected.key] : [];
      },
      apply([option], replace = false) {
        if (!replace && !this.empty() || !select.isConnected || select.matches(':disabled')) return false;
        select.value = option.control.value;
        select.dispatchEvent(new Event('input', {bubbles: true}));
        select.dispatchEvent(new Event('change', {bubbles: true}));
        return select.selectedOptions[0] === option.control;
      }
    });
  }

  function nativeChoices(question, fields, knownKind) {
    if (fields.some(input => input.type !== fields[0].type || input.matches(':disabled')) ||
        fields[0].type === 'radio' && (!fields[0].name || fields.some(input => input.name !== fields[0].name))) return null;
    const options = fields.map((input, index) => {
      const row = [...input.labels].find(label => question.contains(label) && visible(label)) ||
        input.closest('li, .answerList, .option, [role=radio], [role=checkbox]');
      if (!row || !visible(row)) return null;
      return {...choiceOption(row, String.fromCharCode(65 + index)), control: input};
    });
    const kind = knownKind || (fields[0].type === 'checkbox' ? 'multiple' :
      fields.length === 2 ? 'boolean' : 'single');
    return checkedChoices(options, kind, {
      empty: () => fields.every(input => !input.checked),
      selected: () => options.filter(option => option.control.checked).map(option => option.key),
      apply(selected, replace = false) {
        const selectedControls = new Set(selected.map(option => option.control));
        const changes = replace && fields[0].type === 'checkbox' ? options : selected;
        for (const option of changes) {
          if (!question.isConnected || !question.contains(option.control) || option.control.matches(':disabled')) return false;
          if (option.control.checked !== selectedControls.has(option.control)) option.control.click();
        }
        return fields.every(input => input.checked === selectedControls.has(input));
      }
    });
  }

  function choicesFor(question, type, typeLabel, normalizedType = normalizeQuestionType(typeLabel, type)) {
    const form = question.closest('form#form1');
    const knownKind = normalizedType && ['single', 'multiple', 'boolean'].includes(normalizedType)
      ? normalizedType : null;
    const judgment = knownKind === 'boolean' || /判断|是非/.test(typeLabel) || type === 3;
    const fields = ownedQuestionNodes(question, 'input[type=radio], input[type=checkbox]').filter(input =>
      !input.closest(mediaExclusions) && input.form === form);
    if (fields.length && (!normalizedType || knownKind)) {
      return nativeChoices(question, fields, knownKind);
    }
    if (!normalizedType) {
      const selects = ownedQuestionNodes(question, 'select').filter(select => select.form === form && visible(select));
      if (selects.length === 1) return selectChoicesFor(question, selects[0], 'single');
    }
    if (!knownKind && !['single', 'multiple', 'boolean'].includes(normalizedType) &&
        (normalizedType === 'blank' || normalizedType === 'essay')) return null;
    if (![0, 1, 3].includes(type) && !knownKind) return null;
    const id = questionIdentity(question).questionId;
    const reading = readingItem(question);
    const answerId = `answer${id}`;
    const answer = id && form && (reading
      ? question.ownerDocument.getElementById(answerId)
      : [...form.querySelectorAll('input[type=hidden]')].find(input => input.name === answerId));
    if (reading && (!answer?.matches('input[type=hidden]') ||
        question.ownerDocument.querySelectorAll(`[id="${answerId}"]`).length !== 1)) return null;
    if (!answer || answer.form !== form || answer.disabled) return null;
    let rows = ownedQuestionNodes(question, choiceRows).filter(visible);
    if (reading && !rows.length) {
      rows = ownedQuestionNodes(question, '[qid][onclick]').filter(row => visible(row) && readingClick(row, id));
    }
    const options = rows.map((row, index) => {
      const clickable = reading
        ? [row, ...row.querySelectorAll('[qid][onclick]')].find(node => readingClick(node, id))
        : row.matches('[onclick], [role=radio], [role=checkbox]')
          ? row : row.querySelector('[onclick], [role=radio], [role=checkbox]') || row;
      if (!clickable) return null;
      if (clickable.matches('button:not([type=button]), input[type=submit], input[type=image], [aria-disabled=true], :disabled')) return null;
      const marker = `.choice${id}[data]`;
      const rawCode = (reading || judgment) &&
        (row.matches(marker) ? row : row.querySelector(marker))?.getAttribute('data');
      const code = /^(?:[A-Z]|true|false)$/i.test(rawCode || '')
        ? rawCode.toUpperCase() : null;
      return {...choiceOption(row, String.fromCharCode(65 + index),
        reading ? readingChoiceLabels : undefined),
        control: clickable, code};
    });
    if (reading && options.some(option => option?.code) &&
        new Set(options.map(option => option?.code).filter(Boolean)).size !== options.length) return null;
    return checkedChoices(options, type === 1 ? 'multiple' : judgment ? 'boolean' : 'single', {
      empty: () => !answer.value.trim(),
      selected: () => hiddenSelection(answer.value, options, judgment),
      apply(selected, replace = false) {
        const desired = new Set(selected.map(option => option.key));
        const previous = hiddenSelection(answer.value, options, judgment);
        if (previous === null || (!replace && previous.length !== 0)) return false;
        const expected = new Set(previous);
        const changes = type === 1 && replace
          ? options.filter(option => expected.has(option.key) !== desired.has(option.key))
          : selected;
        for (const option of changes) {
          if (!answer.isConnected || answer.disabled || !question.isConnected ||
              !question.contains(option.control) || !unipusClickable(option.control)) return false;
          if (type !== 1) expected.clear();
          if (desired.has(option.key)) expected.add(option.key);
          else expected.delete(option.key);
          option.control.click();
          if (!sameSelection(hiddenSelection(answer.value, options, judgment), expected)) return false;
        }
        return answer.isConnected && sameSelection(hiddenSelection(answer.value, options, judgment), desired);
      }
    });
  }

  function hiddenSelection(value, options, judgment) {
    const code = value.trim().toUpperCase();
    if (!code) return [];
    const truth = {TRUE: /^(?:正确|对|true|√)$/i, FALSE: /^(?:错误|错|false|×)$/i};
    if (judgment && Object.hasOwn(truth, code)) {
      const matches = options.filter(option =>
        /^(TRUE|FALSE)$/.test(option.code ?? '') ? option.code === code :
          truth[code].test(option.text.replace(/^[A-Z](?:[.．、:：)）]\s*|\s+)/i, '')));
      return matches.length === 1 ? [matches[0].key] : null;
    }
    if (!/^[A-Z](?:[\s,;|]*[A-Z])*$/.test(code)) return null;
    const letters = code.match(/[A-Z]/g);
    const matches = options.filter(option => letters.includes(
      /^[A-Z]$/.test(option.code ?? '') ? option.code : option.label));
    return new Set(letters).size === letters.length && matches.length === letters.length
      ? matches.map(option => option.key) : null;
  }

  function checkedChoices(options, kind, editor) {
    if (options.length < 2 || options.length > 26 || options.some(option => !option ||
        (!option.text && !option.images.length) || option.text.length > 2000 || option.key.length > 8192) ||
        new Set(options.map(option => option.key)).size !== options.length) return null;
    return {options, kind, editor};
  }

  function matchingChoice(select, candidates, form) {
    const sibling = select.nextElementSibling;
    const widget = sibling?.matches('.chosen-container-single') ? sibling : null;
    const editable = () => select.form === form && !select.multiple &&
      !select.matches(':disabled, [aria-disabled=true]') &&
      (widget ? widget === select.nextElementSibling && visible(widget) &&
        !widget.matches('.chosen-disabled, [aria-disabled=true]') : visible(select));
    if (!editable()) return null;
    const choices = [...select.options].filter(option => /^[A-Z]$/i.test(option.value.trim()));
    const byCode = new Map(choices.map(option => [option.value.trim().toUpperCase(), option]));
    if (choices.length !== candidates.length || byCode.size !== choices.length) return null;
    const options = candidates.map(candidate => {
      const control = byCode.get(candidate.label);
      return control && !control.matches(':disabled') ? {...candidate, control} : null;
    });
    const empty = () => {
      const current = select.selectedOptions[0];
      return !current?.value.trim() || !byCode.has(current.value.trim().toUpperCase()) &&
        /^(?:[-–—\s]*|[-–—\s]*(?:请选择|select\b|choose\b).*)$/i.test(textOf(current));
    };
    return checkedChoices(options, 'single', {
      empty,
      selected() {
        const picked = options.find(option => option.control === select.selectedOptions[0]);
        return picked ? [picked.key] : empty() ? [] : null;
      },
      apply([option], replace = false) {
        const control = option.control;
        if (!editable() || !replace && !empty() || !select.contains(control) || control.matches(':disabled')) return false;
        const before = select.selectedIndex;
        const win = select.ownerDocument.defaultView;
        if (widget) {
          const button = widget.querySelector('.chosen-single');
          if (!visible(button)) return false;
          const mouse = (node, type) =>
            node.dispatchEvent(new win.MouseEvent(type, {bubbles: true, cancelable: true, view: win}));
          const open = () => widget.classList.contains('chosen-with-drop');
          const alreadyOpen = open();
          if (!alreadyOpen) mouse(button, 'mousedown');
          const index = [...select.querySelectorAll('option, optgroup')].indexOf(control);
          const result = widget.querySelector(
            `.chosen-results .active-result[data-option-array-index="${index}"]:not([aria-disabled=true])`);
          if (open() && editable() && select.selectedIndex === before && index >= 0 && visible(result)) mouse(result, 'mouseup');
          if (!alreadyOpen && open() && editable()) mouse(button, 'mousedown');
        } else {
          select.selectedIndex = control.index;
          select.dispatchEvent(new win.Event('input', {bubbles: true}));
          select.dispatchEvent(new win.Event('change', {bubbles: true}));
        }
        return select.isConnected && select.selectedOptions[0] === control;
      }
    });
  }

  function matchingQuestion(question, form) {
    const owned = selector => [...question.querySelectorAll(selector)]
      .filter(node => node.closest('.TiMu') === question);
    const left = owned('.firstUlList > li:not(.groupTitile)').filter(visible);
    const right = owned('.secondUlList > li:not(.groupTitile)').filter(visible);
    const controls = owned('.thirdUlList .lineOption select.dept_select');
    if (!left.length || left.length !== controls.length || right.length < 2 || right.length > 26 ||
        new Set(controls.map(select => select.closest('.lineOption'))).size !== controls.length) return null;
    const candidates = right.map((row, index) =>
      choiceOption(row, String.fromCharCode(65 + index), ':scope > i, .answerBg, .answerLabel, .option-label'));
    if (new Set(candidates.map(option => option.label)).size !== candidates.length) return null;
    const choices = controls.map(select => matchingChoice(select, candidates, form));
    return choices.some(Boolean) ? {left, candidates, choices} : null;
  }

  function chaoxingSharedOptions(question) {
    const banks = ownedQuestionNodes(question, '.commonTm ul.mark_letter').filter(visible);
    const boxes = ownedQuestionNodes(question, '.commonTm .B-answerCon').filter(visible);
    const stem = ownedQuestionNodes(question, '.Zy_TItle')[0];
    const blanks = stem ? [...stem.querySelectorAll('.drag-blank-fill')].filter(visible) : [];
    if (banks.length !== 1 || !blanks.length || boxes.length !== blanks.length ||
        boxes.length > 100) return null;
    const rows = [...banks[0].children].filter(row => row.matches('li') && visible(row));
    const candidates = rows.map((row, index) => choiceOption(row,
      String.fromCharCode(65 + index), ':scope > i, .num_option, .answerLabel, .option-label'));
    const labels = new Set(candidates.map(option => option.label));
    if (labels.size !== candidates.length) return null;
    const choices = boxes.map(box => {
      const controls = [...box.querySelectorAll('label .num_option')].filter(visible);
      const byCode = new Map(controls.map(control => [
        control.textContent.trim().toUpperCase().match(/^([A-Z])[.．、:：)）]?$/)?.[1],
        control
      ]));
      if (controls.length !== candidates.length || byCode.size !== controls.length) return null;
      const options = candidates.map(candidate => {
        const control = byCode.get(candidate.label);
        return unipusClickable(control) ? {...candidate, control} : null;
      });
      const selected = () => {
        const marked = options.filter(option => option?.control.matches('.check_answer'));
        return marked.length > 1 ? null : marked.map(option => option.key);
      };
      return checkedChoices(options, 'single', {
        empty: () => selected()?.length === 0,
        selected,
        apply([option], replace = false) {
          if (!box.contains(option.control) || !unipusClickable(option.control) ||
              !replace && !this.empty()) return false;
          if (!sameSelection(selected(), new Set([option.key]))) option.control.click();
          return sameSelection(selected(), new Set([option.key]));
        }
      });
    });
    return choices.every(Boolean) ? {stem, blanks, candidates, choices} : null;
  }

  function choiceItems(options, images, media) {
    const imageMetadata = new Map(images.map((image, index) => [image, media[index]]));
    return options.map(({key, reviewKey, text, label, images: pictures, row, labelNode, inlinePrefix}) => {
      let content = [text, ...pictures.map(image => `[题图 ${images.indexOf(image) + 1}]`)].filter(Boolean).join(' ');
      const rendered = renderedTextNodes(row).filter(node => imageMetadata.has(node));
      if (rendered.length) {
        content = questionText([], [row], images, false, labelNode ? [labelNode] : []);
        if (inlinePrefix && content.startsWith(inlinePrefix)) {
          content = content.slice(inlinePrefix.length).trimStart();
        }
      }
      const assets = pictures.map(image => bankAsset(image.getAttribute('src') || image.currentSrc, row.ownerDocument));
      const bankIdentity = (text || pictures.length) && assets.every(Boolean) &&
        !row.querySelector(`svg:not(.katex svg, ${excluded} svg), canvas`)
        ? JSON.stringify([bankText(text), assets]) : '';
      return {
        key, label, ...(reviewKey ? {reviewKey} : {}), text: content, bankIdentity,
        images: [...new Set([...pictures, ...rendered])].map(image => imageMetadata.get(image))
          .filter(Boolean).map(({key, ready}) => ({key, ready})),
      };
    });
  }

  const essayTypes = new Set([4, 5, 6, 7, 8, 18, 26]);

  function answerLimit(field, essay = false) {
    const limit = essay ? 12000 : 1200;
    return field.maxLength >= 0 ? Math.min(field.maxLength, limit) : limit;
  }

  function mathChecks(question, fields) {
    const kind = fields[0].type === "checkbox" ? "multiple" : "single";
    const choice = nativeChoices(question, fields, kind);
    if (!choice) return null;
    const {editor} = choice;
    // AI fill only starts from an empty group. A radio cannot clear itself by click.
    editor.previousIndex = () => -1;
    editor.reset = index => {
      if (index !== -1 || fields.some(input => !question.contains(input) || input.matches(":disabled"))) return false;
      for (const input of fields.filter(input => input.checked)) {
        input.checked = false;
        for (const type of ["input", "change"]) {
          input.dispatchEvent(new input.ownerDocument.defaultView.Event(type, {bubbles: true}));
        }
      }
      return editor.empty();
    };
    return {choice, editor};
  }

  // WeBWorK prints the illustrated key in the paragraph following the select.
  function mathPictures(control, options) {
    const row = control.closest("p")?.nextElementSibling;
    if (!row?.matches("p") || !options.every(option => /^[A-Z]$/.test(option.text))) return;
    const pictures = new Map();
    let label = "";
    for (const node of row.childNodes) {
      if (node.nodeType === 3) {
        if (!node.data.trim()) continue;
        const match = node.data.trim().match(/^([A-Z])[.．、:：)）]$/);
        if (!match || label || pictures.has(match[1])) return;
        label = match[1];
      } else if (node.nodeType === 1 && !node.matches("br")) {
        const image = node.matches("a") && !node.textContent.trim() ? node.querySelector(":scope > img:only-child") : node;
        if (!label || !image?.matches("img") || !visible(image) || !figureElement(image)) return;
        pictures.set(label, image);
        label = "";
      }
    }
    if (label || pictures.size !== options.length || new Set(options.map(o => o.text)).size !== options.length ||
        options.some(option => !pictures.has(option.text))) return;
    for (const option of options) {
      option.row = row;
      option.images = [pictures.get(option.text)];
    }
  }

  function mathControl(control) {
    return /AnSwEr\d{4}$/.test(control.name) && !/previous_AnSwEr/i.test(control.name);
  }

  function mathSelectName(control) {
    return control.tagName === 'SELECT' && !/previous_AnSwEr/i.test(control.name) &&
      (/AnSwEr\d{1,8}$/.test(control.name) ||
       /^q\d+:\d+_(?:answer|sub\d+)$/.test(control.name) && !!control.closest('.qtext, .answer, .local_testopaqueqe'));
  }

  function mathSelect(control, form) {
    if (!visible(control) || control.matches(':disabled, [multiple]') || control.form !== form) return null;
    const placeholder = node => !node || node.value === '' ||
      /^(?:[?？]|[-—请\s]*选择(?:一项)?[.…—-]*|please select)$/i.test(node.textContent.trim());
    const options = [...control.options].filter(node => !placeholder(node) && !node.matches(':disabled, [hidden]'))
      .map(node => ({node, text: node.textContent.replace(/\s+/g, ' ').trim(),
        key: JSON.stringify([node.value, node.textContent.replace(/\s+/g, ' ').trim()]), label: ''}));
    if (options.length < 2 || options.length > 100 || options.some(option => !option.text) ||
        new Set(options.map(option => option.node.value)).size !== options.length) return null;
    const active = () => control.isConnected && control.form === form && !control.matches(':disabled');
    const selected = () => control.options[control.selectedIndex];
    function change(index) {
      control.selectedIndex = index;
      control.dispatchEvent(new control.ownerDocument.defaultView.Event('input', {bubbles: true}));
      control.dispatchEvent(new control.ownerDocument.defaultView.Event('change', {bubbles: true}));
      return active() && control.selectedIndex === index;
    }
    return {
      choice: {kind: 'dropdown', options},
      editor: {
        empty: () => placeholder(selected()),
        previousIndex: () => control.selectedIndex,
        selected: () => options.filter(option => option.node === selected()).map(option => option.key),
        reset(index) {
          return active() && Number.isInteger(index) && index >= -1 && index < control.options.length &&
            placeholder(control.options[index]) && change(index);
        },
        apply(picks) {
          if (!active() || picks.length !== 1 || picks[0].node.closest('select') !== control ||
              picks[0].node.matches(':disabled, [hidden]')) return false;
          return change(picks[0].node.index) && selected() === picks[0].node;
        }
      }
    };
  }

  function checkMathGroup(button, {scope, fields}) {
    const filled = fields.filter(({input}) => input.value.trim()).map(
      ({input, field}) => ({input, id: field.id, label: field.label,
        prompt: field.prompt, mediaKey: field.mediaKey, value: input.value})
    );
    if (!filled.length) return [];
    function result(outcome, reason = '') {
      const rows = [...(outcome?.querySelectorAll('table.attemptResults tr') ?? [])]
        .filter(row => row.querySelector('td'));
      const controls = [...scope.querySelectorAll('input[name], textarea[name], select[name]')]
        .filter(mathControl);
      const filledControls = controls.filter(input => input.value.trim());
      const ordered = filledControls.length === filled.length &&
        filledControls.every((input, index) => input === filled[index].input);
      return filled.map(({input, ...entry}, filledIndex) => {
        const respond = (status, detail) => ({...entry, status, detail: detail.slice(0, 300)});
        if (!input.isConnected || input.value !== entry.value) {
          return respond('unknown', '输入已变化，请重新检查。');
        }
        if (!outcome) return respond('unknown', reason);
        const matching = rows.filter(row => row.querySelector('td')?.textContent.trim() === entry.value.trim());
        const row = ordered && rows.length === filled.length ? rows[filledIndex]
          : rows.length === controls.length && controls.indexOf(input) >= 0 ? rows[controls.indexOf(input)]
          : matching.length === 1 && filled.filter(item => item.value === entry.value).length === 1 ? matching[0]
          : controls.length === 1 ? outcome : null;
        if (!row) return respond('unknown', '原站结果无法对应到这个输入框。');
        const detail = (row.innerText || row.textContent || '').replace(/\s+/g, ' ').trim();
        if (row.matches('.ResultsWithError, .merror') || row.querySelector('.ResultsWithError, .merror') ||
            /syntax\s+error|parse\s+error|invalid\s+(?:input|expression)|语法错误|解析错误|无法解析/i.test(detail)) {
          return respond('failed', detail || '原站报告表达式错误。');
        }
        const cells = row.querySelectorAll('td');
        const rendered = cells[2]?.querySelector('.MathJax, .MathJax_Preview, mjx-container, script[type^="math/tex"]');
        if (!/no preview|preview unavailable|cannot preview|无法预览|未能预览/i.test(detail) &&
            (row.matches('.ResultsWithoutError') || row.querySelector('.ResultsWithoutError') || rendered)) {
          return respond('passed', detail || '原站已生成预览。');
        }
        return respond('unknown', detail || '暂未读到明确的原站预览结果。');
      });
    }
    if (!button || !visible(button) || button.matches(':disabled')) {
      return result(null, '这组表达式的原站预览按钮不可用。');
    }
    const baseline = new Map([...scope.querySelectorAll('.outcome')].map(node => [node, node.outerHTML]));
    return new Promise(resolve => {
      const finish = (outcome, reason) => {
        observer.disconnect();
        clearTimeout(timer);
        resolve(result(outcome, reason));
      };
      const observer = new MutationObserver(() => {
        const changed = [...scope.querySelectorAll('.outcome')].find(node =>
          visible(node) && baseline.get(node) !== node.outerHTML &&
          (node.querySelector('table.attemptResults td, .ResultsWithError, .ResultsWithoutError, .merror') ||
            /error|invalid|unavailable|无法|错误/i.test(node.innerText || '')));
        if (changed) finish(changed);
      });
      observer.observe(scope, {subtree: true, childList: true, characterData: true, attributes: true});
      const timer = setTimeout(() => finish(null, '等待原站预览超时，请查看题目旁的结果。'), 12000);
      try {
        button.click();
      } catch (_) {
        finish(null, '原站预览无法启动。');
      }
    });
  }

  const unipusOral = '.oral-study-sentence, .oral-study-sentence-scoop, .oral-study-retell, ' +
    '.oral-paragraph-container, .p-oral-aloud, .p-oral-personal-state, .question-state-record-pc, ' +
    '.oral-state-record-margin, .dialog-follow-question-wrapper, .pure-record-fill-icon, .practice-recorder';
  const unipusSelected = '[aria-pressed=true], .selected, .uls-sc__option--selected';
  const unipusChoices = '.uls-sc__question, .question-common-abs-choice';
  const unipusReviewedChoice = '[tabindex="-1"], .uls-sc__option--right, .uls-sc__option--error, .uls-sc__option--correct-hint';
  const unipusScoopBlank = '.question-common-abs-scoop.fill-blank-reply';
  const unipusTextBlocks = `.question-common-abs-fill-blank, .question-common-abs-textmatch, .question-inputbox, ${unipusScoopBlank}`;
  const unipusQuestion = '.question-abs-question';
  const unipusSequence = '.sequence-view .sortable-list-wrapper';
  const unipusParts = `${unipusChoices}, ${unipusTextBlocks}, .uls-bc, .uls-ds, .sequence-view`;
  const unipusSharedStem = '.uls-sc__material-audio, .uls-sc__material-video, .uls-sc__material-image, .uls-sc__content-label, .uls-sc__material-text';
  const unipusTranscript = '.uls-sc__material-text, .audio-material--script, .audio-material--transcript, ' +
    '[class*="audio-material--text"], [class*="audio-material--content"], [class*="listen-transcript"]';
  const unipusMaterialScope = `.uls-sc, ${unipusQuestion}, .uls-bc, .uls-ds`;
  const unipusScriptLabel = /^(?:(?:show|view|hide)\s+)?(?:audio\s+)?(?:scripts?|transcripts?)$|^(?:(?:展开|收起|显示|查看|隐藏)\s*)?(?:听力原文|录音原文|原文|听力文本)$/i;
  const unipusMenus = '.uls-ds__menu--portal, .uls-ds__mobile-menu';
  const unipusTrigger = '.uls-ds__select-trigger';
  const unipusBankActive = '.uls-bc__blank.is-active, .uls-bc__blank[aria-pressed=true]';
  const unipusTextInputs = 'input.input-user-answer, textarea.input-user-answer, .question-common-abs-fill-blank input, ' +
    '.question-common-abs-textmatch .input-wrapper input, textarea.question-inputbox-input, ' +
    `${unipusScoopBlank} .comp-abs-input.input-user-answer input`;
  const textOf = element => (element?.textContent || '').replace(/\s+/g, ' ').trim();
  const unipusClickable = element => visible(element) &&
    !element.matches(':disabled, [readonly], [aria-disabled=true], .is-disabled') &&
    !(element.form && element.type === 'submit');
  const unipusOptional = doc => [...doc.querySelectorAll('.pc-body-tip-disReuired')].some(visible) ||
    doc.defaultView?.studyAlarmUnipusIsOptional?.() === true;
  function unipusStatus(doc) {
    if (!doc.location.pathname.endsWith('/pc.html')) return null;
    const submit = [...doc.querySelectorAll('button, [role=button], input[type=submit], .question-common-course-page > a.btn')].some(button =>
      visible(button) && (button.matches('.btn-view > button.submit-btn') ||
        [textOf(button), button.getAttribute('aria-label'), button.value].some(label =>
          /^(?:提\s*交\s*(?:答\s*案|作\s*答)?|submit(?:\s+answers?)?)$/i.test(label?.trim() ?? ''))));
    return {submit, optional: unipusOptional(doc),
      oral: [...doc.querySelectorAll(`${unipusOral}, .question-vocabulary`)].some(visible)};
  }

  if (operation === 'prepareMedia' && site === 'unipus') {
    const transcripts = documents.map(async ({doc}) => {
      const status = unipusStatus(doc);
      if (!status || status.optional || !activeDocument(doc)) return;
      const prepared = doc.studyAlarmUnipusPrepared ??= new WeakSet();
      const triggers = [...doc.querySelectorAll('button, [role=button], [class*="audio-material--btn"]')]
        .filter(button => unipusClickable(button) &&
          unipusScriptLabel.test(textOf(button) || button.getAttribute('aria-label') || '') &&
          !button.closest(`${unipusOral}, .summary, .component-analysis, [role=dialog]`));
      const waits = [];
      for (const button of triggers.slice(0, 12)) {
        const root = button.closest(unipusMaterialScope);
        const controls = button.getAttribute('aria-controls');
        const panel = () => controls && doc.getElementById(controls);
        const belongs = node => root.contains(node) && !node.matches('form') &&
          !node.querySelector('input, textarea, select');
        if (!root || panel() && !belongs(panel())) continue;
        const ready = () => visible(panel()) && belongs(panel()) && !!textOf(panel()) ||
          [...root.querySelectorAll(unipusTranscript)].some(node => visible(node) &&
            !node.contains(button) && textOf(node).length > 12);
        const state = button.getAttribute('aria-expanded');
        if (controls) {
          const panels = doc.studyAlarmUnipusTranscripts ??= new WeakMap();
          if (!panels.has(root)) panels.set(root, new Set());
          panels.get(root).add(controls);
        }
        if (state === 'true' || ready() || prepared.has(button) ||
            state !== 'false' && !button.matches('[class*="audio-material--btn"]')) continue;
        prepared.add(button);
        button.click();
        waits.push(ready);
      }
      const until = Date.now() + 950;
      while (waits.some(ready => !ready()) && Date.now() < until && activeDocument(doc)) {
        await new Promise(resolve => setTimeout(resolve, 45));
      }
    });
    return Promise.all([prepareMediaFrames(), ...transcripts]).then(() => true);
  }

  function unipusVideoTarget(doc) {
    const status = unipusStatus(doc);
    if (!status || status.optional || status.oral || !activeDocument(doc)) return null;
    const players = [...doc.querySelectorAll('video')].filter(node => visible(node) &&
      !node.closest('.ant-modal, .uls-analysis-video, .summary'));
    if (players.length !== 1) return null;
    const player = players[0];
    const target = player.closest('.question-video-popup, .question-video-point-read') ??
      player.closest('.question-video-player, .video-js') ?? player;
    const exercise = player.closest('.question-abs-question, .uls-sc');
    if ([...(exercise?.querySelectorAll('input:not([type=hidden]), textarea, select, [role=radio], [role=checkbox]') ?? [])]
        .some(node => !target.contains(node) && visible(node))) return null;
    return target;
  }

  if (operation === 'unipusVideo' && site === 'unipus') {
    if (videoView === 'restore') {
      window.studyAlarmVideoLayout?.();
      return true;
    }
    const targets = documents.map(({doc}) => unipusVideoTarget(doc)).filter(Boolean);
    if (videoView !== 'open' || targets.length !== 1 || window.studyAlarmVideoLayout) return null;
    const target = targets[0];
    const doc = target.ownerDocument;
    const task = () => doc.defaultView.studyAlarmUnipusTaskKey?.() ?? doc.location.href;
    const originalTask = task();
    const cleanup = [];
    const observers = [];
    function restore() {
      observers.forEach(observer => observer.disconnect());
      cleanup.reverse().forEach(undo => undo());
      delete window.studyAlarmVideoLayout;
    }
    window.studyAlarmVideoLayout = restore;
    for (let pane = target; pane;) {
      const owner = pane.ownerDocument;
      const mark = (node, name) => {
        node.setAttribute(name, '');
        cleanup.push(() => node.removeAttribute(name));
      };
      mark(owner.documentElement, 'data-study-video-document');
      mark(pane, 'data-study-video-pane');
      for (let parent = pane.parentElement; parent && parent !== owner.documentElement; parent = parent.parentElement) {
        mark(parent, 'data-study-video-path');
      }
      const style = owner.createElement('style');
      style.textContent = `
        html[data-study-video-document], body[data-study-video-path] {
          width: 100% !important; height: 100% !important; min-width: 0 !important;
          margin: 0 !important; padding: 0 !important; overflow: auto !important;
        }
        [data-study-video-path]:not(body) { display: contents !important; }
        [data-study-video-path] > :not([data-study-video-path], [data-study-video-pane],
          .ant-modal-root, .ant-message, .ant-notification, .ant-popover, .ant-tooltip) {
          display: none !important;
        }
        [data-study-video-pane] {
          width: 100% !important; min-width: 0 !important; max-width: 1080px !important;
          height: auto !important; max-height: none !important; margin: 0 auto !important;
        }
        iframe[data-study-video-pane] { display: block; height: 100% !important; }
        @media (max-width: 680px) {
          .question-video-point-read[data-study-video-pane] { display: block !important; }
          .question-video-point-read[data-study-video-pane] > * {
            width: 100% !important; min-width: 0 !important; max-width: none !important;
          }
        }`;
      owner.head.append(style);
      cleanup.push(() => style.remove());
      const observer = new owner.defaultView.MutationObserver(() => {
        if (!target.isConnected || !activeDocument(doc) || task() !== originalTask || unipusOptional(doc)) restore();
      });
      observer.observe(owner.documentElement, {subtree: true, childList: true,
        attributes: true, attributeFilter: ['class', 'hidden', 'id']});
      observers.push(observer);
      pane = owner === document ? null : owner.defaultView.frameElement;
    }
    return {title: textOf(doc.querySelector('.pc-header-task-activity')).slice(0, 180)};
  }

  function oralFigures(doc) {
    const scope = worksheetBinding(doc, doc).worksheetInstance;
    return [...doc.querySelectorAll('.question-abs-question img, .question-abs-question canvas, .question-abs-question svg')]
      .filter(node => visible(node) && figureElement(node) && !node.closest(
        'button, [role=button], .ucomp-recorder, .practice-recorder, .audio-replay, .audio-origin, .score_layout, .record-circle-click-long, .pure-record-fill-icon'))
      .slice(0, 12).map((node, index) => {
        const [width, height] = figureSize(node);
        const id = fingerprint(node.currentSrc || node.getAttribute('src') || node.outerHTML.slice(0, 100000));
        return {node, key: `oral:${scope}:${index}:${id}`,
          ready: width > 0 && height > 0 && (node.tagName !== 'IMG' || node.complete)};
      });
  }

  function readWorksheetFlow(verify) {
    return worksheetFlow(flow, {
      site, documents, visibleQuizDocuments, worksheetBinding, quizPage, readPublishedReview,
      editPath, reviewPath, retryControl, retryControls, unipusStatus, unipusParts, unipusBankScope, unipusHistoryGrade, visible, fingerprint, verify,
      activeDocument, unipusOral, oralFigures
    });
  }
  if (operation === 'worksheetFlow' && !answers && typeof worksheetFlow === 'function') {
    return readWorksheetFlow();
  }

  if (operation === 'inspectAssignment' || operation === 'inspectAssignmentImage') {
    const scopes = [];
    if (site === 'chaoxing') {
      for (const {doc} of visibleQuizDocuments()) {
        const panel = doc.querySelector('#RightCon');
        const material = chapterMaterials(doc);
        scopes.push({
          root: panel, extra: material.nodes,
          references: [...material.references, ...material.trailingReferences],
          title: textOf(panel.querySelector('.ceyan_name h3')),
          questions: chaoxingQuestions(panel)
        });
      }
      if (!scopes.length) {
        for (const {doc} of documents) {
          if (/\/knowledge\/cards\/?$/.test(doc.location.pathname) && visible(doc.body)) {
            scopes.push({root: doc.body, title: doc.title, questions: chaoxingQuestions(doc.body)});
          }
        }
      }
    } else if (site === 'classviva') {
      const quizPath = /^\/mod\/quiz\/(?:attempt|review|reviewquestion)\.php$/;
      for (const {doc} of documents) {
        if (!quizPath.test(doc.location.pathname)) continue;
        const root = doc.querySelector('#responseform') ??
          doc.querySelector('#region-main, [role=main]') ?? doc.body;
        if (visible(root) && [...root.querySelectorAll('.que')].some(visible)) {
          scopes.push({
            root, title: textOf(doc.querySelector('#page-header h1')) || doc.title,
            questions: [...root.querySelectorAll('.que:not(.description)')].filter(visible)
          });
        }
      }
    } else if (site === 'unipus') {
      for (const {doc} of documents) {
        if (unipusStatus(doc) && visible(doc.body)) {
          const parts = [...doc.querySelectorAll(`${unipusQuestion}, ${unipusParts}`)].filter(visible);
          const questions = parts.filter(part => !parts.some(child => child !== part && part.contains(child)));
          scopes.push({root: doc.body, title: doc.title, questions});
        }
      }
    }

    const result = [];
    for (const [index, {root, title, questions, extra = [], references = []}] of scopes.entries()) {
      if (root.querySelector('input[type=password]')) continue;
      const nodes = [root, ...extra];
      const section = `inspection:${index}`;
      const clips = [...new Map(nodes.flatMap(node => questionClips(node))
        .map(clip => [clipIdentity(clip), clip])).values()];
      const details = questionDetails([], nodes, section, clips, [], [], [
        ...references, ...chapterDocuments([root])
      ]);
      if (operation === 'inspectAssignmentImage') {
        const position = details.media.findIndex(image => image.key === imageKey && image.ready);
        if (position < 0) continue;
        return position < details.images.length
          ? readImage(details.images[position])
          : {source: details.documentPages[position - details.images.length], documentPage: true};
      }
      const textLimit = 60000;
      const pageText = nodes.map(node => node.innerText?.trim()).filter(Boolean).join('\n\n');
      if (!pageText && !details.media.length && !clips.length && !details.files.length) continue;
      result.push({
        title: (title || '').slice(0, 180),
        pageText: pageText.slice(0, textLimit),
        textTruncated: pageText.length > textLimit || questions.length > 120,
        questions: questions.slice(0, 120).map(question => ({
          text: (question.innerText || '').trim().slice(0, 5000),
          controls: [...question.querySelectorAll('input, textarea, select, [contenteditable=true], [role=radio], [role=checkbox]')]
            .filter(control => visible(control) && !control.closest(excluded) &&
              !control.matches('input[type=hidden], input[type=password]'))
            .slice(0, 60).map(control => ({
              type: control.getAttribute('role') || (control.tagName === 'INPUT' ? control.type : control.tagName.toLowerCase()),
              ...(control.tagName === 'SELECT' ? {options: [...control.options]
                .filter(option => !option.hidden && !option.closest('optgroup[hidden]')).slice(0, 80)
                .map(option => option.label.slice(0, 320))} : {})
            }))
        })),
        media: details.media,
        clips,
        files: details.files
      });
    }
    return operation === 'inspectAssignment' ? result : null;
  }

  function unipusDetails(fields, nodes, group, scope, options) {
    const listenSpeak = scope.closest('.uls-sc');
    const root = listenSpeak ?? scope.closest(unipusQuestion) ?? scope;
    const audioBars = `${unipusAudioBar}, .question-pc-audio, .uls-directions__audio, .uls-sc__material-audio`;
    const inGroup = element => {
      if (listenSpeak && element.closest('.uls-sc') !== listenSpeak) return false;
      if (!listenSpeak && element.closest(unipusQuestion) !== root.closest(unipusQuestion)) return false;
      if (scope.contains(element)) return true;
      const part = element.closest(unipusParts);
      return !part || part.contains(scope);
    };
    const doc = root.ownerDocument;
    const mapped = [...new Set([root, scope])].flatMap(owner =>
      [...(doc.studyAlarmUnipusTranscripts?.get(owner) ?? [])]
        .map(id => doc.getElementById(id)).filter(node => node && owner.contains(node) &&
          !node.matches('form') && !node.querySelector('input, textarea, select')));
    const materials = [...new Set([...root.querySelectorAll(
      `.uls-directions, .abs-direction, .question-common-abs-material, ${unipusSharedStem}, ${unipusTranscript}`
    ), ...mapped])].filter(node => visible(node) && inGroup(node) &&
      !node.closest(`${unipusOral}, .component-analysis, [role=dialog]`) &&
      !nodes.some(stem => stem?.contains(node)));
    const shared = materials.filter(node => !materials.some(parent => parent !== node && parent.contains(node)));
    const context = [...nodes, ...shared];
    const targets = questionClipTargets(root).filter(target => {
      const element = target.frame ?? target.element;
      return inGroup(element) && !element.closest(unipusOral);
    });
    for (const bar of root.querySelectorAll(audioBars)) {
      if (!visible(bar) || !inGroup(bar) || bar.closest(unipusOral) ||
          targets.some(({element, clip}) => element && bar.contains(element) &&
            (clip.sources.length || clip.captions.length || clip.blob))) continue;
      const direct = [bar.getAttribute('data-src'), bar.getAttribute('data-audio-url')];
      let fiber = bar[Object.keys(bar).find(key => key.startsWith('__reactFiber$'))];
      const candidates = [...direct];
      for (let level = 0; fiber && level < 9; level++, fiber = fiber.return) {
        const props = fiber.memoizedProps;
        candidates.push(...[props?.src, props?.audioUrl]
          .filter(value => typeof value === 'string' && fileSuffix.test(value)));
        if (candidates.some(Boolean)) break;
      }
      const audio = sources(bar, candidates);
      if (!audio.length) continue;
      for (let index = targets.length - 1; index >= 0; index--) {
        if (targets[index].element && bar.contains(targets[index].element)) targets.splice(index, 1);
      }
      targets.push({clip: {kind: 'audio', sources: audio, captions: [],
        referrer: doc.location.origin}, element: bar});
    }
    if (!targets.length && context.some(node => node && (node.querySelector(unipusAudioBar) ||
        mediaInstruction.test(textOf(node))))) {
      targets.push({clip: missingMedia(context.map(textOf).join(' '))});
    }
    const unique = [...new Map(targets.map(target => [clipIdentity(target.clip), target])).values()];
    return {...questionDetails(fields, nodes, group, unique.map(target => target.clip),
      options, shared), targets: unique};
  }

  function unipusOptions(rows, labelSelector, textSelector) {
    if (rows.length < 2 || rows.length > 26) return [];
    const options = rows.map((row, index) => {
      const label = (labelSelector && textOf(row.querySelector(labelSelector))) || String.fromCharCode(65 + index);
      const body = (textSelector && row.querySelector(textSelector)) || row;
      const text = textOf(body);
      const images = [...body.querySelectorAll('img')].filter(visible);
      return {row, text, label, images,
        key: fingerprint(JSON.stringify([text, ...images.map(image => image.src)]))};
    });
    if (options.some(option => !option.text && !option.images.length) ||
        new Set(options.map(option => option.key)).size !== options.length) return [];
    return options;
  }

  function unipusSequenceSort(list, rows) {
    if (!rows.every((row, index) =>
        row.sortableInfo?.index === index && !row.sortableInfo.disabled)) return null;
    let fiber = list[Object.keys(list).find(key => key.startsWith('__reactFiber$'))];
    for (let level = 0; fiber && level < 12; level++, fiber = fiber.return) {
      const {onSortEnd, itemsData, options} = fiber.memoizedProps ?? {};
      if (typeof onSortEnd === 'function' && Array.isArray(itemsData) &&
          Array.isArray(options) && itemsData.length === rows.length &&
          options.length === rows.length) return onSortEnd;
    }
    return null;
  }

  function unipusProjection(doc, prefix, targetGroup, review = false) {
    const status = unipusStatus(doc);
    if (!status || status.optional) return [];
    const fields = [];
    let groupNumber = 0;
    const groupOccurrences = new Map();
    function groupText(scope, ignoredSelector) {
      const copy = scope?.cloneNode?.(true);
      if (!copy) return '';
      const selector = [excluded, mediaPlayers, ignoredSelector].filter(Boolean).join(', ');
      for (const ignored of copy.querySelectorAll(selector)) ignored.textContent = '';
      return (copy.textContent || '').replace(/\s+/g, ' ').trim().slice(0, 800);
    }
    function nextGroup(scope, type, ignoredSelector = '') {
      const ordinal = ++groupNumber;
      const identity = [
        type, scope?.tagName, scope?.id, scope?.getAttribute?.('data-id'),
        scope?.getAttribute?.('data-question-id'),
        fingerprint(groupText(scope, ignoredSelector))
      ].filter(value => value != null && value !== '').join('|');
      const base = fingerprint(identity || `u${ordinal}`);
      const seen = groupOccurrences.get(base) || 0;
      groupOccurrences.set(base, seen + 1);
      const token = seen ? `${base}-${seen + 1}` : base;
      return `${prefix}:${token}`;
    }
    function addChoice(details, options, kind, editor, index, count = 1, slotKey = index) {
      if (!details.prompt || (!options.length && editor.mode !== 'inline')) return;
      fields.push({...details, id: `${details.group}:${slotKey}`, label: count > 1
        ? `第 ${index} 空 · 选填` : `第 ${groupNumber} 题`, number: index, total: count,
        kind, options: choiceItems(options, details.images, details.media), editor, choice: {options, kind, editor}});
    }

    for (const question of doc.querySelectorAll(unipusChoices)) {
      if (!visible(question)) continue;
      const group = nextGroup(question, 'choice', '.option-wrap, .uls-sc__option');
      if (targetGroup && targetGroup !== group) continue;
      const custom = question.matches('.uls-sc__question');
      const rows = [...question.querySelectorAll(custom
        ? '.uls-sc__option' : review ? '.option-wrap-review > .option' : '.option-wrap:not(.option-wrap-review) > .option.isNotReview')]
        .filter(row => visible(row) && row.closest(unipusChoices) === question);
      if (review ? custom && !rows.every(row => row.matches('[tabindex="-1"]'))
        : custom && rows.some(row => row.matches(unipusReviewedChoice)) ||
          !targetGroup && !rows.some(unipusClickable) ||
          custom && !status.submit && !rows.every(row => row.matches('[tabindex="0"], [aria-pressed]'))) continue;
      const options = unipusOptions(rows, '.uls-sc__option-badge, .caption', '.uls-sc__option-text, .content');
      if (!options.length) continue;
      const kind = question.matches('.multipleChoice') || question.closest(unipusQuestion)?.matches('.multipleChoice') ? 'multiple'
        : rows.every(row => row.matches('.uls-judgment__option')) ? 'boolean' : 'single';
      const stem = question.querySelector('.uls-sc__stem-card') ?? question;
      const details = unipusDetails([], [stem], group, question, options);
      const right = custom ? '.uls-sc__option--right, .uls-sc__option--correct-hint' : '.right';
      if (review && !rows.some(row => row.matches(right))) continue;
      const selected = () => options.filter(option => option.row.matches(review ? right : unipusSelected)).map(option => option.key);
      addChoice(details, options, kind, {
        mode: 'choice',
        selected,
        empty: () => !selected().length,
      }, 1);
    }

    for (const section of doc.querySelectorAll('.uls-bc, .uls-ds')) {
      if (!visible(section)) continue;
      const bank = section.matches('.uls-bc');
      const group = nextGroup(section, bank ? 'bank' : 'dropdown',
        '.uls-bc__blank, .uls-ds__select-value, input, textarea');
      if (targetGroup && targetGroup !== group) continue;
      const slots = [...section.querySelectorAll(bank ? '.uls-bc__blank-slot' : '.uls-ds__blank-slot')].filter(visible);
      const keys = slots.map((slot, index) => slot.dataset.blankIndex ?? String(index));
      const rows = [...section.querySelectorAll(bank ? '.uls-bc__option' : '.uls-ds__candidate')].filter(visible);
      const options = unipusOptions(rows,
        bank ? '.uls-bc__option-label' : '.uls-ds__candidate-label',
        bank ? '.uls-bc__option-text' : '.uls-ds__candidate-text');
      const details = unipusDetails(slots, [section], group, section, options);
      slots.forEach((slot, index) => {
        const trigger = slot.querySelector(bank ? '.uls-bc__blank' : unipusTrigger);
        const key = keys[index];
        if (!(review ? visible(trigger) && trigger.disabled : unipusClickable(trigger)) || !/^\d{1,4}$/.test(key) ||
            keys.indexOf(key) !== keys.lastIndexOf(key)) return;
        const shell = trigger.closest('.uls-ds__select-shell');
        const mode = bank ? 'bank' : (shell ? shell.matches('.is-shared') : options.length > 0)
          ? 'shared' : 'inline';
        if (review && (mode === 'inline' || !(bank ? trigger.matches('.is-right') : shell?.matches('.is-right')))) return;
        const read = () => bank ? textOf(trigger.querySelector('.uls-bc__blank-text') ?? trigger) :
          textOf(trigger.querySelector('.uls-ds__select-value'));
        const empty = () => bank ? !trigger.matches('.has-value') :
          !shell?.matches('.has-value') && !read();
        addChoice(details, mode === 'inline' ? [] : options, 'single', {
          mode, trigger, section, empty, read,
        }, index + 1, slots.length, `blank-${key}`);
      });
    }

    for (const list of review ? [] : doc.querySelectorAll(unipusSequence)) {
      if (!visible(list)) continue;
      const group = nextGroup(list, 'sequence', '.sequence-reply-view-item-text');
      if (targetGroup && targetGroup !== group) continue;
      const stems = [...list.children].filter(row => row.matches('.sortable-list-question-no') && visible(row));
      const rows = [...list.children].filter(row => row.matches('.sequence-reply-view-item-text') && visible(row));
      if (stems.length !== rows.length) continue;
      const arranged = unipusOptions(rows, ':scope > span:first-child', ':scope > span:nth-child(2)')
        .map(option => ({...option, label: option.label.replace(/\.$/, '')}));
      if (!arranged.length || new Set(arranged.map(option => option.label)).size !== arranged.length) continue;
      const options = [...arranged].sort((left, right) => left.label.localeCompare(right.label));
      const order = arranged.map(option => option.key);
      const reorder = unipusSequenceSort(list, rows);
      const details = unipusDetails([], stems, group, list.closest('.sequence-view'), options);
      order.forEach((key, index) => {
        addChoice(details, options, 'single', {
          mode: 'sequence', order, reorder, empty: () => false, selected: () => [key],
        }, index + 1, order.length, `pair-${index + 1}`);
      });
    }

    const byRoot = new Map();
    for (const input of doc.querySelectorAll(unipusTextInputs)) {
      const root = input.closest(unipusTextBlocks) ?? input.closest(unipusQuestion);
      if (!root || !(review ? visible(input) && input.readOnly : unipusClickable(input)) ||
          input.closest(`${unipusOral}, .option-wrap-review`)) continue;
      if (!byRoot.has(root)) byRoot.set(root, []);
      byRoot.get(root).push(input);
    }
    for (const [root, controls] of byRoot) {
      if (review && controls.some(input => !input.value.trim() || !input.matches('.right, .answer-right') &&
          !input.closest('.input-user-answer.answer-right, .input-wrapper.right'))) continue;
      const group = nextGroup(root, 'fill', 'input, textarea, [contenteditable]');
      if (targetGroup && targetGroup !== group) continue;
      const details = unipusDetails(controls, [root], group, root);
      controls.forEach((input, index) => {
        const editor = review ? {read: () => input.value} : editorValue(input);
        if (!editor || !details.prompt) return;
        const essay = input.matches('textarea.question-inputbox-input');
        fields.push({...details, id: `${group}:text-${index + 1}`,
          label: `第 ${groupNumber} 题 · 第 ${index + 1} 空`,
          number: index + 1, total: controls.length, kind: essay ? 'essay' : 'blank',
          maxLength: answerLimit(input, essay), editor});
      });
    }
    return fields;
  }

  function unipusContext(doc, trail) {
    const task = () => doc.defaultView?.studyAlarmUnipusTaskKey?.() ?? doc.location.href;
    const initial = task();
    const prefix = `${trail}:${fingerprint(initial)}`;
    const active = () => activeDocument(doc) && task() === initial && !unipusOptional(doc);
    const binding = worksheetBinding(doc, doc);
    return {
      doc, active,
      fields: () => unipusProjection(doc, prefix).map(field => ({...field, ...binding})),
      current: field => active() ? unipusProjection(doc, prefix, field.group)
        .find(row => sameField(row, field) && row.kind === field.kind && row.editor.mode === field.editor.mode) : null,
    };
  }

  function unipusBankScope(doc) {
    const url = new URL(doc.location.href);
    const activity = doc.querySelector('.pc-header-task-activity');
    const tab = doc.querySelector('.pc-header-tab-activity');
    const crumbs = [...doc.querySelectorAll('.pc-break-crumb-text')].filter(visible)
      .map(node => (node.innerText || '').replace(/\s+/g, ' ').trim().slice(0, 180));
    const title = node => visible(node) ? (node.innerText || '').replace(/\s+/g, ' ').trim().slice(0, 180) : '';
    return activity ? JSON.stringify([
      url.pathname, url.searchParams.get('courseResourceId'), url.searchParams.get('cid'),
      crumbs, tab?.id, title(tab), activity.id, title(activity)
    ]) : '';
  }

  function unipusHistoryGrade(summary, fullNumbers) {
    let fiber = summary[Object.keys(summary).find(key => key.startsWith('__reactFiber$'))];
    for (let level = 0; fiber && level < 12; level++, fiber = fiber.return) {
      const current = fiber.stateNode?.props?.summary;
      const data = current?.userData;
      const info = data?.courseAnswer?.submitInfo;
      if (!info) continue;
      if (info.pass !== true || info.state?.expired || typeof info.state?.score_pct !== 'number') return 'unknown';
      if (info.state.score_pct !== 1) return 'incomplete';
      if (!fullNumbers) return 'unknown';
      return 'full';
    }
    return 'unknown';
  }

  async function unipusHistoricalBank(doc, trail) {
    const status = unipusStatus(doc);
    const scope = unipusBankScope(doc);
    const activity = doc.querySelector('.pc-header-task-activity');
    const taskMatches = () => {
      if (!expectedTask) return true;
      if (!activity) return false;
      if (activity.id === expectedTask || activity.dataset.taskId === expectedTask) return true;
      let fiber = activity[Object.keys(activity).find(key => key.startsWith('__reactFiber$'))];
      for (let level = 0; fiber && level < 4; level++, fiber = fiber.return) {
        if (fiber.key === expectedTask) return true;
      }
      return false;
    };
    if (!status || status.optional || !scope || !activeDocument(doc) ||
        !taskMatches() || !Number.isSafeInteger(deadline) || Date.now() >= deadline) return null;
    const view = doc.defaultView;
    const task = () => view.studyAlarmUnipusTaskKey?.() ?? doc.location.href;
    const initialTask = task();
    const active = () => Date.now() < deadline && activeDocument(doc) &&
      !unipusOptional(doc) && unipusBankScope(doc) === scope &&
      doc.querySelector('.pc-header-task-activity') === activity;
    const unique = (root, selector, accepts) => {
      const matches = [...root.querySelectorAll(selector)].filter(node => visible(node) && accepts(node));
      return matches.length === 1 ? matches[0] : null;
    };
    const summary = () => unique(doc, '.summary', node => textOf(node.querySelector('.summary-title .title')) === '答题小结');
    const summaryButton = () => unique(doc, '.question-common-course-page > a.btn:not(._dis)',
      node => textOf(node) === '查看答题小结' && !node.hasAttribute('href'));
    const wait = async (read, timeout = 1200) => {
      const end = Date.now() + timeout;
      while (active() && Date.now() < end) {
        const value = read();
        if (value) return value;
        await new Promise(resolve => setTimeout(resolve, 50));
      }
      return null;
    };
    async function openSummary() {
      const current = summary();
      if (current || !active()) return current;
      const button = await wait(summaryButton);
      if (!active()) return null;
      button?.click();
      return wait(summary);
    }
    const rows = panel => [...panel.querySelectorAll('.answer-info .item-wrap > span')].filter(visible);
    const countOf = panel => Number(textOf(panel.querySelector('.title-box .title-default')).match(/共\s*(\d+)\s*道题/)?.[1]);
    const verified = (panel, items, count) => unipusHistoryGrade(panel, Number.isInteger(count) &&
      count > 0 && count <= 120 && count === items.length && items.every((node, index) =>
        node.matches('.item-right') && textOf(node) === String(index + 1)));
    let panel = await openSummary();
    if (!panel) return summaryButton() ? {scope, grade: 'unknown', fields: []} : null;
    const count = countOf(panel);
    const grade = verified(panel, rows(panel), count);
    if (grade !== 'full') return {scope, grade, fields: []};
    const collected = new Map();
    for (let index = 0; index < count && active(); index++) {
      panel = index === 0 ? panel : await openSummary();
      if (!panel) break;
      const items = rows(panel);
      if (countOf(panel) !== count || verified(panel, items, count) !== 'full') break;
      if (!active()) return null;
      items[index].click();
      const fields = await wait(() => {
        if (summary() || !summaryButton()) return null;
        const projected = unipusProjection(doc, `${trail}:history`, undefined, true);
        const binding = worksheetBinding(doc, doc);
        return projected.length ? projected.map(field => serializeWorksheetField({...field, ...binding})) : null;
      });
      for (const field of fields ?? []) {
        const list = collected.get(field.group) ?? new Map();
        const previous = list.get(field.number);
        if (previous === undefined) list.set(field.number, field);
        else if (JSON.stringify({...previous, worksheetInstance: ''}) !==
            JSON.stringify({...field, worksheetInstance: ''})) list.set(field.number, false);
        collected.set(field.group, list);
      }
    }
    if (!active()) return null;
    if (initialTask !== task() && !summaryButton() && !summary()) return null;
    await openSummary();
    return {scope, grade, fields: [...collected.values()].flatMap(group =>
      [...group.values()].some(value => value === false) ? [] : [...group.values()])};
  }

  if (unipusBankRead && site === 'unipus') {
    const targets = documents.filter(({doc}) => unipusStatus(doc) && activeDocument(doc));
    return targets.length === 1 ? unipusHistoricalBank(targets[0].doc, targets[0].trail) : null;
  }

  async function unipusWait(context, read) {
    const deadline = performance.now() + 1000;
    do {
      await new Promise(resolve => window.setTimeout(resolve, 40));
      if (!context.active()) break;
      const result = read();
      if (result) return result;
    } while (performance.now() < deadline);
    return null;
  }

  async function unipusMenu(context, current, ready = field => field.editor.empty()) {
    const menus = () => [...context.doc.querySelectorAll(unipusMenus)].filter(visible);
    const isOpen = field => field?.editor.trigger.getAttribute('aria-expanded') === 'true';
    const start = current();
    if (!start || !ready(start)) return {};
    const opened = !isOpen(start);
    if (opened) {
      if (menus().length || context.doc.querySelector(`${unipusTrigger}[aria-expanded=true]`)) return {};
      start.editor.trigger.click();
    }
    const close = async () => {
      if (!opened || !context.active()) return;
      const live = current();
      if (isOpen(live)) live.editor.trigger.click();
      if (isOpen(live) || menus().length) {
        await unipusWait(context, () => !isOpen(current()) && !menus().length);
      }
    };
    const menu = await unipusWait(context, () => {
      const live = current();
      if (!live || !ready(live) || !isOpen(live)) return null;
      const open = menus();
      if (open.length !== 1 ||
          [...context.doc.querySelectorAll(`${unipusTrigger}[aria-expanded=true]`)].filter(visible).length !== 1) return null;
      const rows = [...open[0].querySelectorAll('.uls-ds__menu-item, .uls-ds__mobile-menu-item')].filter(visible);
      return rows.length ? {live, rows} : null;
    });
    return {menu, close};
  }

  function unipusInlineOptions(rows) {
    const options = unipusOptions(rows, null, '.uls-ds__mobile-menu-text');
    return options.every(option => !option.images.length) ? options : [];
  }

  function currentSelection(field, options = field.choice.options) {
    if (field.editor.empty()) return [];
    if (field.editor.selected) return field.editor.selected();
    const value = field.editor.read?.();
    let picked = options.filter(option => value ===
      (field.editor.mode === 'shared' ? option.label : option.text));
    if (!picked.length && field.editor.mode === 'shared') {
      picked = options.filter(option => value === option.text);
    }
    return picked.length === 1 ? [picked[0].key] : null;
  }

  function sameSelection(actual, expected) {
    return Array.isArray(actual) && actual.length === expected.size &&
      new Set(actual).size === expected.size && actual.every(key => expected.has(key));
  }

  async function fillUnipusChoices(context, current, answer, initial) {
    const picks = selectedOptions(initial, answer);
    if (!picks.length || picks.some(option => !unipusClickable(option.row))) return false;
    const selected = new Set();
    const matches = live => {
      const actual = live?.editor.selected();
      return actual?.length === selected.size && actual.every(key => selected.has(key)) &&
        selectedOptions(live, answer).length === picks.length;
    };
    for (const {key} of picks) {
      const live = current();
      if (!matches(live)) break;
      const pick = selectedOptions(live, answer).find(option => option.key === key);
      if (!unipusClickable(pick?.row)) break;
      pick.row.click();
      selected.add(key);
      if (!await unipusWait(context, () => matches(current()))) break;
    }
    const live = current();
    if (selected.size === picks.length && matches(live)) return true;
    if (answer.choiceKind !== 'multiple') return false;
    const actual = new Set(live?.editor.selected() ?? []);
    const confirmed = picks.filter(({key}) => selected.has(key) && actual.has(key)).map(({key}) => key);
    if (!confirmed.length) return false;
    return {confirmed, pending: picks.filter(({key}) => !confirmed.includes(key)).map(({key}) => key)};
  }

  async function fillUnipusBank(context, current, answer, initial) {
    const pendingWord = section => section.querySelector('.uls-bc__option.is-active, .uls-bc__option[aria-pressed=true]');
    const pickWord = field => {
      if (!field?.editor.empty()) return null;
      const [pick] = selectedOptions(field, answer);
      if (!pick?.text || !unipusClickable(pick.row) || pick.row.matches('.is-used') ||
          field.choice.options.filter(option => option.text === pick.text).length !== 1 ||
          pendingWord(field.editor.section)) return null;
      return pick;
    };
    const pick = pickWord(initial);
    if (!pick) return false;
    const {section, trigger} = initial.editor;
    const active = section.querySelector(unipusBankActive);
    if (active && active !== trigger) return false;
    if (!active) trigger.click();
    try {
      const word = await unipusWait(context, () => {
        const live = current();
        return live?.editor.trigger.matches(unipusBankActive) ? pickWord(live) : null;
      });
      if (!word) return false;
      word.row.click();
      return !!await unipusWait(context, () => {
        const live = current();
        return live && !live.editor.empty() && live.editor.read() === pick.text;
      });
    } finally {
      const live = current();
      if (!active && live?.editor.empty() && live.editor.trigger.matches(unipusBankActive) &&
          !pendingWord(live.editor.section)) live.editor.trigger.click();
    }
  }

  async function fillUnipusDropdown(context, current, answer, initial, previous = null) {
    const inline = initial.editor.mode === 'inline';
    if (!inline && !selectedOptions(initial, answer).length) return false;
    const ready = field => previous === null ? field.editor.empty()
      : field.editor.read() === previous;
    const {menu, close} = await unipusMenu(context, current, ready);
    try {
      if (!menu) return false;
      const {live, rows} = menu;
      const choice = inline ? {...live, choice: {
        ...live.choice, options: unipusInlineOptions(rows),
      }} : live;
      if (previous !== null && !sameSelection(currentSelection(choice),
          new Set(answer.previousOptions))) return false;
      const [pick] = selectedOptions(choice, answer);
      if (!pick) return false;
      const candidates = inline ? [pick.row] : rows.filter(row => {
        const label = textOf(row.querySelector('.uls-ds__mobile-menu-label')) || textOf(row);
        const description = row.querySelector('.uls-ds__mobile-menu-text');
        return label === pick.label && (!description || textOf(description) === pick.text);
      });
      if (candidates.length !== 1 || !unipusClickable(candidates[0])) return false;
      candidates[0].click();
      return !!await unipusWait(context, () => {
        const field = current();
        if (!field || field.editor.empty() || field.editor.trigger.getAttribute('aria-expanded') === 'true') return false;
        return inline ? field.editor.read() === pick.text :
          sameSelection(currentSelection(field), new Set([pick.key]));
      });
    } finally {
      await close?.();
    }
  }

  async function fillUnipus(context, field, answer) {
    const current = () => context.current(field);
    const live = current();
    if (!live?.editor.empty()) return false;
    switch (live.editor.mode) {
      case 'choice': return fillUnipusChoices(context, current, answer, live);
      case 'bank': return fillUnipusBank(context, current, answer, live);
      case 'shared':
      case 'inline': return fillUnipusDropdown(context, current, answer, live);
      default:
        if (typeof answer.value !== 'string' || !answer.value.trim() || answer.value.length > live.maxLength) return false;
        live.editor.write(answer.value);
        return !!await unipusWait(context, () => current()?.editor.read() === answer.value);
    }
  }

  async function editUnipusChoices(context, current, answer, field) {
    const desired = resolveOptions(field, answer, true);
    if (!desired) return null;
    const expected = new Set(answer.previousOptions);
    const wanted = new Set(desired.map(option => option.key));
    const multiple = field.kind === 'multiple';
    const changes = multiple
      ? field.choice.options.filter(option => expected.has(option.key) !== wanted.has(option.key))
      : desired;
    for (const {key} of changes) {
      const live = current();
      if (!live || !resolveOptions(live, answer, true) ||
          !sameSelection(currentSelection(live), expected)) break;
      const option = live.choice.options.find(option => option.key === key);
      if (!unipusClickable(option?.row)) break;
      option.row.click();
      if (!multiple) expected.clear();
      if (wanted.has(key)) expected.add(key);
      else expected.delete(key);
      if (!await unipusWait(context, () => {
        const updated = current();
        return updated && sameSelection(currentSelection(updated), expected);
      })) break;
    }
    const live = current();
    return live && resolveOptions(live, answer, true) ? currentSelection(live) : null;
  }

  async function editUnipus(context, field, answer) {
    const current = () => context.current(field);
    const live = current();
    if (!live) return null;
    if (!live.choice) {
      if (!validWorksheetText(live, answer)) return null;
      live.editor.write(answer.value);
      await unipusWait(context, () => current()?.editor.read() === answer.value);
      const actual = current()?.editor.read();
      return typeof actual === 'string' ? {value: actual} : null;
    }
    if (!Array.isArray(answer.previousOptions)) return null;
    if (live.editor.mode === 'inline') {
      const previous = live.editor.empty() ? null : live.editor.read();
      if (previous === null && answer.previousOptions.length) return null;
      const applied = await fillUnipusDropdown(context, current, answer, live, previous);
      return applied ? {selection: answer.optionKeys} : null;
    }
    if (!sameSelection(currentSelection(live), new Set(answer.previousOptions))) return null;
    if (live.editor.mode === 'choice') {
      const selection = await editUnipusChoices(context, current, answer, live);
      return selection === null ? null : {selection};
    }
    if (!selectedOptions(live, answer).length) return null;
    if (live.editor.mode === 'bank') {
      await fillUnipusBank(context, current, answer, live);
    } else {
      await fillUnipusDropdown(context, current, answer, live, live.editor.read());
    }
    const updated = current();
    const selection = updated ? currentSelection(updated) : null;
    return selection === null ? null : {selection};
  }

  function serializeWorksheetField(row) {
    const {editor, images, documentPages, choice, targets, worksheetActive,
      targetContext, project, worksheetContent, ...field} = row;
    return {
      ...field,
      ...(worksheetContent ? {worksheetContentKey: JSON.stringify(worksheetContent)} : {}),
      ...(worksheet && choice ? {
        selection: currentSelection(row),
        initialOnly: editor.mode === 'bank' || editor.mode === 'sequence' && !editor.reorder,
        sequence: row.sequence === true || editor.mode === 'sequence'
      } : {}),
      ...(includeFilled || worksheet ? choice ? {choiceFilled: !editor.empty()} : {existing: editor.read()} : {})
    };
  }

  const projected = [];
  const previewGroups = new Map();
  const unipusGroups = new Map();
  const bankReviews = [];
  const questionDocuments = site !== 'chaoxing' ? documents : historicalBank && location.pathname === historyPath
    ? [{doc: document, trail: 'root'}] : visibleQuizDocuments();
  for (const { doc, trail } of questionDocuments) {
    if (site === 'unipus') {
      const context = unipusContext(doc, trail);
      for (const field of context.fields()) {
        projected.push(field);
        unipusGroups.set(field.group, context);
      }
    }
    if (site === "classviva" && doc.location.pathname === "/mod/quiz/attempt.php") {
      const attempt = new URLSearchParams(doc.location.search).get("attempt") || "";
      const form = doc.querySelector('form#responseform');
      const binding = worksheetBinding(doc, form);
      [...doc.querySelectorAll("#responseform .que")].forEach((question, index) => {
        const boxes = [...question.querySelectorAll(".local_testopaqueqe")];
        if (question.matches(".description") || !visible(question)) return;
        const number = question.querySelector('.qno')?.textContent?.trim() || String(index + 1);
        const issue = reason => recordSkipped(reason, {question, trail, index, number});
        const inputs = [...question.querySelectorAll('input:not([type=hidden]), textarea, select')]
          .filter(input => (mathControl(input) || mathSelectName(input)) && input.form === form && input.closest(".que") === question);
        const controls = [];
        const checks = inputs.filter(input => input.matches("input[type=radio], input[type=checkbox]"));
        for (const input of inputs) {
          if (checks.includes(input)) {
            const group = checks.filter(item => item.name === input.name);
            if (input !== group[0]) continue;
            const select = mathChecks(question, group);
            if (select) controls.push({input, select});
          } else if (input.tagName === "SELECT") {
            const select = mathSelect(input, form);
            if (select) {
              mathPictures(input, select.choice.options);
              controls.push({input, select});
            }
          } else if (input.matches('textarea, input[type=text], input[type=number], input:not([type])') && editorValue(input)) {
            controls.push({input});
          }
        }
        const fields = controls.map(({input}) => input);
        if (!fields.length) return issue('no-writable-control');
        // Never renumber later blanks around an unsupported field.
        const expected = inputs.filter(input => !checks.includes(input) || checks.find(c => c.name === input.name) === input);
        if (fields.length !== expected.length || new Set(fields.map(field => field.name)).size !== fields.length) {
          issue('作答控件缺失或重复');
          return;
        }
        const qtext = question.querySelector(".qtext");
        const label = question.querySelector(".qno")?.textContent?.trim() || `${index + 1}`;
        const group = `${trail}:${attempt}:${question.id || index}`;
        const shared = question.previousElementSibling;
        const extra = shared?.matches('.que.description, .reading-passage, [data-question-material]') &&
          visible(shared) ? [shared.querySelector('.qtext') ?? shared] : [];
        const targets = [...questionClipTargets(question), ...extra.flatMap(node => questionClipTargets(node))];
        const materialNodes = [qtext, ...boxes,
          ...fields.map(input => input.closest('.formulation, .local_testopaqueqe') ??
            input.parentElement)]
          .filter((node, position, all) => node && all.indexOf(node) === position &&
            (!qtext?.contains(node) || node === qtext));
        const optionRows = controls.flatMap(({select}) => select?.choice.options.filter(option => option.row) ?? []);
        const details = questionDetails(fields, materialNodes, group,
          targets.map(target => target.clip), optionRows, extra);
        const incompleteMath = materialNodes.concat(extra).some(node =>
          [...node.querySelectorAll(".MathJax_Preview, mjx-container")].some(math => {
            if (math.querySelector('annotation[encoding="application/x-tex"]')) return false;
            let next = math.nextElementSibling;
            while (next?.matches(".MathJax, .MathJax_Display, .MathJax_SVG, .mjx-chtml, mjx-container")) {
              if (next.querySelector('annotation[encoding="application/x-tex"]')) return false;
              next = next.nextElementSibling;
            }
            return !next?.matches('script[type^="math/tex"]') || !next.textContent.trim();
          }));
        if (incompleteMath || /\[math\]/i.test(details.prompt) || optionRows.some(o => /\[math\]/i.test(o.text))) {
          issue('公式未就绪，请稍后刷新');
          return;
        }
        if (!details.prompt) return issue('题干为空');
        const sequence = fields.length > 1 && /一一(?:对应|配对|匹配)|每个选项只(?:能)?(?:用|使用)一次|each option (?:only )?once/i.test(details.prompt) &&
          controls.every(({select}) => select?.choice.kind === "dropdown" && select.choice.options.length === fields.length &&
            select.choice.options.every(o => controls[0].select.choice.options.some(first => first.key === o.key)));
        controls.forEach(({input, select}, fieldIndex) => {
          const editor = select?.editor ?? editorValue(input);
          if (!editor || !details.prompt) return;
          const field = {
            ...details, ...binding, id: `${group}:${input.name}`,
            label: `第 ${label} 题 · 第 ${fieldIndex + 1} 空`,
            ...(sequence ? {sequence: true} : {}),
            number: fieldIndex + 1, total: fields.length, maxLength: select ? 0 : answerLimit(input), editor, targets,
            ...(select ? {kind: select.choice.kind, choice: select.choice,
              options: select.choice.options[0].row
                ? choiceItems(select.choice.options, details.images, details.media)
                : select.choice.options.map(({key, text, label}) => ({key, text, label}))} : {})
          };
          projected.push(field);
          if (operation !== "nativePreview" || select) return;
          const selector = 'button.preview[type="button"][name$="_WWpreview"], ' +
            'input.preview[type="button"][name$="_WWpreview"], ' +
            'button[name$="_WWpreview"], input[name$="_WWpreview"]';
          const form = question.closest("form#responseform");
          if (input.form !== form) return;
          const box = input.closest(".local_testopaqueqe") ?? question;
          const formulation = input.closest(".formulation");
          const local = formulation?.querySelector(selector);
          const inBox = box.querySelectorAll(selector);
          const inQuestion = [...question.querySelectorAll(selector)].filter(visible);
          const candidate = box.contains(local) ? local : inBox.length === 1 ? inBox[0]
            : inQuestion.length === 1 ? inQuestion[0] : null;
          const button = candidate?.form === form ? candidate : null;
          const scope = inQuestion.length === 1 ? question
            : box.contains(formulation) && formulation.contains(button) ? formulation : box;
          const key = button || scope;
          if (!previewGroups.has(key)) previewGroups.set(key, {button, scope, fields: []});
          previewGroups.get(key).fields.push({ input, field });
        });
      });
    }
    if (site === 'chaoxing' && (historicalBank || doc.location.pathname === editPath)) {
      const review = historicalBank ? chaoxingBankReview(doc) : null;
      if (historicalBank && !review) continue;
      const bankReview = review && {scope: review.scope, grade: review.grade, fields: []};
      if (bankReview) bankReviews.push(bankReview);
      if (review && review.grade !== 'full') continue;
      const output = bankReview?.fields ?? projected;
      const params = new URLSearchParams(doc.location.search);
      const courseId = params.get("courseId") || doc.querySelector('input[name="courseId"]')?.value;
      const chapterId = params.get("knowledgeid");
      const workId = params.get("workId");
      const attemptId = params.get("workAnswerId") || "";
      const workTitle = doc.querySelector(".ceyan_name h3, .viewHead .headName")?.textContent.trim().slice(0, 180) || "";
      const quiz = review?.scope ?? quizKey(doc);
      const taskId = params.get("jobid")?.trim() || "";
      const chapterTask = quiz && taskId && !/^(?:0|null|undefined)$/i.test(taskId);
      const form = review?.panel.querySelector('#ZyBottom') ?? review?.panel ?? doc.querySelector("#RightCon form#form1");
      const binding = worksheetBinding(doc, form);
      const allQuestions = chaoxingQuestions(form);
      const questions = allQuestions.slice(0, 120);
      const expectedCount = allQuestions.length;
      if (expectedCount > 120) {
        recordSkipped('questions-truncated', {trail, detail: `question limit 120, found ${expectedCount}`});
      }
      const retryState = quizInstance && doc.studyAlarmQuiz;
      const sharedTargets = sharedQuestionTargets(form, questions);
      const material = chapterMaterials(doc);
      const chapterMediaMatchesTitle = material.targets.some(({clip}) => clip.kind === 'video'
        ? /\bwatching\b|观看|视频/i.test(workTitle) : /\blistening\b|听力/i.test(workTitle));
      questions.forEach((question, index) => {
        const reading = readingItem(question);
        const passage = reading ? readingStem(reading.parent) : [];
        if (reading && !passage.length) {
          recordSkipped('reading-no-material', {question, trail, index});
          return;
        }
        if (retryState && retryState.touched.has(question)) return;
        const { type, label: typeLabel, normalized: normalizedType } = chaoxingQuestionType(question);
        const essay = normalizedType === 'essay' || essayTypes.has(type);
        const matching = !review && (normalizedType === 'matching' || type === 11) && chapterTask ? matchingQuestion(question, form) : null;
        const shared = !review && normalizedType === 'shared-options' ? chaoxingSharedOptions(question) : null;
        if (!review && normalizedType === 'shared-options' && !shared) {
          recordSkipped('shared-options-structure', {question, trail, index});
          return;
        }
        const historicalText = review && (normalizedType === 'blank' || type === 2 || /填空|完型|完形/.test(typeLabel)) ? reviewedText(question) : [];
        const fields = review || normalizedType === 'matching' || type === 11 ? [] : essay
          ? ownedQuestionNodes(question, 'textarea[id^="answer"]')
          : normalizedType === 'blank' || !normalizedType
            ? ownedQuestionNodes(question, reading ? `textarea[id^="answerEditor${reading.id}"]` : '.blankItemDiv textarea[id^="answerEditor"], textarea, input[type=text]')
            : ownedQuestionNodes(question, '.blankItemDiv textarea[id^="answerEditor"]');
        const blankCount = reading && (normalizedType === 'blank' || type === 2)
          ? Number(doc.getElementById(`blankNum${reading.id}`)?.value)
          : retryState && Number(question.querySelector('input[name^="tiankongsize"]')?.value);
        if (!essay && blankCount > 0 && fields.length < blankCount) {
          recordSkipped('fill-controls-insufficient', {question, trail, index, detail: `expected ${blankCount}, found ${fields.length}`});
          return;
        }
        const reviewOptions = review && !historicalText.length ? reviewChoiceOptions(question) : [];
        const reviewKind = normalizedType === 'boolean' ? 'boolean' : normalizedType === 'multiple' ? 'multiple'
          : normalizedType === 'single' ? 'single'
          : reviewOptions.every(option => option.row.querySelector('input[type=checkbox]')) ? 'multiple'
          : reviewOptions.length === 2 && reviewOptions.every(option => option.row.querySelector('input[type=radio]')) ? 'boolean'
          : reviewOptions.every(option => option.row.querySelector('input[type=radio]')) ? 'single' : null;
        const chosen = reviewKind && reviewOptions.length ? publishedChoice(question, reviewKind, reviewOptions, true)?.selected : null;
        const choice = review ? chosen && checkedChoices(reviewOptions, reviewKind, {
          empty: () => false, selected: () => reviewOptions.filter(option => chosen.includes(option.reviewKey)).map(option => option.key)
        }) : fields.length || normalizedType === 'matching' || type === 11 ? null : choicesFor(question, type, typeLabel, normalizedType);
        if (!fields.length && !choice && !matching && !shared && !historicalText.length) {
          recordSkipped('no-writable-control', {question, trail, index, detail: normalizedType || String(type)});
          return;
        }
        const stem = ownedQuestionNodes(question, '.Zy_TItle')[0] ?? question;
        const readingNodes = reading ? readingStem(question) : [];
        const alternateStem = stem === question
          ? [...question.querySelectorAll(':scope > p')].filter(node => visible(node) &&
            !node.matches(`${correctNodes}, ${bankDecorations}`)) : null;
        if (review && alternateStem && !alternateStem.length && !readingNodes.length) {
          recordSkipped('review-stem-missing', {question, trail, index});
          return;
        }
        const group = `${trail}:${quizState(doc).id}:${courseId || ""}:${chapterId || ""}:${workId || ""}:${attemptId}:${index}`;
        const clips = [...questionClipTargets(question), ...passage.flatMap(node => questionClipTargets(node))];
        const mediaStem = textOf(question.querySelector('.Zy_TItle, :scope > p') ?? stem);
        const needsMedia = chapterMediaMatchesTitle || mediaInstruction.test(mediaStem) ||
          mediaInstruction.test(material.instruction) &&
            (questions.length === 1 || mediaSubject.test(mediaStem));
        const localTargets = clips.length ? clips : sharedTargets.get(question) ?? [];
        const usesAboveTable = aboveTable.test(mediaStem);
        const needsContext = usesAboveTable ||
          readingContext.test(`${workTitle} ${mediaStem}`) ||
          !material.targets.length && readingContext.test(material.instruction);
        const hasChapterPictures = material.nodes.some(node => node.matches(figures) || node.querySelector(figures));
        const imageExerciseWithMaterial = questions.length === 1 && stem.querySelector(figures) &&
          (material.references.length || hasChapterPictures || material.targets.length);
        const useChapterMaterial = needsMedia || needsContext || imageExerciseWithMaterial;
        const useChapterMedia = !localTargets.length &&
          (needsMedia || imageExerciseWithMaterial);
        const targets = useChapterMedia ? [...material.targets] : localTargets;
        const nearby = formMaterial(form, reading?.parent ?? question);
        const extra = [...new Set([...passage, ...nearby, ...(useChapterMaterial ? materialBlocks(material.nodes) : [])])];
        const references = [
          ...chapterDocuments([stem, ...passage, ...nearby]),
          ...(useChapterMaterial ? material.references : []),
          ...material.trailingReferences
        ];
        let missingReferencedTable = false;
        if (usesAboveTable && ![stem, ...extra].some(node =>
          node.matches('table') && visible(node) || [...node.querySelectorAll('table')].some(visible))) {
          const table = precedingQuizTable(material.previousQuiz);
          if (table) extra.push(table);
          else missingReferencedTable = !references.length && ![stem, ...extra].some(node =>
            node.matches(figures) && visible(node) ||
            [...node.querySelectorAll(figures)].some(image => visible(image) && figureElement(image)));
        }
        if (!targets.length && needsMedia && !extra.some(node =>
          /^(?:transcript|video script|audio script|讲稿|字幕)\s*[:：]?\s*\S/i.test(node.textContent.trim()))) {
          targets.push({clip: missingMedia(`${mediaStem} ${material.instruction}`)});
        }
        if (shared) {
          const identity = questionIdentity(question);
          if (retryState && !identity.questionId) return;
          const details = questionDetails(shared.blanks, [shared.stem], group,
            targets.map(target => target.clip), shared.candidates, extra, references);
          const options = choiceItems(shared.candidates, details.images, details.media);
          shared.choices.forEach((row, ordinal) => {
            const number = ordinal + 1;
            if (retryState?.filled.has(retryAnswerKey(identity, number))) return;
            projected.push({
              ...details, ...binding, ...identity, missingReferencedTable, quizKey: quiz,
              courseId, chapterId, workTitle, id: `${group}:shared:${number}`,
              label: `第 ${index + 1} 题 · 第 ${number} 空`,
              number, total: shared.choices.length, kind: 'single',
              options, editor: row.editor, choice: row, targets
            });
          });
          return;
        }
        if (matching) {
          const matchingGroup = `${group}:matching:${fingerprint(taskId)}`;
          const common = [stem === question ? null : stem];
          const details = questionDetails([], [...common, ...matching.left], matchingGroup,
            targets.map(target => target.clip), matching.candidates, extra, references);
          const items = matching.left.map(item => questionText([], [item], details.images, false, []));
          if (items.some(item => !item)) {
            recordSkipped('matching-item-text-missing', {question, trail, index});
            return;
          }
          const prompt = [
            questionText([], common, details.images, targets.length > 0, []),
            '连线题。按左栏序号为每项选择一个右栏选项。',
            ...items.map((item, ordinal) => `左栏第 ${ordinal + 1} 项：${item}`),
            details.prompt.split('\n').filter(line => line.startsWith('题组配套材料：') || line.startsWith('配套文档')).join('\n'),
          ].filter(Boolean).join('\n');
          if (prompt.length > 7200) {
            recordSkipped('matching-prompt-too-long', {question, trail, index, detail: prompt.length});
            return;
          }
          details.worksheetContent?.push(items);
          const options = choiceItems(matching.candidates, details.images, details.media);
          matching.choices.forEach((row, ordinal) => {
            if (row) projected.push({
              ...details, ...binding, prompt, bankIdentity: details.bankIdentity && `${details.bankIdentity}:matching`, missingReferencedTable, id: `${matchingGroup}:${ordinal + 1}`,
              label: `第 ${index + 1} 题 · 连线第 ${ordinal + 1} 项`,
              courseId, chapterId, workTitle, quizKey: quiz,
              number: ordinal + 1, total: matching.left.length, kind: 'single', options,
              editor: row.editor, choice: row, targets
            });
          });
          return;
        }
        const details = questionDetails(fields, readingNodes.length ? readingNodes : alternateStem?.length ? alternateStem : [stem],
          group, targets.map(target => target.clip), choice?.options, extra, references);
        if (reading) {
          details.boundReadingPassage = passage.some(node =>
            questionText([], [node], [], false, []).trim().length > 0);
          details.prompt = details.prompt.replace('\n题组配套材料：', '\n题组配套材料：阅读材料：');
          const emphasis = readingEmphasis(passage);
          if (emphasis.length) {
            details.prompt += `\n原文标注的词语：${emphasis.join('；')}`;
            details.worksheetContent?.push(emphasis);
            if (details.bankIdentity) details.bankIdentity = JSON.stringify([details.bankIdentity, emphasis]);
          }
        }
        const identity = questionIdentity(question);
        if (retryState && !identity.questionId) {
          recordSkipped('retry-missing-id', {question, trail, index});
          return;
        }
        if (choice) {
          const id = group + ':choice:' + (identity.questionId || '');
          if (retryState && (retryState.filled.has(retryAnswerKey(identity, 1)) || question.contains(doc.activeElement))) return;
          const kindLabels = {single: '单选题', multiple: '多选题', boolean: '判断题'};
          output.push({
            ...details, ...binding, prompt: details.prompt || '[选择题]', missingReferencedTable, id,
            label: '第 ' + (index + 1) + ' 题 · ' + kindLabels[choice.kind],
            courseId, chapterId, workTitle, quizKey: quiz, ...identity,
            number: 1, total: 1, kind: choice.kind, options: choiceItems(choice.options, details.images, details.media),
            editor: choice.editor, choice, targets
          });
          return;
        }
        const appendedBlankMarkers = !essay && (stem !== question || alternateStem?.length || readingNodes.length) && Boolean(details.prompt);
        if (appendedBlankMarkers) {
          const blanks = review ? historicalText : fields;
          const markers = blanks.map((_, index) => `【第 ${index + 1} 空】`);
          details.prompt += `\n${markers.join(' ')}`;
          details.worksheetContent?.push(blanks.length);
        }
        if (review) {
          if (!appendedBlankMarkers) return;
          historicalText.forEach((value, index) => output.push({
            ...details, ...binding, ...identity, missingReferencedTable, quizKey: quiz,
            id: `${group}:${index + 1}`, label: `第 ${index + 1} 空`, number: index + 1,
            total: historicalText.length, kind: 'blank', editor: {read: () => value}
          }));
          return;
        }
        fields.forEach((field, fieldIndex) => {
          const editor = essay ? answerEditorValue(field) : editorValue(field);
          const id = `${group}:${field.id}`;
          const number = essay ? 1 : fieldIndex + 1;
          if (retryState && (!editor || retryState.filled.has(retryAnswerKey(identity, number)) ||
              !untouchedRetryText(field, editor))) return;
          if (editor && details.prompt) projected.push({
            ...details, ...binding, id, missingReferencedTable,
            ...(worksheet && appendedBlankMarkers ? {appendedBlankMarkers: true} : {}),
            label: essay
              ? `第 ${index + 1} 题${typeLabel ? ` · ${typeLabel}` : ""}`
              : `第 ${index + 1} 题 · 第 ${fieldIndex + 1} 空`,
            courseId, chapterId, workTitle, quizKey: quiz, ...identity,
            number,
            total: essay ? 1 : fields.length,
            kind: essay ? "essay" : "blank", maxLength: answerLimit(field, essay),
            editor, targets
          });
        });
      });
    }
  }
  if (historicalBank) return bankReviews.map(({scope, grade, fields}) => ({
    scope, grade, fields: fields.slice(0, 1000).map(serializeWorksheetField)
  }));
  if (operation === 'media' && site !== 'chaoxing') {
    const groups = new Map();
    for (const field of projected) {
      if (field.clips.length && !groups.has(field.group)) groups.set(field.group, {label: field.label, clips: field.clips});
    }
    return [...groups.values()];
  }
  if (operation === "media" && site === "chaoxing") {
    return questionDocuments.flatMap(({doc}) => {
      if (!matchesQuiz(doc) || !workPages.has(doc.location.pathname)) return [];
      const commonClips = [...questionClips(doc.querySelector("#RightCon form#form1"), true),
        ...chapterMaterials(doc).targets.map(target => target.clip)];
      const entries = [...doc.querySelectorAll("#RightCon .TiMu")].filter(visible).flatMap((question, index) => {
        const clips = questionClips(question);
        return clips.length ? [{label: "第 " + (index + 1) + " 题", clips}] : [];
      });
      if (commonClips.length) entries.unshift({label: "题组共用材料", clips: commonClips});
      return entries;
    });
  }
  if (operation === "status") {
    const globalSkipped = skipped;
    const globalReasons = skippedReasonCounts(globalSkipped);
    const globalTruncated = globalSkipped.filter(item => /truncated$/.test(item.reason));
    if (site === 'classviva') {
      const questions = [...document.querySelectorAll('#responseform .que:not(.description)')].filter(visible);
      const parsed = new Set(projected.map(field => field.group).filter(Boolean)).size;
      return {
        pageReady: document.readyState === 'complete',
        waitingForEditor: globalSkipped.some(item => item.reason === '公式未就绪，请稍后刷新'),
        hasQuestions: questions.length > 0,
        review: document.location.pathname === '/mod/quiz/review.php',
        editable: projected.length,
        filled: projected.length > 0 && projected.every(field => !field.editor.empty()),
        parsed,
        expected: Math.max(questions.length, parsed),
        skipped: globalSkipped,
        skippedReasons: globalReasons,
        truncated: globalTruncated
      };
    }
    if (site === 'unipus') {
      const current = documents.filter(({doc}) => activeDocument(doc));
      const questionNodes = current.flatMap(({doc}) =>
        [...doc.querySelectorAll(`${unipusQuestion}, ${unipusParts}`)].filter(node => visible(node) &&
          !node.parentElement?.closest(`${unipusQuestion}, ${unipusParts}`)));
      const parsed = new Set(projected.map(field => field.group).filter(Boolean)).size;
      return {
        pageReady: document.readyState === 'complete',
        hasQuestions: questionNodes.length > 0,
        editable: projected.length,
        filled: projected.length > 0 && projected.every(field => !field.editor.empty()),
        reorderableSequence: projected.some(field => field.editor.mode === 'sequence' && field.editor.reorder),
        oral: current.some(({doc}) => unipusStatus(doc)?.oral),
        optional: current.some(({doc}) => unipusStatus(doc)?.optional),
        nativeActivity: projected.length === 0 && current.some(({doc}) =>
          [...doc.querySelectorAll('.discussion-view .discussion-course-page-sdk, '+
            '.question-abs-basic-scoop-content .scoop-select-wrapper .ant-dropdown-trigger.user-answer')].some(node => visible(node))),
        videoOnly: projected.length === 0 && current.some(({doc}) => unipusVideoTarget(doc)),
        mediaOnly: projected.length === 0 && current.some(({doc}) =>
          visible(doc.querySelector('video, audio, ' + unipusAudioBar))),
        parsed,
        expected: Math.max(questionNodes.length, parsed),
        skipped: globalSkipped,
        skippedReasons: globalReasons,
        truncated: globalTruncated
      };
    }
    if (site !== "chaoxing") return [];
    return questionDocuments.flatMap(({ doc, trail }) => {
      const panel = doc.querySelector("#RightCon");
      if (!panel || !visible(panel) || !matchesQuiz(doc) ||
          !/^\/mooc-ans\/work\/(?:doHomeWorkNew|selectWorkQuestionYiPiYue)$/.test(doc.location.pathname)) {
        return [];
      }
      const fields = projected.filter(field => field.group.startsWith(`${trail}:`));
      const allQuestions = chaoxingQuestions(panel);
      const questions = allQuestions.slice(0, 120);
      const parsed = new Set(fields.map(field => field.group).filter(Boolean)).size;
      const localSkipped = skippedFor(trail);
      const review = doc.location.pathname === reviewPath;
      return [{
        quizKey: quizKey(doc),
        title: panel.querySelector(".ceyan_name h3")?.textContent.trim().slice(0, 180) || "",
        review,
        pageReady: doc.readyState === 'complete',
        hasQuestions: allQuestions.length > 0,
        waitingForEditor: !review && questions.some(question =>
          ownedQuestionNodes(question, 'textarea[id^="answerEditor"]').some(field =>
            !field.matches(':disabled, [readonly]') && !editorValue(field))),
        editable: fields.length,
        filled: fields.length > 0 && fields.every(field => !field.editor.empty()),
        essay: questions.some(question =>
          chaoxingQuestionType(question).normalized === 'essay' || essayTypes.has(chaoxingQuestionType(question).type)),
        parsed,
        expected: Math.max(allQuestions.length, parsed),
        skipped: localSkipped,
        skippedReasons: skippedReasonCounts(localSkipped),
        truncated: localSkipped.filter(item => /truncated$/.test(item.reason))
      }];
    });
  }
  if (operation === "collect" || operation === 'worksheet') {
    const wanted = Array.isArray(fieldIds) ? new Set(fieldIds) : null;
    const available = projected.filter(field => (!wanted || wanted.has(field.id)) &&
      (worksheet ? field.worksheetActive?.() : includeFilled || field.editor.empty()));
    const serialize = serializeWorksheetField;
    if (site !== 'unipus') return available.map(serialize);
    return (async () => {
      const collected = [];
      for (const field of available) {
        const context = unipusGroups.get(field.group);
        if (!context.active()) continue;
        if (field.editor.mode !== 'inline') {
          collected.push(field);
          continue;
        }
        const {menu, close} = await unipusMenu(context, () => context.current(field),
          worksheet ? () => true : undefined);
        const options = menu ? unipusInlineOptions(menu.rows) : [];
        await close?.();
        if (options.length && context.active()) {
          collected.push({...field, options: choiceItems(options, []),
            choice: {...field.choice, options}});
        }
      }
      return collected.filter(field => unipusGroups.get(field.group).active())
        .map(field => !worksheet && field.editor.mode === 'inline' ? {...serialize(field), group: field.id} : serialize(field));
    })();
  }
  if (operation === "nativePreview") {
    return Promise.all([...previewGroups.values()].map(group => checkMathGroup(group.button, group)))
      .then(groups => groups.flat());
  }
  if (operation === "image") {
    if (site === 'unipus' && imageKey?.startsWith('oral:')) {
      for (const {doc} of documents) {
        if (!activeDocument(doc)) continue;
        const match = oralFigures(doc).find(item => item.key === imageKey && item.ready);
        if (match) return readImage(match.node);
      }
      return null;
    }
    for (const field of projected) {
      const index = field.media?.findIndex(image => image.key === imageKey && image.ready) ?? -1;
      if (index >= 0) {
        if (index < field.images.length) return readImage(field.images[index]);
        return {source: field.documentPages[index - field.images.length], documentPage: true};
      }
    }
    return null;
  }
  function askFrame(target, request, reply, fields, timeout, failure) {
    const url = mediaUrl(target.frame, target.frame.getAttribute('src'));
    if (!url) return failure;
    const origin = new URL(url).origin;
    const nonce = crypto.randomUUID();
    return new Promise(resolve => {
      const finish = result => {
        window.removeEventListener('message', receive);
        clearTimeout(timer);
        resolve(result);
      };
      const receive = event => {
        if (event.source === target.frame.contentWindow && event.origin === origin && event.data?.[reply] === nonce) {
          finish(event.data.result);
        }
      };
      window.addEventListener('message', receive);
      const timer = setTimeout(() => finish(failure), timeout);
      target.frame.contentWindow?.postMessage({[request]: nonce, ...fields}, origin);
    });
  }
  if (operation === 'mediaBlob') {
    if (!Number.isSafeInteger(blobRead?.offset) || blobRead.offset < 0 ||
        typeof blobRead.source !== 'string' || !blobRead.source.startsWith('blob:')) return null;
    const target = projected.flatMap(row => row.targets ?? []).find(row =>
      row.clip.blob === blobRead.source);
    if (!target) return null;
    if (target.element?.matches('audio, video')) {
      return target.element.ownerDocument.defaultView.studyAlarmReadMediaBlob?.(blobRead.source, blobRead.offset) ?? null;
    }
    return target.frame ? askFrame(target, 'studyAlarmMediaBlob', 'studyAlarmMediaBlobReply',
      blobRead, 13000, null) : null;
  }
  if (operation === 'seekMedia' && typeof playClip === 'function') {
    const field = projected.find(row => row.id === playback?.id && row.prompt === playback.prompt && row.mediaKey === playback.mediaKey);
    if (site === 'unipus' && field && !unipusGroups.get(field.group)?.active()) return 'unavailable';
    const target = field?.targets?.[playback.clip - 1];
    if (!target) return 'unavailable';
    if (target.frame) target.frame.scrollIntoView({block: 'center'});
    if (target.element?.matches('audio, video')) return playClip(target.element, playback.start, playback.end);
    return target.frame && !target.element
      ? askFrame(target, 'studyAlarmMediaSeek', 'studyAlarmMediaSeekReply',
          {clip: clipIdentity(target.clip), start: playback.start, end: playback.end}, 4700, 'unavailable')
      : 'unavailable';
  }
  function sameField(field, candidate) {
    return candidate?.id === field.id && candidate.prompt === field.prompt && candidate.mediaKey === field.mediaKey;
  }
  function matchingAnswer(field) {
    return answers.find(candidate => sameField(field, candidate));
  }
  function resolveOptions(field, answer, allowEmpty = false) {
      const {options, kind} = field.choice;
      const currentKeys = new Set(options.map(option => option.key));
      if (answer.choiceKind !== kind || !Array.isArray(answer.optionSet) || answer.optionSet.length !== currentKeys.size ||
          new Set(answer.optionSet).size !== currentKeys.size || answer.optionSet.some(key => !currentKeys.has(key)) ||
          !Array.isArray(answer.optionKeys) || (!allowEmpty && !answer.optionKeys.length) ||
          (kind !== 'multiple' && answer.optionKeys.length !== 1) || new Set(answer.optionKeys).size !== answer.optionKeys.length ||
          answer.optionKeys.some(key => !currentKeys.has(key))) return null;
      const selection = new Set(answer.optionKeys);
      return options.filter(option => selection.has(option.key));
  }
  function selectedOptions(field, answer) {
    return resolveOptions(field, answer) ?? [];
  }

  function validWorksheetText(field, answer) {
    return typeof answer.previousValue === 'string' && typeof answer.value === 'string' &&
      answer.value.length <= field.maxLength && field.editor.read() === answer.previousValue;
  }

  function sameStableWorksheet(field, answer) {
    if (answer?.id !== field.id ||
        !field.worksheetActive?.() ||
        field.worksheetInstance !== answer.worksheetInstance) return false;
    for (const name of ['questionId', 'questionSignature', 'questionStemSignature']) {
      if (field[name] && answer[name] && field[name] !== answer[name]) return false;
    }
    return true;
  }

  function matchesWorksheet(field, answer) {
    if (!sameStableWorksheet(field, answer)) return false;
    if (field.worksheetContent || answer.worksheetContentKey) {
      return !!field.worksheetContent &&
        JSON.stringify(field.worksheetContent) === answer.worksheetContentKey;
    }
    return sameField(field, answer);
  }

  if (operation === 'worksheetFlow' && Array.isArray(answers) && typeof worksheetFlow === 'function') {
    const expected = new Map(answers.map(answer => [answer.id, answer]));
    return readWorksheetFlow(source => {
      const fields = projected.filter(field => field.worksheetInstance === source);
      return fields.length > 0 && fields.length === expected.size && fields.every(field => {
        const answer = expected.get(field.id);
        if (!matchesWorksheet(field, answer)) return false;
        if (site === 'unipus' && !unipusGroups.get(field.group)?.active()) return false;
        if (!field.choice) return field.editor.read() === answer.value;
        if (!Array.isArray(answer.optionKeys)) return !field.editor.empty() === answer.answered;
        const options = field.editor.mode === 'inline' ? answer.options : field.choice.options;
        return sameSelection(currentSelection(field, options), new Set(answer.optionKeys));
      });
    });
  }

  async function writeUnipusSequence(context, fields, drafts) {
    const first = fields[0];
    const original = first.editor.order;
    const desired = [...original];
    let hasChanges = false;
    for (const [index, field] of fields.entries()) {
      const answer = drafts.get(field.id);
      if (!answer) continue;
      if (!matchesWorksheet(field, answer) || !Array.isArray(answer.previousOptions) ||
          !sameSelection(currentSelection(field), new Set(answer.previousOptions))) return [];
      const [option] = selectedOptions(field, answer);
      if (!option) return [];
      desired[index] = option.key;
      hasChanges = true;
    }
    if (!hasChanges || new Set(desired).size !== original.length) return [];
    const sameOrder = (actual, expected) => actual?.length === expected.length &&
      expected.every((key, index) => actual[index] === key);
    const liveEditor = () => first.worksheetActive() ? context.current(first)?.editor : null;
    let expected = original;
    for (const [newIndex, key] of desired.entries()) {
      if (expected[newIndex] === key) continue;
      const live = liveEditor();
      if (!live?.reorder || !sameOrder(live.order, expected)) break;
      const oldIndex = expected.indexOf(key);
      const updated = [...expected];
      updated.splice(newIndex, 0, updated.splice(oldIndex, 1)[0]);
      try {
        live.reorder({oldIndex, newIndex});
      } catch (_) {
        break;
      }
      if (!await unipusWait(context, () => sameOrder(liveEditor()?.order, updated))) break;
      expected = updated;
    }
    const actual = liveEditor()?.order;
    return sameOrder(actual, expected) ? fields.map((field, index) =>
      ({id: field.id, selection: [actual[index]]})) : [];
  }

  if (operation === 'writeWorksheet') {
    const drafts = new Map((Array.isArray(answers) ? answers : []).map(answer => [answer.id, answer]));
    if (site === 'unipus') return (async () => {
      const written = [];
      const handledSequences = new Set();
      for (const field of projected) {
        const answer = drafts.get(field.id);
        if (!matchesWorksheet(field, answer)) continue;
        const context = unipusGroups.get(field.group);
        if (field.editor.mode === 'sequence') {
          if (handledSequences.has(field.group)) continue;
          handledSequences.add(field.group);
          const fields = projected.filter(row => row.group === field.group);
          written.push(...await writeUnipusSequence(context, fields, drafts));
          continue;
        }
        const actual = await editUnipus(context, field, answer);
        if (actual && field.worksheetActive()) written.push({id: field.id, ...actual});
      }
      return written;
    })();
    const written = [];
    for (const field of projected) {
      const answer = drafts.get(field.id);
      if (!matchesWorksheet(field, answer)) continue;
      if (field.choice) {
        const desired = resolveOptions(field, answer, true);
        if (!desired || !Array.isArray(answer.previousOptions) ||
            !sameSelection(currentSelection(field), new Set(answer.previousOptions))) continue;
        field.editor.apply(desired, true);
        const selection = currentSelection(field);
        if (selection !== null && field.worksheetActive()) written.push({id: field.id, selection});
      } else if (validWorksheetText(field, answer)) {
        field.editor.write(answer.value);
        if (field.worksheetActive()) written.push({id: field.id, value: field.editor.read()});
      }
    }
    return written;
  }

  const undo = operation === "undoFill" && site === "classviva";
  if (operation !== "fill" && !undo) return 0;
  if (site === 'unipus') return (async () => {
    const filled = [];
    const drafts = new Map(answers.map(answer => [answer.id, answer]));
    for (const field of projected) {
      const answer = drafts.get(field.id);
      if (!sameField(field, answer)) continue;
      const result = await fillUnipus(unipusGroups.get(field.group), field, answer);
      if (result === true) filled.push({id: field.id, complete: true});
      else if (result) filled.push({id: field.id, complete: false, ...result});
    }
    return filled;
  })();
  const filled = [];
  const retryFilled = quizInstance ? questionDocuments[0]?.doc.studyAlarmQuiz?.filled : null;
  for (const field of projected) {
    const answer = matchingAnswer(field);
    if (!answer) continue;
    if (field.choice) {
      const picked = selectedOptions(field, answer);
      if (undo) {
        if (picked.length && sameSelection(currentSelection(field), new Set(picked.map(option => option.key))) &&
            field.editor.reset?.(answer.previousIndex)) filled.push({id: field.id});
        continue;
      }
      const previousIndex = field.editor.previousIndex?.();
      if (field.editor.empty() && picked.length && field.editor.apply(picked)) {
        retryFilled?.add(retryAnswerKey(field, field.number));
        filled.push({id: field.id, selection: currentSelection(field), previousIndex});
      }
      continue;
    }
    if (typeof answer.value !== "string" || (!undo && !answer.value.trim())) continue;
    const previous = field.editor.read();
    if (typeof answer.previousValue === "string") {
      if (answer.previousValue !== previous) continue;
    } else if (undo || !field.editor.empty()) continue;
    if (answer.value.length > field.maxLength) continue;
    field.editor.write(answer.value);
    retryFilled?.add(retryAnswerKey(field, field.number));
    if (site !== "classviva" || field.editor.read() === answer.value) {
      filled.push({id: field.id, previous});
    }
  }
  return reportFilled ? filled : filled.length;
}
