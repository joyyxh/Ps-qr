// Shop owner pages: sign in, your shops, create a shop, shop details,
// open/closed switch and the service and price editor.
//
// Security notes for anyone changing this file:
// - Every value from the database goes through escapeHtml before it is shown.
// - Writes are sent as the signed-in owner, so row level security decides what
//   is allowed. The checks here are only there to give clear messages.
// - Prices are typed in rupees and converted to whole paise (logic.js).
//   The database stores and enforces them.

import {
  signUpErrorMessage,
  signInErrorMessage,
  resetErrorMessage,
  claimErrorMessage,
  regenerateErrorMessage,
  passwordChecklist,
  recoveryCodesText,
  CANCEL_REASONS,
  cancelReasonLabel,
  checkPaymentQrFile,
  describeOrderItem,
  escapeHtml,
  formatPaise,
  isIrreversibleMove,
  isOpenOrder,
  nextOrderStatuses,
  nextPaymentActions,
  orderActionLabel,
  ownerStatusLabel,
  paiseToRupeesInput,
  paymentLabel,
  publicAssetUrl,
  publicBaseAddress,
  shopAddress,
  unitLabel,
  validateService,
  validateCashPolicy,
  validateShopDetails,
  validateSlug,
  agentStatusLabel,
  canSendToPrint,
  latestJobsByItem,
  printAgentFunctionUrl,
  printerOptionLabel,
  printFailureText,
  passportNeedsService,
  autoPrintSummary,
  printingNotice,
  printJobLabel,
  refundedAfterPrintingNotice,
  retryOptions,
  shopLimitMessage,
} from './logic.js';
import { createStatsPages } from './owner-stats.js';
import { createLicencePages } from './owner-licence.js';
import { PRINTER_RETRY_MS, browserVisibility, createOrderRefresher, printerRetryDue } from './order-refresh.js';
import { qrCanvas, qrSvg } from './qr.js';
import { checkPassword, checkUsername, normalizeRecoveryCode, normalizeUsername } from './owner-rules.js';

const UNIT_OPTIONS = [
  { value: 'per_side', label: 'Per printed side' },
  { value: 'per_sheet', label: 'Per sheet (double-sided halves the sheets)' },
  { value: 'per_copy', label: 'Per copy (one flat charge)' },
];

// Quick-start names for photo services. The owner still types the price; nothing is priced for them.
const PHOTO_PRESETS = {
  passport: { name: 'Passport photo sheet', pricingUnit: 'per_copy' },
  'photo-4x6': { name: 'Photo print 4 × 6 in', pricingUnit: 'per_copy' },
};


const CONNECTION_MESSAGE = 'Could not reach the server. Check your internet connection and try again.';

