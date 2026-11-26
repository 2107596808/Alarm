({ operation, site, answers, imageKey, marker, includeFilled = false, targetQuizKey, preferResource = false, reportFilled = false, playback, fieldIds }, playClip) => {
  const schoolHost = document.location.hostname;
  if (document.location.protocol !== "https:") return [];
  if (site === "classviva" && schoolHost !== "classviva.hkust-gz.edu.cn") return [];
  if (site === "chaoxing" && !schoolHost.endsWith(".chaoxing.com")) return [];
  if (site === "unipus" && schoolHost !== "ucontent.unipus.cn") return [];

  const overlayId = `alarm-question-image-${marker}`;
  if (operation === "closeImage") {
    document.getElementById(overlayId)?.remove();
    return null;
  }

  const documents = [];
  function visit(doc, trail) {
    if (documents.length >= 32) return;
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

  function visible(element) {
    return !!element?.isConnected && !!element.getClientRects().length &&
      element.ownerDocument.defaultView.getComputedStyle(element).visibility === "visible";
  }

  const excluded = ".outcome, .feedback, .validation, .MathJax_Preview, .MathJax, " +
    ".MathJax_SVG, .mjx-chtml, .MathJax_Display, mjx-container, [aria-hidden=true], noscript";
  const imageExclusions = `${excluded}, .blankItemDiv, button, .questionflagimage`;

  function questionText(fields, nodes, images, hasClips, optionRows) {
    function imageText(image) {
      const number = images.indexOf(image) + 1;
      const alt = (image.getAttribute("alt") || "").trim().slice(0, 160);
      return number ? ` [题图 ${number}${alt ? `：${alt}` : ""}] ` : "";
    }
    const parts = nodes.filter(Boolean).map(node => {
      if (node.matches("img")) return imageText(node).trim();
      const clone = node.cloneNode(true);
      const rows = optionRows.filter(row => node.contains(row));
      const copiedRows = [];
      if (rows.length) {
        const descendants = [...node.querySelectorAll("*")];
        const copied = clone.querySelectorAll("*");
        for (const row of rows) copiedRows.push(copied[descendants.indexOf(row)]);
      }
      const doc = clone.ownerDocument;
      const fieldSelector = "input, textarea, .uls-bc__blank-slot, .uls-ds__blank-slot";
      const originalsFields = [...node.querySelectorAll(fieldSelector)];
      clone.querySelectorAll(fieldSelector).forEach((field, position) => {
        const index = fields.indexOf(originalsFields[position]);
        if (index >= 0) field.replaceWith(doc.createTextNode(` 【第 ${index + 1} 空】 `));
      });
      clone.querySelectorAll('script[type^="math/tex"], annotation[encoding="application/x-tex"]')
        .forEach(math => math.replaceWith(doc.createTextNode(` $${math.textContent.trim()}$ `)));
      const originals = [...node.querySelectorAll("img")];
      clone.querySelectorAll("img").forEach((image, index) => {
        image.replaceWith(doc.createTextNode(imageText(originals[index])));
      });
      for (const row of copiedRows) row?.remove();
      clone.querySelectorAll(`input, textarea, button, script, style, ${excluded}`)
        .forEach(element => element.remove());
      clone.querySelectorAll("svg, canvas, audio, video").forEach(media => {
        const description = media.getAttribute("alt") || media.getAttribute("aria-label");
        media.replaceWith(doc.createTextNode(media.matches("audio, video")
          ? (media.tagName === "AUDIO" ? " [音频题干] " : " [视频题干] ")
          : (description ? ` [题图：${description}] ` : " [媒体题干] ")));
      });
      return clone.textContent.replace(/\s+/g, " ").trim();
    }).filter(Boolean);
    const text = [...new Set(parts)].join("\n");
    return (text || (hasClips ? "[音视频题干]" : "")).slice(0, 7200);
  }

  function fingerprint(source) {
    let hash = 2166136261;
    for (let index = 0; index < source.length; index++) {
      hash = Math.imul(hash ^ source.charCodeAt(index), 16777619);
    }
    return (hash >>> 0).toString(36);
  }

  const fileSuffix = /\.(mp3|mp4|mpeg|mpga|m4a|wav|webm|ogg|flac|mov|m3u8)(?:[?#]|$)/i;
  const playerFrames = 'iframe[src], iframe[data-src], iframe[data-module], iframe[class*=audio], iframe[class*=video]';
  const workPages = new Set(['/mooc-ans/work/doHomeWorkNew', '/mooc-ans/work/selectWorkQuestionYiPiYue']);
  const mediaExclusions = excluded + ', .blankItemDiv, .edui-editor';
  const frameResults = window.studyAlarmMediaFrames ??= new WeakMap();
  const choiceRows = '.Zy_ulTop > li, .Zy_ulBottom > li, .answerList > li';
  const unipusMediaHosts = new Set(['ucontent.unipus.cn', 'ucontent.cdn.unipus.cn',
    'ucontent-obs.unipus.cn', 'course.media.unipus.cn']);
  function mediaUrl(element, value) {
    if (!value) return '';
    try {
      const uri = new URL(value, element.ownerDocument.baseURI);
      const host = site === 'unipus' ? unipusMediaHosts.has(uri.hostname)
        : uri.hostname.endsWith('.chaoxing.com');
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
    const type = (frame.getAttribute('data-module') || '') + ' ' + frame.className;
    if (/(?:\/|\b|-)audio(?:\/|\b|-)/i.test(source + ' ' + type)) return 'audio';
    if (/(?:\/|\b|-)video(?:\/|\b|-)/i.test(source + ' ' + type)) return 'video';
    return null;
  }
  function clip(element) {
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
  function clipElements(node) {
    const selector = 'audio, video, a[href], embed[src], object[data]';
    return [...(node.matches?.(selector) ? [node] : []), ...node.querySelectorAll(selector)].filter(element =>
      !element.closest(mediaExclusions) && (visible(element) || (element.tagName === 'AUDIO' &&
        visible(element.parentElement?.closest('.u-ls-audio-bar, .uls-directions__audio, .question-pc-audio, .uls-sc__material-audio') ?? element.parentElement))) &&
      (element.matches('audio, video') || fileSuffix.test(element.getAttribute('href') || element.getAttribute('src') || element.getAttribute('data') || '')));
  }
  function questionClipTargets(question, shared = false) {
    if (site !== 'chaoxing' || !question) return [];
    const belongs = element => !shared || !element.closest('.TiMu');
    const clips = clipElements(question).filter(belongs).map(element => ({clip: clip(element), element}));
    for (const frame of question.querySelectorAll(playerFrames)) {
      if (!belongs(frame) || frame.closest(mediaExclusions) || !visible(frame)) continue;
      const source = frame.getAttribute('src');
      const loaded = frameResults.get(frame);
      const inner = frame.contentDocument;
      const contained = inner && inner !== frame.ownerDocument ? clipElements(inner) : [];
      if (contained.length) clips.push(...contained.map(element => ({clip: clip(element), element, frame})));
      else if (loaded && loaded.source === source && loaded.clips.length) clips.push(...loaded.clips.map(clip => ({clip, frame})));
      else if (playerType(frame)) clips.push({clip: {kind: playerType(frame), sources: [], captions: [], referrer: mediaUrl(frame, source)}, frame});
    }
    return [...new Map(clips.map(target => [JSON.stringify(target.clip), target])).values()].slice(0, 8);
  }
  const questionClips = (question, shared) => questionClipTargets(question, shared).map(target => target.clip);

  const mediaInstruction = /(?:\blisten\s+to\b|\bwatch\s+(?:(?:the|a|this)\s+(?:video|clip|recording)|again)\b|\b(?:video|recording|conversation)\s+(?:above|again)\b|听(?:力|对话|录音|音频)|观看(?:视频|短片)|(?:根据|结合)(?:录音|音频|视频))/i;
  const mediaSubject = /\b(?:speakers?|interview(?:er|ee)?|dialogue|conversation|recording|video|narrator)\b|\b(?:man|woman|boy|girl|they)\s+(?:say|says|said|respond|reply|ask|tell|mention|suggest)\b|说话人|对话|独白|讲述者|旁白/i;

  function chapterMaterials(doc) {
    let block = doc.defaultView.frameElement;
    if (!block) return {targets: [], script: null, instruction: ''};
    const work = 'iframe.ans-work-module, iframe[src*="/mooc-ans/work/"]';
    while (block.parentElement && block.parentElement !== block.ownerDocument.body &&
           block.parentElement.children.length === 1) {
      block = block.parentElement;
    }
    const nearby = [];
    for (let sibling = block.previousElementSibling; sibling && nearby.length < 8; sibling = sibling.previousElementSibling) {
      if (sibling.matches(work) || sibling.querySelector(work) || sibling.matches('h1,h2,h3,hr')) break;
      if (visible(sibling)) nearby.unshift(sibling);
    }
    const targets = nearby.flatMap(node => {
      const result = questionClipTargets(node);
      if (node.matches(playerFrames)) {
        const loaded = frameResults.get(node);
        const contained = node.contentDocument ? clipElements(node.contentDocument) : [];
        if (contained.length) result.push(...contained.map(element => ({clip: clip(element), element, frame: node})));
        else if (loaded?.source === node.getAttribute('src')) result.push(...loaded.clips.map(clip => ({clip, frame: node})));
        else if (playerType(node)) result.push({clip: {kind: playerType(node), sources: [], captions: [], referrer: mediaUrl(node, node.getAttribute('src'))}, frame: node});
      }
      return result;
    });
    const script = nearby.find(node =>
      /^(?:transcript|video script|audio script|讲稿|字幕)\s*[:：]?\s*\S/i.test(node.textContent.trim()));
    return {targets, script, instruction: nearby.map(node => node.textContent).join(' ')};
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

  if (operation === 'prepareMedia' && site === 'chaoxing') {
    const frames = documents.flatMap(({doc}) => [...doc.querySelectorAll('iframe[src]')])
      .filter(frame => frame.closest('#RightCon') || playerType(frame))
      .filter(frame => !frame.closest(mediaExclusions) && visible(frame) && !frame.contentDocument && mediaUrl(frame, frame.getAttribute('src')));
    return Promise.all(frames.slice(0, 24).map(frame => new Promise(resolve => {
      const source = frame.getAttribute('src');
      const origin = new URL(mediaUrl(frame, source)).origin;
      const owner = frame.ownerDocument.defaultView;
      const nonce = owner.crypto.randomUUID();
      frameResults.delete(frame);
      const finish = () => {
        owner.removeEventListener('message', receive);
        owner.clearTimeout(timer);
        resolve();
      };
      const receive = event => {
        if (event.source !== frame.contentWindow || event.origin !== origin ||
            event.data?.studyAlarmMediaReply !== nonce || !Array.isArray(event.data.clips)) return;
        frameResults.set(frame, {source, clips: event.data.clips.slice(0, 8)});
        finish();
      };
      owner.addEventListener('message', receive);
      const timer = owner.setTimeout(finish, 600);
      frame.contentWindow?.postMessage({studyAlarmMediaProbe: nonce}, origin);
    }))).then(() => true);
  }

  function questionDetails(fields, nodes, group, clips = [], options = []) {
    const optionRows = options.map(option => option.row);
    const optionImages = [...options].sort((a, b) => a.key < b.key ? -1 : a.key > b.key ? 1 : 0)
      .flatMap(option => option.images);
    const images = [...new Set([
      ...nodes.filter(Boolean).flatMap(node =>
        [...(node.matches("img") ? [node] : []), ...node.querySelectorAll("img")].filter(image => !image.closest(imageExclusions) &&
          !optionRows.some(row => row.contains(image)))),
      ...optionImages
    ])];
    const media = images.map((image, index) => ({
      key: `${group}:${index}:${fingerprint(image.currentSrc || image.getAttribute("src") || "")}-${image.naturalWidth}x${image.naturalHeight}`,
      ready: visible(image) && image.complete && image.naturalWidth > 0 && image.naturalHeight > 0
    }));
    return {
      prompt: questionText(fields, nodes, images, clips.length > 0, optionRows),
      group, images, media, clips,
      mediaKey: [...media.map(({ key }) => key), ...clips.map(clip => fingerprint(JSON.stringify(clip)))].join("|")
    };
  }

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

  function visibleQuizDocuments() {
    const quizzes = documents.filter(({doc}) => workPages.has(doc.location.pathname) &&
      visible(doc.querySelector('#RightCon')) && matchesQuiz(doc));
    if (targetQuizKey || quizzes.length < 2) return quizzes;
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

  function questionIdentity(question) {
    const size = question.querySelector('input[name^="tiankongsize"]')?.name;
    const questionId = size?.match(/^tiankongsize(\d+)$/)?.[1] ||
      question.closest('[id^="question"]')?.id.match(/^question(\d+)$/)?.[1] ||
      question.querySelector('input[name^="answertype"]')?.name.match(/^answertype(\d+)$/)?.[1] ||
      question.getAttribute("data") || "";
    const stem = question.querySelector(".Zy_TItle");
    if (!/^\d+$/.test(questionId) || !stem) return {};
    const clone = stem.cloneNode(true);
    clone.querySelectorAll("i.fl, .newZy_TItle, script, style").forEach(node => node.remove());
    const text = clone.textContent.replace(/[（(]\s*\d+(?:\.\d+)?\s*分\s*[）)]/g, "")
      .replace(/\s+/g, " ").trim();
    const images = [...stem.querySelectorAll("img")].map(image => {
      try {
        const uri = new URL(image.getAttribute("src") || "", question.ownerDocument.location.href);
        return uri.href;
      } catch (_) {
        return "";
      }
    });
    if (!text && !images.length) return {};
    let hash = 2166136261;
    const identity = JSON.stringify([text, images]);
    for (let index = 0; index < identity.length; index++) {
      hash = Math.imul(hash ^ identity.charCodeAt(index), 16777619);
    }
    return { questionId, questionSignature: (hash >>> 0).toString(16).padStart(8, "0") };
  }

  function blankNumber(text) {
    const number = text.match(/第\s*([一二三四五六七八九十\d]+)\s*空/)?.[1];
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

  function publishedChoice(question, kind) {
    const texts = new Set([...question.querySelectorAll(
      '.correctAnswer, .correctAnswerBx, .rightAnswer, .standardAnswer'
    )].filter(visible).flatMap(node => {
      const text = (node.innerText || '').replace(/\s+/g, ' ').trim();
      const answer = text.match(/^(?:正确答案|参考答案|correct answer)\s*[:：]\s*(.+)$/i)?.[1];
      return answer && answer.length <= 1200 ? [answer] : [];
    }));
    if (texts.size !== 1) return null;
    const [text] = texts;
    const rows = [...question.querySelectorAll(choiceRows)].filter(row => visible(row) &&
      !row.closest('.correctAnswerBx, .myAnswer, .analysis'));
    const options = rows.map((row, index) => choiceOption(row, String.fromCharCode(65 + index)));
    if (options.length < 2 || options.length > 26 ||
        options.some(option => !option.text && !option.images.length) ||
        new Set(options.map(option => option.reviewKey)).size !== options.length) return {text};
    const boolean = value => {
      if (/^(?:正确|对|true|√)$/i.test(value)) return true;
      if (/^(?:错误|错|false|×|✗)$/i.test(value)) return false;
      return null;
    };
    const labels = text.replace(/[\s,，、;；]+/g, '').toUpperCase();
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

  if (operation === "review") {
    if (site !== "chaoxing") return [];
    return visibleQuizDocuments().flatMap(({ doc }) => {
      if (!/^\/mooc-ans\/work\/(?:doHomeWorkNew|selectWorkQuestionYiPiYue)$/.test(doc.location.pathname)) {
        return [];
      }
      const panel = doc.querySelector("#RightCon");
      const key = quizKey(doc);
      if (!panel || !key || !matchesQuiz(doc) || !visible(panel)) return [];
      const attempt = [...panel.querySelectorAll(".ans_number")].filter(visible)
        .map(node => Number(node.textContent.match(/第\s*(\d+)\s*次作答/)?.[1] || 0))
        .filter(number => number > 0 && number <= 100);
      const text = panel.innerText || "";
      const remaining = text.match(/(?:剩余|还可)(?:作答|重做)?(?:次数)?\s*[:：]?\s*(\d+)\s*次/);
      const retryAvailable = [...panel.querySelectorAll("a, button, input[type=button]")]
        .some(node => visible(node) && !node.disabled && node.getAttribute("aria-disabled") !== "true" &&
          !/(?:disabled|disable)/i.test(node.className) &&
          /^(?:重做|重新作答|重新答题|再做一次)$/.test((node.textContent || node.value || "").trim()));
      const questions = doc.location.pathname.endsWith('/selectWorkQuestionYiPiYue')
          ? [...panel.querySelectorAll(".TiMu")].filter(visible).flatMap(question => {
        const identity = questionIdentity(question);
        if (!identity.questionId) return [];
        const {type, label} = chaoxingQuestionType(question);
        const kind = /判断/.test(label) || type === 3 ? 'boolean'
          : /多选/.test(label) || type === 1 ? 'multiple'
          : /单选/.test(label) || type === 0 ? 'single' : null;
        const choice = kind ? publishedChoice(question, kind) : null;
        const fields = [...question.querySelectorAll(".correctAnswerBx .correctAnswer")]
          .filter(visible).flatMap(node => {
            const number = blankNumber(node.textContent);
            const value = [...node.children].find(child => child.tagName === "P");
            if (!number || number > 100 || !value || !visible(value)) return [];
            const values = value.textContent.split(/[;；]/).map(part => part.replace(/\s+/g, " ").trim())
              .filter(part => part && part.length <= 1200);
            return values.length ? [{ number, values: [...new Set(values)] }] : [];
          });
        const unique = new Map();
        for (const field of fields) {
          if (unique.has(field.number)) return [];
          unique.set(field.number, field);
        }
        return unique.size || choice ? [{ ...identity, answers: [...unique.values()], choice }] : [];
      }) : [];
      return [{
        quizKey: key,
        title: panel.querySelector(".ceyan_name h3")?.textContent.trim().slice(0, 180) || "",
        attempt: attempt.length ? Math.max(...attempt) : null,
        remaining: remaining ? Number(remaining[1]) : null,
        retryAvailable,
        questions
      }];
    });
  }

  function readImage(image) {
    if (!Number.isInteger(marker) || marker < 0 || marker > 0xffffff || !visible(image) ||
        !image.complete || !image.naturalWidth || !image.naturalHeight) return null;
    const canvas = document.createElement("canvas");
    const scale = Math.min(1, 1800 / Math.max(image.naturalWidth, image.naturalHeight));
    canvas.width = Math.max(1, Math.round(image.naturalWidth * scale));
    canvas.height = Math.max(1, Math.round(image.naturalHeight * scale));
    const context = canvas.getContext("2d", { alpha: false });
    context.fillStyle = "#fff";
    context.fillRect(0, 0, canvas.width, canvas.height);
    context.drawImage(image, 0, 0, canvas.width, canvas.height);
    try {
      const png = canvas.toDataURL("image/png");
      const data = png.length <= 1600000 ? png : canvas.toDataURL("image/jpeg", 0.92);
      return data.length <= 1600000 ? { data } : null;
    } catch (error) {
      if (error.name !== "SecurityError") return null;
    }
    if (preferResource) return { source: image.currentSrc || image.src };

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
          const safe = field.ownerDocument.createElement("span");
          safe.textContent = value;
          instance.setContent(safe.innerHTML);
          instance.sync();
          instance.fireEvent?.("contentchange");
        }
      };
    }
    if (!visible(field) || field.readOnly || field.disabled) return null;
    return {
      empty: () => !field.value.trim(),
      read: () => field.value,
      write: value => {
        const prototype = field.tagName === "TEXTAREA"
          ? win.HTMLTextAreaElement.prototype : win.HTMLInputElement.prototype;
        Object.getOwnPropertyDescriptor(prototype, "value").set.call(field, value);
        field.dispatchEvent(new win.Event("input", { bubbles: true }));
        field.dispatchEvent(new win.Event("change", { bubbles: true }));
      }
    };
  }

  function answerEditorValue(field) {
    if (!field.isConnected || field.disabled || field.readOnly) return null;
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
        const prototype = win.HTMLTextAreaElement.prototype;
        Object.getOwnPropertyDescriptor(prototype, "value").set.call(field, value);
        field.dispatchEvent(new win.Event("input", { bubbles: true }));
        field.dispatchEvent(new win.Event("change", { bubbles: true }));
      }
    };
  }

  function chaoxingQuestionType(question) {
    const input = question.querySelector('input[id^="answertype"]');
    const raw = input?.value || question.getAttribute("data");
    const type = raw == null || !raw.trim() ? -1 : Number(raw);
    return { type, label: question.querySelector(".newZy_TItle")?.textContent?.trim() || "" };
  }

  function choiceOption(row, fallbackLabel = '', labelSelector = '.answerBg, .answerLabel, .option-label') {
    const copy = row.cloneNode(true);
    copy.querySelectorAll('input, button, script, style, .answerScore, .correctAnswer, .myAnswer, [aria-hidden=true]').forEach(node => node.remove());
    const mark = copy.querySelector(labelSelector);
    const markedLabel = mark?.textContent.trim().toUpperCase().match(/^([A-Z])[.)、．:：）]?$/)?.[1];
    if (markedLabel) mark.remove();
    const raw = copy.textContent.replace(/\s+/g, ' ').trim();
    const prefix = markedLabel ? null : raw.match(/^([A-Z])[.．、:：)）]\s*/i);
    const label = markedLabel || prefix?.[1]?.toUpperCase() || fallbackLabel;
    const text = (prefix ? raw.slice(prefix[0].length) : raw).trim();
    const images = [...row.querySelectorAll('img')].filter(image => !image.closest(imageExclusions));
    // Source identity ignores a relabeled/reordered option but includes its images.
    const key = JSON.stringify([text, images.map(image => image.currentSrc || image.src || image.getAttribute('alt') || '')]);
    return {text, key, reviewKey: fingerprint(key), label, images, row};
  }

  function choicesFor(question, type, typeLabel) {
    const form = question.closest('form#form1');
    const judgment = /判断/.test(typeLabel) || type === 3;
    const fields = [...question.querySelectorAll('input[type=radio], input[type=checkbox]')].filter(input =>
      input.closest('.TiMu') === question && !input.closest(mediaExclusions) && input.form === form);
    if (fields.length) {
      if (fields.some(input => input.type !== fields[0].type || input.matches(':disabled')) ||
          fields[0].type === 'radio' && (!fields[0].name || fields.some(input => input.name !== fields[0].name))) return null;
      const options = fields.map((input, index) => {
        const row = [...input.labels].find(label => question.contains(label) && visible(label)) ||
          input.closest('li, .answerList, .option, [role=radio], [role=checkbox]');
        if (!row || !visible(row)) return null;
        return {...choiceOption(row, String.fromCharCode(65 + index)), control: input};
      });
      return checkedChoices(options, fields[0].type === 'checkbox' ? 'multiple' : judgment ? 'boolean' : 'single', {
        empty: () => fields.every(input => !input.checked),
        apply(selected) {
          for (const option of selected) {
            if (!question.isConnected || !question.contains(option.control) || option.control.matches(':disabled')) return false;
            if (!option.control.checked) option.control.click();
          }
          const selectedControls = new Set(selected.map(option => option.control));
          return fields.every(input => input.checked === selectedControls.has(input));
        }
      });
    }
    if (![0, 1, 3].includes(type)) return null;
    const id = questionIdentity(question).questionId;
    const answer = id && [...form.querySelectorAll('input[type=hidden][name]')].find(input => input.name === 'answer' + id);
    if (!answer || answer.disabled) return null;
    const rows = [...question.querySelectorAll(choiceRows)].filter(visible);
    const options = rows.map((row, index) => {
      const clickable = row.matches('[onclick], [role=radio], [role=checkbox]')
        ? row : row.querySelector('[onclick], [role=radio], [role=checkbox]') || row;
      if (clickable.matches('button:not([type=button]), input[type=submit], input[type=image], [aria-disabled=true], :disabled')) return null;
      return {...choiceOption(row, String.fromCharCode(65 + index)), control: clickable};
    });
    return checkedChoices(options, type === 1 ? 'multiple' : judgment ? 'boolean' : 'single', {
      empty: () => !answer.value.trim(),
      apply(selected) {
        for (const option of selected) {
          if (!question.contains(option.control) || !visible(option.control)) return false;
          const before = answer.value;
          option.control.click();
          if (!answer.value.trim() || answer.value === before) return false;
        }
        return true;
      }
    });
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
      apply([option]) {
        const control = option.control;
        if (!editable() || !empty() || !select.contains(control) || control.matches(':disabled')) return false;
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
          if (open() && editable() && empty() && index >= 0 && visible(result)) mouse(result, 'mouseup');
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

  function choiceItems(options, images) {
    return options.map(({key, reviewKey, text, label, images: pictures}) => ({
      key, label, ...(reviewKey ? {reviewKey} : {}),
      text: [text, ...pictures.map(image => `[题图 ${images.indexOf(image) + 1}]`)].filter(Boolean).join(' ')
    }));
  }

  const essayTypes = new Set([4, 5, 6, 7, 8, 18, 26]);

  function answerLimit(field, essay = false) {
    const limit = essay ? 12000 : 1200;
    return field.maxLength >= 0 ? Math.min(field.maxLength, limit) : limit;
  }

  function mathControl(control) {
    return /AnSwEr\d{4}$/.test(control.name) && !/previous_AnSwEr/i.test(control.name);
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
        .filter(mathControl).sort((left, right) => left.name.localeCompare(right.name));
      return filled.map(({input, ...entry}) => {
        const respond = (status, detail) => ({...entry, status, detail: detail.slice(0, 300)});
        if (!input.isConnected || input.value !== entry.value) {
          return respond('unknown', '输入已变化，请重新检查。');
        }
        if (!outcome) return respond('unknown', reason);
        const matching = rows.filter(row => row.querySelector('td')?.textContent.trim() === entry.value.trim());
        const row = rows.length === controls.length ? rows[controls.indexOf(input)]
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

  const unipusOral = '.oral-study-sentence, .oral-study-retell, .p-oral-aloud, .pure-record-fill-icon, .practice-recorder';
  const unipusSelected = '[aria-pressed=true], .selected, .uls-sc__option--selected';
  const unipusChoices = '.uls-sc__question, .question-common-abs-choice';
  const unipusTextBlocks = '.question-common-abs-fill-blank, .question-common-abs-textmatch, .question-inputbox';
  const unipusQuestion = '.question-abs-question';
  const unipusParts = `${unipusChoices}, ${unipusTextBlocks}, .uls-bc, .uls-ds`;
  const unipusSharedStem = '.uls-sc__material-audio, .uls-sc__material-video, .uls-sc__material-image, .uls-sc__content-label';
  const unipusMenus = '.uls-ds__menu--portal, .uls-ds__mobile-menu';
  const unipusTrigger = '.uls-ds__select-trigger';
  const unipusBankActive = '.uls-bc__blank.is-active, .uls-bc__blank[aria-pressed=true]';
  const textOf = element => (element?.textContent || '').replace(/\s+/g, ' ').trim();
  const unipusClickable = element => visible(element) &&
    !element.matches(':disabled, [aria-disabled=true], .is-disabled') &&
    !(element.form && element.type === 'submit');
  const unipusOptional = doc => [...doc.querySelectorAll('.pc-body-tip-disReuired')].some(visible) ||
    doc.defaultView?.studyAlarmUnipusIsOptional?.() === true;
  function unipusStatus(doc) {
    if (!doc.location.pathname.endsWith('/pc.html')) return null;
    const submit = [...doc.querySelectorAll('button, [role=button]')].some(button =>
      visible(button) && /^提\s*交\s*(?:答\s*案)?$/.test(textOf(button)));
    return {submit, optional: unipusOptional(doc),
      oral: [...doc.querySelectorAll(unipusOral)].some(visible)};
  }

  function unipusDetails(fields, nodes, group, scope, options) {
    const listenSpeak = scope.closest('.uls-sc');
    const root = listenSpeak ?? scope.closest(unipusQuestion) ?? scope;
    const inGroup = element => {
      if (listenSpeak && element.closest('.uls-sc') !== listenSpeak) return false;
      if (!listenSpeak && element.closest(unipusQuestion) !== root.closest(unipusQuestion)) return false;
      if (scope.contains(element) || element.closest(unipusSharedStem)) return true;
      const part = element.closest(unipusParts);
      return !part || part.contains(scope);
    };
    const shared = [...root.querySelectorAll(`.uls-directions, .question-common-abs-material, ${unipusSharedStem}`)]
      .filter(node => visible(node) && inGroup(node) && !nodes.some(stem => stem?.contains(node)));
    const context = [...nodes, ...shared];
    const clips = clipElements(root).filter(element => inGroup(element) && !element.closest(unipusOral));
    const targets = [...new Map(clips.map(element => {
      const descriptor = clip(element);
      return [JSON.stringify(descriptor), {clip: descriptor, element}];
    })).values()].slice(0, 8);
    if (!targets.length && context.some(node => node && (node.querySelector('.u-ls-audio-bar') ||
        mediaInstruction.test(textOf(node))))) {
      targets.push({clip: {kind: 'audio', sources: [], captions: []}});
    }
    return {...questionDetails(fields, context, group, targets.map(target => target.clip), options), targets};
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

  function unipusProjection(doc, prefix, targetGroup) {
    const status = unipusStatus(doc);
    if (!status?.submit || status.optional) return [];
    const fields = [];
    let groupNumber = 0;
    function nextGroup() {
      return `${prefix}:u${++groupNumber}`;
    }
    function addChoice(details, options, kind, editor, index, count = 1, slotKey = index) {
      if (!details.prompt || (!options.length && editor.mode !== 'inline')) return;
      fields.push({...details, id: `${details.group}:${slotKey}`, label: count > 1
        ? `第 ${index} 空 · 选填` : `第 ${groupNumber} 题`, number: index, total: count,
        kind, options: choiceItems(options, details.images), editor, choice: {options, kind, editor}});
    }

    for (const question of doc.querySelectorAll(unipusChoices)) {
      if (!visible(question)) continue;
      const group = nextGroup();
      if (targetGroup && targetGroup !== group) continue;
      const custom = question.matches('.uls-sc__question');
      const rows = [...question.querySelectorAll(custom
        ? '.uls-sc__option:not([tabindex="-1"])' : '.option-wrap:not(.option-wrap-review) > .option.isNotReview')]
        .filter(row => visible(row) && row.closest(unipusChoices) === question);
      const options = unipusOptions(rows, '.uls-sc__option-badge, .caption', '.uls-sc__option-text, .content');
      if (!options.length) continue;
      const kind = question.matches('.multipleChoice') || question.closest(unipusQuestion)?.matches('.multipleChoice') ? 'multiple'
        : rows.every(row => row.matches('.uls-judgment__option')) ? 'boolean' : 'single';
      const stem = question.querySelector('.uls-sc__stem-card') ?? question;
      const details = unipusDetails([], [stem], group, question, options);
      const selected = () => options.filter(option => option.row.matches(unipusSelected)).map(option => option.key);
      addChoice(details, options, kind, {
        mode: 'choice',
        selected,
        empty: () => !selected().length,
      }, 1);
    }

    for (const section of doc.querySelectorAll('.uls-bc, .uls-ds')) {
      if (!visible(section)) continue;
      const group = nextGroup();
      if (targetGroup && targetGroup !== group) continue;
      const bank = section.matches('.uls-bc');
      const slots = [...section.querySelectorAll(bank ? '.uls-bc__blank-slot' : '.uls-ds__blank-slot')].filter(visible);
      const keys = slots.map((slot, index) => slot.dataset.blankIndex ?? String(index));
      const rows = [...section.querySelectorAll(bank ? '.uls-bc__option' : '.uls-ds__candidate')].filter(visible);
      const options = unipusOptions(rows, '.uls-ds__candidate-label', '.uls-ds__candidate-text');
      const details = unipusDetails(slots, [section], group, section, options);
      slots.forEach((slot, index) => {
        const trigger = slot.querySelector(bank ? '.uls-bc__blank' : unipusTrigger);
        const key = keys[index];
        if (!unipusClickable(trigger) || !/^\d{1,4}$/.test(key) ||
            keys.indexOf(key) !== keys.lastIndexOf(key)) return;
        const shell = trigger.closest('.uls-ds__select-shell');
        const mode = bank ? 'bank' : (shell ? shell.matches('.is-shared') : options.length > 0)
          ? 'shared' : 'inline';
        const read = () => bank ? textOf(trigger) : textOf(trigger.querySelector('.uls-ds__select-value'));
        const empty = () => bank ? !trigger.matches('.has-value') :
          !shell?.matches('.has-value') && !read();
        addChoice(details, mode === 'inline' ? [] : options, 'single', {
          mode, trigger, section, empty, read,
        }, index + 1, slots.length, `blank-${key}`);
      });
    }

    const byRoot = new Map();
    for (const input of doc.querySelectorAll(
      'input.input-user-answer, textarea.input-user-answer, .question-common-abs-fill-blank input, ' +
      '.question-common-abs-textmatch .input-wrapper input, textarea.question-inputbox-input'
    )) {
      const root = input.closest(unipusTextBlocks) ?? input.closest(unipusQuestion);
      if (!root || !unipusClickable(input) || input.closest(`${unipusOral}, .option-wrap-review`)) continue;
      if (!byRoot.has(root)) byRoot.set(root, []);
      byRoot.get(root).push(input);
    }
    for (const [root, controls] of byRoot) {
      const group = nextGroup();
      if (targetGroup && targetGroup !== group) continue;
      const details = unipusDetails(controls, [root], group, root);
      controls.forEach((input, index) => {
        const editor = editorValue(input);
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
    const active = () => {
      for (let owner = doc; owner !== document;) {
        const frame = owner.defaultView?.frameElement;
        if (!visible(frame) || frame.contentDocument !== owner) return false;
        owner = frame.ownerDocument;
      }
      return task() === initial && !unipusOptional(doc);
    };
    return {
      doc, active,
      fields: () => unipusProjection(doc, prefix),
      current: field => active() ? unipusProjection(doc, prefix, field.group)
        .find(row => sameField(row, field) && row.kind === field.kind && row.editor.mode === field.editor.mode) : null,
    };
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

  async function unipusMenu(context, current) {
    const menus = () => [...context.doc.querySelectorAll(unipusMenus)].filter(visible);
    const isOpen = field => field?.editor.trigger.getAttribute('aria-expanded') === 'true';
    const start = current();
    if (!start?.editor.empty()) return {};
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
      if (!live?.editor.empty() || !isOpen(live)) return null;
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

  async function fillUnipusDropdown(context, current, answer, initial) {
    const inline = initial.editor.mode === 'inline';
    if (!inline && !selectedOptions(initial, answer).length) return false;
    const {menu, close} = await unipusMenu(context, current);
    try {
      if (!menu) return false;
      const {live, rows} = menu;
      const [pick] = selectedOptions(inline ? {...live, choice: {
        ...live.choice, options: unipusInlineOptions(rows),
      }} : live, answer);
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
        const expected = inline ? pick.text : selectedOptions(field, answer)[0]?.label;
        return field.editor.read() === expected;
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

  const projected = [];
  const previewGroups = new Map();
  const unipusGroups = new Map();
  const questionDocuments = site === 'chaoxing' ? visibleQuizDocuments() : documents;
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
      [...doc.querySelectorAll("#responseform .que")].forEach((question, index) => {
        const boxes = [...question.querySelectorAll(".local_testopaqueqe")];
        if (!boxes.length) return;
        const fields = [...question.querySelectorAll(
          '.local_testopaqueqe input.codeshard[name*="AnSwEr"]'
        )].filter(mathControl);
        const qtext = question.querySelector(".qtext");
        const label = question.querySelector(".qno")?.textContent?.trim() || `${index + 1}`;
        const group = `${trail}:${attempt}:${question.id || index}`;
        const details = questionDetails(fields, [qtext, ...boxes.filter(box => !qtext?.contains(box))], group);
        fields.forEach((input, fieldIndex) => {
          const editor = editorValue(input);
          if (!editor || !details.prompt) return;
          const field = {
            ...details, id: `${group}:${input.name}`,
            label: `第 ${label} 题 · 第 ${fieldIndex + 1} 空`,
            number: fieldIndex + 1, total: fields.length, maxLength: answerLimit(input), editor
          };
          projected.push(field);
          if (operation !== "nativePreview") return;
          const selector = 'button.preview[type="button"][name$="_WWpreview"]';
          const form = question.closest("form#responseform");
          if (input.form !== form) return;
          const box = input.closest(".local_testopaqueqe");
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
    if (site === "chaoxing" && doc.location.pathname === "/mooc-ans/work/doHomeWorkNew") {
      const params = new URLSearchParams(doc.location.search);
      const courseId = params.get("courseId") || doc.querySelector('input[name="courseId"]')?.value;
      const chapterId = params.get("knowledgeid");
      const workId = params.get("workId");
      const attemptId = params.get("workAnswerId") || "";
      const workTitle = doc.querySelector(".ceyan_name h3")?.textContent.trim().slice(0, 180) || "";
      const quiz = quizKey(doc);
      const taskId = params.get("jobid")?.trim() || "";
      const chapterTask = quiz && taskId && !/^(?:0|null|undefined)$/i.test(taskId);
      const form = doc.querySelector("#RightCon form#form1");
      const questions = [...(form?.querySelectorAll(".TiMu") ?? [])].filter(visible);
      const sharedTargets = sharedQuestionTargets(form, questions);
      const material = chapterMaterials(doc);
      questions.forEach((question, index) => {
        const { type, label: typeLabel } = chaoxingQuestionType(question);
        const essay = essayTypes.has(type);
        const matching = type === 11 && chapterTask ? matchingQuestion(question, form) : null;
        const fields = type === 11 ? [] : essay
          ? [...question.querySelectorAll('textarea[id^="answer"]')]
          : [...question.querySelectorAll('.blankItemDiv textarea[id^="answerEditor"]')];
        const choice = fields.length || type === 11 ? null : choicesFor(question, type, typeLabel);
        if (!fields.length && !choice && !matching) return;
        const stem = question.querySelector(".Zy_TItle") ?? question;
        const group = `${trail}:${courseId || ""}:${chapterId || ""}:${workId || ""}:${attemptId}:${index}`;
        const clips = questionClipTargets(question);
        const mediaStem = textOf(question.querySelector('.Zy_TItle, :scope > p') ?? stem);
        const needsMedia = mediaInstruction.test(mediaStem) ||
          mediaInstruction.test(material.instruction) &&
            (questions.length === 1 || mediaSubject.test(mediaStem));
        const localTargets = clips.length ? clips : sharedTargets.get(question) ?? [];
        const useChapterMedia = !localTargets.length && needsMedia;
        const targets = useChapterMedia ? material.targets : localTargets;
        if (matching) {
          const matchingGroup = `${group}:matching:${fingerprint(taskId)}`;
          const common = [stem === question ? null : stem, useChapterMedia ? material.script : null];
          const details = questionDetails([], [...common, ...matching.left], matchingGroup,
            targets.map(target => target.clip), matching.candidates);
          const items = matching.left.map(item => questionText([], [item], details.images, false, []));
          if (items.some(item => !item)) return;
          const prompt = [
            questionText([], common, details.images, targets.length > 0, []),
            '连线题。按左栏序号为每项选择一个右栏选项。',
            ...items.map((item, ordinal) => `左栏第 ${ordinal + 1} 项：${item}`)
          ].filter(Boolean).join('\n');
          if (prompt.length > 7200) return;
          const options = choiceItems(matching.candidates, details.images);
          matching.choices.forEach((row, ordinal) => {
            if (row) projected.push({
              ...details, prompt, id: `${matchingGroup}:${ordinal + 1}`,
              label: `第 ${index + 1} 题 · 连线第 ${ordinal + 1} 项`,
              courseId, chapterId, workTitle, quizKey: quiz,
              number: ordinal + 1, total: matching.left.length, kind: 'single', options,
              editor: row.editor, choice: row, targets
            });
          });
          return;
        }
        const details = questionDetails(fields, [stem, useChapterMedia ? material.script : null], group, targets.map(target => target.clip), choice?.options);
        const identity = questionIdentity(question);
        if (choice) {
          const kindLabels = {single: '单选题', multiple: '多选题', boolean: '判断题'};
          projected.push({
            ...details, prompt: details.prompt || '[选择题]', id: group + ':choice:' + (identity.questionId || ''),
            label: '第 ' + (index + 1) + ' 题 · ' + kindLabels[choice.kind],
            courseId, chapterId, workTitle, quizKey: quiz, ...identity,
            number: 1, total: 1, kind: choice.kind, options: choiceItems(choice.options, details.images),
            editor: choice.editor, choice, targets
          });
          return;
        }
        if (!essay && stem !== question && details.prompt) {
          details.prompt += `\n${fields.map((_, fieldIndex) => `【第 ${fieldIndex + 1} 空】`).join(" ")}`;
        }
        fields.forEach((field, fieldIndex) => {
          const editor = essay ? answerEditorValue(field) : editorValue(field);
          if (editor && details.prompt) projected.push({
            ...details, id: `${group}:${field.id}`,
            label: essay
              ? `第 ${index + 1} 题${typeLabel ? ` · ${typeLabel}` : ""}`
              : `第 ${index + 1} 题 · 第 ${fieldIndex + 1} 空`,
            courseId, chapterId, workTitle, quizKey: quiz, ...identity,
            number: essay ? 1 : fieldIndex + 1,
            total: essay ? 1 : fields.length,
            kind: essay ? "essay" : "blank", maxLength: answerLimit(field, essay),
            editor, targets
          });
        });
      });
    }
  }
  if (operation === 'media' && site === 'unipus') {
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
    if (site === 'unipus') return {
      editable: projected.length,
      filled: projected.length > 0 && projected.every(field => !field.editor.empty()),
      oral: documents.some(({doc}) => unipusStatus(doc)?.oral),
      optional: documents.some(({doc}) => unipusStatus(doc)?.optional),
    };
    if (site !== "chaoxing") return [];
    return questionDocuments.flatMap(({ doc, trail }) => {
      const panel = doc.querySelector("#RightCon");
      if (!panel || !visible(panel) || !matchesQuiz(doc) ||
          !/^\/mooc-ans\/work\/(?:doHomeWorkNew|selectWorkQuestionYiPiYue)$/.test(doc.location.pathname)) {
        return [];
      }
      const fields = projected.filter(field => field.group.startsWith(`${trail}:`));
      return [{
        quizKey: quizKey(doc),
        title: panel.querySelector(".ceyan_name h3")?.textContent.trim().slice(0, 180) || "",
        review: doc.location.pathname === "/mooc-ans/work/selectWorkQuestionYiPiYue",
        editable: fields.length,
        filled: fields.length > 0 && fields.every(field => !field.editor.empty()),
        essay: [...panel.querySelectorAll(".TiMu")].filter(visible).some(question =>
          essayTypes.has(chaoxingQuestionType(question).type))
      }];
    });
  }
  if (operation === "collect") {
    const wanted = Array.isArray(fieldIds) ? new Set(fieldIds) : null;
    const available = projected.filter(field => (!wanted || wanted.has(field.id)) && (includeFilled || field.editor.empty()));
    const serialize = ({editor, images, choice, targets, ...field}) => ({
      ...field,
      ...(includeFilled ? choice ? {choiceFilled: !editor.empty()} : {existing: editor.read()} : {})
    });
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
        const {menu, close} = await unipusMenu(context, () => context.current(field));
        const options = menu ? unipusInlineOptions(menu.rows) : [];
        await close?.();
        if (options.length && context.active()) {
          collected.push({...field, options: choiceItems(options, [])});
        }
      }
      return collected.filter(field => unipusGroups.get(field.group).active())
        .map(field => field.editor.mode === 'inline' ? {...serialize(field), group: field.id} : serialize(field));
    })();
  }
  if (operation === "nativePreview") {
    return Promise.all([...previewGroups.values()].map(group => checkMathGroup(group.button, group)))
      .then(groups => groups.flat());
  }
  if (operation === "image") {
    for (const field of projected) {
      const index = field.media?.findIndex(image => image.key === imageKey && image.ready) ?? -1;
      if (index >= 0) return readImage(field.images[index]);
    }
    return null;
  }
  if (operation === 'seekMedia' && (site === 'chaoxing' || site === 'unipus') && typeof playClip === 'function') {
    const field = projected.find(row => row.id === playback?.id && row.prompt === playback.prompt && row.mediaKey === playback.mediaKey);
    const target = field?.targets?.[playback.clip - 1];
    if (!target) return 'unavailable';
    if (target.frame) target.frame.scrollIntoView({block: 'center'});
    if (target.element?.matches('audio, video')) return playClip(target.element, playback.start, playback.end);
    if (!target.frame || target.element || !(target.clip.sources.length || target.clip.captions.length)) return 'unavailable';
    const url = mediaUrl(target.frame, target.frame.getAttribute('src'));
    if (!url) return 'unavailable';
    const origin = new URL(url).origin;
    const owner = target.frame.ownerDocument.defaultView;
    const nonce = owner.crypto.randomUUID();
    return new Promise(resolve => {
      const finish = result => {
        owner.removeEventListener('message', receive);
        owner.clearTimeout(timer);
        resolve(result);
      };
      const receive = event => {
        if (event.source === target.frame.contentWindow && event.origin === origin && event.data?.studyAlarmMediaSeekReply === nonce) {
          finish(event.data.result);
        }
      };
      owner.addEventListener('message', receive);
      const timer = owner.setTimeout(() => finish('unavailable'), 4700);
      target.frame.contentWindow?.postMessage({studyAlarmMediaSeek: nonce, clip: JSON.stringify(target.clip), start: playback.start, end: playback.end}, origin);
    });
  }
  function sameField(field, candidate) {
    return candidate?.id === field.id && candidate.prompt === field.prompt && candidate.mediaKey === field.mediaKey;
  }
  function matchingAnswer(field) {
    return answers.find(candidate => sameField(field, candidate));
  }
  function selectedOptions(field, answer) {
      const {options, kind} = field.choice;
      const currentKeys = new Set(options.map(option => option.key));
      if (answer.choiceKind !== kind || !Array.isArray(answer.optionSet) || answer.optionSet.length !== currentKeys.size ||
          new Set(answer.optionSet).size !== currentKeys.size || answer.optionSet.some(key => !currentKeys.has(key)) ||
          !Array.isArray(answer.optionKeys) || !answer.optionKeys.length ||
          (kind !== 'multiple' && answer.optionKeys.length !== 1) || new Set(answer.optionKeys).size !== answer.optionKeys.length ||
          answer.optionKeys.some(key => !currentKeys.has(key))) return [];
      const selection = new Set(answer.optionKeys);
      return options.filter(option => selection.has(option.key));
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
  for (const field of projected) {
    const answer = matchingAnswer(field);
    if (!answer) continue;
    if (field.choice) {
      const picked = selectedOptions(field, answer);
      if (field.editor.empty() && picked.length && field.editor.apply(picked)) filled.push({id: field.id});
      continue;
    }
    if (typeof answer.value !== "string" || (!undo && !answer.value.trim())) continue;
    const previous = field.editor.read();
    if (typeof answer.previousValue === "string") {
      if (answer.previousValue !== previous) continue;
    } else if (undo || !field.editor.empty()) continue;
    if (answer.value.length > field.maxLength) continue;
    field.editor.write(answer.value);
    if (site !== "classviva" || field.editor.read() === answer.value) {
      filled.push({id: field.id, previous});
    }
  }
  return reportFilled ? filled : filled.length;
}
