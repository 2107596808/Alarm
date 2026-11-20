({ site, username, password, submitted = [], prepared = [], fillOnly = false }) => {
  const address = location.origin + location.pathname;
  const realm = address.toLowerCase();
  const visible = element => !!element?.isConnected && !!element.getClientRects().length &&
    getComputedStyle(element).visibility === "visible";
  const usable = element => visible(element) && !element.disabled && !element.readOnly;
  const first = (root, selector) => [...root.querySelectorAll(selector)].find(usable);
  let userSelector, passwordSelector, buttonSelector;
  if (site === "gdut" && address === "https://authserver.gdut.edu.cn/authserver/login") {
    userSelector = 'input[name="username"]:not([type="hidden"])';
    passwordSelector = 'input#password[type="password"]';
    buttonSelector = '#login_submit';
    if (![...document.querySelectorAll(passwordSelector)].some(visible)) {
      const tab = document.querySelector("#userNameLogin_a");
      if (visible(tab)) tab.click();
    }
  } else if (site === "classviva" &&
      address === "https://classviva.hkust-gz.edu.cn/login/index.php") {
    const school = [...document.querySelectorAll('a[href]')].find(link => {
      try {
        const target = new URL(link.href);
        return visible(link) && target.origin === location.origin &&
          target.pathname === "/auth/oauth2/login.php";
      } catch (_) { return false; }
    });
    if (school && !fillOnly) {
      if (submitted.includes(`${realm}:sso`)) return { state: "submitted", realm: `${realm}:sso` };
      school.click();
      return { state: "redirect", realm: `${realm}:sso` };
    }
    userSelector = 'input#username';
    passwordSelector = 'input#password[type="password"]';
    buttonSelector = '#loginbtn';
  } else if (site === "classviva" &&
      address === "https://sso.hkust-gz.edu.cn/Account/Login") {
    userSelector = 'input#Username';
    passwordSelector = 'input#Password[type="password"]';
    buttonSelector = 'button[type="submit"], button:not([type]), input[type="submit"]';
  } else if (site === "chaoxing" &&
      address === "https://passport2.chaoxing.com/login") {
    userSelector = 'input#phone, input#uname, input[name="uname"], input#username';
    passwordSelector = 'input#pwd[type="password"], input[name="password"][type="password"]';
    buttonSelector = '#loginBtn';
  } else {
    return { state: "unsupported", realm };
  }
  const field = first(document, passwordSelector);
  if (!field) return { state: "waiting", realm };
  const root = field.form || document;
  if (field.form && new URL(field.form.action || location.href, location.href).origin !== location.origin) {
    return { state: "unsupported", realm };
  }
  const user = first(root, userSelector);
  if (!user) return { state: "waiting", realm };
  const initial = !submitted.includes(realm) && !prepared.includes(realm);
  if (initial || fillOnly) {
    const set = (input, value) => {
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set.call(input, value);
      input.dispatchEvent(new Event("input", { bubbles: true }));
      input.dispatchEvent(new Event("change", { bubbles: true }));
    };
    set(user, username);
    set(field, password);
  }
  if (fillOnly) return { state: "filled", realm };
  if (initial) {
    user.dispatchEvent(new FocusEvent("focusout", { bubbles: true }));
    return { state: "prepared", realm };
  }
  const challenge = [...document.querySelectorAll(
    'input:not([type="hidden"]), iframe[src*="recaptcha"], iframe[src*="hcaptcha"], ' +
    '.geetest_panel, .geetest_holder, #captcha, #sliderCaptchaDiv, .yidun_popup, .verifybox'
  )].some(element => visible(element) && element.offsetWidth > 2 && element.offsetHeight > 2 && (
    element.tagName !== "INPUT" ||
    /captcha|vcode|dynamiccode|otp|totp|verificationcode/i.test(element.id + " " + element.name)
  ));
  if (challenge) return { state: "challenge", realm };
  const errors = [...document.querySelectorAll(
    '.loginerrors, .validation-summary-errors, .field-validation-error, ' +
    '#errorMsg, #showErrorTip, #show_error, #login_err, #pwdError, #phoneError, #msg, .auth_error'
  )].filter(visible).map(element => element.textContent.trim()).filter(Boolean);
  if (errors.some(text => /错误|不正确|有误|不匹配|失败|锁定|无效|incorrect|invalid|failed|locked/i.test(text))) {
    return { state: "failed", realm };
  }
  if (submitted.includes(realm)) return { state: "submitted", realm };
  const button = first(root, buttonSelector);
  if (!button) return { state: "waiting", realm };
  for (const checkbox of root.querySelectorAll(
    'input#rememberMe[type="checkbox"], input#RememberLogin[type="checkbox"]'
  )) {
    if (usable(checkbox) && !checkbox.checked) checkbox.click();
  }
  button.click();
  return { state: "submitted", realm };
}
