(() => {
  const query = new URLSearchParams(location.search);
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  const trial = document.querySelector('#trial-reader');
  const viewer = document.querySelector('#image-viewer');
  let activeDialog;
  let opener;
  let beforeClose;
  let homeScroll;
  let restoredTop;
  let waitingForBack = false;

  function closeDialog() {
    if (!activeDialog) return;
    beforeClose?.();
    activeDialog.close();
    activeDialog = null;
    document.documentElement.classList.remove('dialog-open');
    opener?.focus({ preventScroll: true });
    restoredTop = homeScroll.top;
    window.scrollTo({ ...homeScroll, behavior: 'instant' });
    measureScrollRange();
    waitingForBack = false;
  }

  function dismiss() {
    if (!activeDialog || waitingForBack) return;
    if (history.state?.siteDialog === activeDialog.id) {
      waitingForBack = true;
      history.back();
    } else closeDialog();
  }

  function openDialog(dialog, trigger, { focus, cleanup, url = location.href, restore = false } = {}) {
    activeDialog = dialog;
    opener = trigger;
    beforeClose = cleanup;
    homeScroll = { top: scrollY, left: scrollX };
    if (!restore) history.pushState({ ...history.state, siteDialog: dialog.id }, '', url);
    dialog.showModal();
    (focus || dialog.querySelector('.dialog-close')).focus({ preventScroll: true });
    document.documentElement.classList.add('dialog-open');
  }

  // Each opening owns one history entry, so the system Back action closes it.
  window.addEventListener('popstate', () => {
    if (activeDialog && history.state?.siteDialog !== activeDialog.id) closeDialog();
  });
  function clearStaleEntry() {
    if (activeDialog || !history.state?.siteDialog || history.state.siteDialog === trial.id) return;
    const state = { ...history.state };
    delete state.siteDialog;
    history.replaceState(state, '');
  }
  window.addEventListener('pageshow', clearStaleEntry);
  window.addEventListener('popstate', clearStaleEntry);
  for (const dialog of [viewer, trial]) {
    dialog.querySelector('.dialog-close').addEventListener('click', dismiss);
    dialog.addEventListener('cancel', event => { event.preventDefault(); dismiss(); });
    dialog.addEventListener('click', event => {
      if (event.target === dialog) {
        const r = dialog.getBoundingClientRect();
        if (event.clientX < r.left || event.clientX > r.right || event.clientY < r.top || event.clientY > r.bottom) dismiss();
      }
    });
  }

  const fullImage = viewer.querySelector('img');
  const canvas = viewer.querySelector('.image-canvas');
  const zoomButton = viewer.querySelector('.zoom-toggle');
  if (viewer.showModal) document.querySelectorAll('a[data-lightbox]').forEach(link => link.setAttribute('aria-haspopup', 'dialog'));
  function setZoom(enlarge) {
    const fit = fullImage.getBoundingClientRect();
    viewer.classList.toggle('enlarged', enlarge);
    if (enlarge) fullImage.style.width = Math.max(fullImage.naturalWidth, fit.width * 1.8) + 'px';
    else fullImage.style.removeProperty('width');
    zoomButton.setAttribute('aria-pressed', String(enlarge));
    zoomButton.querySelector('span').textContent = enlarge ? zoomButton.dataset.fit : zoomButton.dataset.zoom;
    canvas.scrollTo(0, 0);
  }
  zoomButton.addEventListener('click', () => setZoom(!viewer.classList.contains('enlarged')));
  canvas.addEventListener('click', event => {
    if (event.target === fullImage) setZoom(!viewer.classList.contains('enlarged'));
    else dismiss();
  });
  document.addEventListener('click', event => {
    const link = event.target.closest('a[data-lightbox]');
    if (!link || !viewer.showModal || event.button || event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return;
    event.preventDefault();
    fullImage.alt = link.dataset.alt || link.querySelector('img').alt;
    fullImage.src = link.href;
    viewer.querySelector('#image-caption').textContent = link.getAttribute('aria-label') || link.textContent.trim();
    setZoom(false);
    openDialog(viewer, link);
  });

  const study = document.querySelector('#panels');
  const panelLink = query.has('panel') || query.get('view') === 'page' || location.hash === '#panels';
  if (panelLink) study.open = true;
  if (study.open && !location.hash) study.scrollIntoView({ behavior: 'instant' });

  if (typeof trial.showModal === 'function') {
    const openReader = initTrialReader(trial, openDialog);
    const readerLink = query.has('sheet') || query.has('mode');
    if (readerLink && !panelLink && (!location.hash || location.hash === '#sampler')) {
      // A shared page needs a homepage entry underneath it; reloading an open reader already has one.
      const restore = history.state?.siteDialog === trial.id;
      if (!restore) {
        const home = new URL(location.href);
        home.searchParams.delete('sheet');
        home.searchParams.delete('mode');
        history.replaceState(history.state, '', home);
      }
      openReader(restore);
    }
    window.addEventListener('popstate', () => {
      if (!activeDialog && history.state?.siteDialog === trial.id) openReader(true);
    });
  }

  const reading = document.querySelector('#reading');
  const mast = document.querySelector('.site-header');
  const root = document.documentElement;
  let readingTop, entryStart, entryDistance;
  reading.classList.add('js-scroll');

  function measureScrollRange() {
    root.style.setProperty('--mast-height', mast.getBoundingClientRect().height + 'px');
    const height = root.clientHeight;
    readingTop = reading.getBoundingClientRect().top + scrollY;
    entryStart = Math.max(0, readingTop - height * .88);
    entryDistance = Math.max(1, readingTop - height * .06 - entryStart);
    scheduleScroll();
  }

  let touching = false;
  let scrollingByInput = false;
  let settleTimer;
  function settleIntro() {
    clearTimeout(settleTimer);
    if (touching || !scrollingByInput) return;
    scrollingByInput = false;
    const position = scrollY;
    const restored = restoredTop !== undefined && Math.abs(position - restoredTop) < 1;
    restoredTop = undefined;
    if (restored || reduced.matches || activeDialog || study.open || window.visualViewport?.scale > 1) return;
    // Taller layouts need room to reach the contents at the bottom of the cover.
    if (readingTop > window.innerHeight + 1 || position <= 1 || position >= readingTop - 1) return;
    window.scrollTo({ top: position < readingTop / 2 ? 0 : readingTop, behavior: 'smooth' });
  }

  // Some browsers expose scrollend but omit it for wheel scrolling.
  function scheduleSettle() {
    clearTimeout(settleTimer);
    if (scrollingByInput && !touching) settleTimer = setTimeout(settleIntro, 150);
  }
  function noteScrollInput() {
    scrollingByInput = true;
    scheduleSettle();
  }
  function trackTouches(event) {
    touching = event.touches.length > 0;
    scheduleSettle();
  }
  document.addEventListener('scrollend', settleIntro);
  window.addEventListener('scroll', scheduleSettle, { passive: true });
  window.addEventListener('wheel', noteScrollInput, { passive: true });
  window.addEventListener('touchmove', noteScrollInput, { passive: true });
  window.addEventListener('keydown', event => {
    if (event.defaultPrevented || event.altKey || event.ctrlKey || event.metaKey) return;
    if (['ArrowUp', 'ArrowDown', 'PageUp', 'PageDown', ' '].includes(event.key)) noteScrollInput();
  });
  window.addEventListener('hashchange', () => { scrollingByInput = false; });
  for (const event of ['touchstart', 'touchend', 'touchcancel']) {
    window.addEventListener(event, trackTouches, { passive: true });
  }

  const shelf = document.querySelector('.desktop-screen img');
  const dest = document.querySelector('.sample-art');
  const sourcePicker = document.querySelector('.sources');
  const flying = document.createElement('img');
  flying.className = 'moving-cover';
  flying.alt = '';
  flying.setAttribute('aria-hidden', 'true');
  flying.hidden = true;
  document.body.append(flying);
  let frame;
  function updateScroll() {
    frame = 0;
    flying.hidden = true;
    if (reduced.matches || activeDialog) return;
    const progress = Math.max(0, Math.min(1, (scrollY - entryStart) / entryDistance));
    const fold = String(1 - progress);
    if (reading.style.getPropertyValue('--reading-fold') !== fold) reading.style.setProperty('--reading-fold', fold);

    // Move the cover from the app screenshot to its matching download thumbnail.
    if (!sourcePicker.querySelector('[value="local"]').checked || !shelf.complete || !shelf.naturalWidth) return;
    const r = shelf.getBoundingClientRect();
    const end = dest.getBoundingClientRect();
    if (!end.width || !r.width || r.bottom < -innerHeight || end.top > innerHeight * 2) return;
    const [x, y, w, h] = shelf.dataset.cover.split(' ').map(Number);
    const start = { x: r.left + x * r.width, y: r.top + y * r.height, w: w * r.width, h: h * r.height };
    const travel = end.top - start.y;
    if (travel <= 0) return;
    const t = (innerHeight * .55 - start.y) / travel;
    if (t <= 0 || t >= 1) return;
    if (!flying.hasAttribute('src')) flying.src = dest.querySelector('img').dataset.src || dest.querySelector('img').src;
    const ease = t * t * (3 - 2 * t);
    const mix = (a, b) => a + (b - a) * ease;
    flying.style.opacity = String(Math.min(1, t * 9, (1 - t) * 9));
    flying.style.width = mix(start.w, end.width) + 'px';
    flying.style.height = mix(start.h, end.height) + 'px';
    flying.style.transform = 'translate3d(' + mix(start.x, end.left) + 'px,' + mix(start.y, end.top) + 'px,0)';
    flying.hidden = false;
  }
  function scheduleScroll() { if (!frame) frame = requestAnimationFrame(updateScroll); }
  window.addEventListener('scroll', scheduleScroll, { passive: true });
  window.addEventListener('resize', measureScrollRange);
  window.addEventListener('pageshow', measureScrollRange);
  document.addEventListener('toggle', measureScrollRange, true);
  sourcePicker.addEventListener('change', scheduleScroll);
  shelf.addEventListener('load', scheduleScroll);
  reduced.addEventListener('change', measureScrollRange);
  if ('ResizeObserver' in window) {
    const observer = new ResizeObserver(measureScrollRange);
    observer.observe(mast);
    observer.observe(document.body);
  }
  measureScrollRange();
})();
