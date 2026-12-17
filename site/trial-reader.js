function initTrialReader(dialog, openDialog) {
  const triggers = [...document.querySelectorAll('[data-open-trial]')];
  const poster = triggers[0];
  if (!poster) return () => {};
  const stage = dialog.querySelector('.trial-window');
  const pages = [...stage.querySelectorAll('.trial-page')];
  const secondChapter = pages.findIndex(page => page.dataset.chapter !== pages[0].dataset.chapter);
  const divider = stage.querySelector('.chapter-boundary');
  const edges = [...stage.querySelectorAll('.chapter-edge')];
  const radios = [...dialog.querySelectorAll('[name="mode"]')];
  const hint = dialog.querySelector('#mode-hint');
  const chapterName = dialog.querySelector('.chapter-name');
  const position = dialog.querySelector('.position');
  const ticks = [...dialog.querySelectorAll('.page-ticks i')];
  const previous = dialog.querySelector('.trial-prev');
  const next = dialog.querySelector('.trial-next');
  const compare = dialog.querySelector('.compare-mode');
  const bookmarkKey = 'veneranext.site.spring-ticket';
  const url = new URL(location.href);
  let saved;
  try { saved = JSON.parse(sessionStorage.getItem(bookmarkKey)); } catch { /* The current visit still works. */ }
  const shared = url.searchParams.has('sheet') || url.searchParams.has('mode');
  const requestedMode = shared ? url.searchParams.get('mode') : saved?.mode;
  const requestedPage = Number(shared ? url.searchParams.get('sheet') : saved?.sheet);
  let mode = radios.find(r => r.value === requestedMode)?.value || 'waterfall';
  let index = requestedPage >= 1 && requestedPage <= pages.length && Number.isInteger(requestedPage) ? requestedPage - 1 : 1;
  const sameBookmark = saved?.mode === mode && saved.sheet === index + 1;
  let fraction = sameBookmark && Number.isFinite(saved.fraction) ? saved.fraction : .5;
  let startAtChapterEnd = !requestedPage && !sameBookmark && mode === 'waterfall';
  let offered = saved?.offered === true;
  let lastTop = 0;
  let userScrolling = false;
  let frame = 0;
  let stageWidth, stageHeight;
  let renderedPage, renderedMode;
  let pointer, pull;

  function readerUrl() {
    const address = new URL(location.href);
    address.hash = '';
    address.searchParams.delete('panel');
    address.searchParams.delete('view');
    address.searchParams.set('sheet', index + 1);
    address.searchParams.set('mode', mode);
    return address;
  }

  function remember() {
    if (!dialog.open) return;
    readVisible();
    try {
      sessionStorage.setItem(bookmarkKey, JSON.stringify({ sheet: index + 1, mode, fraction, offered }));
    } catch { /* Reading does not require browser storage. */ }
  }

  function updateProgress() {
    if (index === renderedPage && mode === renderedMode) return;
    renderedPage = index;
    renderedMode = mode;
    const page = pages[index].dataset;
    chapterName.textContent = chapterName.dataset.pattern.replace('{chapter}', page.chapter);
    position.value = dialog.dataset.progress.replace('{chapter}', page.chapter).replace('{page}', page.page)
      .replace('{total}', pages.filter(p => p.dataset.chapter === page.chapter).length);
    ticks.forEach((tick, i) => tick.classList.toggle('current', i === index));
    const focused = document.activeElement;
    previous.disabled = index === 0 || (mode === 'continuous' && pages[index - 1].dataset.chapter !== page.chapter);
    next.disabled = index === pages.length - 1 || (mode === 'continuous' && pages[index + 1].dataset.chapter !== page.chapter);
    if (mode !== 'waterfall' || page.chapter === '1') compare.hidden = true;
    if ((focused === previous && previous.disabled) || (focused === next && next.disabled) || (focused === compare && compare.hidden)) {
      stage.focus({ preventScroll: true });
    }
    const address = readerUrl();
    for (const trigger of triggers) if (trigger.tagName === 'A') trigger.href = address;
    if (history.state?.siteDialog === dialog.id) history.replaceState(history.state, '', address);
  }

  function offerComparison() {
    if (offered) return;
    offered = true;
    compare.hidden = false;
  }

  function readVisible(fromScroll = false) {
    if (!dialog.open || mode === 'gallery' || !stage.clientHeight) return;
    if (fromScroll && (stageWidth !== stage.clientWidth || stageHeight !== stage.clientHeight)) { resized(); return; }
    const center = stage.getBoundingClientRect().top + stage.clientHeight / 2;
    const oldChapter = pages[index].dataset.chapter;
    let nearest = Infinity;
    for (const [i, page] of pages.entries()) {
      if (page.hidden) continue;
      const box = page.getBoundingClientRect();
      const gap = Math.max(box.top - center, center - box.bottom, 0);
      if (gap < nearest) {
        nearest = gap;
        index = i;
        fraction = Math.min(1, Math.max(0, (center - box.top) / box.height));
      }
    }
    if (fromScroll && userScrolling && stage.scrollTop > lastTop && mode === 'waterfall' &&
        oldChapter === '1' && pages[index].dataset.chapter === '2') offerComparison();
    lastTop = stage.scrollTop;
    updateProgress();
  }

  function placePage(align = 'center') {
    userScrolling = false;
    stageWidth = stage.clientWidth;
    stageHeight = stage.clientHeight;
    if (!dialog.open || !stageHeight || mode === 'gallery') return;
    const box = pages[index].getBoundingClientRect();
    const pageTop = stage.scrollTop + box.top - stage.getBoundingClientRect().top;
    let offset = box.height * fraction - stageHeight / 2;
    if (align === 'start') offset = 0;
    if (align === 'end') offset = Math.max(box.height - stageHeight, (box.height - stageHeight) / 2);
    if (align === 'end' && mode === 'continuous') stage.scrollTop = stage.scrollHeight;
    else stage.scrollTop = pageTop + offset;
    readVisible();
  }

  function render(align) {
    cancelPull();
    pointer = null;
    dialog.dataset.mode = mode;
    radios.forEach(r => { r.checked = r.value === mode; });
    const chapter = pages[index].dataset.chapter;
    pages.forEach((p, i) => {
      p.hidden = mode === 'gallery' ? i !== index : mode === 'continuous' && p.dataset.chapter !== chapter;
    });
    divider.hidden = mode !== 'waterfall';
    for (const edge of edges) {
      const atNext = edge.dataset.direction === 'next';
      edge.hidden = mode !== 'continuous' || (atNext ? chapter !== '1' : chapter !== '2');
    }
    hint.textContent = edges.find(edge => !edge.hidden)?.dataset.hint ?? hint.dataset[mode];
    previous.querySelector('use').setAttribute('href', mode === 'gallery' ? '#i-right' : '#i-down');
    next.querySelector('use').setAttribute('href', mode === 'gallery' ? '#i-left' : '#i-down');
    updateProgress();
    placePage(align);
  }

  function step(forward) {
    if ((forward ? next : previous).disabled) return;
    const chapter = pages[index].dataset.chapter;
    index += forward ? 1 : -1;
    fraction = .5;
    if (mode === 'waterfall' && forward && pages[index].dataset.chapter !== chapter) offerComparison();
    render();
    if (mode === 'gallery' && !matchMedia('(prefers-reduced-motion: reduce)').matches && pages[index].animate) {
      pages[index].animate([{ transform: 'translateX(' + (forward ? '-3%' : '3%') + ')', opacity: .82 }, { transform: 'none', opacity: 1 }],
        { duration: 160, easing: 'ease-out' });
    }
  }
  previous.addEventListener('click', () => step(false));
  next.addEventListener('click', () => step(true));
  dialog.querySelector('.mode-picker').addEventListener('change', event => {
    readVisible();
    mode = event.target.value;
    render();
  });
  function chapterTurn(forward) {
    index = forward ? secondChapter : secondChapter - 1;
    stage.focus({ preventScroll: true });
    render(forward ? 'start' : 'end');
  }
  for (const edge of edges) {
    edge.querySelector('button').addEventListener('click', () => chapterTurn(edge.dataset.direction === 'next'));
  }
  compare.addEventListener('click', () => {
    mode = 'continuous';
    chapterTurn(false);
  });

  stage.addEventListener('wheel', () => { userScrolling = true; }, { passive: true });
  stage.addEventListener('scroll', () => {
    if (!frame) frame = requestAnimationFrame(() => { frame = 0; readVisible(true); });
  }, { passive: true });

  // Claim only a new outward touch at a chapter edge. Native scrolling and pinch zoom own all other gestures.
  function cancelPull() {
    if (!pull) return;
    stage.removeEventListener('touchmove', trackPull);
    pull.edge.removeAttribute('data-pulling');
    pull.edge.removeAttribute('data-armed');
    pull.edge.style.removeProperty('--pull');
    pull.cue.textContent = pull.cue.dataset.pull;
    pull = null;
  }
  function trackPull(event) {
    if (!pull || event.touches.length !== 1 || !event.cancelable) { cancelPull(); return; }
    const finger = event.touches[0];
    const dx = Math.abs(finger.clientX - pull.x);
    const distance = (pull.y - finger.clientY) * (pull.forward ? 1 : -1);
    if (!pull.active && (distance < 0 || dx > Math.max(4, distance))) { cancelPull(); return; }
    if (!distance && !pull.active) return;
    event.preventDefault();
    pull.active = true;
    pull.edge.setAttribute('data-pulling', '');
    pull.edge.style.setProperty('--pull', Math.min(1, Math.max(0, distance / pull.threshold)));
    const armed = distance >= pull.threshold;
    if (armed !== pull.armed) {
      pull.armed = armed;
      pull.edge.toggleAttribute('data-armed', armed);
      pull.cue.textContent = armed ? pull.cue.dataset.release : pull.cue.dataset.pull;
    }
  }
  dialog.addEventListener('touchstart', event => {
    cancelPull();
    if (event.touches.length !== 1) { pointer = null; return; }
    if (mode !== 'continuous' || !stage.contains(event.target)) return;
    const forward = pages[index].dataset.chapter === '1';
    const atEdge = forward ? stage.scrollHeight - stage.clientHeight - stage.scrollTop <= 2 : stage.scrollTop <= 2;
    if (!atEdge) return;
    const edge = edges.find(e => !e.hidden);
    const finger = event.touches[0];
    pull = { forward, edge, cue: edge.querySelector('.pull-cue'), id: finger.identifier, x: finger.clientX, y: finger.clientY,
      threshold: Math.min(160, Math.max(64, stage.clientHeight * .32)), active: false, armed: false };
    stage.addEventListener('touchmove', trackPull, { passive: false });
  }, { passive: true });
  stage.addEventListener('touchend', event => {
    if (!pull) return;
    const { forward, armed, id, y, threshold } = pull;
    const finger = event.changedTouches[0];
    const crossed = armed && !event.touches.length && finger.identifier === id && (y - finger.clientY) * (forward ? 1 : -1) >= threshold;
    cancelPull();
    if (crossed) chapterTurn(forward);
  }, { passive: true });
  stage.addEventListener('touchcancel', cancelPull);
  window.addEventListener('blur', cancelPull);

  function toggleTools() {
    readVisible();
    stage.focus({ preventScroll: true });
    dialog.classList.toggle('tools-hidden');
    placePage();
  }
  stage.addEventListener('pointerdown', event => {
    userScrolling = true;
    if (!event.isPrimary || event.button || event.target.closest('button')) { pointer = null; return; }
    pointer = { id: event.pointerId, x: event.clientX, y: event.clientY, moved: false };
    if (mode === 'gallery') stage.setPointerCapture(event.pointerId);
  });
  stage.addEventListener('pointermove', event => {
    if (pointer?.id === event.pointerId && Math.hypot(event.clientX - pointer.x, event.clientY - pointer.y) > 8) pointer.moved = true;
  });
  stage.addEventListener('pointerup', event => {
    if (pointer?.id !== event.pointerId) return;
    const dx = event.clientX - pointer.x, dy = event.clientY - pointer.y;
    const tap = !pointer.moved && Math.hypot(dx, dy) <= 8;
    pointer = null;
    if (mode === 'gallery' && Math.abs(dx) >= 32 && Math.abs(dx) > Math.abs(dy) * 1.25) { step(dx > 0); return; }
    const rect = stage.getBoundingClientRect();
    if (tap && Math.abs(event.clientX - rect.left - rect.width / 2) < rect.width * .25 &&
        Math.abs(event.clientY - rect.top - rect.height / 2) < rect.height * .35) toggleTools();
  });
  stage.addEventListener('pointercancel', () => { pointer = null; });
  dialog.addEventListener('keydown', event => {
    if (event.altKey || event.ctrlKey || event.metaKey) return;
    if (event.key.toLowerCase() === 'h' || (event.key === 'Enter' && event.target === stage)) {
      event.preventDefault();
      toggleTools();
    } else if (event.key === 'Tab' && dialog.classList.contains('tools-hidden')) {
      toggleTools();
    } else if (mode === 'gallery' && !event.target.matches('input') && ['ArrowLeft', 'ArrowRight'].includes(event.key)) {
      event.preventDefault();
      step(event.key === 'ArrowLeft');
    } else if (event.target === stage) userScrolling = true;
  });

  function resized() {
    if (dialog.open && (stageWidth !== stage.clientWidth || stageHeight !== stage.clientHeight)) {
      cancelPull();
      placePage();
    }
  }
  if ('ResizeObserver' in window) new ResizeObserver(resized).observe(stage);
  else window.addEventListener('resize', resized);
  window.addEventListener('pagehide', remember);

  function openReader(restore = false) {
    dialog.classList.remove('tools-hidden');
    if (restore) {
      const current = new URLSearchParams(location.search);
      const page = Number(current.get('sheet')) - 1;
      if (Number.isInteger(page) && pages[page] && page !== index) { index = page; fraction = .5; }
      mode = radios.find(r => r.value === current.get('mode'))?.value || mode;
    } else {
      // Continue where the inline demo was left instead of jumping back to the chapter boundary.
      const demo = document.querySelector('#hero-demo');
      if (demo?.dataset.touched === 'true') {
        const page = Number(demo.dataset.sheet) - 1;
        if (Number.isInteger(page) && pages[page]) { index = page; fraction = .5; }
        mode = radios.find(r => r.value === demo.dataset.mode)?.value || mode;
        startAtChapterEnd = false;
      }
    }
    openDialog(dialog, poster, { focus: stage, url: readerUrl(), restore, cleanup() {
      remember();
      cancelPull();
      pointer = null;
      compare.hidden = true;
    } });
    render(startAtChapterEnd ? 'end' : 'center');
    startAtChapterEnd = false;
  }
  for (const trigger of triggers) {
    trigger.setAttribute('aria-haspopup', 'dialog');
    trigger.setAttribute('aria-controls', dialog.id);
    trigger.addEventListener('click', event => {
      if (event.button || event.altKey || event.metaKey || event.ctrlKey || event.shiftKey) return;
      event.preventDefault();
      openReader();
    });
  }
  return openReader;
}