export function createOwnerPages({ app, auth, ownerApi, config = window.PRINTNEST_CONFIG ?? {} }) {
  let current = []; // the owner route being shown, used by "Try again"
  let managed = null; // { shop, services } for the shop page on screen
  let orderView = null; // { shop, orders, showAll, printing, jobsByItem, pairing } for the orders page on screen
  const statsPages = createStatsPages({ app, ownerApi, messageFor });
  // The read-only Stage 7E licence view is available to shop owners in both web and Android builds.
  const licenceEnabled = true;
  const licencePages = createLicencePages({ app, ownerApi, enabled: licenceEnabled });

  // Automatic refresh of the orders page (order-refresh.js). The page is only redrawn when the data changed.
  let navigation = 0; // counts page changes, so a slow load cannot draw over a page the owner has left
  let loadSeq = 0; // only the newest orders reply is kept
  let liveState = 'live'; // what the orders page says about automatic updates: 'live', 'offline' or 'expired'
  const liveMessages = {
    live: 'Updates automatically while this page is open.',
    offline: 'Automatic updates are paused because the connection failed. The list shows the last update. Use Refresh to try again.',
    expired: 'Your session has ended. Sign in again to continue.',
  };
  let printerRetryAt = 0; // 0 when the last printer-status read worked; otherwise when an automatic refresh may ask again
  let feedback = null; // { notice, error, at }: the last action message. Automatic redraws keep it for a minute.
  const FEEDBACK_KEEP_MS = 60000;
  const liveOrders = createOrderRefresher({
    fetchData: refreshOrderData,
    apply: () => renderOrders({ keep: true }),
    canApply: () => !isFocusedListControl(),
    onStatus: onLiveStatus,
    visibility: browserVisibility(),
  });

  // ---------- owner tabs: Home, Orders, Prices, Stats, More ----------
  // The tab bar is outside the page (index.html), so it stays on screen while a tab's page is redrawn.
  // activeSlug is the shop the tabs open. Home keeps it, and each shop page sets it.
  const tabbar = document.getElementById('owner-tabbar');
  let activeSlug = null;
  const TAB_ICONS = {
    home: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 11l9-7 9 7"/><path d="M5 10v10h5v-6h4v6h5V10"/></svg>',
    orders: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 3h12v18l-3-2-3 2-3-2-3 2z"/><path d="M9 8h6M9 12h6"/></svg>',
    prices: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 12V4h8l10 10-8 8z"/><path d="M7.5 8h.01"/></svg>',
    stats: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 20v-8M12 20V5M19 20v-11"/></svg>',
    more: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12h.01M12 12h.01M19 12h.01"/></svg>',
  };

  // active: the tab to mark as current, or null to hide the bar (signed-out screens).
  // slug: the shop the tabs open. Leave it out to keep the current shop.
  function setTabs(active, slug) {
    if (slug !== undefined) activeSlug = slug;
    if (!tabbar) return;
    if (!active) {
      tabbar.hidden = true;
      tabbar.innerHTML = '';
      document.body.classList.remove('has-tabbar');
      return;
    }
    const shopBase = activeSlug ? `#/owner/shop/${encodeURIComponent(activeSlug)}` : '#/owner/new';
    const tabs = [
      ['home', 'Home', '#/owner'],
      ['orders', 'Orders', activeSlug ? `${shopBase}/orders` : shopBase],
      ['prices', 'Prices', shopBase],
      ['stats', 'Stats', activeSlug ? `${shopBase}/stats` : shopBase],
      ['more', 'More', activeSlug ? `${shopBase}/more` : shopBase],
    ];
    tabbar.innerHTML = tabs
      .map(
        ([key, label, href]) =>
          `<a href="${href}" data-tab="${key}"${key === active ? ' aria-current="page"' : ''}>${TAB_ICONS[key]}<span>${label}</span></a>`
      )
      .join('');
    tabbar.hidden = false;
    document.body.classList.add('has-tabbar');
  }

  // Counts for the Home summary. A failed read shows a dash instead of a wrong number.
  async function homeStats(shop) {
    const [orders, printing] = await Promise.allSettled([ownerApi.listOrders(shop.id), ownerApi.printStatus(shop.id)]);
    return {
      open: orders.status === 'fulfilled' ? orders.value.filter((order) => isOpenOrder(order.status)).length : null,
      agents: printing.status === 'fulfilled' && printing.value ? (printing.value.agents ?? []).length : null,
    };
  }

  // The Prices tab: the services editor, the features the shop offers and the cash rule.
  function pricesHtml(shop, services, editing, notice, error, catalog) {
    const rows = services
      .map((service) => {
        const bw = service.bw_price_paise === null ? '–' : formatPaise(service.bw_price_paise);
        const colour = service.colour_price_paise === null ? '–' : formatPaise(service.colour_price_paise);
        const hidden = service.is_active ? '' : ' <span class="muted small">(hidden from customers)</span>';
        return `
          <tr>
            <td>${escapeHtml(service.name)}${hidden}</td>
            <td>${escapeHtml(unitLabel(service.pricing_unit))}</td>
            <td class="num">${bw}</td>
            <td class="num">${colour}</td>
            <td><button type="button" class="link" data-edit="${escapeHtml(service.id)}">Edit</button></td>
          </tr>`;
      })
      .join('');

    const serviceTable = services.length
      ? `<div class="table-wrap">
           <table class="breakdown">
             <thead><tr><th>Service</th><th>Charged</th><th class="num">B&amp;W</th><th class="num">Colour</th><th></th></tr></thead>
             <tbody>${rows}</tbody>
           </table>
         </div>`
      : '<p class="muted">No services yet. Add one below.</p>';

    const selectedUnit = editing?.pricing_unit ?? 'per_side';
    const unitOptions = UNIT_OPTIONS.map(
      (option) =>
        `<option value="${option.value}"${option.value === selectedUnit ? ' selected' : ''}>${escapeHtml(option.label)}</option>`
    ).join('');

    return `
      <section class="card page-head">
        <p class="eyebrow">PRICES</p>
        <h1>${escapeHtml(shop.name)}</h1>
        <p class="${shop.is_open ? 'badge ok' : 'badge closed'}">${shop.is_open ? 'Open for orders' : 'Closed for orders'}. Open or close it on the More tab.</p>
        <p class="muted small">Changes apply to new orders. Existing orders keep their prices.</p>
        <p class="notice" data-notice>${escapeHtml(notice)}</p>
        <p class="error" data-error-top role="alert">${escapeHtml(error)}</p>
      </section>

      <section class="card">
        <h2>Services and prices</h2>
        ${passportNeedsService(shop, services) ? '<p class="banner" role="status">Passport photos is switched on, but customers cannot order it yet. Add a Passport photo sheet below with its price.</p>' : ''}
        ${serviceTable}
        <h3>${editing ? 'Edit service' : 'Add a service'}</h3>
        ${editing ? '' : '<p class="muted small">Quick start: <button type="button" class="link" data-preset="passport">Passport photo sheet</button> · <button type="button" class="link" data-preset="photo-4x6">Photo print 4 × 6 in</button>. Fill in the price yourself.</p>'}
        <form id="service-form" class="grid">
          <input type="hidden" name="serviceId" value="${escapeHtml(editing?.id ?? '')}" />
          <label>Service name
            <input name="name" maxlength="80" required value="${escapeHtml(editing?.name ?? '')}" />
          </label>
          <label>Charged
            <select name="pricingUnit">${unitOptions}</select>
          </label>
          <label>Black and white price in rupees (leave empty if not offered)
            <input name="bwPrice" inputmode="decimal" placeholder="for example 2 or 2.50"
                   value="${escapeHtml(paiseToRupeesInput(editing?.bw_price_paise))}" />
          </label>
          <label>Colour price in rupees (leave empty if not offered)
            <input name="colourPrice" inputmode="decimal" placeholder="for example 10"
                   value="${escapeHtml(paiseToRupeesInput(editing?.colour_price_paise))}" />
          </label>
          <label class="check">
            <input name="isActive" type="checkbox" ${editing?.is_active === false ? '' : 'checked'} />
            Show this service to customers
          </label>
          <button type="submit" data-label="${editing ? 'Save service' : 'Add service'}">
            ${editing ? 'Save service' : 'Add service'}
          </button>
          ${editing ? '<button type="button" class="link" data-action="cancel-edit">Cancel editing</button>' : ''}
          <p class="error" data-error role="alert"></p>
        </form>
      </section>

      ${featuresCard(shop, catalog)}

      ${cashPolicyCard(shop)}`;
  }

  // The More tab: shop status, the shop QR code, shop details, the UPI QR code, printing,
  // the account and sign out. Every control here uses the same handlers as before (bindManager).
  function moreHtml(user, shop, printing, notice, error) {
    const address = customerAddress(shop.slug);
    const slugPath = encodeURIComponent(shop.slug);
    const qrContent = address.problem
      ? `<p class="banner" role="alert">${escapeHtml(address.problem)} QR generation is disabled until a verified HTTPS customer URL is configured.</p>`
      : `<div class="qr-box">${qrSvg(address.url)}</div>
         <div class="qr-text">
           <p class="muted small">Print this code and place it at your counter. Customers scan it to open their page, upload files and place an order.</p>
           <button type="button" data-action="download-qr">Download QR as PNG</button>
         </div>`;
    const agents = printing?.agents ?? [];
    const printerLine = !printing
      ? 'Printing status is not available right now.'
      : agents.length
        ? `${agents.length} printing ${agents.length === 1 ? 'computer is' : 'computers are'} connected.`
        : 'No computer is connected for printing yet.';
    return `
      <section class="card page-head">
        <p class="eyebrow">MORE</p>
        <h1>${escapeHtml(shop.name)}</h1>
        <p class="${shop.is_open ? 'badge ok' : 'badge closed'}">
          ${shop.is_open ? 'Open for orders' : 'Closed. Customers can see prices but cannot order.'}
        </p>
        <p><button type="button" data-action="toggle-open" data-label="${shop.is_open ? 'Close shop' : 'Open shop'}">
          ${shop.is_open ? 'Close shop' : 'Open shop'}
        </button></p>
        <p class="notice" data-notice>${escapeHtml(notice)}</p>
        <p class="error" data-error-top role="alert">${escapeHtml(error)}</p>
      </section>

      <section class="card">
        <h2>Shop QR code</h2>
        <label>Customer page address
          <input readonly value="${escapeHtml(address.url)}" />
        </label>
        <div class="qr-row">${qrContent}</div>
      </section>

      <section class="card">
        <h2>Shop details</h2>
        <form id="details-form" class="grid">
          <label>Shop name
            <input name="name" maxlength="120" required value="${escapeHtml(shop.name)}" />
          </label>
          <label>Phone
            <input name="phone" type="tel" maxlength="20" value="${escapeHtml(shop.phone ?? '')}" />
          </label>
          <label>Address
            <input name="address" maxlength="200" value="${escapeHtml(shop.address ?? '')}" />
          </label>
          <button type="submit" data-label="Save details">Save details</button>
          <p class="error" data-error role="alert"></p>
        </form>
      </section>

      ${paymentQrCard(shop)}

      <section class="card">
        <h2>Printing computer</h2>
        <p class="muted small">${escapeHtml(printerLine)}</p>
        <p><a class="button secondary" href="#/owner/shop/${slugPath}/printer">Connect or check printing</a></p>
      </section>

      <section class="card">
        <h2>Account</h2>
        <p class="small"><span class="muted">Signed in as</span> <strong>${escapeHtml(user?.username ?? '')}</strong></p>
        <p><a class="button secondary" href="#/owner/security">Recovery codes</a></p>
        ${shop.role === 'owner' && licenceEnabled ? `<p><a class="button secondary" href="#/owner/shop/${slugPath}/licence">Licence status</a></p>` : ''}
        <p><button type="button" class="danger" data-action="signout">Sign out</button></p>
      </section>`;
  }

  // The printing computer page, reached from More. It uses the same pairing and revoke handlers as Orders.
  function printerPageHtml(shop, notice, error) {
    return `
      <section class="card page-head">
        <p class="small"><a href="#/owner/shop/${encodeURIComponent(shop.slug)}/more">← More</a></p>
        <p class="eyebrow">PRINTING</p>
        <h1>Printing computer</h1>
        <p class="muted small">Connect the computer attached to your printer. After you approve an order, its files print there automatically. An order counts as sent when the computer picks it up.</p>
        <p class="notice" data-notice>${escapeHtml(notice)}</p>
        <p class="error" data-error-top role="alert">${escapeHtml(error)}</p>
      </section>
      <section class="card">${printPanelHtml()}</section>
      <p><button type="button" class="secondary" data-action="refresh-printer">Refresh status</button></p>`;
  }

  function bindPrinterPage() {
    on('[data-print-action="pair"]', 'click', onPairPrinter);
    onAll('[data-print-action="revoke"]', 'click', onRevokePrinter);
    onAll('[data-agent-printer]', 'change', onAgentPrinterChange);
    onAll('[data-auto-print]', 'change', onAutoPrintChange);
    on('[data-action="refresh-printer"]', 'click', refreshPrinter);
  }

  async function refreshPrinter() {
    const printing = await readPrinterStatus(orderView.shop.id);
    orderView.printing = printing;
    renderOrders(printing ? {} : { error: 'Printing status is not available right now. Try again.' });
  }

  async function openPrinter(shop) {
    const nav = navigation;
    const printing = await readPrinterStatus(shop.id);
    if (nav !== navigation) return;
    orderView = { mode: 'printer', shop, orders: [], printing, showAll: false, jobsByItem: new Map(), pairing: null };
    renderOrders();
  }

  async function openMore(user, shop) {
    const nav = navigation;
    const printing = await readPrinterStatus(shop.id);
    if (nav !== navigation) return;
    managed = { view: 'more', user, shop, services: [], catalog: [], printing };
    renderMore();
  }

  function renderMore({ notice = '', error = '' } = {}) {
    const { user, shop, printing } = managed;
    show(moreHtml(user, shop, printing, notice, error));
    bindManager();
  }

  // ---------- navigation and shared helpers ----------

  function go(parts) {
    const hash = '#/owner' + parts.map((part) => `/${encodeURIComponent(part)}`).join('');
    if (window.location.hash === hash) {
      render(parts);
    } else {
      window.location.hash = hash;
    }
  }

  function show(html) {
    app.innerHTML = html;
  }

  function on(selector, eventName, handler) {
    app.querySelector(selector)?.addEventListener(eventName, handler);
  }

  function onAll(selector, eventName, handler) {
    app.querySelectorAll(selector).forEach((el) => el.addEventListener(eventName, handler));
  }

  function setError(form, message) {
    const el = form?.querySelector('[data-error]');
    if (el) el.textContent = message ?? '';
  }

  function setBusy(form, busy) {
    const button = form.querySelector('button[type="submit"]');
    if (!button) return;
    button.disabled = busy;
    button.textContent = busy ? 'Please wait…' : button.dataset.label;
  }

  function messageFor(err) {
    if (err instanceof TypeError) return CONNECTION_MESSAGE;
    if (err.status === 401) return 'Your session has ended. Sign in again to continue.';
    if (err.code === '23505') return 'That web address is already taken. Try a different one.';
    if (err.code === '23514' && /shops_slug_reserved/.test(err.message)) {
      return 'That web address is reserved. Choose another.';
    }
    const limit = shopLimitMessage(err);
    if (limit) return limit;
    if (err.code === '42501') return 'You do not have permission to do that.';
    if (err.code === '22023') {
      return 'That change is not allowed for this order. It may have changed since the page loaded. Refresh and try again.';
    }
    return err.message || 'Something went wrong. Please try again.';
  }

  // The address a QR code opens for this shop, plus a warning when customers could
  // not reach that address (for example a local test address).
  function customerAddress(slug) {
    const { base, problem } = publicBaseAddress(config, window.location);
    return { url: shopAddress(base, slug), problem };
  }

  async function signOut() {
    licencePages.close(); // no licence data is kept after sign-out, and a check still running is dropped
    await auth.signOut();
    go([]);
  }

  // ---------- entry point, called by app.js for every #/owner route ----------

  async function render(parts = []) {
    navigation += 1;
    liveOrders.stop(); // leaving a page ends its automatic refresh
    licencePages.close(); // leaving the licence page drops its data and any check still running
    current = parts;
    show('<p class="muted">Loading…</p>');
    const [page = '', value = '', section = ''] = parts;
    try {
      // Recovery codes of a new account or a reset are shown once, before anything else opens.
      const pending = auth.pendingCodes();
      if (pending) return renderRecoveryCodes({ ...pending, onDone: finishPendingCodes });
      const session = await auth.getSession();
      // Protected: every owner page needs a session. Signed-out screens show no tabs.
      if (!session) return renderSignIn(signInScreen(page));
      if (page === 'security') return renderSecurity(session.user);
      if (page === 'new') {
        setTabs('home');
        return renderNewShop();
      }
      if (page === 'shop' && value) return await renderShopManager(session.user, value, section);
      return await renderShopList(session.user);
    } catch (err) {
      return renderFailure(err);
    }
  }

  async function renderFailure(err) {
    if (err.status === 401) {
      await auth.signOut();
      return renderSignIn('signin', messageFor(err));
    }
    show(
      `<section class="card">
        <h1>Something went wrong</h1>
        <p class="error" role="alert">${escapeHtml(messageFor(err))}</p>
        <p><button type="button" data-action="retry">Try again</button></p>
      </section>`
    );
    on('[data-action="retry"]', 'click', () => render(current));
  }

  // ---------- sign in, registration, recovery codes (auth.js) ----------
  // An owner signs in with a username and password. A new owner picks a username and password and
  // accepts the Terms and Privacy Policy. Ten recovery codes are shown once; a forgotten password is
  // reset with one of them. Email is not used anywhere in this flow. Customers never reach these screens.

  // The side screens of sign in have their own addresses, so Back (on Android and in the browser)
  // returns to sign in instead of leaving the app.
  const SIGN_IN_SCREENS = ['register', 'forgot', 'claim'];
  // Set just before a jump to the Security page, so that page can say what happened. Shown once.
  let securityNotice = '';

  function signInScreen(page) {
    return SIGN_IN_SCREENS.includes(page) ? page : 'signin';
  }

  function goAuth(mode) {
    const hash = mode === 'signin' ? '#/owner' : `#/owner/${mode}`;
    if (window.location.hash === hash) renderSignIn(mode);
    else window.location.hash = hash;
  }

  function renderSignIn(mode = 'signin', notice = '') {
    setTabs(null);
    if (mode === 'register') return renderRegister(notice);
    if (mode === 'forgot') return renderForgot(notice);
    if (mode === 'claim') return renderClaim(notice);
    return renderSignInForm(notice);
  }

  // A password box with a Show / Hide button. The button only changes the box type. The value stays on this page.
  function passwordField(name, label, autocomplete) {
    const id = `auth-${name}`;
    return `<div class="field">
        <label for="${id}">${escapeHtml(label)}</label>
        <span class="password-field">
          <input id="${id}" name="${name}" type="password" autocomplete="${autocomplete}" autocapitalize="none" spellcheck="false" />
          <button type="button" class="link" data-toggle-password="${id}" aria-pressed="false">Show</button>
        </span>
      </div>`;
  }

  function bindAuthChrome() {
    onAll('[data-switch]', 'click', (event) => goAuth(event.currentTarget.dataset.switch));
    onAll('[data-toggle-password]', 'click', togglePassword);
  }

  function togglePassword(event) {
    const button = event.currentTarget;
    const input = app.querySelector(`#${button.dataset.togglePassword}`);
    if (!input) return;
    const reveal = input.type === 'password';
    input.type = reveal ? 'text' : 'password';
    button.textContent = reveal ? 'Hide' : 'Show';
    button.setAttribute('aria-pressed', String(reveal));
  }

  // Redraws the live password checklist and the "passwords match" line from what is typed.
  function paintChecks(form) {
    const password = form.elements.password?.value ?? '';
    const username = normalizeUsername(form.elements.username?.value ?? '');
    const list = form.querySelector('[data-rules]');
    if (list) {
      list.innerHTML = passwordChecklist(password, username)
        .map(({ label, met }) => `<li class="${met ? 'met' : ''}"><span class="rule-mark" aria-hidden="true">${met ? '✓' : '○'}</span> ${escapeHtml(label)}</li>`)
        .join('');
    }
    const match = form.querySelector('[data-match]');
    if (match) {
      const confirm = form.elements.confirm?.value ?? '';
      if (confirm === '') match.textContent = '';
      else match.textContent = confirm === password ? 'The passwords match.' : 'The passwords do not match yet.';
    }
  }

  function clearPasswords(form) {
    for (const name of ['password', 'confirm', 'current']) {
      if (form.elements[name]) form.elements[name].value = '';
    }
  }

  function renderSignInForm(notice = '') {
    show(
      `<section class="card">
        <h1>Shop owner sign in</h1>
        <p class="muted small">Only shop owners sign in here. Customers do not need an account.</p>
        <form id="auth-form" class="grid" novalidate>
          <label>Username
            <input name="username" autocomplete="username" autocapitalize="none" spellcheck="false" maxlength="24" />
          </label>
          ${passwordField('password', 'Password', 'current-password')}
          <button type="submit" data-label="Sign in">Sign in</button>
          <p class="error" data-error role="alert">${escapeHtml(notice)}</p>
        </form>
        <p><button type="button" class="link" data-switch="forgot">Forgot password? Use a recovery code</button></p>
        <p><button type="button" class="link" data-switch="register">New owner? Create an account</button></p>
        <p><button type="button" class="link" data-switch="claim">Already have a shop with an email sign-in? Move it to a username</button></p>
      </section>`
    );
    on('#auth-form', 'submit', onSignInSubmit);
    bindAuthChrome();
  }

  async function onSignInSubmit(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const username = String(form.elements.username.value ?? '').trim();
    const password = form.elements.password.value;
    setError(form, '');
    if (username === '') return setError(form, 'Enter your username.');
    if (password === '') return setError(form, 'Enter your password.');
    setBusy(form, true);
    try {
      await auth.signIn(username, password);
      clearPasswords(form);
      go([]);
    } catch (err) {
      clearPasswords(form);
      setError(form, signInErrorMessage(err));
      setBusy(form, false);
    }
  }

  // Loads the current Terms and Privacy versions first. Sign-up cannot be sent without them.
  async function renderRegister(notice = '') {
    setTabs(null);
    show('<p class="muted">Loading…</p>');
    let policies;
    try {
      policies = await auth.policies();
    } catch (err) {
      show(
        `<section class="card">
          <h1>Create an owner account</h1>
          <p class="error" role="alert">${escapeHtml(signUpErrorMessage(err))}</p>
          <p><button type="button" data-action="retry-policies">Try again</button></p>
          <p><button type="button" class="link" data-switch="signin">Back to sign in</button></p>
        </section>`
      );
      on('[data-action="retry-policies"]', 'click', () => renderRegister(notice));
      bindAuthChrome();
      return;
    }
    show(
      `<section class="card">
        <h1>Create an owner account</h1>
        <p class="muted small">Only shop owners register here. Customers do not need an account. No email address is needed.</p>
        <form id="auth-form" class="grid" novalidate>
          <label>Username
            <input name="username" autocomplete="username" autocapitalize="none" spellcheck="false" maxlength="24" aria-describedby="username-hint" />
          </label>
          <p id="username-hint" class="muted small">3 to 24 characters: letters a to z, numbers and single underscores. Start with a letter. Usernames are not case sensitive.</p>
          ${passwordField('password', 'Password', 'new-password')}
          <ul class="checklist" data-rules aria-label="Password rules"></ul>
          ${passwordField('confirm', 'Confirm password', 'new-password')}
          <p class="small" data-match aria-live="polite"></p>
          <label class="check">
            <input type="checkbox" name="accept" />
            <span>I have read and accept the <a href="#/terms" target="_blank" rel="noopener">${escapeHtml(policies.terms.title)}</a> (version ${escapeHtml(policies.terms.version)}) and the <a href="#/privacy" target="_blank" rel="noopener">${escapeHtml(policies.privacy.title)}</a> (version ${escapeHtml(policies.privacy.version)}).</span>
          </label>
          <button type="submit" data-label="Create account">Create account</button>
          <p class="error" data-error role="alert">${escapeHtml(notice)}</p>
        </form>
        <p><button type="button" class="link" data-switch="signin">Already have an account? Sign in</button></p>
      </section>`
    );
    const form = app.querySelector('#auth-form');
    form.addEventListener('submit', (event) => onRegisterSubmit(event, policies));
    form.addEventListener('input', () => paintChecks(form));
    paintChecks(form);
    bindAuthChrome();
  }

  // For owners who signed in with an email before. QRquick gives each one a one-time claim code after checking who
  // they are. The shop, orders and services stay exactly as they are.
  async function renderClaim(notice = '') {
    setTabs(null);
    show('<p class="muted">Loading…</p>');
    let policies;
    try {
      policies = await auth.policies();
    } catch (err) {
      show(
        `<section class="card">
          <h1>Move your shop to a username</h1>
          <p class="error" role="alert">${escapeHtml(claimErrorMessage(err))}</p>
          <p><button type="button" data-action="retry-policies">Try again</button></p>
          <p><button type="button" class="link" data-switch="signin">Back to sign in</button></p>
        </section>`
      );
      on('[data-action="retry-policies"]', 'click', () => renderClaim(notice));
      bindAuthChrome();
      return;
    }
    show(
      `<section class="card">
        <h1>Move your shop to a username</h1>
        <p class="muted small">Use this if you signed in with an email address before. Ask QRquick for a claim code first. Your shop, services and orders stay exactly as they are. After this you sign in with the username and password you choose here, not the email.</p>
        <form id="auth-form" class="grid" novalidate>
          <label>Your old sign-in email
            <input name="email" type="email" autocomplete="email" autocapitalize="none" spellcheck="false" maxlength="254" />
          </label>
          <label>Claim code
            <input name="code" autocomplete="off" autocapitalize="characters" spellcheck="false" maxlength="30" placeholder="XXXX-XXXX-XXXX-XXXX" />
          </label>
          <label>New username
            <input name="username" autocomplete="username" autocapitalize="none" spellcheck="false" maxlength="24" aria-describedby="username-hint" />
          </label>
          <p id="username-hint" class="muted small">3 to 24 characters: letters a to z, numbers and single underscores. Start with a letter.</p>
          ${passwordField('password', 'New password', 'new-password')}
          <ul class="checklist" data-rules aria-label="Password rules"></ul>
          ${passwordField('confirm', 'Confirm new password', 'new-password')}
          <p class="small" data-match aria-live="polite"></p>
          <label class="check">
            <input type="checkbox" name="accept" />
            <span>I have read and accept the <a href="#/terms" target="_blank" rel="noopener">${escapeHtml(policies.terms.title)}</a> (version ${escapeHtml(policies.terms.version)}) and the <a href="#/privacy" target="_blank" rel="noopener">${escapeHtml(policies.privacy.title)}</a> (version ${escapeHtml(policies.privacy.version)}).</span>
          </label>
          <button type="submit" data-label="Move my shop">Move my shop</button>
          <p class="error" data-error role="alert">${escapeHtml(notice)}</p>
        </form>
        <p><button type="button" class="link" data-switch="signin">Back to sign in</button></p>
      </section>`
    );
    const form = app.querySelector('#auth-form');
    form.addEventListener('submit', (event) => onClaimSubmit(event, policies));
    form.addEventListener('input', () => paintChecks(form));
    paintChecks(form);
    bindAuthChrome();
  }

  async function onClaimSubmit(event, policies) {
    event.preventDefault();
    const form = event.currentTarget;
    const email = String(form.elements.email.value ?? '').trim();
    const code = normalizeRecoveryCode(form.elements.code.value);
    const name = checkUsername(form.elements.username.value);
    const password = form.elements.password.value;
    setError(form, '');
    if (!/^[^\s@]+@[^\s@]+$/.test(email)) return setError(form, 'Enter the email address you used to sign in before.');
    if (code === null) return setError(form, 'Enter the claim code. It has 16 letters and numbers, in four groups of four.');
    if (!name.ok) return setError(form, name.message);
    if (!checkPassword(password, name.username).ok) {
      return setError(form, 'Your password does not meet all the rules yet. The list above shows what is missing.');
    }
    if (password !== form.elements.confirm.value) {
      return setError(form, 'The passwords do not match. Type the same password in both boxes.');
    }
    if (!form.elements.accept.checked) return setError(form, 'Accept the Terms and the Privacy Policy to continue.');
    setBusy(form, true);
    try {
      await auth.claim({
        email,
        claimCode: code,
        username: name.username,
        password,
        accept: { terms: policies.terms.version, privacy: policies.privacy.version },
      });
      clearPasswords(form);
      go([]);
    } catch (err) {
      setError(form, claimErrorMessage(err));
      setBusy(form, false);
    }
  }

  async function onRegisterSubmit(event, policies) {
    event.preventDefault();
    const form = event.currentTarget;
    const name = checkUsername(form.elements.username.value);
    const password = form.elements.password.value;
    setError(form, '');
    if (!name.ok) return setError(form, name.message);
    if (!checkPassword(password, name.username).ok) {
      return setError(form, 'Your password does not meet all the rules yet. The list above shows what is missing.');
    }
    if (password !== form.elements.confirm.value) {
      return setError(form, 'The passwords do not match. Type the same password in both boxes.');
    }
    if (!form.elements.accept.checked) {
      return setError(form, 'Accept the Terms and the Privacy Policy to create an account.');
    }
    setBusy(form, true);
    try {
      await auth.signUp({
        username: name.username,
        password,
        accept: { terms: policies.terms.version, privacy: policies.privacy.version },
      });
      clearPasswords(form);
      // The recovery codes screen opens first (see render).
      go([]);
    } catch (err) {
      // The passwords stay in the boxes, so the owner only changes what the message asks for.
      setError(form, signUpErrorMessage(err));
      setBusy(form, false);
    }
  }

  function renderForgot(notice = '') {
    setTabs(null);
    show(
      `<section class="card">
        <h1>Reset your password</h1>
        <p class="muted small">Use one of the recovery codes you saved when you created the account or last made new codes. Each code works once. Other devices stay signed in for up to an hour after the reset.</p>
        <form id="auth-form" class="grid" novalidate>
          <label>Username
            <input name="username" autocomplete="username" autocapitalize="none" spellcheck="false" maxlength="24" />
          </label>
          <label>Recovery code
            <input name="code" autocomplete="off" autocapitalize="characters" spellcheck="false" maxlength="30" placeholder="XXXX-XXXX-XXXX-XXXX" />
          </label>
          <p class="muted small">Type the code with or without the dashes. Capital and small letters are the same.</p>
          ${passwordField('password', 'New password', 'new-password')}
          <ul class="checklist" data-rules aria-label="Password rules"></ul>
          ${passwordField('confirm', 'Confirm new password', 'new-password')}
          <p class="small" data-match aria-live="polite"></p>
          <button type="submit" data-label="Reset password">Reset password</button>
          <p class="error" data-error role="alert">${escapeHtml(notice)}</p>
        </form>
        <p class="muted small">No recovery code left, or none of them work? The password cannot be reset here. Ask QRquick for help.</p>
        <p><button type="button" class="link" data-switch="signin">Back to sign in</button></p>
      </section>`
    );
    const form = app.querySelector('#auth-form');
    form.addEventListener('submit', onForgotSubmit);
    form.addEventListener('input', () => paintChecks(form));
    paintChecks(form);
    bindAuthChrome();
  }

  async function onForgotSubmit(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const username = normalizeUsername(form.elements.username.value);
    const code = normalizeRecoveryCode(form.elements.code.value);
    const password = form.elements.password.value;
    setError(form, '');
    if (username === '') return setError(form, 'Enter your username.');
    if (code === null) return setError(form, 'Enter a recovery code. It has 16 letters and numbers, in four groups of four.');
    if (!checkPassword(password, username).ok) {
      return setError(form, 'Your new password does not meet all the rules yet. The list above shows what is missing.');
    }
    if (password !== form.elements.confirm.value) return setError(form, 'The new passwords do not match.');
    setBusy(form, true);
    try {
      await auth.resetPassword({ username, recoveryCode: code, newPassword: password });
      clearPasswords(form);
      go([]);
    } catch (err) {
      // The passwords stay in the boxes. A password the server refused is still the owner's to change.
      setError(form, resetErrorMessage(err));
      setBusy(form, false);
    }
  }

  // Shows recovery codes once. They are kept nowhere in the browser. onDone runs after the owner
  // confirms that they are saved.
  function renderRecoveryCodes({ purpose, username, recoveryCodes, onDone }) {
    setTabs(null);
    const intro =
      purpose === 'reset'
        ? 'Your password has been changed. Save these new recovery codes before you continue. The old codes no longer work.'
        : purpose === 'regenerate'
          ? 'These are your new recovery codes. The codes you had before no longer work. Save these before you leave this page.'
          : 'Your account is ready. Save these recovery codes before you continue. Each one can reset your password once if you forget it.';
    const warning =
      purpose === 'regenerate'
        ? 'Leaving this page hides these codes for good. You would then need to make a new set.'
        : 'Do not reload or leave this page before you save them. They are kept nowhere, so after a reload you would sign in and make a new set.';
    const text = recoveryCodesText(username, recoveryCodes);
    show(
      `<section class="card">
        <h1>Save your recovery codes</h1>
        <p>${escapeHtml(intro)}</p>
        <p class="banner" role="note">${escapeHtml(warning)}</p>
        <p class="muted small">Account: <strong>${escapeHtml(username)}</strong></p>
        <ol class="recovery-codes">
          ${recoveryCodes.map((code) => `<li><code>${escapeHtml(code)}</code></li>`).join('')}
        </ol>
        <p class="muted small">Keep them private. Anyone with one of these codes can reset this account's password. Only a scrambled form of each code is stored, so they cannot be shown again.</p>
        <p class="button-row">
          <button type="button" class="secondary" data-action="copy-codes">Copy codes</button>
          <button type="button" class="secondary" data-action="download-codes">Download as text</button>
        </p>
        <p class="error" data-error role="alert"></p>
        <label class="check">
          <input type="checkbox" data-saved />
          <span>I have saved these codes somewhere safe.</span>
        </label>
        <p><button type="button" data-action="codes-done" disabled data-label="Continue">Continue</button></p>
      </section>`
    );
    const done = app.querySelector('[data-action="codes-done"]');
    app.querySelector('[data-saved]').addEventListener('change', (event) => {
      done.disabled = !event.currentTarget.checked;
    });
    on('[data-action="copy-codes"]', 'click', async () => {
      try {
        await navigator.clipboard.writeText(text);
        setError(app, 'The codes are copied. Paste them somewhere safe.');
      } catch {
        setError(app, 'Could not copy from this screen. Select the codes and copy them by hand, or use Download as text.');
      }
    });
    on('[data-action="download-codes"]', 'click', () => {
      try {
        const url = URL.createObjectURL(new Blob([text], { type: 'text/plain' }));
        const link = document.createElement('a');
        link.href = url;
        link.download = `qrquick-recovery-codes-${username}.txt`;
        document.body.appendChild(link);
        link.click();
        link.remove();
        setTimeout(() => URL.revokeObjectURL(url), 1000);
      } catch {
        setError(app, 'Could not download the file. Select the codes and copy them by hand.');
      }
    });
    done.addEventListener('click', () => {
      done.disabled = true;
      onDone();
    });
  }

  // The owner has saved the codes of a new account or a reset. The server gave a session with
  // both, so the owner goes straight in. Without one, the owner signs in with the new password.
  async function finishPendingCodes() {
    const session = await auth.acknowledgeCodes();
    if (session) return go([]);
    return renderSignIn('signin', 'Sign in with your username and new password.');
  }

  function leaveRegeneratedCodes() {
    securityNotice = 'New recovery codes are saved. The old codes no longer work.';
    go(['security']);
  }

  // Signed in: make a new set of codes. The current password is needed, so a stolen open session alone is not enough.
  function renderSecurity(user) {
    setTabs('more');
    const notice = securityNotice;
    securityNotice = '';
    show(
      `<section class="card page-head">
        <p class="eyebrow">MORE</p>
        <h1>Recovery codes</h1>
        <p class="small"><span class="muted">Signed in as</span> <strong>${escapeHtml(user?.username ?? '')}</strong></p>
      </section>
      <section class="card">
        <h2>Make new recovery codes</h2>
        <p class="muted small">Recovery codes reset your password if you forget it. Making a new set stops every code you had before from working. Enter your current password to continue.</p>
        <form id="codes-form" class="grid" novalidate>
          ${passwordField('current', 'Current password', 'current-password')}
          <button type="submit" data-label="Make new codes">Make new codes</button>
          <p class="error" data-error role="alert"></p>
        </form>
      </section>
      <p class="notice" data-notice>${escapeHtml(notice)}</p>`
    );
    on('#codes-form', 'submit', onCodesSubmit);
    bindAuthChrome();
  }

  async function onCodesSubmit(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const password = form.elements.current.value;
    setError(form, '');
    if (password === '') return setError(form, 'Enter your current password.');
    setBusy(form, true);
    try {
      const made = await auth.regenerateCodes(password);
      clearPasswords(form);
      renderRecoveryCodes({
        purpose: 'regenerate',
        username: made.username,
        recoveryCodes: made.recoveryCodes,
        onDone: leaveRegeneratedCodes,
      });
    } catch (err) {
      clearPasswords(form);
      if (err.code === 'session_required') {
        await auth.signOut();
        return renderSignIn('signin', regenerateErrorMessage(err));
      }
      setError(form, regenerateErrorMessage(err));
      setBusy(form, false);
    }
  }

  async function renderShopList(user) {
    const shops = await ownerApi.listMyShops(user.id);
    const shop = shops.find((item) => item.slug === activeSlug) ?? shops[0] ?? null;
    setTabs('home', shop ? shop.slug : null);
    const stats = shop ? await homeStats(shop) : null;
    const items = shops
      .map(
        (item) => `
        <li class="owner-shop-card">
          <div class="between"><a href="#/owner/shop/${encodeURIComponent(item.slug)}"><strong>${escapeHtml(item.name)}</strong></a><span class="shop-status ${item.is_open ? 'is-open' : ''}">${item.is_open ? 'Open' : 'Closed'}</span></div>
          <span class="muted small">/${escapeHtml(item.slug)}</span>
          <div class="owner-shop-actions"><a class="button secondary" href="#/owner/shop/${encodeURIComponent(item.slug)}">Prices and shop</a><a href="#/owner/shop/${encodeURIComponent(item.slug)}/orders">View orders →</a></div>
        </li>`
      )
      .join('');

    show(
      `<section class="page-head">
        <p class="eyebrow">QRQUICK OWNER</p>
        <h1>Home</h1>
        <p class="muted">${shop ? `Today at ${escapeHtml(shop.name)}.` : 'Create your shop to start taking orders.'}</p>
      </section>
      <section class="stat-row" aria-label="Today at a glance">
        <article class="card stat"><span class="muted small">Needs you now</span><strong>${stats?.open ?? '—'}</strong><span class="muted small">open orders</span></article>
        <article class="card stat"><span class="muted small">Shop</span><strong>${shop ? (shop.is_open ? 'Open' : 'Closed') : '—'}</strong><span class="muted small">${shop ? escapeHtml(shop.name) : 'No shop yet'}</span></article>
        <article class="card stat"><span class="muted small">Printing computers</span><strong>${stats?.agents ?? '—'}</strong><span class="muted small">connected</span></article>
      </section>
      <section class="card owner-shops-section"><div class="between"><div><p class="eyebrow">YOUR SHOPS</p><h2>${shops.length > 1 ? 'Your shops' : 'Your shop'}</h2></div><a class="button" href="#/owner/new">+ Create a shop</a></div>
        ${shops.length ? `<ul class="list owner-shop-list">${items}</ul>` : '<div class="empty-state"><p class="muted">You do not have a shop yet.</p><a class="button" href="#/owner/new">Create your first shop</a></div>'}
      </section>`
    );
  }

  // ---------- create a shop ----------

  function renderNewShop() {
    show(
      `<section class="card">
        <h1>Create your shop</h1>
        <p class="muted small">You can change the name, phone, address, services and prices later.
           The web address cannot be changed after the shop is created.</p>
        <form id="shop-form" class="grid">
          <label>Shop name
            <input name="name" maxlength="120" required />
          </label>
          <label>Web address (letters, numbers and hyphens)
            <input name="slug" maxlength="40" autocapitalize="off" spellcheck="false" required />
          </label>
          <p id="slug-hint" class="hint muted"></p>
          <label>Phone (optional)
            <input name="phone" type="tel" maxlength="20" autocomplete="tel" />
          </label>
          <label>Address (optional)
            <input name="address" maxlength="200" autocomplete="street-address" />
          </label>
          <button type="submit" data-label="Create shop">Create shop</button>
          <p class="error" data-error role="alert"></p>
        </form>
        <p><button type="button" class="link" data-action="back">Back to your shops</button></p>
      </section>`
    );

    on('input[name="slug"]', 'input', (event) => {
      const slug = event.currentTarget.value.trim().toLowerCase();
      const hint = app.querySelector('#slug-hint');
      if (hint) hint.textContent = slug ? `Your shop page will be at ${customerAddress(slug).url}` : '';
    });
    on('#shop-form', 'submit', onCreateShop);
    on('[data-action="back"]', 'click', () => go([]));
  }

  async function onCreateShop(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const data = new FormData(form);
    setError(form, '');
    setBusy(form, true);
    try {
      const details = validateShopDetails({
        name: data.get('name'),
        phone: data.get('phone'),
        address: data.get('address'),
      });
      const slug = validateSlug(data.get('slug'));
      const shop = await ownerApi.createShop({ slug, ...details });
      go(['shop', shop.slug]);
    } catch (err) {
      setError(form, messageFor(err));
      setBusy(form, false);
    }
  }

  // ---------- one shop: details, open/closed, services ----------

  async function renderShopManager(user, slug, section = '') {
    const shops = await ownerApi.listMyShops(user.id);
    const shop = shops.find((item) => item.slug === slug);
    if (!shop) {
      setTabs('home', null);
      show(
        `<section class="card">
          <h1>Shop not found</h1>
          <p class="muted">Either this shop does not exist, or your account is not an owner of it.</p>
          <p><a href="#/owner">Back to your shops</a></p>
        </section>`
      );
      return;
    }
    if (section === 'orders') {
      setTabs('orders', shop.slug);
      return renderOrdersFor(shop);
    }
    if (section === 'stats') {
      setTabs('stats', shop.slug);
      return statsPages.open(shop);
    }
    if (section === 'licence' && licenceEnabled) {
      setTabs('more', shop.slug);
      return licencePages.open(shop);
    }
    if (section === 'more') {
      setTabs('more', shop.slug);
      return openMore(user, shop);
    }
    if (section === 'printer') {
      setTabs('more', shop.slug);
      return openPrinter(shop);
    }

    setTabs('prices', shop.slug);
    const [services, catalog] = await Promise.all([
      ownerApi.listServices(shop.id),
      ownerApi.listFeatureCatalog(),
    ]);
    managed = { view: 'prices', user, shop, services, catalog };
    renderManager();
  }

  function renderManager({ editingId = null, notice = '', error = '' } = {}) {
    if (managed.view === 'more') return renderMore({ notice, error });
    const { shop, services, catalog } = managed;
    const editing = services.find((service) => service.id === editingId) ?? null;
    show(pricesHtml(shop, services, editing, notice, error, catalog));
    bindManager();
  }



  // Yes/no switches for each feature. Customers only see the features that are on.
  function featuresCard(shop, catalog) {
    const items = catalog
      .map((feature) => {
        const on = shop.features?.[feature.key] === true;
        const note = feature.affects_orders ? ' <span class="muted small">(priced when customers order)</span>' : '';
        return `
          <label class="check">
            <input type="checkbox" name="feature" value="${escapeHtml(feature.key)}"${on ? ' checked' : ''} />
            <span>${escapeHtml(feature.label)}${note}</span>
          </label>`;
      })
      .join('');
    return `
      <section class="card">
        <h2>Printing features</h2>
        <p class="muted small">Tick what your shop offers. Customers see only the features that are ticked.
           Turning colour printing off does not remove your colour prices. It only stops customers choosing colour.</p>
        <form id="features-form" class="grid">
          <div class="feature-list">${items}</div>
          <button type="submit" data-label="Save features">Save features</button>
          <p class="error" data-error role="alert"></p>
        </form>
      </section>`;
  }

  // The payment QR is shown to customers on the shop page and after they order.
  function paymentQrCard(shop) {
    const current = shop.payment_qr_path
      ? `<img class="payment-qr-preview" alt="Your payment QR code"
              src="${escapeHtml(publicAssetUrl(config.supabaseUrl, shop.payment_qr_path))}" />
         <p><button type="button" class="link" data-action="remove-payment-qr">Remove payment QR</button></p>`
      : '<p class="muted">No payment QR yet.</p>';
    return `
      <section class="card">
        <h2>Payment QR code</h2>
        <p class="muted small">Upload the QR code from your UPI app or bank (PNG or JPEG, up to 2 MB).
           Customers see it on your page and after they place an order, so they can pay you.</p>
        ${current}
        <form id="payment-qr-form" class="grid">
          <label>${shop.payment_qr_path ? 'Replace with a new image' : 'Choose the image'}
            <input name="qr" type="file" accept="image/png,image/jpeg" required />
          </label>
          <button type="submit" data-label="Upload payment QR">Upload payment QR</button>
          <p class="error" data-error role="alert"></p>
        </form>
      </section>`;
  }

  function cashPolicyCard(shop) {
    return `<section class="card">
      <h2>Cash and order rules</h2>
      <form id="cash-policy-form" class="grid">
        <label>Cash is due
          <select name="cashTiming">
            <option value="counter"${shop.cash_payment_timing !== 'collection' ? ' selected' : ''}>At the counter before collection</option>
            <option value="collection"${shop.cash_payment_timing === 'collection' ? ' selected' : ''}>When the printed order is collected</option>
          </select>
        </label>
        <label>Minimum order amount in rupees
          <input name="minimumOrder" inputmode="decimal" placeholder="0 for no minimum"
                 value="${escapeHtml(paiseToRupeesInput(shop.minimum_order_paise ?? 0))}" />
        </label>
        <p class="muted small">These rules are enforced by the database and shown to customers before submission.</p>
        <button type="submit" data-label="Save cash rules">Save cash rules</button>
        <p class="error" data-error role="alert"></p>
      </form>
    </section>`;
  }

  function bindManager() {
    on('#details-form', 'submit', onSaveDetails);
    on('#features-form', 'submit', onSaveFeatures);
    on('#payment-qr-form', 'submit', onUploadPaymentQr);
    on('#cash-policy-form', 'submit', onSaveCashPolicy);
    on('[data-action="remove-payment-qr"]', 'click', onRemovePaymentQr);
    on('#service-form', 'submit', onSaveService);
    onAll('[data-preset]', 'click', applyPhotoPreset);
    on('[data-action="toggle-open"]', 'click', onToggleOpen);
    on('[data-action="cancel-edit"]', 'click', () => renderManager());
    onAll('[data-edit]', 'click', (event) => renderManager({ editingId: event.currentTarget.dataset.edit }));
    const pageAddress = app.querySelector('input[readonly]');
    pageAddress?.addEventListener('focus', () => pageAddress.select());
    on('[data-action="download-qr"]', 'click', () => downloadQr(managed.shop.slug));
    on('[data-action="signout"]', 'click', signOut);
  }

  // Saves the shop's QR code as a PNG for printing. It is drawn in the browser
  // from the same address shown on the page.
  function downloadQr(slug) {
    const { url, problem } = customerAddress(slug);
    if (problem) {
      renderManager({ error: `${problem} QR generation is disabled until a verified HTTPS customer URL is configured.` });
      return;
    }
    qrCanvas(url, 12).toBlob((blob) => {
      if (!blob) {
        renderManager({ error: 'The QR code could not be saved. Try again.' });
        return;
      }
      const objectUrl = URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = objectUrl;
      link.download = `qrquick-${slug}-qr.png`;
      document.body.append(link);
      link.click();
      link.remove();
      setTimeout(() => URL.revokeObjectURL(objectUrl), 1000);
    }, 'image/png');
  }

  async function onSaveDetails(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const data = new FormData(form);
    setError(form, '');
    setBusy(form, true);
    try {
      const details = validateShopDetails({
        name: data.get('name'),
        phone: data.get('phone'),
        address: data.get('address'),
      });
      const updated = await ownerApi.updateShop(managed.shop.id, details);
      managed.shop = { ...managed.shop, ...updated };
      renderManager({ notice: 'Shop details saved.' });
    } catch (err) {
      setError(form, messageFor(err));
      setBusy(form, false);
    }
  }

  async function onSaveCashPolicy(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const data = new FormData(form);
    setError(form, '');
    setBusy(form, true);
    try {
      const fields = validateCashPolicy({ timing: data.get('cashTiming'), minimumRupees: data.get('minimumOrder') });
      const updated = await ownerApi.updateShop(managed.shop.id, fields);
      managed.shop = { ...managed.shop, ...updated };
      renderManager({ notice: 'Cash rules saved.' });
    } catch (err) {
      setError(form, messageFor(err));
      setBusy(form, false);
    }
  }

  // Fills the add-service form from a quick-start preset. The owner still sets the price and saves.
  function applyPhotoPreset(event) {
    const preset = PHOTO_PRESETS[event.currentTarget.dataset.preset];
    const form = document.getElementById('service-form');
    if (!preset || !form) return;
    form.elements.name.value = preset.name;
    form.elements.pricingUnit.value = preset.pricingUnit;
    form.elements.bwPrice?.focus();
  }

  async function onSaveService(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const data = new FormData(form);
    const serviceId = String(data.get('serviceId') ?? '');
    setError(form, '');
    setBusy(form, true);
    try {
      const fields = validateService({
        name: data.get('name'),
        pricingUnit: data.get('pricingUnit'),
        bwPrice: data.get('bwPrice'),
        colourPrice: data.get('colourPrice'),
        isActive: data.get('isActive') === 'on',
      });
      if (serviceId) {
        await ownerApi.updateService(managed.shop.id, serviceId, fields);
      } else {
        await ownerApi.createService(managed.shop.id, fields);
      }
      managed.services = await ownerApi.listServices(managed.shop.id);
      renderManager({ notice: serviceId ? 'Service saved.' : 'Service added.' });
    } catch (err) {
      setError(form, messageFor(err));
      setBusy(form, false);
    }
  }

  async function onSaveFeatures(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const chosen = new Set(new FormData(form).getAll('feature'));
    const features = Object.fromEntries(managed.catalog.map((feature) => [feature.key, chosen.has(feature.key)]));
    setError(form, '');
    setBusy(form, true);
    try {
      const saved = await ownerApi.saveFeatures(managed.shop.id, features);
      managed.shop = { ...managed.shop, features: saved };
      const notice = passportNeedsService(managed.shop, managed.services)
        ? 'Features saved. Passport photos needs a priced service on the Prices tab before customers can order it.'
        : 'Features saved. Customers now see the updated list.';
      renderManager({ notice });
    } catch (err) {
      setError(form, messageFor(err));
      setBusy(form, false);
    }
  }

  async function onUploadPaymentQr(event) {
    event.preventDefault();
    const form = event.currentTarget;
    const file = new FormData(form).get('qr');
    setError(form, '');
    const problem = checkPaymentQrFile(file);
    if (problem) {
      setError(form, problem);
      return;
    }
    setBusy(form, true);
    try {
      const path = await ownerApi.uploadPaymentQr(managed.shop.id, file, managed.shop.payment_qr_path);
      managed.shop = { ...managed.shop, payment_qr_path: path };
      renderManager({ notice: 'Payment QR saved. Customers will see it on your page.' });
    } catch (err) {
      setError(form, messageFor(err));
      setBusy(form, false);
    }
  }

  async function onRemovePaymentQr(event) {
    if (!window.confirm('Remove the payment QR from your shop? Customers will no longer see it.')) return;
    event.currentTarget.disabled = true;
    try {
      await ownerApi.removePaymentQr(managed.shop.id, managed.shop.payment_qr_path);
      managed.shop = { ...managed.shop, payment_qr_path: null };
      renderManager({ notice: 'Payment QR removed.' });
    } catch (err) {
      renderManager({ error: messageFor(err) });
    }
  }

  async function onToggleOpen() {
    try {
      const updated = await ownerApi.updateShop(managed.shop.id, { is_open: !managed.shop.is_open });
      managed.shop = { ...managed.shop, is_open: updated.is_open };
      renderManager({
        notice: managed.shop.is_open
          ? 'Your shop is open. Customers can place orders.'
          : 'Your shop is closed. Customers cannot place orders.',
      });
    } catch (err) {
      renderManager({ error: messageFor(err) });
    }
  }

  // ---------- orders ----------

  // Reads the orders and the printer status. An automatic refresh skips the printer read while a
  // failed read is waiting to be retried (PRINTER_RETRY_MS), so a broken read is not repeated every
  // few seconds. Opening the page, an action and the Refresh button always ask. A skipped read
  // returns printing as undefined, and the last printer status stays on screen.
  async function loadOrderView(shopId, { manual = true } = {}) {
    const askPrinter = manual || printerRetryDue(printerRetryAt, Date.now());
    const [orders, printing] = await Promise.all([
      ownerApi.listOrders(shopId),
      askPrinter ? readPrinterStatus(shopId) : undefined,
    ]);
    return { orders, printing };
  }

  // If the printer status cannot load, the orders still show; printing is marked unavailable.
  function readPrinterStatus(shopId) {
    return ownerApi.printStatus(shopId).then(
      (status) => {
        printerRetryAt = 0;
        return status;
      },
      () => {
        printerRetryAt = Date.now() + PRINTER_RETRY_MS;
        return null;
      }
    );
  }

  async function renderOrdersFor(shop) {
    const nav = navigation;
    const { orders, printing } = await loadOrderView(shop.id);
    if (nav !== navigation) return; // the owner has left this page while it loaded
    orderView = { mode: 'orders', shop, orders, printing, showAll: false, jobsByItem: new Map(), pairing: null };
    liveState = 'live'; // a message from an earlier visit must not show on a fresh page
    renderOrders();
    liveOrders.start();
  }

  // Reloads the orders and the printer status together, so the job lines stay current.
  // Only the newest reply is kept, so a slow earlier reply cannot overwrite a newer one.
  async function reloadOrders(options) {
    const shopId = orderView.shop.id;
    const seq = ++loadSeq;
    const { orders, printing } = await loadOrderView(shopId, options);
    if (seq === loadSeq && orderView?.shop.id === shopId) {
      orderView.orders = orders;
      if (printing !== undefined) orderView.printing = printing; // undefined: the printer read was skipped
    }
  }

  // The data the automatic refresh and the Refresh button load. The same shop-scoped reads as before.
  async function refreshOrderData({ manual = true } = {}) {
    await reloadOrders({ manual });
    return { orders: orderView?.orders ?? [], printing: orderView?.printing ?? null };
  }

  // Automatic redraws pass keep: true. They show the last action message for up to a minute, so a poll
  // that brings new orders does not wipe out "Payment updated…". Any other redraw replaces it.
  function renderOrders({ notice = '', error = '', keep = false } = {}) {
    if (keep) {
      const kept = feedback && Date.now() - feedback.at < FEEDBACK_KEEP_MS ? feedback : null;
      feedback = kept;
      notice = kept?.notice ?? '';
      error = kept?.error ?? '';
    } else {
      feedback = notice || error ? { notice, error, at: Date.now() } : null;
    }
    if (orderView.mode === 'printer') {
      show(printerPageHtml(orderView.shop, notice, error));
      bindPrinterPage();
      return;
    }
    const { shop, orders, showAll } = orderView;
    orderView.jobsByItem = latestJobsByItem(orderView.printing?.jobs ?? []);
    const visible = showAll ? orders : orders.filter((order) => isOpenOrder(order.status));
    show(ordersHtml(shop, visible, orders.length, showAll, notice, error));
    bindOrders();
    // The automatic refresh compares against what is on screen, so it does not redraw the same data.
    liveOrders.remember({ orders, printing: orderView.printing });
  }

  function ordersHtml(shop, visible, total, showAll, notice, error) {
    let empty = '';
    if (!visible.length) {
      empty = total
        ? '<p class="muted">No open orders right now. Switch to all orders to see finished ones.</p>'
        : '<p class="muted">No orders yet. They appear here when customers place them.</p>';
    }
    return `
      <section class="card">
        <p class="small"><a href="#/owner/shop/${encodeURIComponent(shop.slug)}">← ${escapeHtml(shop.name)}</a></p>
        <div class="between">
          <h1>Orders</h1>
          <button type="button" class="link" data-action="refresh-orders">Refresh</button>
        </div>
        <p class="${liveState === 'live' ? 'muted' : 'error'} small" data-live-status>${escapeHtml(liveMessages[liveState])}</p>
        <p class="muted small">Page counts are what customers typed. Files are not uploaded yet, so check the
           count at the counter.</p>
        ${printPanelHtml()}
        <div class="segmented">
          <button type="button" class="${showAll ? '' : 'on'}" data-action="filter" data-all="false">Open orders</button>
          <button type="button" class="${showAll ? 'on' : ''}" data-action="filter" data-all="true">All orders</button>
        </div>
        <p class="notice" data-notice>${escapeHtml(notice)}</p>
        <p class="error" data-error-top role="alert">${escapeHtml(error)}</p>
        ${visible.length ? `<ul class="order-list">${visible.map(orderCard).join('')}</ul>` : empty}
      </section>`;
  }

  function orderCard(order) {
    const items = (order.order_items ?? [])
      .map((item) => {
        // Items from before file upload have no file, so they get no button.
        const file = item.file_id
          ? `<span class="file-line"><span class="muted small">${escapeHtml(item.file_name ?? 'File')}</span>` +
            `<button type="button" class="link" data-file-id="${escapeHtml(item.file_id)}" ` +
            `data-file-order="${escapeHtml(order.id)}">Download file</button></span>`
          : '';
        return `<li><span>${escapeHtml(describeOrderItem(item))}</span>` +
          `<span class="num">${formatPaise(item.amount_paise)}</span>${file}${jobLineHtml(order, item)}</li>`;
      })
      .join('');
    const sendButton = canSendToPrint(order, orderView.jobsByItem)
      ? `<button type="button" data-send-order="${escapeHtml(order.id)}" data-code="${escapeHtml(order.tracking_code)}">Send to printer</button>`
      : '';
    // "Start printing" is not offered here: Send to printer queues the files and starts printing.
    const buttons = nextOrderStatuses(order.status)
      .filter((status) => status !== 'printing')
      .map(
        (status) => `
        <button type="button" class="${isIrreversibleMove(status) ? 'danger' : ''}"
                data-order-id="${escapeHtml(order.id)}" data-next="${escapeHtml(status)}"
                data-code="${escapeHtml(order.tracking_code)}">${escapeHtml(orderActionLabel(status))}</button>`
      )
      .join('');
    const placed = new Date(order.created_at).toLocaleString('en-IN', { dateStyle: 'medium', timeStyle: 'short' });
    return `
      <li class="order">
        <div class="between">
          <span class="mono">${escapeHtml(order.tracking_code)}</span>
          <strong>${escapeHtml(ownerStatusLabel(order.status))}</strong>
        </div>
        <p class="muted small">${escapeHtml(placed)} · Total ${formatPaise(order.total_paise)}</p>
        <ul class="plain">${items}</ul>
        ${order.customer_note ? `<p class="note"><strong>Customer note:</strong> ${escapeHtml(order.customer_note)}</p>` : ''}
        ${paymentSection(order)}
        ${printedBeforeRefundHtml(order)}
        ${sendButton || buttons ? `<div class="actions">${sendButton}${buttons}</div>` : ''}
      </li>`;
  }

  // A refund cannot recall paper: say so when a job had already reached the printer.
  function printedBeforeRefundHtml(order) {
    const notice = refundedAfterPrintingNotice(order, orderView.printing?.jobs ?? []);
    return notice ? `<p class="note" role="status" data-refund-print-notice><strong>Check the printer.</strong> ${escapeHtml(notice)}</p>` : '';
  }

  // Payment line, payment buttons and (for cancelled or rejected orders) the reason.
  // The database checks every change, so these buttons only show what is allowed.
  function paymentSection(order) {
    const payButtons = nextPaymentActions(order)
      .map(
        (step) => `
        <button type="button" class="${step.danger ? 'danger' : ''}"
                data-pay-order="${escapeHtml(order.id)}" data-pay-action="${escapeHtml(step.action)}"
                data-pay-channel="${escapeHtml(step.channel ?? '')}" data-pay-code="${escapeHtml(order.tracking_code)}"
                data-pay-amount="${escapeHtml(String(order.total_paise))}">${escapeHtml(step.label)}</button>`
      )
      .join('');
    const stopped = order.status === 'cancelled' || order.status === 'rejected';
    const reasonOptions = CANCEL_REASONS.map(
      (reason) =>
        `<option value="${escapeHtml(reason)}"${reason === order.cancel_reason ? ' selected' : ''}>` +
        `${escapeHtml(cancelReasonLabel(reason))}</option>`
    ).join('');
    const reason = stopped
      ? `<label class="small">Reason
           <select data-reason-order="${escapeHtml(order.id)}" data-reason-code="${escapeHtml(order.tracking_code)}">
             <option value="">${order.cancel_reason ? 'Change the reason' : 'Choose a reason'}</option>
             ${reasonOptions}
           </select>
         </label>`
      : '';
    return `<p class="small"><strong>Payment:</strong> ${escapeHtml(paymentLabel(order))}</p>
      ${payButtons ? `<div class="actions">${payButtons}</div>` : ''}
      ${reason}`;
  }

  function bindOrders() {
    on('[data-action="refresh-orders"]', 'click', () => refreshOrders());
    onAll('[data-action="filter"]', 'click', (event) => {
      orderView.showAll = event.currentTarget.dataset.all === 'true';
      renderOrders();
    });
    onAll('[data-order-id]', 'click', onOrderAction);
    onAll('[data-file-id]', 'click', onFileLink);
    onAll('[data-pay-order]', 'click', onPaymentAction);
    onAll('[data-reason-order]', 'change', onReasonChange);
    on('[data-print-action="pair"]', 'click', onPairPrinter);
    onAll('[data-print-action="revoke"]', 'click', onRevokePrinter);
    onAll('[data-agent-printer]', 'change', onAgentPrinterChange);
    onAll('[data-auto-print]', 'change', onAutoPrintChange);
    onAll('[data-send-order]', 'click', onSendToPrint);
    onAll('[data-retry-job]', 'click', onRetryJob);
  }

  // Records a payment step, then reloads the orders so the page shows what the database holds.
  async function runOrderChange(change, notice) {
    try {
      await change();
      await reloadOrders();
      renderOrders({ notice });
    } catch (err) {
      try {
        await reloadOrders();
      } catch {
        // Keep the list on screen. The error below explains what failed.
      }
      renderOrders({ error: messageFor(err) });
    }
  }

  async function onPaymentAction(event) {
    const button = event.currentTarget;
    const { payOrder, payAction, payChannel, payCode, payAmount } = button.dataset;
    if (
      payAction === 'refund' &&
      !window.confirm(`Record a refund of ${formatPaise(Number(payAmount))} for order ${payCode}? This cannot be undone.`)
    ) {
      return;
    }
    button.disabled = true;
    await runOrderChange(
      () => ownerApi.setOrderPayment(payOrder, payAction, payChannel || null),
      `Payment updated for order ${payCode}.`
    );
  }

  async function onReasonChange(event) {
    const select = event.currentTarget;
    const reason = select.value;
    if (!reason) return;
    select.disabled = true;
    await runOrderChange(
      () => ownerApi.setCancelReason(select.dataset.reasonOrder, reason),
      `Reason saved for order ${select.dataset.reasonCode}.`
    );
  }

  // The Refresh button. It shares the automatic refresh's request, so the two never overlap.
  async function refreshOrders(notice = '') {
    try {
      await liveOrders.refresh({ manual: true });
      renderOrders({ notice });
    } catch (err) {
      renderOrders({ error: messageFor(err) });
    }
  }

  // Called after every automatic attempt. An expired session stops the refresh and asks the owner to sign in.
  function onLiveStatus(state, error) {
    if (state === 'live') liveState = 'live';
    else if (error?.status === 401) liveState = 'expired';
    else liveState = 'offline';
    if (liveState === 'expired') liveOrders.stop();
    const el = app.querySelector('[data-live-status]');
    if (el) {
      el.textContent = liveMessages[liveState];
      el.className = `${liveState === 'live' ? 'muted' : 'error'} small`;
    }
  }

  // Changes from the automatic refresh wait while the owner is using a menu in the list
  // (a printer or reason menu), so the menu does not close under them.
  function isFocusedListControl() {
    const el = document.activeElement;
    return Boolean(el && app.contains(el) && ['SELECT', 'INPUT', 'TEXTAREA'].includes(el.tagName));
  }

  async function onOrderAction(event) {
    const button = event.currentTarget;
    const { orderId, next: status, code } = button.dataset;
    if (isIrreversibleMove(status) && !window.confirm(`${orderActionLabel(status)} order ${code}? This cannot be undone.`)) {
      return;
    }
    button.disabled = true;
    try {
      await ownerApi.updateOrderStatus(orderView.shop.id, orderId, status);
      await reloadOrders();
      renderOrders({ notice: `Order ${code} is now ${ownerStatusLabel(status).toLowerCase()}.` });
    } catch (err) {
      try {
        await reloadOrders();
      } catch {
        // Keep the list on screen. The error below explains what failed.
      }
      renderOrders({ error: messageFor(err) });
    }
  }

  // ----- automatic printing -----

  // Sends a paid order's files to the printing computers. The notice says "sent", not
  // "printed": a page only prints when a computer picks the job up.
  async function onSendToPrint(event) {
    const button = event.currentTarget;
    const { sendOrder, code } = button.dataset;
    button.disabled = true;
    await runOrderChange(
      () => ownerApi.approveForPrint(sendOrder),
      `Order ${code} was sent to the printing computer. It prints when the computer picks it up.`
    );
  }

  // Printing again asks for a second confirmation when the page may already have come out.
  async function onRetryJob(event) {
    const button = event.currentTarget;
    const { retryJob, retryConfirm, retryWarning, code } = button.dataset;
    const mayHavePrinted = retryConfirm === 'true';
    if (mayHavePrinted && !window.confirm(`${retryWarning}\n\nPrint order ${code} again?`)) return;
    button.disabled = true;
    await runOrderChange(
      () => ownerApi.retryPrintJob(retryJob, mayHavePrinted),
      `Order ${code} was queued to print again.`
    );
  }

  async function onPairPrinter(event) {
    event.currentTarget.disabled = true;
    try {
      orderView.pairing = await ownerApi.createPrintPairing(orderView.shop.id);
      renderOrders();
    } catch (err) {
      renderOrders({ error: messageFor(err) });
    }
  }

  async function onRevokePrinter(event) {
    const { agentId, agentName } = event.currentTarget.dataset;
    if (!window.confirm(`Remove "${agentName}"? It stops printing until it is paired again.`)) return;
    await runOrderChange(() => ownerApi.revokePrintAgent(agentId), `"${agentName}" was removed.`);
  }

  async function onAgentPrinterChange(event) {
    const select = event.currentTarget;
    select.disabled = true;
    await runOrderChange(
      () => ownerApi.setAgentPrinter(select.dataset.agentPrinter, select.value || null),
      'The printer for that computer was saved.'
    );
  }

  // The switch that sends approved, paid orders to the printer without a press of Send to printer.
  // Off unless the owner turns it on. Turning it off does not cancel jobs already queued.
  function autoPrintHtml() {
    const enabled = orderView.shop?.auto_print_enabled === true;
    return `<label class="auto-print-switch">
        <input type="checkbox" data-auto-print${enabled ? ' checked' : ''} />
        <span>Send paid orders to the printer automatically</span>
      </label>
      <p class="muted small">${escapeHtml(autoPrintSummary(enabled))}</p>`;
  }

  async function onAutoPrintChange(event) {
    const input = event.currentTarget;
    const enabled = input.checked;
    input.disabled = true;
    await runOrderChange(async () => {
      const saved = await ownerApi.setAutoPrint(orderView.shop.id, enabled);
      orderView.shop.auto_print_enabled = saved?.auto_print_enabled === true;
    }, enabled
      ? 'Automatic sending is on for this shop.'
      : 'Automatic sending is off. Press Send to printer for each order.');
  }

  // The printing computers and the pairing box. Only the shop owner can pair, rename or remove them.
  function printPanelHtml() {
    const printing = orderView.printing;
    if (!printing) {
      return '<p class="muted small">Automatic printing status is not available right now.</p>';
    }
    const agents = printing.agents ?? [];
    const notice = printingNotice({ agents, jobs: printing.jobs ?? [] });
    const rows = agents.map((agent) => agentRowHtml(agent, printing.is_owner)).join('');
    const pairing = orderView.pairing;
    const pairingBox = pairing
      ? `<div class="notice" data-pairing>
           <p><strong>Pairing code: <span class="mono">${escapeHtml(pairing.code)}</span></strong>
              Valid until ${escapeHtml(new Date(pairing.expires_at).toLocaleTimeString('en-IN', { timeStyle: 'short' }))}. Use it once.</p>
           <p class="small">On the shop computer, open a terminal in the agent folder and run:</p>
           <p class="mono small">qrquick-print-agent pair ${escapeHtml(printAgentFunctionUrl(config.supabaseUrl))} ${escapeHtml(pairing.code)}</p>
         </div>`
      : '';
    return `
      <section class="print-panel">
        <strong>Printing computers</strong>
        ${notice ? `<p class="notice">${escapeHtml(notice)}</p>` : ''}
        ${rows || '<p class="muted small">No computer is connected for printing yet.</p>'}
        ${printing.is_owner ? autoPrintHtml() : ''}
        ${printing.is_owner
          ? '<div class="actions"><button type="button" data-print-action="pair">Connect a printing computer</button></div>'
          : ''}
        ${pairingBox}
      </section>`;
  }

  function agentRowHtml(agent, isOwner) {
    const options = (agent.printers ?? [])
      .map(
        (printer) =>
          `<option value="${escapeHtml(printer.name)}"${printer.name === agent.chosen_printer ? ' selected' : ''}>` +
          `${escapeHtml(printerOptionLabel(printer))}</option>`
      )
      .join('');
    const controls = isOwner
      ? `<label class="small">Printer
           <select data-agent-printer="${escapeHtml(agent.id)}">
             <option value="">Use this computer's default</option>
             ${options}
           </select>
         </label>
         <button type="button" class="link danger" data-print-action="revoke"
                 data-agent-id="${escapeHtml(agent.id)}" data-agent-name="${escapeHtml(agent.name)}">Remove</button>`
      : '';
    return `<div class="agent-row">
        <span><strong>${escapeHtml(agent.name)}</strong> · ${escapeHtml(agentStatusLabel(agent))}</span>
        ${controls}
      </div>`;
  }

  // The job status under one order item, with "Print again" when a retry is allowed.
  function jobLineHtml(order, item) {
    const job = orderView.jobsByItem.get(item.id);
    if (!job) return '';
    const failure = printFailureText(job);
    const retry = retryOptions(job);
    const again = retry
      ? `<button type="button" class="link" data-retry-job="${escapeHtml(job.id)}"
                 data-retry-confirm="${retry.confirmMayHavePrinted}" data-retry-warning="${escapeHtml(retry.warning)}"
                 data-code="${escapeHtml(order.tracking_code)}">Print again</button>`
      : '';
    return `<span class="job-line small">${escapeHtml(printJobLabel(job.status))}` +
      `${failure ? `: ${escapeHtml(failure)}` : ''} ${again}</span>`;
  }

  // Asks for a five-minute link to the file and opens it in a new tab.
  // The link is only made after the server confirms this owner's shop.
  async function onFileLink(event) {
    const button = event.currentTarget;
    const { fileId, fileOrder } = button.dataset;
    const label = button.textContent;
    button.disabled = true;
    button.textContent = 'Opening…';
    try {
      const link = await ownerApi.getFileLink(fileOrder, fileId);
      // Not noopener: the call returns null when the browser blocks the tab, which we need to know.
      const tab = window.open(link.url, '_blank');
      if (tab) {
        tab.opener = null;
      } else {
        renderOrders({ error: 'Your browser blocked the new tab. Allow pop-ups for this site and try again.' });
      }
    } catch (err) {
      renderOrders({ error: messageFor(err) });
    } finally {
      if (button.isConnected) {
        button.disabled = false;
        button.textContent = label;
      }
    }
  }

  return { render };
}
