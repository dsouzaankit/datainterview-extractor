/*
  roadmap_page.js - reads the outline of every roadmap on /roadmaps ("My roadmaps").
  Injected by outlines.ps1 into the signed-in page. window.__DIRoadmap.start() (then poll()) clicks through each
  roadmap, each topic and its Learn / Practice tabs, and resolves to
    { roadmaps: [ { title, subtitle, label, pace, progress, next: {title, href},
                    topics: [ { name, steps, course: href, learn: {count, items}, practice: {count, items} } ] } ] }
  where each item is { num, title, label, href }. Nothing on the site is changed (no "Remove", no "Create").
*/
(() => {
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const txt = (e) => (e ? e.textContent.replace(/\s+/g, ' ').trim() : '');
  async function waitFor(fn, timeout = 15000, step = 200) {
    const t0 = Date.now();
    while (Date.now() - t0 < timeout) {
      try { const v = fn(); if (v) return v; } catch (_) {}
      await sleep(step);
    }
    return null;
  }
  const press = (el) => {
    el.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, pointerType: 'mouse' }));
    el.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
    el.dispatchEvent(new PointerEvent('pointerup', { bubbles: true, pointerType: 'mouse' }));
    el.dispatchEvent(new MouseEvent('mouseup', { bubbles: true }));
    el.click();
  };
  const leaves = (el) => [...el.querySelectorAll('*')].filter((e) => !e.children.length && txt(e)).map(txt);

  const roadmapButtons = () => [...document.querySelectorAll('nav[aria-label="Your roadmaps"] button')]
    .filter((b) => !/create a roadmap/i.test([b.getAttribute('aria-label'), b.getAttribute('title'), txt(b)].join(' ')));
  const summary = () => document.querySelector('[aria-label="Roadmap summary"]');
  const topicButtons = () => [...document.querySelectorAll('nav[aria-label="Roadmap topics"] button')];
  const region = (name) => [...document.querySelectorAll('section[aria-label], [role=region][aria-label]')]
    .find((r) => r.getAttribute('aria-label') === name);

  // "General · Interview prep · Senior+ · 2 weeks" -> "2 weeks"
  const lengthOf = (s) => (String(s || '').split('·').pop() || '').trim();

  function readSummary() {
    const s = summary();
    if (!s) return null;
    const h = s.querySelector('h1,h2,h3');
    const lines = s.innerText.split('\n').map((x) => x.trim()).filter(Boolean);
    const subtitle = lines.find((l) => l.includes('·') && !/^remove /i.test(l)) || '';
    const paceEl = [...s.querySelectorAll('*')].find((e) => /estimated pace/i.test(e.getAttribute('title') || '') || (!e.children.length && /estimated pace/i.test(txt(e))));
    const progress = lines.find((l) => /^\d+\s*\/\s*\d+\s+steps?$/i.test(l)) || '';
    const next = s.querySelector('a[href]');
    return {
      title: txt(h), subtitle,
      pace: paceEl ? (/estimated pace/i.test(paceEl.getAttribute('title') || '') ? paceEl.getAttribute('title') : txt(paceEl)).replace(/^estimated pace:\s*/i, '') : '',
      progress,
      next: next ? { title: next.getAttribute('title') || next.getAttribute('aria-label') || txt(next), href: next.getAttribute('href') } : null,
    };
  }

  function readItems(panel) {
    return [...panel.querySelectorAll('a[href]')]
      .filter((a) => leaves(a).some((l) => /^\d+$/.test(l)) || !/^\/courses\/[^/]+\/?$/.test(a.getAttribute('href')))  // not "Explore the course"
      .map((a) => {
      const ls = leaves(a);
      const num = ls.find((l) => /^\d+$/.test(l)) || '';
      const rest = ls.filter((l) => l !== num && !/^up next$/i.test(l));
      return { num, title: rest[0] || txt(a), label: rest.slice(1).join(' · '), href: a.getAttribute('href') };
    });
  }

  async function readTab(reg, which) {
    const tab = [...reg.querySelectorAll('[role=tab]')].find((t) => new RegExp('^' + which, 'i').test(txt(t)));
    if (!tab) return { count: 0, items: [] };
    if (tab.getAttribute('aria-selected') !== 'true') {
      press(tab);
      await waitFor(() => tab.getAttribute('aria-selected') === 'true', 5000);
    }
    const id = tab.getAttribute('aria-controls');
    const panel = await waitFor(() => (id && document.getElementById(id)) || reg.querySelector('[role=tabpanel]'), 5000);
    if (!panel) return { count: 0, items: [] };
    // wait until the list has settled (same hrefs twice)
    let last = null;
    for (let i = 0; i < 20; i++) {
      const sig = [...panel.querySelectorAll('a[href]')].map((a) => a.getAttribute('href')).join('|');
      if (sig && sig === last) break;
      last = sig; await sleep(250);
    }
    const m = txt(tab).match(/(\d+)\s*$/);
    const items = readItems(panel);
    return { count: m ? Number(m[1]) : items.length, items };
  }

  async function readTopics() {
    const topics = [];
    const n = topicButtons().length;
    for (let i = 0; i < n; i++) {
      const b = topicButtons()[i];
      const ls = leaves(b);
      const name = ls.find((l) => !/^\d+$/.test(l) && !/^\d+\s*\/\s*\d+$/.test(l)) || txt(b);   // skip "01" and "0/10"
      const steps = ls.find((l) => /steps? complete/i.test(l)) || ls.find((l) => /^\d+\s*\/\s*\d+$/.test(l)) || '';
      press(b);
      const reg = await waitFor(() => {
        const r = region(name);
        return r && r.querySelector('[role=tablist]') ? r : null;
      }, 10000);
      if (!reg) { topics.push({ name, steps, course: '', learn: { count: 0, items: [] }, practice: { count: 0, items: [] }, error: 'topic did not open' }); continue; }
      const full = [...reg.querySelectorAll('a[href]')].find((a) => /full course/i.test(txt(a)));
      const learn = await readTab(reg, 'Learn');
      const practice = await readTab(reg, 'Practice');
      topics.push({ name, steps, course: full ? full.getAttribute('href') : '', learn, practice });
    }
    return topics;
  }

  let status = 'idle';
  async function capture() {
    await waitFor(() => roadmapButtons().length && summary(), 20000);
    const buttons = roadmapButtons();
    const out = [];
    for (let i = 0; i < buttons.length; i++) {
      const b = roadmapButtons()[i];
      const label = b.getAttribute('aria-label') || b.getAttribute('title') || '';
      const title = txt(b.querySelector('*')) || txt(b);
      const want = lengthOf(label);
      status = `roadmap ${i + 1} of ${buttons.length}: ${title} · ${want}`;
      press(b);
      const ok = await waitFor(() => {
        const s = readSummary();
        return s && s.title === title && (!want || lengthOf(s.subtitle) === want) && topicButtons().length ? s : null;
      }, 15000);
      await sleep(500);
      const s = readSummary() || { title, subtitle: '', pace: '', progress: '', next: null };
      const rm = { ...s, label, error: ok ? '' : 'roadmap did not open', topics: ok ? await readTopics() : [] };
      out.push(rm);
    }
    if (buttons.length) press(roadmapButtons()[0]);                // back to the first, as the page opens
    return { capturedAt: new Date().toISOString(), roadmaps: out };
  }

  // start() runs capture() in the page and returns at once; poll() reports { done, status, result, error }
  let result = null, error = '', done = false;
  function start() {
    result = null; error = ''; done = false; status = 'starting';
    capture().then((r) => { result = r; }).catch((e) => { error = String(e && e.message || e); }).finally(() => { done = true; });
    return true;
  }
  const poll = () => ({ done, status, error, result: done ? result : null });
  window.__DIRoadmap = { capture, start, poll, readSummary, ready: () => !!(roadmapButtons().length && summary()) };
})();
