function initComicReader(reader) {
  const stage = reader.querySelector('.stage');
  const paper = reader.querySelector('.comic-paper');
  const focus = reader.querySelector('.focus-window');
  const marker = reader.querySelector('.atlas-marker');
  const previous = reader.querySelector('.previous');
  const advance = reader.querySelector('.advance');
  const advanceLabel = advance.querySelector('span');
  const advanceIcon = advance.querySelector('use');
  const wholePage = reader.querySelector('.whole-page');
  const wholeLabel = wholePage.querySelector('span');
  const current = reader.querySelector('#frame-current');
  const total = reader.querySelector('#frame-total');
  const caption = reader.querySelector('#frame-caption');
  const introCaption = caption.textContent;
  const panelUnit = total.textContent;
  const beginLabel = advanceLabel.textContent;
  const fullPageLabel = wholeLabel.textContent;
  const stageLabel = stage.getAttribute('aria-label');
  const pageWidth = Number(paper.getAttribute('width'));
  const pageHeight = Number(paper.getAttribute('height'));
  const page = { x: 0, y: 0, w: pageWidth, h: pageHeight };
  function readBox(value) {
    const [x, y, w, h] = value.split(/\s+/).map(Number);
    return { x, y, w, h };
  }
  const panels = Array.from(reader.querySelectorAll('.atlas-buttons [data-box]'), button => {
    const box = readBox(button.dataset.box);
    const hitBoxes = [box];
    if (button.dataset.extraHitBox) hitBoxes.push(readBox(button.dataset.extraHitBox));
    return { button, box, hitBoxes, caption: button.dataset.caption };
  });
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const query = new URLSearchParams(location.search);
  const requested = Number(query.get('panel'));
  let panelIndex = Number.isInteger(requested) && requested >= 1 && requested <= panels.length ? requested - 1 : -1;
  let mode = panelIndex >= 0 ? 'panel' : 'cover';
  if (query.get('view') === 'page') mode = 'whole';
  let width = 0;
  let height = 0;
  let displayed;
  let animation;
  let gesture;

  function placeOnMap(element, box) {
    element.style.left = `${100 * box.x / pageWidth}%`;
    element.style.top = `${100 * box.y / pageHeight}%`;
    element.style.width = `${100 * box.w / pageWidth}%`;
    element.style.height = `${100 * box.h / pageHeight}%`;
  }

  function targetView() {
    if (mode === 'cover') {
      // Adapt the newspaper's lower band around the berries and Flip's striped legs.
      const band = { x: 36, y: 1340, w: 2080, h: 932 };
      const scale = Math.max(width / band.w, height / band.h);
      const w = width / scale;
      const h = height / scale;
      const box = { x: band.x + (band.w - w) * 0.86, y: band.y + (band.h - h) * 0.54, w, h };
      return { x: box.x + w / 2, y: box.y + h / 2, scale, box, focus: 0, marker: 1 };
    }

    const box = mode === 'whole' ? page : panels[panelIndex].box;
    const inset = Math.min(18, width * 0.035, height * 0.035);
    const scale = Math.min((width - 2 * inset) / box.w, (height - 2 * inset) / box.h);
    // Keep the paper underneath the stage whenever it covers that axis.
    function center(point, extent, viewport) {
      const half = viewport / (2 * scale);
      return extent <= 2 * half ? extent / 2 : Math.max(half, Math.min(extent - half, point));
    }
    return {
      x: center(box.x + box.w / 2, pageWidth, width),
      y: center(box.y + box.h / 2, pageHeight, height),
      scale, box, focus: mode === 'panel' ? 1 : 0, marker: mode === 'panel' ? 1 : 0
    };
  }

  function paint(view) {
    displayed = view;
    const { scale, box } = view;
    const left = width / 2 - view.x * scale;
    const top = height / 2 - view.y * scale;
    paper.style.transform = `translate3d(${left}px, ${top}px, 0) scale(${scale})`;
    focus.style.left = `${left + box.x * scale}px`;
    focus.style.top = `${top + box.y * scale}px`;
    focus.style.width = `${box.w * scale}px`;
    focus.style.height = `${box.h * scale}px`;
    focus.style.opacity = view.focus;
    placeOnMap(marker, box);
    marker.style.opacity = view.marker;
  }

  function moveCamera(animate = true) {
    cancelAnimationFrame(animation);
    animation = undefined;
    if (!width || !height) return;
    const end = targetView();
    const start = displayed;
    if (!start || !animate || reducedMotion.matches) {
      paint(end);
      return;
    }
    const travel = Math.hypot((end.x - start.x) / width, (end.y - start.y) / height) *
      Math.min(start.scale, end.scale) + Math.abs(Math.log(end.scale / start.scale));
    const duration = Math.min(580, 235 + travel * 170);
    const started = performance.now();
    function tick(now) {
      const t = Math.min(1, Math.max(0, (now - started) / duration));
      if (t === 1) {
        animation = undefined;
        paint(end);
        return;
      }
      const ease = t * t * (3 - 2 * t);
      const mix = (a, b) => a + (b - a) * ease;
      paint({
        x: mix(start.x, end.x), y: mix(start.y, end.y),
        scale: start.scale * (end.scale / start.scale) ** ease,
        box: {
          x: mix(start.box.x, end.box.x), y: mix(start.box.y, end.box.y),
          w: mix(start.box.w, end.box.w), h: mix(start.box.h, end.box.h)
        },
        focus: mix(start.focus, end.focus), marker: mix(start.marker, end.marker)
      });
      animation = requestAnimationFrame(tick);
    }
    animation = requestAnimationFrame(tick);
  }

  function syncControls() {
    const reading = mode === 'panel';
    const whole = mode === 'whole';
    const last = panelIndex === panels.length - 1;
    reader.dataset.mode = mode;
    reader.dataset.panel = String(panelIndex + 1);
    if (reading) {
      current.textContent = String(panelIndex + 1).padStart(2, '0');
      total.textContent = `/ ${panels.length}`;
      caption.textContent = panels[panelIndex].caption;
    } else {
      current.textContent = panels.length;
      total.textContent = panelUnit;
      caption.textContent = whole ? caption.dataset.whole : introCaption;
    }
    let action = beginLabel;
    if (reading) action = last ? advance.dataset.again : advance.dataset.next;
    if (whole && panelIndex >= 0) action = advance.dataset.resume;
    advanceLabel.textContent = action;
    advanceIcon.setAttribute('href', reading && last ? '#i-back' : '#i-right');
    const backHadFocus = document.activeElement === previous;
    previous.disabled = !reading || panelIndex === 0;
    if (previous.disabled && backHadFocus) stage.focus({ preventScroll: true });
    wholePage.setAttribute('aria-pressed', String(whole));
    wholeLabel.textContent = whole ? wholePage.dataset.return : fullPageLabel;
    const instruction = whole ? stage.dataset.wholeHint : stage.dataset.panelHint;
    stage.setAttribute('aria-label', `${stageLabel} · ${instruction}`);
    panels.forEach(({ button }, i) => {
      if (reading && i === panelIndex) button.setAttribute('aria-current', 'step');
      else button.removeAttribute('aria-current');
    });
  }

  function setView(nextMode, nextIndex = panelIndex) {
    clearGesture();
    mode = nextMode;
    panelIndex = nextIndex;
    syncControls();
    moveCamera();
  }

  function step(direction) {
    if (direction < 0) {
      if (previous.disabled) return;
      setView('panel', panelIndex - 1);
    } else if (mode === 'whole' && panelIndex >= 0) {
      setView('panel');
    } else {
      setView('panel', (panelIndex + 1) % panels.length);
    }
  }

  function clearGesture() {
    if (!gesture) return;
    const id = gesture.id;
    gesture = undefined;
    stage.classList.remove('is-dragging');
    if (stage.hasPointerCapture(id)) stage.releasePointerCapture(id);
  }

  function cancelGesture() {
    if (!gesture) return;
    const resume = gesture.dragging || gesture.interrupted;
    clearGesture();
    if (resume) moveCamera();
  }

  function hitPanel(event) {
    const rect = stage.getBoundingClientRect();
    const x = displayed.x + (event.clientX - rect.left - stage.clientLeft - width / 2) / displayed.scale;
    const y = displayed.y + (event.clientY - rect.top - stage.clientTop - height / 2) / displayed.scale;
    return panels.findIndex(({ hitBoxes }) => hitBoxes.some(box =>
      x >= box.x && x < box.x + box.w && y >= box.y && y < box.y + box.h));
  }

  const tapSlop = 8;
  stage.addEventListener('pointerdown', event => {
    if (!event.isPrimary) {
      cancelGesture();
      return;
    }
    if (event.button !== 0 || !displayed || gesture) return;
    gesture = {
      id: event.pointerId, x: event.clientX, y: event.clientY, time: event.timeStamp,
      view: displayed, interrupted: animation !== undefined, dragging: false
    };
    cancelAnimationFrame(animation);
    animation = undefined;
    stage.setPointerCapture(event.pointerId);
  });
  stage.addEventListener('pointermove', event => {
    if (event.pointerId !== gesture?.id) return;
    const dx = event.clientX - gesture.x;
    const dy = event.clientY - gesture.y;
    if (!gesture.dragging) {
      if (Math.hypot(dx, dy) <= tapSlop) return;
      if (mode === 'whole' || Math.abs(dx) < Math.abs(dy) * 1.15) {
        cancelGesture();
        return;
      }
      gesture.dragging = true;
      stage.classList.add('is-dragging');
    }
    // Keep the artwork under the pointer, with resistance at the first panel.
    const offset = dx > 0 && previous.disabled ? dx * 0.2 : dx;
    paint({ ...gesture.view, x: gesture.view.x - offset / gesture.view.scale });
  });
  stage.addEventListener('pointerup', event => {
    if (event.pointerId !== gesture?.id) return;
    const dx = event.clientX - gesture.x;
    const dy = event.clientY - gesture.y;
    if (!gesture.dragging && mode === 'whole' && Math.hypot(dx, dy) <= tapSlop) {
      const index = hitPanel(event);
      if (index >= 0) {
        setView('panel', index);
        return;
      }
    }
    if (gesture.dragging && (dx < 0 || !previous.disabled)) {
      const distance = Math.abs(dx);
      const threshold = Math.min(72, Math.max(36, width * 0.12));
      const flick = distance >= 26 && distance / Math.max(1, event.timeStamp - gesture.time) > 0.55;
      if (distance >= threshold || flick) {
        step(dx < 0 ? 1 : -1);
        return;
      }
    }
    cancelGesture();
  });
  function pointerCancelled(event) {
    if (event.pointerId === gesture?.id) cancelGesture();
  }
  stage.addEventListener('pointercancel', pointerCancelled);
  stage.addEventListener('lostpointercapture', pointerCancelled);
  window.addEventListener('blur', cancelGesture);

  panels.forEach(({ button, box }, i) => {
    placeOnMap(button, box);
    button.addEventListener('click', () => setView('panel', i));
  });
  previous.addEventListener('click', () => step(-1));
  advance.addEventListener('click', () => step(1));
  wholePage.addEventListener('click', () => {
    if (mode !== 'whole') setView('whole');
    else setView(panelIndex < 0 ? 'cover' : 'panel');
  });
  reader.addEventListener('keydown', event => {
    if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
    if (event.key === 'Escape' && gesture) {
      cancelGesture();
      event.preventDefault();
      return;
    }
    if (event.key === 'ArrowRight' || event.key === 'ArrowLeft') {
      if (!event.target.closest('.stage, .whole-page, .transport-actions, .atlas-buttons')) return;
      event.preventDefault();
      step(event.key === 'ArrowRight' ? 1 : -1);
      if (event.target.closest('.atlas-buttons') && mode === 'panel') {
        panels[panelIndex].button.focus({ preventScroll: true });
      }
    }
  });
  stage.setAttribute('aria-keyshortcuts', 'ArrowLeft ArrowRight');
  stage.setAttribute('aria-describedby', caption.id);
  reader.classList.add('is-ready');
  syncControls();
  function resize() {
    if (stage.clientWidth === width && stage.clientHeight === height) return;
    clearGesture();
    width = stage.clientWidth;
    height = stage.clientHeight;
    moveCamera(false);
  }
  resize();
  if ('ResizeObserver' in window) new ResizeObserver(resize).observe(stage);
  else window.addEventListener('resize', resize);
  reducedMotion.addEventListener('change', () => {
    clearGesture();
    moveCamera(false);
  });
}

