(() => {
  "use strict";
  const tabs = document.querySelector(".sponsor-tabs");
  if (!tabs) return;
  const buttons = [...tabs.querySelectorAll('[role="tab"]')];
  const individual = document.getElementById("individual-panel");
  const collective = document.getElementById("collective-panel");
  const input = document.getElementById("sponsor-search");
  const clear = document.getElementById("sponsor-search-clear");
  const list = document.getElementById("collective-names");
  const status = document.getElementById("sponsor-search-status");
  const more = document.getElementById("sponsor-more");
  const source = document.getElementById("collective-sponsor-data");
  const batchSize = 80;
  let names;
  let matches = [];
  let rendered = 0;

  const normalize = (value) => value.toLowerCase();

  function appendBatch() {
    const end = Math.min(rendered + batchSize, matches.length);
    const fragment = document.createDocumentFragment();
    for (; rendered < end; rendered++) {
      const item = document.createElement("li");
      item.textContent = matches[rendered];
      fragment.append(item);
    }
    list.append(fragment);
    more.hidden = rendered >= matches.length;
  }

  function filter() {
    const query = normalize(input.value.trim());
    matches = query ? names.filter((name) => normalize(name).includes(query)) : names;
    list.replaceChildren();
    rendered = 0;
    clear.hidden = !input.value;
    status.textContent = matches.length
      ? status.dataset.count.replace("{count}", String(matches.length))
      : query ? status.dataset.noResults : status.dataset.empty;
    appendBatch();
  }

  function select(index, focus = false) {
    buttons.forEach((button, position) => {
      button.setAttribute("aria-selected", String(position === index));
      button.tabIndex = position === index ? 0 : -1;
    });
    individual.hidden = index !== 0;
    collective.hidden = index !== 1;
    if (index === 1 && !names) {
      // Do not parse or render the long list until its tab is opened.
      names = JSON.parse(source.textContent);
      filter();
    }
    if (focus) buttons[index].focus();
  }

  buttons.forEach((button, index) => {
    button.addEventListener("click", () => select(index));
    button.addEventListener("keydown", (event) => {
      let next;
      if (event.key === "ArrowRight" || event.key === "ArrowLeft") next = 1 - index;
      else if (event.key === "Home") next = 0;
      else if (event.key === "End") next = 1;
      else return;
      event.preventDefault();
      select(next, true);
    });
  });
  input.addEventListener("input", filter);
  clear.addEventListener("click", () => {
    input.value = "";
    filter();
    input.focus();
  });
  more.addEventListener("click", appendBatch);
  tabs.hidden = false;
})();
