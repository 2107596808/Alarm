({courseId, classId, activeId, deadline, prepared, sent}) => {
  const url = new URL(location.href);
  if (url.origin !== 'https://mobilelearn.chaoxing.com' ||
      !['/page/answer/stuAnswer', '/page/answer/stuQuickAnswer'].includes(url.pathname) ||
      url.searchParams.get('courseId') !== courseId ||
      url.searchParams.get('classId') !== classId ||
      url.searchParams.get('activeId') !== activeId) return 'wrong-page';
  if (Date.now() >= deadline) return 'expired';

  const receipt = document.querySelector('#qiangdaSuccessed[aria-label="抢答成功"][aria-hidden=false]');
  if (sent && (receipt || url.pathname === '/page/answer/stuQuickAnswer')) return 'success';
  if (url.pathname !== '/page/answer/stuAnswer') return 'wrong-page';
  const page = window.getAnswerPage;
  const root = document.querySelector('#quickAnswer');
  if (!root || page?.$el !== root) return 'waiting';
  if (Number(page.notInPartialAttend) === 1 || Number(page.isSupervisor) === 1) return 'denied';
  const activity = page.pptActive;
  if (!activity || typeof activity !== 'object') return 'waiting';
  if (activity.id != null && String(activity.id) !== activeId) return 'wrong-page';
  if (Number(activity.status) === 2) return 'ended';
  if (Number(activity.status) !== 1) return 'waiting';
  if (Number(page.isHaveAuthAnswer) !== 1) return 'denied';
  if (Number(page.myAnswer?.status) === 1) return sent ? 'success' : 'already';
  if (sent) return 'waiting';
  if (Number(page.ifAnswerNeedEnter) === 1 ||
      root.querySelector('#answerButton textarea, #answerButton input:not([type=hidden])')) return 'needs-input';
  if (Number(page.ifAnswerNeedEnter) !== 0) return 'waiting';

  const buttons = root.querySelectorAll('#answerButton #qiangdabutton.btn-quick.enable');
  if (buttons.length !== 1) return 'waiting';
  const button = buttons[0];
  const style = getComputedStyle(button);
  if (!button.getClientRects().length || style.visibility !== 'visible' ||
      button.closest('[hidden], [aria-disabled=true], [disabled]')) return 'waiting';
  const handler = button.getAttribute('onclick')?.trim();
  if (handler === 'getAnswerPage.stuAnswerPrepare()' &&
      typeof page.stuAnswerPrepare === 'function' &&
      Number(page.ifWatiStuInPosition) === 1 && Number(page.teacherOpenAnswer) === 0 &&
      Number(page.ifInPosttion) === 0 && !prepared) {
    button.click();
    return 'prepared';
  }
  if (handler === 'getAnswerPage.answer()' &&
      typeof page.answer === 'function' &&
      (Number(page.ifWatiStuInPosition) === 0 || Number(page.teacherOpenAnswer) === 1)) {
    button.click();
    return 'sent';
  }
  return 'waiting';
}
