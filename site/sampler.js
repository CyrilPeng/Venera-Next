(() => {
  const query = new URLSearchParams(location.search);
  const narrow = matchMedia('(max-width: 700px)');
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  const mobile = document.querySelector('#mobile-trial');
  const viewer = document.querySelector('#image-viewer');
  let activeDialog;
  let opener;
  let afterClose;
  let waitingForBack = false;

  function closeDialog() {
    if (!activeDialog) return;
    activeDialog.close();
    activeDialog = null;
    document.documentElement.classList.remove('dialog-open');
    afterClose?.();
    opener?.focus({ preventScroll: true });
    waitingForBack = false;
  }

  function dismiss() {
    if (!activeDialog || waitingForBack) return;
    if (history.state?.siteDialog === activeDialog.id) {
      waitingForBack = true;
      history.back();
    } else closeDialog();
  }

  function openDialog(dialog, trigger, cleanup) {
    activeDialog = dialog;
    opener = trigger;
    afterClose = cleanup;
    dialog.showModal();
    dialog.querySelector('.dialog-close').focus({ preventScroll: true });
    document.documentElement.classList.add('dialog-open');
    history.pushState({ ...history.state, siteDialog: dialog.id }, '');
  }

  // Each opening owns one history entry, so the system Back action closes it.
  window.addEventListener('popstate', () => {
    if (activeDialog && history.state?.siteDialog !== activeDialog.id) closeDialog();
  });
  function clearStaleEntry() {
    if (activeDialog || !history.state?.siteDialog) return;
    const state = { ...history.state };
    delete state.siteDialog;
    history.replaceState(state, '');
  }
  window.addEventListener('pageshow', clearStaleEntry);
  window.addEventListener('popstate', clearStaleEntry);
  for (const dialog of [viewer, mobile]) {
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

  const sampler = document.querySelector('#sampler');
  const dock = document.querySelector('#sampler-dock');
  const controls = document.querySelector('#trial-controls');
  const windowEl = controls.querySelector('.trial-window');
  const pages = [...controls.querySelectorAll('.trial-page')];
  const radios = [...controls.querySelectorAll('[name="mode"]')];
  const hint = controls.querySelector('#mode-hint');
  const previous = controls.querySelector('.trial-prev');
  const next = controls.querySelector('.trial-next');
  const chapter = controls.querySelector('.chapter-step');
  const output = controls.querySelector('.position');
  const ticks = [...controls.querySelectorAll('.page-ticks i')];
  const original = sampler.querySelector('.sample-original');
  const poster = sampler.querySelector('.sampler-poster img');
  const launch = sampler.querySelector('.launch');
  const requested = Number(query.get('sheet'));
  let index = Number.isInteger(requested) && requested >= 1 && requested <= pages.length ? requested - 1 : 1;
  let mode = radios.find(radio => radio.value === query.get('mode'))?.value || 'waterfall';
  let nearBoundary = !query.has('sheet') && mode === 'waterfall';
  let fraction = .5;
  let scrollFrame;
  let renderedIndex, renderedMode;

  function updateProgress() {
    if (index === renderedIndex && mode === renderedMode) return;
    renderedIndex = index;
    renderedMode = mode;
    const page = pages[index];
    const currentChapter = page.dataset.chapter;
    const inChapter = pages.filter(item => item.dataset.chapter === currentChapter);
    const label = controls.dataset.progress.replace('{chapter}', currentChapter)
      .replace('{page}', page.dataset.page).replace('{total}', inChapter.length);
    if (output.value !== label) output.value = label;
    ticks.forEach((tick, i) => tick.classList.toggle('current', i === index));
    sampler.dataset.sheet = String(index + 1);
    sampler.dataset.mode = mode;
    launch.querySelector('.launch-mode').textContent = radios.find(radio => radio.value === mode).nextElementSibling.textContent.trim();
    const image = page.querySelector('img');
    original.href = image.src;
    original.dataset.alt = image.alt;
    if (poster.src !== image.src) { poster.src = image.src; poster.alt = image.alt; }
    previous.disabled = index === 0 || (mode === 'continuous' && page === inChapter[0]);
    next.disabled = index === pages.length - 1 || (mode === 'continuous' && page === inChapter.at(-1));
    chapter.hidden = mode !== 'continuous';
    chapter.textContent = currentChapter === '1' ? chapter.dataset.next : chapter.dataset.prev;
  }

  function readVisible() {
    if (mode === 'gallery' || !windowEl.clientHeight) return;
    const center = windowEl.getBoundingClientRect().top + windowEl.clientHeight / 2;
    let distance = Infinity;
    for (const [i, page] of pages.entries()) {
      if (page.hidden) continue;
      const rect = page.getBoundingClientRect();
      const gap = Math.max(rect.top - center, center - rect.bottom, 0);
      if (gap < distance) {
        distance = gap;
        index = i;
        fraction = Math.max(0, Math.min(1, (center - rect.top) / rect.height));
      }
    }
    updateProgress();
  }

  function positionPage() {
    if (!windowEl.clientHeight || mode === 'gallery') return;
    const page = pages[index];
    const pageTop = page.getBoundingClientRect().top - windowEl.getBoundingClientRect().top + windowEl.scrollTop;
    const offset = nearBoundary ? page.offsetHeight - windowEl.clientHeight + 12 :
      page.offsetHeight * fraction - windowEl.clientHeight / 2;
    windowEl.scrollTop = pageTop + offset;
    nearBoundary = false;
    readVisible();
  }

  function render() {
    controls.dataset.mode = mode;
    hint.textContent = hint.dataset[mode];
    radios.forEach(radio => { radio.checked = radio.value === mode; });
    pages.forEach((page, i) => {
      page.hidden = mode === 'gallery' ? i !== index :
        mode === 'continuous' && page.dataset.chapter !== pages[index].dataset.chapter;
    });
    controls.querySelector('.chapter-boundary').hidden = mode !== 'waterfall';
    previous.querySelector('use').setAttribute('href', mode === 'gallery' ? '#i-right' : '#i-down');
    next.querySelector('use').setAttribute('href', mode === 'gallery' ? '#i-left' : '#i-down');
    updateProgress();
    positionPage();
  }

  function moveTo(i) {
    const forward = i > index;
    index = i;
    nearBoundary = false;
    fraction = .5;
    render();
    if (mode === 'gallery' && !reduced.matches && pages[i].animate) {
      pages[i].animate([{ transform: 'translateX(' + (forward ? '-3%' : '3%') + ')', opacity: .8 }, { transform: 'none', opacity: 1 }],
        { duration: 170, easing: 'ease-out' });
    }
  }
  function step(forward) {
    if (!(forward ? next : previous).disabled) moveTo(index + (forward ? 1 : -1));
  }
  previous.addEventListener('click', () => step(false));
  next.addEventListener('click', () => step(true));
  chapter.addEventListener('click', () => moveTo(pages[index].dataset.chapter === '1' ? 2 : 1));
  controls.querySelector('.mode-picker').addEventListener('change', event => {
    readVisible();
    mode = event.target.value;
    render();
  });
  windowEl.addEventListener('scroll', () => {
    cancelAnimationFrame(scrollFrame);
    scrollFrame = requestAnimationFrame(readVisible);
  }, { passive: true });
  windowEl.addEventListener('keydown', event => {
    if (mode !== 'gallery' || event.altKey || event.ctrlKey || event.metaKey) return;
    if (event.key === 'ArrowLeft' || event.key === 'ArrowRight') {
      event.preventDefault();
      step(event.key === 'ArrowLeft');
    }
  });
  let touch;
  windowEl.addEventListener('pointerdown', event => {
    if (mode !== 'gallery' || !event.isPrimary || event.button) return;
    touch = { id: event.pointerId, x: event.clientX, y: event.clientY };
    windowEl.setPointerCapture(event.pointerId);
  });
  windowEl.addEventListener('pointerup', event => {
    if (touch?.id !== event.pointerId) return;
    const dx = event.clientX - touch.x, dy = event.clientY - touch.y;
    touch = null;
    if (Math.abs(dx) >= 32 && Math.abs(dx) > Math.abs(dy) * 1.25) step(dx > 0);
  });
  windowEl.addEventListener('pointercancel', () => { touch = null; });

  const supportsDialog = typeof mobile.showModal === 'function';
  function adapt() {
    const detached = narrow.matches && supportsDialog;
    if (!detached && mobile.open) dismiss();
    sampler.classList.toggle('pocket', detached);
    launch.hidden = !detached;
    controls.hidden = detached && !mobile.open;
    if (!controls.hidden) positionPage();
  }
  launch.addEventListener('click', () => {
    mobile.append(controls);
    controls.hidden = false;
    openDialog(mobile, launch, () => {
      dock.append(controls);
      adapt();
    });
    positionPage();
  });
  narrow.addEventListener('change', adapt);
  sampler.classList.add('interactive');
  render();
  adapt();
  if ('ResizeObserver' in window) new ResizeObserver(positionPage).observe(windowEl);

  const study = document.querySelector('#panels');
  if (query.has('panel') || query.get('view') === 'page' || location.hash === '#panels') study.open = true;
  if (study.open && !location.hash && !query.has('sheet')) study.scrollIntoView({ behavior: 'instant' });

  // Interpolate only the cover, between its measured position in the app capture
  // and the matching download thumbnail. The screenshot and link remain usable.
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
  function alignCover() {
    frame = 0;
    flying.hidden = true;
    if (reduced.matches || activeDialog || !sourcePicker.querySelector('[value="local"]').checked ||
        !shelf.complete || !shelf.naturalWidth) return;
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
  function scheduleCover() { if (!frame) frame = requestAnimationFrame(alignCover); }
  window.addEventListener('scroll', scheduleCover, { passive: true });
  window.addEventListener('resize', scheduleCover);
  window.addEventListener('pageshow', scheduleCover);
  document.addEventListener('toggle', scheduleCover, true);
  sourcePicker.addEventListener('change', scheduleCover);
  shelf.addEventListener('load', scheduleCover);
  reduced.addEventListener('change', scheduleCover);
  if ('ResizeObserver' in window) new ResizeObserver(scheduleCover).observe(document.body);
})();
