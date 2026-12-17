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

function initHeroTitle() {
  const title = document.querySelector('#hero-title');
  if (!title) return;
  const floor = 22;

  function fit() {
    title.style.removeProperty('font-size');
    title.style.whiteSpace = 'nowrap';
    const base = parseFloat(getComputedStyle(title).fontSize);
    const scale = (title.clientWidth - 1) / title.scrollWidth;
    const size = Math.min(base, base * scale);
    title.style.fontSize = Math.max(floor, size) + 'px';
    // Below the readable floor the title has to wrap instead of shrinking into nothing.
    if (size < floor) title.style.whiteSpace = '';
  }

  if ('ResizeObserver' in window) new ResizeObserver(fit).observe(title.parentElement);
  else window.addEventListener('resize', fit);
  document.fonts?.ready.then(fit);
  fit();
}

function initHeroDemo() {
  const demo = document.querySelector('#hero-demo');
  if (!demo) return;
  const frame = demo.querySelector('.demo-window');
  const pages = [...demo.querySelectorAll('.demo-page')];
  const boundary = demo.querySelector('.demo-boundary');
  const modes = [...demo.querySelectorAll('[data-demo-mode]')];
  const position = demo.querySelector('.demo-position');
  const previous = demo.querySelector('.demo-prev');
  const next = demo.querySelector('.demo-next');
  const share = demo.querySelector('.demo-share');
  if (!pages.length) return;
  let mode = 'waterfall';
  let index = 0;
  let frameId = 0;

  function paint() {
    demo.dataset.mode = mode;
    demo.dataset.sheet = String(index + 1);
    for (const button of modes) {
      button.setAttribute('aria-checked', String(button.dataset.demoMode === mode));
    }
    const chapter = pages[index].dataset.chapter;
    pages.forEach((page, i) => {
      page.hidden = mode === 'gallery' ? i !== index : mode === 'continuous' && page.dataset.chapter !== chapter;
    });
    if (boundary) boundary.hidden = mode !== 'waterfall';
    const total = pages.filter(page => page.dataset.chapter === chapter).length;
    position.textContent = demo.dataset.progress
      .replace('{chapter}', chapter)
      .replace('{page}', pages[index].dataset.page)
      .replace('{total}', String(total));
    previous.disabled = index === 0 || (mode === 'continuous' && pages[index - 1].dataset.chapter !== chapter);
    next.disabled = index === pages.length - 1 || (mode === 'continuous' && pages[index + 1].dataset.chapter !== chapter);
  }

  function reveal(align = 'center') {
    if (mode === 'gallery') return;
    const box = pages[index].getBoundingClientRect();
    const top = frame.scrollTop + box.top - frame.getBoundingClientRect().top;
    const offset = align === 'start' ? 0 : box.height * .5 - frame.clientHeight / 2;
    frame.scrollTop = top + offset;
  }

  function show(target, align) {
    demo.dataset.touched = 'true';
    index = Math.max(0, Math.min(pages.length - 1, target));
    paint();
    reveal(align);
  }

  function track() {
    if (mode === 'gallery') return;
    const center = frame.getBoundingClientRect().top + frame.clientHeight / 2;
    let nearest = Infinity;
    let found = index;
    for (const [i, page] of pages.entries()) {
      if (page.hidden) continue;
      const box = page.getBoundingClientRect();
      const gap = Math.max(box.top - center, center - box.bottom, 0);
      if (gap < nearest) {
        nearest = gap;
        found = i;
      }
    }
    if (found !== index) {
      demo.dataset.touched = 'true';
      index = found;
      paint();
    }
  }

  frame.addEventListener('scroll', () => {
    if (!frameId) frameId = requestAnimationFrame(() => { frameId = 0; track(); });
  }, { passive: true });

  previous.addEventListener('click', () => show(index - 1, 'start'));
  next.addEventListener('click', () => show(index + 1, 'start'));
  for (const button of modes) {
    button.addEventListener('click', () => {
      mode = button.dataset.demoMode;
      show(index, mode === 'gallery' ? undefined : 'center');
    });
  }
  frame.addEventListener('keydown', event => {
    if (mode !== 'gallery' || !['ArrowLeft', 'ArrowRight'].includes(event.key)) return;
    event.preventDefault();
    show(index + (event.key === 'ArrowLeft' ? 1 : -1));
  });

  if (share) {
    share.addEventListener('click', async () => {
      const address = new URL(location.href);
      address.hash = '';
      address.searchParams.set('sheet', String(index + 1));
      address.searchParams.set('mode', mode);
      const label = share.querySelector('span');
      const original = label.textContent;
      let copied = false;
      try {
        await navigator.clipboard.writeText(address.href);
        copied = true;
      } catch {
        const field = document.createElement('textarea');
        field.value = address.href;
        field.setAttribute('readonly', '');
        field.style.cssText = 'position:fixed;top:0;left:0;opacity:0';
        document.body.append(field);
        field.select();
        copied = document.execCommand('copy');
        field.remove();
      }
      if (!copied) return;
      label.textContent = share.dataset.copied;
      setTimeout(() => { label.textContent = original; }, 1800);
    });
  }

  paint();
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

function initInstallRecommendation() {
  const platforms = document.querySelector('.platforms');
  if (!platforms) return;
  const agent = navigator.userAgent || '';
  const platform = (navigator.userAgentData?.platform || '').toLowerCase();
  const appleTouch = /mac/i.test(platform) && navigator.maxTouchPoints > 1;
  let key;
  if (/iphone|ipad|ipod/i.test(agent) || appleTouch) key = 'ios';
  else if (/harmony|openharmony/i.test(agent)) key = 'harmony';
  else if (/android/i.test(agent)) key = /tv|smart-?tv|box/i.test(agent) ? 'tv' : 'android';
  else if (/win/i.test(platform) || /windows/i.test(agent)) key = 'windows';
  else if (/mac/i.test(platform) || /macintosh/i.test(agent)) key = 'mac';
  else if (/linux|cros/i.test(platform) || /linux/i.test(agent)) key = 'linux';
  const target = key && platforms.querySelector(`[data-platform="${key}"]`);
  if (!target) return;
  target.open = true;
  target.dataset.recommended = 'true';
  target.querySelector('.platform-badge')?.removeAttribute('hidden');
  const direct = document.getElementById('direct-download');
  const suffix = {
    android: '-android.apk',
    harmony: '-harmonyos-arm64-unsigned.hap',
    ios: '.ipa',
    mac: '.dmg',
    windows: '-windows-installer.exe',
    tv: '-android-tv.apk'
  }[key];
  if (!direct || !suffix) return;
  fetch(direct.dataset.index, { cache: 'no-cache' })
    .then(response => (response.ok ? response.json() : null))
    .then(index => {
      const assets = index?.latest?.assets;
      if (!Array.isArray(assets)) return;
      const asset = assets.find(item => typeof item.name === 'string' && item.name.toLowerCase().endsWith(suffix));
      if (!asset?.browser_download_url) return;
      direct.href = asset.browser_download_url;
      const size = (asset.size / 1048576).toFixed(1);
      direct.textContent = direct.dataset.template.replace('{file}', `${asset.name} · ${size} MB`);
      direct.hidden = false;
    })
    .catch(() => {});
}

initReadingSettings();
initHeroTitle();
initHeroDemo();
initInstallRecommendation();
loadDeferredImages();