function initReadingSettings() {
  const bench = document.querySelector('.workbench');
  const slider = bench.querySelector('#dimmer');
  const value = bench.querySelector('#light-value');
  const percent = new Intl.NumberFormat(document.documentElement.lang, { style: 'percent' });
  function dim() {
    const brightness = slider.valueAsNumber / 100;
    bench.style.setProperty('--brightness', String(brightness));
    value.value = percent.format(brightness);
    slider.setAttribute('aria-valuetext', value.value);
  }
  dim();
  slider.addEventListener('input', dim);
  bench.querySelector('.brightness').hidden = false;
  const swap = bench.querySelector('.swap-order');
  const first = bench.querySelector('.strip-half.first');
  const second = bench.querySelector('.strip-half.second');
  function showOrder() {
    const reversed = swap.dataset.reversed === 'true';
    swap.hidden = !bench.querySelector('[value="split"]').checked;
    swap.querySelector('.order-value').textContent = reversed ? swap.dataset.swapped : swap.dataset.normal;
    first.setAttribute('aria-label', reversed ? first.dataset.left : first.dataset.right);
    second.setAttribute('aria-label', reversed ? first.dataset.right : first.dataset.left);
    bench.querySelector('.proof-view').scrollTop = 0;
  }
  bench.querySelector('.split-options').addEventListener('change', showOrder);
  swap.addEventListener('click', () => {
    swap.dataset.reversed = String(swap.dataset.reversed !== 'true');
    showOrder();
  });
  showOrder();
}

function loadDeferredImages() {
  const images = document.querySelectorAll('.deferred[data-src]');
  const load = image => {
    image.src = image.dataset.src;
    image.removeAttribute('data-src');
  };
  if (!('IntersectionObserver' in window)) {
    images.forEach(load);
    return;
  }
  const minVisible = 0.1;
  const observer = new IntersectionObserver(entries => {
    for (const { target, intersectionRatio } of entries) {
      if (intersectionRatio >= minVisible) {
        observer.unobserve(target);
        load(target);
      }
    }
  }, { threshold: minVisible });
  images.forEach(image => observer.observe(image));
}

initComicReader(document.querySelector('#web-reader'));
initReadingSettings();
loadDeferredImages();
