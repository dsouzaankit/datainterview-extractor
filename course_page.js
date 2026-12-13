/*
 * course_page.js - page-side helpers for exporting DataInterview course lessons (Roadmaps).
 * run.ps1 injects this into each lesson page and calls window.__DICourse.* over the DevTools protocol.
 *
 *   links(slug)           lesson addresses in sidebar order, with their sidebar titles
 *   state(minChars)       {status: 'ok'|'gated'|'loading'|'wait', chars, h1} - has the lesson rendered?
 *   reveal()              clicks "Reveal" / "Show ... answer|solution" buttons; returns how many
 *   scrollThrough()       scrolls every content box to the bottom and back, so lazy blocks render (async)
 *   steps()               labels of a guided lesson's numbered step buttons (empty for article lessons)
 *   clickStep(i)          opens step i (0-based) of a guided lesson
 *   capture()             {title, html}: the lesson (or current step) as clean HTML for Markdown; a lesson video
 *                         becomes a link (video-only lessons hold little more than the video)
 *   stackSteps(htmls)     puts every step's HTML into the page, one after another, for a single PDF
 *   prepPrint(keepChrome) hides site chrome, wraps code, lets the lesson grow to full height, fits tables
 */
window.__DICourse = (() => {
  const GATE = 'Already a member';
  const REVEAL = /^(reveal|show\b.*\b(answer|solution))/i;
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const root = () => document.querySelector('.prose') || document.querySelector('main');

  // Courses whose sidebar groups lessons into labelled sections (Product SQL: YouTube / Instagram / OpenAI) also
  // list loose exercise pages first; the section lessons keep their numbers (the order the PDFs were made in)
  // and the loose pages follow them.
  // Only the lesson lists count: the sidebar (aside, whose labelled sections are those groups) and the course
  // page's curriculum sections. Other links to the course, such as the breadcrumb, Previous / Next and lessons
  // mentioned in the lesson's text (itself a labelled section), depend on the page that is open and would
  // shuffle the order.
  const CURRICULUM = 'section[aria-label$="curriculum" i]';
  function links(slug) {
    const items = new Map();                 // href -> {title, at}; at = position of its first link inside a section
    const all = [...document.querySelectorAll(`a[href^="/courses/${slug}/"]`)];
    const lists = all.filter((a) => a.closest(`aside, ${CURRICULUM}`));
    let pos = 0;
    for (const a of (lists.length ? lists : all)) {
      const h = a.getAttribute('href').split(/[?#]/)[0];
      if (h.endsWith('/curriculum')) continue;                  // the SQL course lists its overview page
      pos++;
      const sec = a.closest('section[aria-label]');
      const inSection = !!sec && !!(sec.closest('aside') || sec.matches(CURRICULUM));
      const title = a.innerText.trim().replace(/\s+/g, ' ').replace(/Preview$/, '').trim()
        .replace(/^\d+(?:\s+|(?=[A-Z][a-z]|[A-Z]{2}))/, '').trim();   // "2SQL WHERE" / "3 Joins" -> lesson title
      const it = items.get(h);
      if (!it) items.set(h, { href: h, title, at: inSection ? pos : Infinity });
      else if (inSection && it.at === Infinity) { it.at = pos; it.title = title || it.title; }
    }
    const found = [...items.values()];
    const grouped = found.filter((x) => x.at !== Infinity).sort((x, y) => x.at - y.at);
    const loose = found.filter((x) => x.at === Infinity);
    return grouped.concat(loose).map((x) => ({ href: x.href, title: x.title }));
  }

  // Embedded lesson videos (YouTube / Vimeo players), as {src, url}: url is the address to watch it at
  const videos = () => [...document.querySelectorAll('iframe[src*="youtube"], iframe[src*="youtu.be"], iframe[src*="vimeo"]')]
    .filter((f) => !f.closest('nav, aside, footer'))
    .map((f) => {
      const m = f.src.match(/youtube(?:-nocookie)?\.com\/embed\/([\w-]+)/);
      return { src: f.src, url: m ? `https://www.youtube.com/watch?v=${m[1]}` : f.src.split('?')[0] };
    });
  const videoLinks = () => videos().map((v, i, all) =>
    `<p><a href="${v.url}">Video${all.length > 1 ? ' ' + (i + 1) : ''}: ${v.url}</a></p>`).join('');

  function state(minChars) {
    const r = root(), body = document.body.innerText;
    const chars = r ? r.innerText.length : 0, h1 = !!document.querySelector('h1');
    if (body.includes(GATE)) return { status: 'gated', chars, h1 };
    if (/Loading your progress/.test(body)) return { status: 'loading', chars, h1 };
    if (r && h1 && chars > minChars) return { status: 'ok', chars, h1 };
    // a video-only lesson: the title, the instructor's byline and the player
    if (h1 && videos().length) return { status: 'ok', chars, h1, video: true };
    return { status: 'wait', chars, h1 };
  }

  function reveal() {
    let n = 0;
    for (const b of document.querySelectorAll('main button, .prose button')) {
      // SQL buttons read "Expected output\nReveal", so test the last lines of the label
      const lines = b.innerText.split('\n').map((s) => s.trim()).filter(Boolean);
      if (lines.slice(-2).some((s) => REVEAL.test(s))) { try { b.click(); n++; } catch (_) {} }
    }
    return n;
  }

  const scrollBoxes = () => [...document.querySelectorAll('*')].filter((e) =>
    /(auto|scroll)/.test(getComputedStyle(e).overflowY) && e.scrollHeight > e.clientHeight + 50 && !e.closest('nav, aside'));

  async function scrollThrough() {
    for (const s of scrollBoxes()) {
      for (let y = 0; y < s.scrollHeight; y += 700) { s.scrollTop = y; await sleep(120); }
      s.scrollTop = 0;
    }
    for (let y = 0; y < document.body.scrollHeight; y += 700) { window.scrollTo(0, y); await sleep(60); }
    window.scrollTo(0, 0);
    return true;
  }

  // Numbered step buttons: label "Learn: Preview customers" (Spark, SQL) or "1 · Learn" (Polars)
  const stepButtons = () => [...document.querySelectorAll('button[aria-label]')].filter((b) => {
    const label = b.getAttribute('aria-label') || '';
    return /^\d+$/.test(b.innerText.trim()) && (/^[A-Z][\w &/-]*: /.test(label) || /^\d+ · \w/.test(label));
  });
  const steps = () => stepButtons().map((b) => b.getAttribute('aria-label'));
  function clickStep(i) { const b = stepButtons()[i]; if (!b) return false; b.click(); return true; }

  // Clean HTML of the lesson (article) or the current step plus the lesson notes (guided)
  function capture() {
    const r = root();
    const title = (document.querySelector('h1') || {}).innerText || document.title;
    const clean = (el) => {
      const c = el.cloneNode(true);
      c.querySelectorAll('button, nav, aside, header, footer, script, style, noscript, textarea, input, select, [role=tablist]').forEach((e) => e.remove());
      return c.innerHTML;
    };
    const notes = document.querySelector('section[aria-label="Lesson reference"]');
    const html = (r ? clean(r) : '') + videoLinks();      // build_markdown.py drops players: keep each video as a link
    return { title: title.trim(), html, notes: notes && !(r && r.contains(notes)) ? clean(notes) : '' };
  }

  function stackSteps(htmls) {
    const m = document.querySelector('main');
    if (!m || !htmls.length) return false;
    m.innerHTML = htmls.map((h) => `<div class="di-step">${h}</div>`).join('<div style="break-after: page"></div>');
    return true;
  }

  const CLEAN_CSS = `
header, aside, footer, nav[aria-label="Main navigation"],
a[href="/live-classes"], [aria-label="Dismiss bootcamp announcement"] { display: none !important; }
.prose { max-width: none !important; }`;
  // wrap long code lines instead of clipping them at the page edge; shrink wide tables to fit
  const WRAP_CSS = `
pre, pre code, .cm-content, .cm-line, .view-line, [class*="code"] pre {
  white-space: pre-wrap !important; overflow-wrap: anywhere !important; word-break: break-word !important; }
pre, .cm-editor, .cm-scroller, .cm-content, [class*="overflow-x"] {
  overflow: visible !important; max-width: 100% !important; height: auto !important; max-height: none !important; }
.cm-scroller { display: flex !important; width: 100% !important; }
.cm-content { width: 0 !important; min-width: 0 !important; flex: 1 1 auto !important;
              padding-right: 12px !important; box-sizing: border-box !important; }
table { table-layout: auto !important; min-width: 0 !important; width: 100% !important; max-width: 100% !important; }
td, th { overflow-wrap: break-word !important; word-break: normal !important; hyphens: auto !important; white-space: normal !important;
         min-width: 0 !important; padding-left: 12px !important; padding-right: 12px !important; }
td code, th code { overflow-wrap: anywhere !important; word-break: break-all !important; white-space: normal !important; }`;

  function addCss(css) { const s = document.createElement('style'); s.textContent = css; document.head.appendChild(s); }

  function prepPrint(keepChrome) {
    if (!keepChrome) addCss(CLEAN_CSS);
    addCss(WRAP_CSS);
    // the lesson lives in a fixed-height scroll box: let it and its ancestors grow to full height
    const p = root();
    const boxes = scrollBoxes();
    if (p) boxes.push(p);
    const done = new Set();
    for (const b of boxes) for (let e = b; e && !done.has(e); e = e.parentElement) {
      done.add(e);
      for (const [k, v] of [['height', 'auto'], ['max-height', 'none'], ['min-height', '0'], ['overflow', 'visible']]) e.style.setProperty(k, v, 'important');
    }
    // promo bars ("Early bird ... Save $200") above the page
    for (const e of document.querySelectorAll('body *')) {
      const t = e.innerText || '';
      if (t.length < 200 && /Early bird/.test(t) && !(p && (e.contains(p) || p.contains(e)))) {
        let top = e;
        while (top.parentElement && top.parentElement !== document.body && (top.parentElement.innerText || '').length < 200) top = top.parentElement;
        top.style.setProperty('display', 'none', 'important');
      }
    }
    // a video cannot play on paper: print its address under the player
    for (const v of videos()) {
      const f = [...document.querySelectorAll('iframe')].find((x) => x.src === v.src);
      if (f && !(f.nextElementSibling && f.nextElementSibling.dataset.diVideo)) {
        const a = document.createElement('p'); a.dataset.diVideo = '1';
        a.innerHTML = `<a href="${v.url}">Video: ${v.url}</a>`;
        f.insertAdjacentElement('afterend', a);
      }
    }
    document.documentElement.classList.remove('dark');
    document.documentElement.style.colorScheme = 'light';
    // keep each table column's on-screen share of the width, as percentages, so tables wrap to the page
    for (const t of document.querySelectorAll('table')) {
      const row = t.rows[0]; if (!row) continue;
      const total = t.getBoundingClientRect().width; if (!total) continue;
      t.querySelectorAll('colgroup[data-fit]').forEach((c) => c.remove());
      const cg = document.createElement('colgroup'); cg.dataset.fit = '1';
      for (const c of row.cells) {
        const col = document.createElement('col');
        col.span = c.colSpan || 1;
        col.style.width = (100 * c.getBoundingClientRect().width / total).toFixed(2) + '%';
        cg.appendChild(col);
      }
      t.insertBefore(cg, t.firstChild);
      t.style.setProperty('table-layout', 'fixed', 'important');
    }
    return true;
  }

  return { links, state, reveal, scrollThrough, steps, clickStep, capture, stackSteps, prepPrint };
})();
true;
