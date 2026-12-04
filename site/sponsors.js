(() => {
  "use strict";
  const source = document.getElementById("sponsor-data");
  const disclosure = document.getElementById("collective-thanks");
  if (!disclosure || !source) return;
  const pinned = document.getElementById("pinned-names");
  const regular = document.getElementById("individual-names");
  const collective = document.getElementById("collective-names");
  const divider = document.getElementById("sponsor-divider");
  const input = document.getElementById("sponsor-search");
  const clear = document.getElementById("sponsor-search-clear");
  const status = document.getElementById("sponsor-search-status");
  const more = document.getElementById("sponsor-more");
  const collectiveMore = document.getElementById("collective-more");
  const individualEmpty = document.getElementById("individual-empty");
  const collectiveEmpty = document.getElementById("collective-empty");
  let catalog;
  try {
    catalog = JSON.parse(source.textContent);
    if (!Array.isArray(catalog.sections.individual) || !Array.isArray(catalog.sections.collective)) return;
  } catch { return; }
  const batchSize = 80;
  let individualMatches = [];
  let collectiveMatches = [];
  let individualRendered = 0;
  let collectiveRendered = 0;
  let searching = false;
  let openBeforeSearch = false;
  const normalize = (value) => value.toLowerCase();

  function nameItem(record) {
    const item = document.createElement("li");
    const text = record.emphasis === "bold" ? document.createElement("strong") : document.createTextNode(record.name);
    if (record.emphasis === "bold") text.textContent = record.name;
    item.append(text);
    return item;
  }

  function appendIndividual() {
    const end = Math.min(individualRendered + batchSize, individualMatches.length);
    const fragments = new Map([[pinned, document.createDocumentFragment()], [regular, document.createDocumentFragment()]]);
    for (; individualRendered < end; individualRendered++) {
      const record = individualMatches[individualRendered];
      const item = nameItem(record);
      const target = record.placement === "pinned" ? pinned : regular;
      fragments.get(target).append(item);
    }
    for (const [target, fragment] of fragments) target.append(fragment);
    divider.hidden = !(pinned.childElementCount && regular.childElementCount);
    more.hidden = individualRendered >= individualMatches.length;
  }

  function appendCollective() {
    if (!disclosure.open) return;
    const end = Math.min(collectiveRendered + batchSize, collectiveMatches.length);
    const fragment = document.createDocumentFragment();
    for (; collectiveRendered < end; collectiveRendered++) fragment.append(nameItem(collectiveMatches[collectiveRendered]));
    collective.append(fragment);
    collectiveMore.hidden = collectiveRendered >= collectiveMatches.length;
  }

  function showCollective() {
    if (disclosure.open && collectiveRendered === 0) appendCollective();
    if (!disclosure.open) {
      collective.replaceChildren();
      collectiveRendered = 0;
      collectiveMore.hidden = true;
    }
  }

  function filter() {
    const query = normalize(input.value.trim());
    const match = (records) => query ? records.filter((record) => normalize(record.name).includes(query)) : records;
    individualMatches = match(catalog.sections.individual);
    collectiveMatches = match(catalog.sections.collective);
    pinned.replaceChildren();
    regular.replaceChildren();
    collective.replaceChildren();
    individualRendered = 0;
    collectiveRendered = 0;
    clear.hidden = !input.value;
    const count = individualMatches.length + collectiveMatches.length;
    status.textContent = count
      ? status.dataset.count.replace("{count}", String(count))
      : query ? status.dataset.noResults : status.dataset.empty;
    for (const [element, matches] of [[individualEmpty, individualMatches], [collectiveEmpty, collectiveMatches]]) {
      element.hidden = matches.length > 0;
      element.textContent = query ? status.dataset.noResults : status.dataset.empty;
    }
    if (query && !searching) openBeforeSearch = disclosure.open;
    if (query) disclosure.open = collectiveMatches.length > 0;
    else if (searching) disclosure.open = openBeforeSearch;
    searching = Boolean(query);
    appendIndividual();
    showCollective();
  }

  disclosure.addEventListener("toggle", showCollective);
  input.addEventListener("input", filter);
  clear.addEventListener("click", () => {
    input.value = "";
    filter();
    input.focus();
  });
  more.addEventListener("click", appendIndividual);
  collectiveMore.addEventListener("click", appendCollective);
  document.querySelectorAll("[data-sponsor-time]").forEach((element) => {
    const value = new Date(element.dateTime);
    if (!Number.isNaN(value.getTime())) element.textContent = new Intl.DateTimeFormat(document.documentElement.lang, {dateStyle: "medium", timeStyle: "short"}).format(value);
  });
  filter();
  const fallback = document.getElementById("individual-fallback");
  fallback.hidden = true;
  fallback.replaceChildren();
  document.getElementById("individual-live").hidden = false;
  document.getElementById("collective-live").hidden = false;
  document.querySelector(".sponsor-search").hidden = false;
})();
