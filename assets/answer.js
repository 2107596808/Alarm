({ operation, site, answers, imageKey, marker, includeFilled = false, targetQuizKey, preferResource = false }) => {
  const schoolHost = document.location.hostname;
  if (document.location.protocol !== "https:") return [];
  if (site === "classviva" && schoolHost !== "classviva.hkust-gz.edu.cn") return [];
  if (site === "chaoxing" && !schoolHost.endsWith(".chaoxing.com")) return [];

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

  function questionText(fields, nodes, images) {
    const parts = nodes.filter(Boolean).map(node => {
      const clone = node.cloneNode(true);
      const doc = clone.ownerDocument;
      clone.querySelectorAll("input[name], textarea[id]").forEach(field => {
        const index = fields.findIndex(original => field.tagName === original.tagName &&
          (field.id ? field.id === original.id : field.name === original.name));
        if (index >= 0) field.replaceWith(doc.createTextNode(` 【第 ${index + 1} 空】 `));
      });
      clone.querySelectorAll('script[type^="math/tex"], annotation[encoding="application/x-tex"]')
        .forEach(math => math.replaceWith(doc.createTextNode(` $${math.textContent.trim()}$ `)));
      const originals = [...node.querySelectorAll("img")];
      clone.querySelectorAll("img").forEach((image, index) => {
        const number = images.indexOf(originals[index]) + 1;
        if (!number) {
          image.remove();
          return;
        }
        const alt = (image.getAttribute("alt") || "").trim().slice(0, 160);
        image.replaceWith(doc.createTextNode(` [题图 ${number}${alt ? `：${alt}` : ""}] `));
      });
      clone.querySelectorAll(`input, textarea, button, script, style, ${excluded}`)
        .forEach(element => element.remove());
      clone.querySelectorAll("svg, canvas, audio, video").forEach(media => {
        const description = media.getAttribute("alt") || media.getAttribute("aria-label");
        media.replaceWith(doc.createTextNode(description ? ` [题图：${description}] ` : " [媒体题干] "));
      });
      return clone.textContent.replace(/\s+/g, " ").trim();
    }).filter(Boolean);
    return [...new Set(parts)].join("\n").slice(0, 7200);
  }

  function imageFingerprint(image) {
    const source = image.currentSrc || image.getAttribute("src") || "";
    let hash = 2166136261;
    for (let index = 0; index < source.length; index++) {
      hash = Math.imul(hash ^ source.charCodeAt(index), 16777619);
    }
    return `${(hash >>> 0).toString(36)}-${image.naturalWidth}x${image.naturalHeight}`;
  }

  function questionDetails(fields, nodes, group) {
    const images = [...new Set(nodes.filter(Boolean).flatMap(node =>
      [...node.querySelectorAll("img")].filter(image => !image.closest(imageExclusions))
    ))];
    const media = images.map((image, index) => ({
      key: `${group}:${index}:${imageFingerprint(image)}`,
      ready: visible(image) && image.complete && image.naturalWidth > 0 && image.naturalHeight > 0
    }));
    return {
      prompt: questionText(fields, nodes, images),
      group, images, media, mediaKey: media.map(({ key }) => key).join("|")
    };
  }

  function quizKey(doc) {
    const params = new URLSearchParams(doc.location.search);
    const value = names => names.map(name =>
      params.get(name) || doc.querySelector(`input[name="${name}"]`)?.value
    ).find(candidate => /^\d+$/.test(candidate || "")) || "";
    const parts = [
      value(["courseId", "courseid"]), value(["classId", "clazzid", "clazzId"]),
      value(["knowledgeid", "knowledgeId", "chapterId"]), value(["oldWorkId", "workId"])
    ];
    return parts.every(Boolean) ? parts.join(":") : "";
  }

  function matchesQuiz(doc) {
    if (!targetQuizKey) return true;
    const key = quizKey(doc);
    if (key === targetQuizKey) return true;
    const [course, clazz, chapter, work] = targetQuizKey.split(":");
    if (!/^[0-9a-f]{32}$/.test(work || "") ||
        !key.startsWith(`${course}:${clazz}:${chapter}:`)) return false;
    const params = new URLSearchParams(doc.location.search);
    return ["oldWorkId", "workId"].some(name =>
      (params.get(name) || doc.querySelector(`input[name="${name}"]`)?.value) === work
    );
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

  if (operation === "review") {
    if (site !== "chaoxing") return [];
    return documents.flatMap(({ doc }) => {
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
      const questions = [...panel.querySelectorAll(".TiMu")].filter(visible).flatMap(question => {
        const identity = questionIdentity(question);
        if (!identity.questionId) return [];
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
        return unique.size ? [{ ...identity, answers: [...unique.values()] }] : [];
      });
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
      setTimeout(() => dialog.remove(), 4500);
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
    const type = Number(input?.value || question.getAttribute("data") || 0);
    return { type, label: question.querySelector(".newZy_TItle")?.textContent?.trim() || "" };
  }

  const essayTypes = new Set([4, 5, 6, 7, 8, 18, 26]);

  const projected = [];
  const previewButtons = new Set();
  for (const { doc, trail } of documents) {
    if (site === "chaoxing" && !matchesQuiz(doc)) continue;
    if (site === "classviva" && doc.location.pathname === "/mod/quiz/attempt.php") {
      const attempt = new URLSearchParams(doc.location.search).get("attempt") || "";
      [...doc.querySelectorAll("#responseform .que")].forEach((question, index) => {
        const boxes = [...question.querySelectorAll(".local_testopaqueqe")];
        if (!boxes.length) return;
        const fields = [...question.querySelectorAll(
          '.local_testopaqueqe input.codeshard[name*="AnSwEr"]'
        )].filter(input => /AnSwEr\d{4}$/.test(input.name) && !/previous_AnSwEr/i.test(input.name));
        if (operation === "nativePreview") {
          const selector = 'button.preview[type="button"][name$="_WWpreview"]';
          const form = question.closest("form#responseform");
          fields.forEach(field => {
            if (!visible(field) || field.disabled || !field.value.trim() || field.form !== form) return;
            const box = field.closest(".local_testopaqueqe");
            const formulation = field.closest(".formulation");
            const local = formulation?.querySelector(selector);
            const inBox = box.querySelectorAll(selector);
            const button = box.contains(local) ? local : inBox.length === 1 ? inBox[0] : null;
            if (button?.form === form) previewButtons.add(button);
          });
          return;
        }
        const qtext = question.querySelector(".qtext");
        const label = question.querySelector(".qno")?.textContent?.trim() || `${index + 1}`;
        const group = `${trail}:${attempt}:${question.id || index}`;
        const details = questionDetails(fields, [qtext, ...boxes.filter(box => !qtext?.contains(box))], group);
        fields.forEach((field, fieldIndex) => {
          const editor = editorValue(field);
          if (editor && details.prompt) projected.push({
            ...details, id: `${group}:${field.name}`,
            label: `第 ${label} 题 · 第 ${fieldIndex + 1} 空`,
            number: fieldIndex + 1, total: fields.length, editor
          });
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
      [...doc.querySelectorAll("#RightCon form#form1 .TiMu")].filter(visible).forEach((question, index) => {
        const { type, label: typeLabel } = chaoxingQuestionType(question);
        const essay = essayTypes.has(type);
        const fields = essay
          ? [...question.querySelectorAll('textarea[id^="answer"]')]
          : [...question.querySelectorAll('.blankItemDiv textarea[id^="answerEditor"]')];
        if (!fields.length) return;
        const stem = question.querySelector(".Zy_TItle") ?? question;
        const group = `${trail}:${courseId || ""}:${chapterId || ""}:${workId || ""}:${attemptId}:${index}`;
        const details = questionDetails(fields, [stem], group);
        const identity = questionIdentity(question);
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
            courseId, chapterId, workTitle, quizKey: quizKey(doc), ...identity,
            number: essay ? 1 : fieldIndex + 1,
            total: essay ? 1 : fields.length,
            kind: essay ? "essay" : "blank",
            editor
          });
        });
      });
    }
  }
  if (operation === "status") {
    if (site !== "chaoxing") return [];
    return documents.flatMap(({ doc, trail }) => {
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
    return projected.filter(field => includeFilled || field.editor.empty())
      .map(({ editor, images, ...field }) => ({
        ...field,
        ...(includeFilled ? { existing: editor.read() } : {})
      }));
  }
  if (operation === "nativePreview") {
    let requested = 0;
    for (const button of previewButtons) {
      if (visible(button) && !button.disabled) {
        button.click();
        requested++;
      }
    }
    return requested;
  }
  if (operation === "image") {
    for (const field of projected) {
      const index = field.media?.findIndex(image => image.key === imageKey && image.ready) ?? -1;
      if (index >= 0) return readImage(field.images[index]);
    }
    return null;
  }
  if (operation !== "fill") return 0;
  let count = 0;
  for (const field of projected) {
    const answer = answers.find(candidate => candidate.id === field.id &&
      candidate.prompt === field.prompt && candidate.mediaKey === field.mediaKey);
    if (!answer || typeof answer.value !== "string" || !answer.value.trim()) continue;
    if (typeof answer.previousValue === "string") {
      if (site !== "chaoxing" || answer.previousValue !== field.editor.read()) continue;
    } else if (!field.editor.empty()) continue;
    field.editor.write(answer.value);
    count++;
  }
  return count;
}
