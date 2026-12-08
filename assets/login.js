({ site, username, password, submitted = [], prepared = [], fillOnly = false, expectedPage, classvivaRoute }) => {
  const address = location.origin + location.pathname;
  const realm = address.toLowerCase();
  if (expectedPage && address !== expectedPage) return { state: "waiting", realm };
  const visible = element => !!element?.isConnected && !!element.getClientRects().length &&
    getComputedStyle(element).visibility === "visible";
  const shown = element => visible(element) && !element.closest('[aria-hidden="true"], [hidden]') &&
    element.getBoundingClientRect().width > 2 && element.getBoundingClientRect().height > 2;
  const usable = element => visible(element) && !element.disabled && !element.readOnly;
  const first = (root, selector) => [...root.querySelectorAll(selector)].find(usable);
  const unipus = site === "unipus";
  const classviva = site === "classviva";
  if (classviva && (location.host === "idp.ust.hk" ||
      classvivaRoute === 'platform' && location.host !== "classviva.hkust-gz.edu.cn")) {
    return { state: 'waiting', realm };
  }
  const unipusCas = unipus && address === "https://sso.unipus.cn/sso/login";
  let userSelector, passwordSelector, buttonSelector;
  let loginName = username;
  if (site === "gdut" && address === "https://authserver.gdut.edu.cn/authserver/login") {
    userSelector = 'input[name="username"]:not([type="hidden"])';
    passwordSelector = 'input#password[type="password"]';
    buttonSelector = '#login_submit';
    if (![...document.querySelectorAll(passwordSelector)].some(visible)) {
      const tab = document.querySelector("#userNameLogin_a");
      if (visible(tab)) tab.click();
    }
  } else if (classviva &&
      (address.startsWith("https://classviva.hkust-gz.edu.cn/login/") ||
       document.body?.id === "page-login-index" ||
       document.querySelector("form.login-form input[type=\"password\"]"))) {
    userSelector = 'input#username, input[name="username"], input[autocomplete="username"]';
    passwordSelector = 'input#password[type="password"], input[name="password"][type="password"], input[autocomplete="current-password"]';
    buttonSelector = '#loginbtn, button[type="submit"], input[type="submit"]';
    const school = [...document.querySelectorAll('a[href]')].find(link => {
      try {
        const target = new URL(link.href);
        return visible(link) && target.origin === location.origin &&
          target.pathname === "/auth/oauth2/login.php";
      } catch (_) { return false; }
    });
    const campusAccount = /@(?:connect\.)?hkust-gz\.edu\.cn$/i.test(username);
    const localForm = first(document, passwordSelector);
    const useCampus = classvivaRoute === 'campus' ||
      classvivaRoute !== 'platform' && school && (campusAccount || !localForm);
    if (!fillOnly && useCampus) {
      if (!school) return { state: 'waiting', realm };
      if (submitted.includes(`${realm}:sso`)) return { state: "submitted", realm: `${realm}:sso` };
      school.click();
      return { state: "redirect", realm: `${realm}:sso` };
    }
  } else if (classviva &&
      location.host === "sso.hkust-gz.edu.cn") {
    userSelector = 'input#Username, input#username, input[name="Username"], input[name="username"], input[autocomplete="username"], input[type="email"]';
    passwordSelector = 'input#Password[type="password"], input#password[type="password"], input[name="Password"][type="password"], input[name="password"][type="password"], input[autocomplete="current-password"]';
    buttonSelector = 'button[type="submit"], input[type="submit"], button[id*="login" i], a[id*="login" i]';
  } else if (site === "chaoxing" &&
      address === "https://passport2.chaoxing.com/login") {
    userSelector = 'input#phone, input#uname, input[name="uname"], input#username';
    passwordSelector = 'input#pwd[type="password"], input[name="password"][type="password"]';
    buttonSelector = '#loginBtn';
  } else if (unipusCas) {
    userSelector = 'input[name="username"]';
    passwordSelector = '#pw-form input[name="password"][type="password"]';
    buttonSelector = 'button#login.btn-login';
  } else if (unipus && [
    "https://uai.unipus.cn/sso/index.html",
    "https://ucloud.unipus.cn/sso/index.html",
  ].includes(address)) {
    userSelector = 'input[name="username"], input#username, input[autocomplete="username"], input[placeholder*="用户名"]';
    passwordSelector = 'input[type="password"]';
    buttonSelector = 'button.usso-login-btn, button[type="submit"], input[type="submit"], #loginBtn, #loginButton';
  } else if (classviva && document.querySelector('input[type="password"]')) {
    userSelector = 'input[autocomplete="username"], input[name*="user" i], input[name*=email i], input[type="email"], input[type="text"]';
    passwordSelector = 'input[type="password"]';
    buttonSelector = 'button[type="submit"], input[type="submit"], button[id*=login i], button[class*=login i]';
  } else {
    return { state: "unsupported", realm };
  }
  if (unipus && !fillOnly) {
    if (shown(document.querySelector("#mfa-code"))) return { state: "challenge", realm };
    const agreements = document.querySelectorAll(".agreement-layer, .usso-modal-agreement, .usso-modal");
    if ([...agreements].some(dialog => shown(dialog) && /服务协议与隐私政策/.test(dialog.textContent))) {
      return { state: "consent", realm };
    }
  }
  const field = first(document, passwordSelector);
  if (!field) return { state: "waiting", realm };
  const root = field.form || document;
  if (field.form &&
      new URL(field.form.action || location.href, location.href).origin !== location.origin &&
      !classviva) {
    return { state: "unsupported", realm };
  }
  const user = first(root, userSelector);
  if (!user) return { state: "waiting", realm };
  if (classviva && location.host === "sso.hkust-gz.edu.cn" &&
      /without\s*\(@hkust-gz\.edu\.cn\)/i.test(user.placeholder)) {
    loginName = username.replace(/@hkust-gz\.edu\.cn$/i, "");
  }
  const initial = !submitted.includes(realm) && !prepared.includes(realm);
  const set = (input, value) => {
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set.call(input, value);
    input.dispatchEvent(new Event("input", { bubbles: true }));
    input.dispatchEvent(new Event("change", { bubbles: true }));
  };
  if (initial || fillOnly) {
    set(user, loginName);
    set(field, password);
  }
  if (fillOnly) return { state: "filled", realm };
  if (initial) {
    user.dispatchEvent(new FocusEvent("focusout", { bubbles: true }));
    return { state: "prepared", realm };
  }
  const controls = unipus ? document : root;
  const challengeField = [...controls.querySelectorAll('input:not([type="hidden"])')]
    .some(element => shown(element) &&
    /captcha|vcode|dynamiccode|otp|totp|verificationcode|验证码|动态码/i.test(
      element.id + " " + element.name + " " + (element.placeholder || "")
    ));
  const challengeWidget = [...document.querySelectorAll(
    'iframe[src*="recaptcha"], iframe[src*="hcaptcha"], .geetest_panel, ' +
    '.geetest_holder, #sliderCaptchaDiv, .yidun_popup, .verifybox'
  )].some(element => shown(element) && (element.tagName === "IFRAME" ||
    [...element.querySelectorAll('iframe, canvas, input, [role="slider"]')].some(shown) ||
    /验证码|拖动滑块|人机验证|captcha/i.test(element.textContent)));
  if (challengeField || challengeWidget) return { state: "challenge", realm };
  const errorNodes = [...document.querySelectorAll(
    '#loginerrormessage, .loginerrors, .validation-summary-errors, .field-validation-error, ' +
    '#errorMsg, #showErrorTip, #show_error, #login_err, #pwdError, #phoneError, #msg, .auth_error, ' +
    '.usso-message-warning, .usso-message-error' + (unipusCas ? ', #return-error' : '')
  )].filter(visible);
  const before = classviva ? window.studyAlarmClassvivaLoginErrors : null;
  const errors = errorNodes.filter(node => !classviva || submitted.includes(realm) &&
    before?.get(node) !== node.textContent.trim()).map(node => node.textContent.trim()).filter(Boolean);
  if (errors.some(text => /错误|不正确|有误|不匹配|失败|锁定|无效|incorrect|invalid|failed|locked/i.test(text))) {
    return { state: "failed", realm, allowPlatformFallback: classviva &&
      errors.some(text => /密码|用户名|账号|password|username|credentials/i.test(text)) &&
      !errors.some(text => /锁定|locked|too many|过多|频繁|rate limit/i.test(text)) };
  }
  if (submitted.includes(realm)) return { state: "submitted", realm };
  const button = first(unipusCas ? document : root, buttonSelector) ||
    (classviva && first(root, 'button:not([type])')) ||
    (!unipusCas && unipus && [...root.querySelectorAll('button')]
      .find(element => usable(element) && /^登\s*录$/.test(element.textContent.trim())));
  if (!button) return { state: "waiting", realm };
  if (unipus) {
    const agreements = [...(unipusCas ? document : root).querySelectorAll(unipusCas
      ? '.login-action #agreement input[type="checkbox"]'
      : '.usso-agreements-checkbox input[type="checkbox"]'
    )].filter(input => visible(input) || [...input.labels].some(shown));
    const agreement = agreements.find(input => !input.checked);
    if (agreement) {
      const agreementRealm = `${realm}:agreement`;
      if (agreements.length !== 1 || agreement.disabled || prepared.includes(agreementRealm)) {
        return { state: "consent", realm };
      }
      agreement.click();
      return { state: "prepared", realm: agreementRealm };
    }
  }
  for (const checkbox of root.querySelectorAll(
    'input#rememberMe[type="checkbox"], input#RememberLogin[type="checkbox"]'
  )) {
    if (usable(checkbox) && !checkbox.checked) checkbox.click();
  }
  if (classviva) {
    if (user.value !== loginName) set(user, loginName);
    if (field.value !== password) set(field, password);
    if (!usable(user) || !usable(field) || !usable(button) ||
        user.value !== loginName || field.value !== password) {
      return { state: "formChanged", realm };
    }
    window.studyAlarmClassvivaLoginErrors = new Map(errorNodes.map(node => [node, node.textContent.trim()]));
  }
  button.click();
  return { state: "submitted", realm };
}
