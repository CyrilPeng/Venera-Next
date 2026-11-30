(() => {
  const picker = document.querySelector('.language-picker');
  const links = Array.from(picker.querySelectorAll('a[hreflang]'));
  const lang = document.documentElement.lang;
  const preference = 'veneranext.site.language';
  const address = new URL(location.href);

  // Only the unqualified Chinese entry point consults a previous explicit choice.
  try {
    if (lang === 'zh-Hans' && address.searchParams.get('lang') === lang) {
      localStorage.setItem(preference, lang);
      address.searchParams.delete('lang');
      history.replaceState(history.state, '', address);
    } else if (lang === 'zh-Hans' && performance.getEntriesByType('navigation')[0]?.type === 'navigate') {
      const saved = localStorage.getItem(preference);
      const alternative = links.find(link => link.hreflang === saved && saved !== lang);
      if (alternative) {
        const target = new URL(alternative.href);
        target.search = address.search;
        target.hash = address.hash;
        location.replace(target);
        return;
      }
    }
  } catch { /* Private browsers can disable storage. The language links still work. */ }

  function updateLinks() {
    const reader = document.querySelector('#web-reader');
    const sampler = document.querySelector('#sampler');
    const study = document.querySelector('#panels');
    for (const link of links) {
      const target = new URL(link.href);
      target.hash = location.hash;
      if (sampler?.dataset.sheet) {
        target.searchParams.set('sheet', sampler.dataset.sheet);
        target.searchParams.set('mode', sampler.dataset.mode);
      }
      if (study?.open && Number(reader.dataset.panel) > 0) target.searchParams.set('panel', reader.dataset.panel);
      else target.searchParams.delete('panel');
      if (study?.open && reader.dataset.mode === 'whole') target.searchParams.set('view', 'page');
      else target.searchParams.delete('view');
      if (study?.open && !target.hash) target.hash = 'panels';
      link.href = target.href;
    }
  }
  picker.addEventListener('toggle', () => { if (picker.open) updateLinks(); });
  window.addEventListener('hashchange', updateLinks);
  picker.addEventListener('click', event => {
    const link = event.target.closest('a[hreflang]');
    if (link && !event.ctrlKey && !event.metaKey && !event.shiftKey && !event.altKey) {
      updateLinks();
      try { localStorage.setItem(preference, link.hreflang); } catch { /* Storage is optional. */ }
    }
  });
  document.addEventListener('click', event => {
    if (picker.open && !picker.contains(event.target)) picker.open = false;
  });
  picker.addEventListener('keydown', event => {
    if (event.key === 'Escape' && picker.open) {
      picker.open = false;
      picker.querySelector('summary').focus();
    }
  });
})();
