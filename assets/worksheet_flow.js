(request, {
  site, documents, visibleQuizDocuments, worksheetBinding, quizPage, readPublishedReview,
  editPath, reviewPath, retryControl, retryControls, unipusStatus, unipusParts, unipusBankScope, unipusHistoryGrade, visible, fingerprint, verify,
  activeDocument, unipusOral, oralFigures = () => []
}) => {
  function nodes(root, selector) {
    return [...(root?.querySelectorAll(selector) ?? [])].filter(visible);
  }
  function one(root, selector, accepts = () => true) {
    const matches = nodes(root, selector).filter(accepts);
    return matches.length === 1 ? matches[0] : null;
  }
  function text(node, limit = 1200) {
    if (!visible(node)) return '';
    return (node.innerText ?? node.textContent ?? '').replace(/\s+/g, ' ').trim().slice(0, limit);
  }
  const label = node => text(node, 120) || node.value || node.getAttribute('aria-label') || '';
  const matches = (pattern, value) =>
    pattern.test((value ?? '').trim()) || pattern.test((value ?? '').replace(/\s+/g, ''));
  const available = node => visible(node) &&
    !node.matches(':disabled, [aria-disabled=true], .disabled, .is-disabled, ._dis, .ant-btn-loading');
  const button = 'button, input[type=submit], a[role=button], [role=button]';
  const result = (number, outcome, score = '', prompt = '', feedback = '') =>
    ({number, outcome, score, prompt, feedback});
  const sameUrl = (doc, address, path) => {
    try {
      const url = new URL(address, doc.location.href);
      return url.origin === doc.location.origin && url.pathname === path ? url : null;
    } catch (_) {
      return null;
    }
  };
  function formValue(form, name) {
    const input = form?.elements.namedItem(name);
    return input?.form === form ? input.value : '';
  }
  function post(form, doc, path) {
    return form?.method === 'post' && (!form.target || form.target === '_self') &&
      sameUrl(doc, form.action, path);
  }
  function owns(button, form) {
    return button.form === form && button.type === 'submit' &&
      !button.hasAttribute('formaction') && !button.hasAttribute('formtarget') &&
      !button.hasAttribute('formmethod');
  }
  function moodle(doc) {
    if (doc !== document) return null;
    const path = doc.location.pathname;
    const attempt = new URLSearchParams(doc.location.search).get('attempt');
    if (!/^\d{1,20}$/.test(attempt ?? '')) return null;
    const main = doc.querySelector('[role=main], #region-main') ?? doc.body;
    const page = {key: `moodle:${attempt}`, attempt, title: text(main.querySelector('h1'), 180) ||
      text(doc.querySelector('#page-header .page-header-headings h1, #page-header h1'), 180)};
    const endpoint = '/mod/quiz/processattempt.php';
    const finishForm = doc.querySelector('form#frm-finishattempt, form[id="finishattempt"]');
    const isForAttempt = form => post(form, doc, endpoint) &&
      formValue(form, 'attempt') === attempt && formValue(form, 'sesskey');
    if (path === '/mod/quiz/attempt.php') {
      const form = doc.querySelector('form#responseform');
      if (!visible(form)) return null;
      const actions = {};
      if (isForAttempt(form)) {
        const next = one(form, '[name=next], #mod_quiz-next-nav', node => owns(node, form));
        const previous = one(form, '[name=previous], #mod_quiz-prev-nav', node => owns(node, form));
        if (next) {
          const nextPage = formValue(form, 'nextpage');
          if (nextPage === '-1' || /finish attempt|保存答题|结束作答/i.test(label(next))) actions.submit = next;
          else if (/^\d+$/.test(nextPage)) actions.next = next;
        }
        if (previous) actions.previous = previous;
      }
      return {...page, phase: 'editor', scope: form, actions};
    }
    if (path === '/mod/quiz/summary.php') {
      const summary = one(main, 'table.quizsummaryofattempt');
      const finishValid = isForAttempt(finishForm) && formValue(finishForm, 'finishattempt') === '1';
      if (!summary && !finishValid) return null;
      const rows = nodes(summary, 'tbody tr').flatMap(row => {
        const [number, state] = row.cells;
        const id = text(number, 30);
        return id && visible(state) ? [result(id, '', '', '', text(state, 200))] : [];
      });
      const resume = one(main, 'a[href], form[action] button, form[action] input[type=submit]', node => {
        const target = sameUrl(doc, node.tagName === 'A' ? node.href : node.form?.action, '/mod/quiz/attempt.php');
        if (!target) return false;
        return node.tagName === 'A' ? target.searchParams.get('attempt') === attempt :
          owns(node, node.form) && formValue(node.form, 'attempt') === attempt &&
            (node.form.method === 'get' || post(node.form, doc, target.pathname) && formValue(node.form, 'sesskey'));
      });
      const modal = finishValid ? one(doc, '.modal.show, .modal.in', node =>
        /submit all|finish attempt|提交.*(?:答案|作答|结束)|结束.*作答/i.test(text(node))) : null;
      if (modal) {
        return {...page, phase: 'confirm', scope: modal, rows, message: text(modal.querySelector('.modal-body')),
          actions: {confirm: one(modal, 'button[data-action=save], button[data-action=yes]'),
            cancel: one(modal, '.modal-footer button[data-action=cancel], .modal-footer button[data-dismiss=modal]')}};
      }
      return {...page, phase: 'summary', scope: summary ?? finishForm, rows, actions: {
        finish: finishValid ? one(finishForm, button, node => owns(node, finishForm)) : null,
        resume
      }};
    }
    if (path !== '/mod/quiz/review.php') return null;
    const table = one(main, 'table.quizreviewsummary, table.attemptsummary, table.quizattemptsummary, table[data-region=attempt-summary]');
    const questions = nodes(main, '.que').filter(node => !node.matches('.information, .description'));
    if (!table && !questions.length) return null;
    if (nodes(main, '.alert-danger, #notice').some(node => /error|cannot|错误|无法|不能/i.test(text(node)))) return null;
    const summary = nodes(table, 'tr').map(row => ({
      label: text(row.cells[0], 80), value: text(row.cells[1], 300)
    })).filter(row => row.label && row.value);
    const score = summary.find(row => /^(?:grade|成绩|得分|总分|评分)\s*[:：]?$/i.test(row.label))?.value ||
      summary.find(row => /^(?:marks|分数)\s*[:：]?$/i.test(row.label))?.value || '';
    const rows = questions.map((question, index) => {
      const state = text(question.querySelector('.info .state'), 160);
      const outcome = question.matches('.partiallycorrect') ? 'partial' :
        question.matches('.incorrect') ? 'wrong' :
        question.matches('.correct') ? 'right' :
        question.matches('.requiresgrading, .needsgrading') ? 'pending' :
        question.matches('.gaveup, .notanswered') ? 'unanswered' : '';
      return result(text(question.querySelector('.info .qno'), 30) || String(index + 1), outcome,
        text(question.querySelector('.info .grade'), 160), text(question.querySelector('.qtext'), 450),
        [state, ...nodes(question, '.outcome .feedback, .rightanswer, .comment').map(node => text(node, 600))]
          .filter(Boolean).join('\n'));
    });
    const actionFor = path => one(main, 'a[href], form[action] button, form[action] input[type=submit]', node => {
      const target = sameUrl(doc, node.tagName === 'A' ? node.href : node.form?.action, path);
      return target && (node.tagName === 'A' ||
        owns(node, node.form) && (node.form.method === 'get' || post(node.form, doc, path)));
    });
    return {...page, phase: 'review', scope: main, summary: summary.filter(row => row.value !== score), rows, score,
      actions: {allResults: one(main, 'a[href]', node => {
        const target = sameUrl(doc, node.href, path);
        return target?.searchParams.get('attempt') === attempt &&
          target.searchParams.get('showall') === '1' && target.href !== doc.location.href;
      }), redo: actionFor('/mod/quiz/startattempt.php') ?? actionFor('/mod/quiz/attempt.php')}};
  }

  function scoreNumber(value) {
    const match = value.match(/^(?:本次成绩\s*|本次得分\s*|得分\s*)?(\d+(?:\.\d+)?)\s*(?:分)?$/);
    return match?.[1] ?? '';
  }
  function chaoxing(doc) {
    const params = new URLSearchParams(doc.location.search);
    const quiz = quizPage(doc);
    const task = params.get('jobid')?.trim();
    const chapterTask = task && !/^(?:0|null|undefined)$/i.test(task);
    const panel = doc.querySelector('#RightCon');
    if (!quiz || !visible(panel)) return null;
    const form = panel.querySelector('form#form1');
    const attempt = params.get('workAnswerId') || formValue(form, 'workAnswerId') ||
      doc.querySelector('input#workAnswerId')?.value;
    if (!/^\d{1,20}$/.test(attempt ?? '')) return null;
    const page = {key: `chaoxing:${quiz.quizKey}:${quiz.slot}`, attempt, quiz, answerBankScope: quiz.quizKey,
      title: text(panel.querySelector('.ceyan_name h3'), 180)};
    const ownsChapterPopup = () => document.studyAlarmWorksheetSubmitDoc === doc;
    const popup = one(doc, '#workpop') ??
      (request?.key && ownsChapterPopup() ? one(document, '#workpop') : null);
    const notice = text(popup?.querySelector('#popcontent'));
    const popupActions = {confirm: one(popup, '#popok'), cancel: one(popup, '#popno')};
    const previousToast = doc.studyAlarmWorksheetToast;
    const toast = request?.poll ? one(doc, '#dialogToast', node =>
      (node !== previousToast?.node || text(node) !== previousToast?.message) &&
      (node.querySelector('.popicon img[src*="/wrong.png"]') ||
        /失败|异常|请刷新|已截止|次数|字数|不允许|无法/.test(text(node)))) : null;
    const failure = text(toast);
    if (doc.location.pathname === editPath) {
      if (!chapterTask || !visible(form) ||
          request?.transition === 'editor' && doc.readyState === 'loading') return null;
      if (nodes(doc, '#verifyCodeWin, #verifyCodeTipWin').length) {
        return {...page, phase: 'blocked', scope: form, message: '超星要求完成验证码验证。'};
      }
      if (notice && /(?:确认|确定)\s*(?:要\s*)?提交/.test(notice)) {
        return {...page, phase: 'confirm', scope: popup, message: notice, actions: popupActions};
      }
      if (notice && request?.transition === 'review' && /任务点|未达|返回章节/.test(notice)) {
        return {...page, phase: 'receipt', scope: popup, message: notice,
          actions: {review: popupActions.cancel}};
      }
      const confirm = one(doc, '#confirmSubWin');
      if (confirm) {
        return {...page, phase: 'confirm', scope: confirm, message: text(confirm.querySelector('#tipContent')),
          actions: {confirm: one(confirm, 'a[onclick^="submitCheckTimes("]'),
            cancel: one(confirm, '#nextFocusButton, .btnGray_1[onclick^="hideWindow("]')}};
      }
      if (failure) {
        if (ownsChapterPopup()) delete document.studyAlarmWorksheetSubmitDoc;
        return {...page, phase: 'blocked', scope: toast, message: failure, rejected: true};
      }
      if (notice) return {...page, phase: 'blocked', scope: popup, message: notice};
      const submit = post(form, doc, '/mooc-ans/work/addStudentWorkNewWeb') ||
          post(form, doc, '/mooc-ans/work/addStudentWorkNewWebV2')
        ? one(panel, 'a.btnSubmit[onclick^="btnBlueSubmit("], form#form1 button.btnSubmit',
          node => node.tagName === 'A' || owns(node, form)) : null;
      return {...page, phase: 'editor', scope: form, actions: {submit}};
    }
    if (doc.location.pathname !== reviewPath) return null;
    const published = readPublishedReview(doc);
    if (chapterTask && notice && /(?:确认|确定)\s*(?:要\s*)?重做/.test(notice)) {
      return {...page, phase: 'redoConfirm', scope: popup, message: notice, published,
        actions: popupActions};
    }
    if (failure) return {...page, phase: 'blocked', scope: toast, message: failure, rejected: true};
    const rawScore = text(panel.querySelector('.DividerBox .achievement, .ceyan_name .achievement'), 120);
    const score = scoreNumber(rawScore);
    const maxScore = text(panel.querySelector('.ceyan_name')).match(/满分\s*[:：]?\s*(\d+(?:\.\d+)?)/)?.[1];
    const mark = node => node.matches('.marking_dui') ? '正确' :
      node.matches('.marking_cuo') ? '错误' : '部分正确';
    const marker = '.marking_dui, .marking_cuo, .marking_bandui';
    const rows = nodes(panel, '.TiMu').map((question, index) => {
      const stem = question.querySelector('.Zy_TItle');
      const prompt = text(stem ?? question.querySelector(':scope > p'), 450);
      const maximum = prompt.match(/[（(]\s*(\d+(?:\.\d+)?)\s*分\s*[）)]\s*$/)?.[1];
      const marks = scoreNumber(text(question.querySelector('.newAnswerScore .scoreNum, .answerScore .scoreNum')));
      const right = nodes(question, '.CorrectOrNot .marking_dui').length;
      const wrong = nodes(question, '.CorrectOrNot .marking_cuo').length;
      const partial = nodes(question, '.CorrectOrNot .marking_bandui').length;
      const answers = nodes(question, '.myAllAnswerBx .myAnswerBx').flatMap(box => {
        const value = text(box.querySelector('.myAnswer'), 300);
        const marks = nodes(box, marker).map(mark).join('、');
        return value ? [marks ? `${value} · ${marks}` : value] : [];
      });
      const feedbackNodes = nodes(question, '.correctAnswerBx .correctAnswer, .analysisBx, .teacherComment');
      const pending = !marks && /待批阅|未批阅|批阅中/.test(text(question, 1200));
      const outcome = pending ? 'pending' : maximum && marks && Number(maximum) > 0
        ? Number(marks) === Number(maximum) ? 'right' : Number(marks) === 0 ? 'wrong' : 'partial'
        : partial || wrong && right ? 'partial' : wrong ? 'wrong' : right ? 'right' : '';
      const feedback = [...answers, ...feedbackNodes.map(node => text(node, 320))]
        .filter(Boolean).join('\n');
      return result(text(stem?.querySelector('i.fl'), 30) || String(index + 1), outcome,
        marks ? maximum ? `${marks} / ${maximum}` : `${marks} 分` : '', prompt, feedback);
    });
    const message = nodes(panel, '.ceyan_name, .DividerBox')
      .map(node => text(node)).join(' ').match(/待批阅|未批阅|批阅中/)?.[0] || '';
    if (!published?.attempt && !rawScore && !rows.length && !message) return null;
    return {...page, phase: 'review', scope: panel,
      score: score ? maxScore ? `${score} / ${maxScore}` : `${score} 分` : rawScore,
      answerBankGrade: message ? 'unknown' : score && Number(maxScore) > 0
        ? Number(score) === Number(maxScore) && !rows.some(row =>
          ['pending', 'wrong', 'partial', 'unanswered'].includes(row.outcome)) ? 'full' : 'incomplete'
        : 'unknown',
      message, rows, published,
      actions: {redo: chapterTask && published?.remaining !== 0
        ? one(panel, retryControls, retryControl) : null},
      summary: published?.attempt ? [{label: '作答次数', value: `第 ${published.attempt} 次`}] : []};
  }

  function oralQuestions(doc, actions) {
    const recordSelector = '.ucomp-recorder .button-record, .pure-record-fill-icon, .record-circle-click-long';
    const recordingMark = '.wave-ani, .countdown-display, .record-countdown-ring-center, [aria-pressed=true]';
    const stageSelector = '.button-start, .p-oral-aloud-button button, .p-oral-personal-state-button button';
    const stemSelector = '.sentence-html-container, .p-oral-aloud-sentence, ' +
      '.p-oral-personal-state-sentence, .retell-analysis-title, .question-vocabulary-intro .exp';
    const audioControl = '.audio-control-box, .audio-play-wrapper, button, [role=button]';
    const slideSelector = '.swiper-vocabulary-slide';
    const currentSlide = node => {
      const slide = node.closest(slideSelector);
      return !slide || !slide.parentElement.querySelector(':scope > .swiper-slide-active') ||
        slide.classList.contains('swiper-slide-active');
    };
    const scopes = nodes(doc, unipusOral).filter(node =>
      currentSlide(node) && !nodes(node, unipusOral).some(child =>
        !child.matches('.pure-record-fill-icon, .practice-recorder')));
    const controls = nodes(doc, recordSelector)
      .filter(node => currentSlide(node) && node.closest(unipusOral) &&
        !node.parentElement?.closest(recordSelector));
    const questions = controls.map(control => {
      let scope = control.closest(unipusOral);
      if (scope?.matches('.practice-recorder, .pure-record-fill-icon')) {
        scope = control.closest('.question-vocabulary-intro') ??
          scope.parentElement?.closest(unipusOral) ?? scope.parentElement;
      }
      let parent = scope;
      while (parent && parent !== doc.body && !nodes(parent, stemSelector).length &&
          !parent.matches('.question-abs-question, .question-vocabulary-intro')) {
        const enclosing = parent.parentElement;
        if (!enclosing || enclosing === doc.body || nodes(enclosing, recordSelector)
            .some(node => !node.contains(control) && !control.contains(node))) break;
        parent = enclosing;
      }
      return {scope: parent ?? scope, control};
    });
    for (const scope of scopes) {
      if (scope.matches('.pure-record-fill-icon, .practice-recorder') ||
          questions.some(row => row.scope?.contains(scope) || scope.contains(row.control))) continue;
      questions.push({scope, control: null});
    }
    for (const scope of nodes(doc, '.question-vocabulary .swiper-slide-active > .visual-card')) {
      questions.push({scope, control: null});
    }
    return questions.slice(0, 100).map(({scope, control}, index) => {
      const slide = scope.closest(slideSelector);
      const vocabulary = slide?.closest('.question-vocabulary');
      const word = text(one(slide, '.question-vocabulary-base .vocWord'), 500);
      const phonetic = text(one(slide, '.question-vocabulary-base .soundmark'), 150);
      const recording = !!control && (control.matches(recordingMark) ||
        nodes(control, recordingMark).length > 0 ||
        control.matches('.record-icon') && !!control.querySelector('path[d^="M645.744434,351"]'));
      const record = control?.matches('.record-circle-click-long')
        ? one(control, '.click-view') : control;
      const row = (verb, node) => {
        if (available(node)) actions[`${verb}:${index}`] = node;
      };
      if (available(control)) row(recording ? 'stop' : 'record', record);
      row('previousWord', one(vocabulary, '.vocActions > .prev', available));
      row('nextWord', one(vocabulary, '.vocActions > .next', available));
      const sample = nodes(scope, '.audio-origin, .sample-audio, .paragraphPlayerContainer')
        .flatMap(wrapper => wrapper.matches(audioControl) ? [wrapper] : nodes(wrapper, audioControl))
        .filter(available);
      const pronunciation = nodes(slide, '.question-vocabulary-base .sound :is(' +
        '.audio-control-trumpet, .audio-control-box, .audio-trumpet)').filter(available);
      for (const [sampleIndex, node] of [...new Set([...pronunciation.slice(0, 1), ...sample])].slice(0, 8).entries()) {
        row(`sample${sampleIndex}`, node);
      }
      const replay = nodes(scope, '.audio-replay, .audio-replay-wrapper, .practice-recorder .audio-player')
        .flatMap(wrapper => wrapper.matches(audioControl) ? [wrapper] : nodes(wrapper, audioControl))
        .find(available);
      row('replay', replay);
      const stage = one(scope, stageSelector, node => node.matches('.button-start') ||
        /^(?:开始(?:练习|朗读|准备)?|准备好了|继续|begin|start|continue)$/i.test(label(node)));
      row('prepare', stage);
      let prompt = [...new Set(nodes(scope, stemSelector)
        .filter(node => !node.parentElement?.closest(stemSelector))
        .map(node => text(node, 5000)).filter(Boolean))].join('\n');
      if (!prompt && scope) {
        const stem = one(scope, '.sentence-container') ?? scope;
        const copy = stem.cloneNode(true);
        for (const node of copy.querySelectorAll(
          '.record-button-group, .ucomp-recorder, .score_layout, .score_retell_layout, ' +
          '.paragraphPlayerContainer, .record-tips, .ant-message, .retell-analysis, ' + stageSelector)) {
          node.remove();
        }
        prompt = (copy.textContent ?? '').replace(/\s+/g, ' ').trim().slice(0, 5000);
      }
      const score = text(nodes(scope, '.score_layout, .score_retell_layout, .practice-score').find(node =>
        /\d|已完成/.test(text(node, 120))), 120);
      const detail = text(one(scope, '.sentence-result-score-detail'), 450);
      return {word, phonetic, prompt, score, detail, recording};
    });
  }

  function unipus(doc) {
    const status = unipusStatus(doc);
    if (!status || status.optional) return null;
    const task = doc.defaultView?.studyAlarmUnipusTaskKey?.() ?? doc.location.href;
    const activity = doc.querySelector('.pc-header-task-activity');
    const answerBankScope = unipusBankScope(doc);
    const page = {key: `unipus:${fingerprint(task)}`, attempt: '',
      title: text(activity, 180), answerBankScope};
    const closeCourseInfo = () => {
      const ok = one(doc, '.system-info-cloud-modal .system-info-cloud-ok-button',
        node => {
          if (!/^(?:我知道了|知道了)$/.test(label(node))) return false;
          const modal = node.closest('.system-info-cloud-modal');
          return modal?.querySelector('.task_tip') != null ||
            /学习时间|是否必修/.test(text(modal));
        });
      if (ok) ok.click();
    };
    const view = doc.defaultView;
    if (view && !view.studyAlarmCourseInfoWatch) {
      view.studyAlarmCourseInfoWatch = true;
      let queued = false;
      new view.MutationObserver(() => {
        if (queued) return;
        queued = true;
        view.setTimeout(() => {
          queued = false;
          closeCourseInfo();
        }, 80);
      }).observe(doc.documentElement, {childList: true, subtree: true});
    }
    closeCourseInfo();
    const summary = one(doc, '.summary', node => text(node.querySelector('.summary-title .title')) === '答题小结');
    if (summary) {
      const score = scoreNumber(text(summary.querySelector('.info-wrap .grap-info .grade')));
      const rows = nodes(summary,
        '.answer-info .item-wrap > .item-right, .answer-info .item-wrap > .item-half_right, ' +
        '.answer-info .item-wrap > .item-wrong, .answer-info .item-wrap > .item-undone, ' +
        '.answer-info .item-wrap > .item-done').flatMap(node => {
        const number = text(node, 30);
        if (!/^\d+$/.test(number)) return [];
        const outcome = node.matches('.item-right') ? 'right' :
          node.matches('.item-half_right') ? 'partial' :
          node.matches('.item-wrong') ? 'wrong' :
          node.matches('.item-undone') ? 'unanswered' :
          node.matches('.item-done') ? 'answered' : '';
        return [result(number, outcome)];
      });
      const message = text(summary.querySelector('.note-msg'));
      const count = Number(text(summary.querySelector('.title-box .title-default')).match(/共\s*(\d+)\s*道题/)?.[1]);
      const complete = Number.isSafeInteger(count) && count === rows.length && count > 0 &&
        rows.every((row, index) => Number(row.number) === index + 1);
      return {...page, phase: 'review', scope: summary,
        score: score ? `${score} 分` : '', rows, message,
        answerBankGrade: score && (Number(score) !== 100 || rows.some(row => row.outcome !== 'right'))
          ? 'incomplete' : unipusHistoryGrade(summary, complete && !message && rows.every(row => row.outcome === 'right')),
        summary: [{label: '答题情况', value: text(summary.querySelector('.answer-info .subtitle-wrap'), 400)}]};
    }
    const modal = nodes(doc, '.system-info-cloud-modal, .ant-modal-confirm').at(-1) ?? null;
    const modalContent = modal?.querySelector('.ant-modal-confirm-content');
    const notice = text(modalContent) ||
      text(modal?.querySelector('.ant-modal-confirm-title'));
    if (notice) {
      const compactNotice = notice.replace(/\s+/g, '');
      const confirmHint = /确定提交|确认(?:要)?提交|确认提交|确定.*提交吗|提交.*吗|是否提交|确认.*交卷|是否交卷/.test(compactNotice);
      const primary = one(modal, '.ant-modal-confirm-btns button.ant-btn-primary');
      if (confirmHint && primary &&
          !/不能|无法|暂不|失败|已截止/.test(compactNotice)) {
        return {...page, phase: 'confirm', scope: modal, message: notice, actions: {
          confirm: primary,
          cancel: one(modal, '.ant-modal-confirm-btns button:not(.ant-btn-primary)')
        }};
      }
      if (/提交|网络|未答|没答|还有.*(?:题|空)|完成后|请先|已截止|次数/.test(compactNotice)) {
        const buttons = nodes(modal, '.ant-modal-confirm-btns button');
        const cancel = buttons.find(node =>
          /^(?:我知道了|知道了|确定|关闭|继续作答|去作答|返回|返回作答|继续练习|去完成)$/
            .test(label(node))) ?? (buttons.length === 1 ? buttons[0] : null);
        return {...page, phase: 'blocked', scope: modal, message: notice, actions: {
          cancel
        }};
      }
    }
    if (!status.oral && !nodes(doc, `.question-abs-question, ${unipusParts}`).length) return null;
    const courseControls = '.question-common-course-page > a.btn';
    const actionMatches = pattern => node =>
      !node.closest('.ant-modal, .ant-popover, .footer-view') && matches(pattern, label(node));
    const action = (pattern, selector) => one(doc, selector, actionMatches(pattern));
    const submit = actionMatches(/^(?:提交\s*(?:作答|答案|练习)?|submit(?:\s+answers?)?)$/i);
    const courseSubmits = nodes(doc, courseControls).filter(submit);
    const actions = {
      submit: courseSubmits.length === 0 ? one(doc, button, submit) :
        courseSubmits.length === 1 ? courseSubmits[0] : null,
      next: action(/^(?:下一[题页]|next(?:\s+(?:question|page))?)$/i, `${courseControls}, ${button}`),
      previous: action(/^(?:上一[题页]|previous(?:\s+(?:question|page))?)$/i, `${courseControls}, ${button}`),
      step: one(doc, '.btn-view > button.submit-btn', node => /^(?:确定|确认|OK)$/i.test(label(node)))
    };
    if (!status.oral) return {...page, phase: 'editor', scope: doc, actions};
    const recordings = oralQuestions(doc, actions);
    if (!recordings.length) return null;
    if (recordings.some(row => row.recording)) {
      for (const name of Object.keys(actions)) {
        if (!name.startsWith('stop:')) delete actions[name];
      }
    }
    // Question audio may be a sibling of every recorder, not a sample inside one.
    const shared = nodes(doc, '.question-abs-question audio[controls], .question-abs-question .audio-origin, .question-abs-question .sample-audio, .question-abs-question .paragraphPlayerContainer')
      .filter(node => !node.closest('.practice-recorder, .audio-replay, .audio-replay-wrapper, .ucomp-recorder'))
      .flatMap(node => node.matches('audio, button, [role=button], .audio-control-box, .audio-play-wrapper')
        ? [node] : nodes(node, 'button, [role=button], .audio-control-box, .audio-play-wrapper'))
      .filter(node => available(node) && !Object.values(actions).includes(node));
    if (!recordings.some(row => row.recording)) {
      [...new Set(shared)].filter(node => !shared.some(other => other !== node && other.contains(node)))
        .slice(0, 8).forEach((node, i) => { actions[`questionAudio:${i}`] = node; });
    }
    const instructions = nodes(doc, '.abs-direction, .question-direction')
      .map(node => text(node, 1200)).filter(Boolean).join('\n').slice(0, 2400);
    const recordingNotice = nodes(doc, '.ant-message-error, .ant-message-warning')
      .map(node => text(node, 200)).filter(Boolean).join('\n');
    const material = nodes(doc, '.question-abs-question :is(.question-stem, .question-material, .question-content-text, .abs-stem, .question-title)')
      .map(node => text(node, 3000)).filter(value => value && !instructions.includes(value) &&
        !recordings.some(row => row.prompt.includes(value)));
    const oralText = [...new Set([instructions, ...material])].filter(Boolean).join('\n').slice(0, 6000);
    const oralImages = oralFigures(doc).map(({key, ready}) => ({key, ready}));
    return {...page, phase: 'editor', scope: doc, actions, recordings, instructions: oralText, oralImages, recordingNotice};
  }

  const candidates = (site === 'chaoxing' ? visibleQuizDocuments({all: !!request?.key}) : documents).flatMap(({doc}) => {
    if (site !== 'chaoxing' && !activeDocument(doc)) return [];
    const page = site === 'chaoxing' ? chaoxing(doc) : site === 'classviva' ? moodle(doc) : unipus(doc);
    if (!page || request?.key && page.key !== request.key) return [];
    if (request?.slot && page.quiz?.slot !== request.slot) return [];
    if (request?.attempt && page.attempt !== request.attempt &&
        (request.action || !request.instance || page.quiz?.instance === request.instance ||
          page.phase !== request.transition)) return [];
    const source = worksheetBinding(doc, page.scope).worksheetInstance;
    if (request?.source && (page.phase !== 'editor' || request.source !== source)) return [];
    const editorText = site === 'unipus' && page.phase === 'editor'
      ? nodes(doc, '.question-abs-question, .uls-sc__stem-card').map(node => text(node, 180)).join('|') : '';
    const oralState = page.recordings?.map(row => [row.word, row.phonetic, row.prompt, row.score, row.detail, row.recording]);
    const version = `${source}:${fingerprint(JSON.stringify([page.phase, page.message ?? '', editorText, oralState, page.oralImages]))}`;
    return [{...page, source, version, doc}];
  });
  if (candidates.length !== 1) return request?.action ? false : null;
  const {doc, scope, actions = {}, rows, summary, ...page} = candidates[0];
  const tickets = Object.fromEntries(Object.entries(actions).filter(([, node]) =>
    page.phase === 'editor' && !page.recordings ? visible(node) : available(node))
    .map(([name, node]) => [name, worksheetBinding(doc, node).worksheetInstance]));
  if (request?.action) {
    if (!request.key || !request.ticket || tickets[request.action] !== request.ticket ||
        page.version !== request.version || !available(actions[request.action])) return false;
    if (verify && (page.phase !== 'editor' || !verify(page.source))) return false;
    if (!Number.isSafeInteger(request.expiresAt) || Date.now() >= request.expiresAt) return false;
    if (site === 'chaoxing') {
      if (request.action === 'submit') {
        if (doc !== document && nodes(document, '#workpop').length) return false;
        document.studyAlarmWorksheetSubmitDoc = doc;
      } else if (request.action === 'cancel' && document.studyAlarmWorksheetSubmitDoc === doc) {
        delete document.studyAlarmWorksheetSubmitDoc;
      }
      const toast = one(doc, '#dialogToast');
      doc.studyAlarmWorksheetToast = {node: toast, message: text(toast)};
    }
    const target = actions[request.action];
    if (site === 'unipus' && target.matches('audio[controls]') && request.action.startsWith('questionAudio:')) {
      if (!target.paused) { target.pause(); return true; }
      return target.play().then(() => true, () => false);
    }
    target.click();
    return true;
  }
  return {...page, tickets, rows: rows?.slice(0, 400), summary};
}
