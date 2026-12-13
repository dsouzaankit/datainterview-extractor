/*
 * DataInterview question extractor — run in YOUR OWN signed-in browser.
 *
 * How to use
 *   1. Sign in at https://www.datainterview.com (an account that can see the solutions).
 *   2. Open the question list you want, filtered the way you want, e.g.
 *        https://www.datainterview.com/questions?roles=data_engineer&difficulty=medium
 *        https://www.datainterview.com/questions?roles=ai_engineer&difficulty=hard
 *        https://www.datainterview.com/questions?roles=ml_engineer          (all difficulties)
 *      The script reads roles / difficulty (and any other filters, e.g. companies, topics)
 *      from that address. Alternatively set, before pasting:
 *        window.DI_CONFIG = { roles: 'ai_engineer', difficulty: 'hard' }
 *   3. Press F12 → Console, paste this whole file and press Enter.
 *   4. Leave the tab in front while it runs (~5 s per question).
 *      Captured items are kept in memory only (nothing is stored in the browser): keep the tab
 *      open until it finishes. DI.download() saves what has been captured so far at any time.
 *      (run.ps1 saves every item to disk as it goes, so its runs resume.)
 *      Coding playlists work too: open e.g. https://www.datainterview.com/coding/playlist/data-engineering
 *      (or set window.DI_CONFIG = { playlist: 'data-engineering' }).
 *   5. When it finishes, datainterview_<role>_<difficulty>.json downloads. Then:
 *        python build_markdown.py datainterview_<role>_<difficulty>.json
 *      → Questions/<role>_<difficulty>/<topic>/<num>-<slug>.md  +  Questions/<role>_<difficulty>.md
 *
 * Console helpers while it runs:  DI.stop()   DI.download()   DI.status()   DI.reset()
 */
(async () => {
  // ------------------------------------------------------------------ config
  // Section: 'questions' (/questions) or 'coding' (/coding). Taken from DI_CONFIG.section, else the address.
  // Coding playlist (/coding/playlist/<slug>): from DI_CONFIG.playlist, else the address.
  const PLAYLIST = ((window.DI_CONFIG && window.DI_CONFIG.playlist) || (location.pathname.match(/^\/coding\/playlist\/([^/?#]+)/) || [])[1] || '')
    .replace(/^.*\/playlist\//, '').replace(/[/?#].*$/, '');
  const SECTION = PLAYLIST ? 'coding' : ((window.DI_CONFIG && window.DI_CONFIG.section)
    || (location.pathname.startsWith('/coding') ? 'coding' : 'questions'));
  // Filters come from window.DI_CONFIG, else from the current list address (/questions?... or /coding?...).
  const onList = location.pathname === '/' + SECTION || location.pathname === '/' + SECTION + '/';
  const filters = new URLSearchParams(onList ? location.search : '');
  for (const [k, v] of Object.entries(window.DI_CONFIG || {})) {
    if (k === 'section' || k === 'playlist') continue;
    if (v === null || v === '' || v === 'all') filters.delete(k); else filters.set(k, String(v));
  }
  filters.delete('page'); filters.delete('limit');
  if (PLAYLIST) { [...filters.keys()].forEach((k) => filters.delete(k)); filters.set('playlist', PLAYLIST); }
  if (!PLAYLIST && !filters.get('roles')) {
    window.__DI_STATE = { phase: 'failed', finished: true, message: 'no role in the address or DI_CONFIG' };
    console.error('[DI] No role given. Open a list such as https://www.datainterview.com/questions?roles=data_engineer&difficulty=medium '
      + "and paste again, or set window.DI_CONFIG = { roles: 'data_engineer', difficulty: 'medium' } first.");
    return;
  }
  const clean = (x) => x.toLowerCase().replace(/[^a-z0-9]+/g, '_').replace(/^_|_$/g, '');
  const role = PLAYLIST ? '' : clean(filters.get('roles'));
  const difficulty = PLAYLIST ? '' : clean(filters.get('difficulty') || 'all');
  const extra = PLAYLIST ? '' : [...filters.keys()].filter((k) => k !== 'roles' && k !== 'difficulty').sort()
    .map((k) => clean(`${k}_${filters.get(k)}`)).join('_');
  const name = PLAYLIST ? 'playlist_' + clean(PLAYLIST)                // e.g. playlist_data_engineering
    : [role, difficulty, extra].filter(Boolean).join('_');           // e.g. ai_engineer_hard

  // Coding only: preferred language per problem kind ('' = the site's default for that problem).
  //   window.DI_CODING_LANG = { db: 'postgres', code: 'python' }
  const LANG = Object.assign({ db: '', code: '' }, window.DI_CODING_LANG || {});
  function langTag() { return `${LANG.code || 'sitedefault'}_${LANG.db || 'sitedefault'}`; }
  const DB_LIBS = new Set(['mysql', 'postgres', 'oracle', 'tsql', 'snowflake', 'spark_sql',
    'pandas', 'polars', 'pyspark', 'r_dplyr']);

  const CONFIG = {
    section: SECTION, playlist: PLAYLIST || undefined, role, difficulty, name, filters: Object.fromEntries(filters), lang: LANG,
    pageSize: 100,
    delayMs: 1500,          // pause between questions — be gentle with the site
    timeoutMs: 20000,       // max wait for a tab's content to render
    outFile: SECTION === 'coding' ? `datainterview_coding_${name}_${langTag()}.json` : `datainterview_${name}.json`,
  };
  // Optional test mode: set  window.DI_TEST = { limit: 2 }  before pasting.
  const TEST = window.DI_TEST || null;
  console.log(`[DI] Extracting ${SECTION} "${name}" with filters ${filters.toString()}`);

  // ------------------------------------------------------------------ helpers
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const router = window.next && window.next.router;
  const fail = (msg) => { window.__DI_STATE = { phase: 'failed', finished: true, message: msg }; console.error('[DI] ' + msg); };
  if (!router) { fail('Run this on a datainterview.com page (Next.js router not found).'); return; }

  // Waits count only time the page is responsive: a very large problem can freeze the page for 10-30 s
  // while it renders, and that should not use up the wait before the content is even checked.
  function waitClock() {
    let used = 0, prev = Date.now();
    return (step) => { const now = Date.now(); used += Math.min(now - prev, step + 1000); prev = now; return used; };
  }

  async function waitFor(fn, timeout = CONFIG.timeoutMs, step = 300) {
    const elapsed = waitClock();
    do {
      try { const v = fn(); if (v) return v; } catch (_) {}
      await sleep(step);
    } while (elapsed(step) < timeout);
    try { return fn() || null; } catch (_) { return null; }
  }

  // Wait until fn() returns the same non-empty string twice in a row (content settled).
  async function waitStable(fn, timeout = CONFIG.timeoutMs) {
    let last = null;
    const elapsed = waitClock();
    do {
      let v = null; try { v = fn(); } catch (_) {}
      if (v && v === last) return v;
      last = v;
      await sleep(700);
    } while (elapsed(700) < timeout);
    return last || null;
  }

  // ---- in-memory key/value store: nothing is kept in the browser between runs. run.ps1 copies every
  // finished item to disk at once (window.__DI_OUT); pasted by hand, use DI.download() to save.
  const mem = new Map();
  const idb = {
    get: async (k) => mem.get(k),
    set: async (k, v) => { mem.set(k, v); },
    keys: async () => [...mem.keys()],
    clear: async () => { mem.clear(); },
  };
  // Remove the IndexedDB databases earlier versions of this script created (di_extract_*); the site's own
  // data is left alone.
  try {
    if (indexedDB.databases) {
      for (const d of await indexedDB.databases()) {
        if (d.name && d.name.startsWith('di_extract_')) indexedDB.deleteDatabase(d.name);
      }
    }
  } catch (_) {}

  const activePanel = () => document.querySelector('[role=tabpanel][data-state=active]');
  // The page first renders a Premium teaser for everyone and swaps in the full content once the
  // account check loads (about 0.5-1.5 s, longer when the site is slow). Only call it locked if
  // the teaser is still there after waiting.
  const TEASER_RE = /part of Premium/i;
  async function stillLocked(timeout = 15000) {
    const p0 = activePanel();
    if (!(p0 && TEASER_RE.test(p0.innerText))) return false;
    const gone = await waitFor(() => { const p = activePanel(); return p && !TEASER_RE.test(p.innerText) ? p : null; }, timeout, 250);
    return !gone;
  }
  function clickTab(name) {
    const t = [...document.querySelectorAll('[role=tab]')].find((x) => x.innerText.trim() === name);
    if (!t) return false;
    t.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, button: 0 }));
    t.click();
    return true;
  }
  const leafTexts = (el) => [...el.querySelectorAll('div,span,a,li')]
    .filter((e) => ![...e.children].some((c) => c.tagName !== 'IMG' && c.tagName !== 'svg'))
    .map((e) => e.textContent.trim()).filter(Boolean);

  // ------------------------------------------------------------------ state + controls
  let stopRequested = false;
  async function allRecords() {
    const keys = (await idb.keys()).filter((k) => k.startsWith('q:'));
    const out = [];
    for (const k of keys) out.push(await idb.get(k));
    return out.sort((a, b) => Number(a.num) - Number(b.num));
  }
  // Progress the PowerShell runner (run.ps1) polls; harmless when run by hand.
  const STATE = window.__DI_STATE = { name: CONFIG.name, phase: 'starting', total: 0, done: 0, todo: 0,
    index: 0, current: '', errors: 0, locked: false, finished: false, message: '', lastDone: '' };

  async function buildPayload() {
    const list = (await idb.get('list')) || [];
    const records = await allRecords();
    // questions that failed every try are still included (without the missing parts)
    const have = new Set(records.map((r) => r.slug));
    for (const k of (await idb.keys()).filter((k) => k.startsWith('err:'))) {
      const r = await idb.get(k);
      if (!have.has(r.slug)) records.push(r);
    }
    records.sort((a, b) => Number(a.num) - Number(b.num));
    const payload = { source: 'datainterview.com', section: SECTION, playlist: PLAYLIST || undefined, role: CONFIG.role, difficulty: CONFIG.difficulty,
      name: CONFIG.name, filters: CONFIG.filters, capturedAt: new Date().toISOString(), total: list.length, questions: records };
    return { json: JSON.stringify(payload, null, 1), records, list };
  }
  async function download() {
    const { json, records, list } = await buildPayload();
    const blob = new Blob([json], { type: 'application/json' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob); a.download = CONFIG.outFile;
    document.body.appendChild(a); a.click(); a.remove();
    console.log(`[DI] Downloaded ${records.length}/${list.length} questions → ${CONFIG.outFile}`);
  }
  window.DI = {
    stop: () => { stopRequested = true; console.log('[DI] Stopping after the current question…'); },
    download,
    status: async () => { const l = (await idb.get('list')) || []; const r = await allRecords();
      console.log(`[DI] ${r.length}/${l.length} done; ${r.filter((x) => !x.solutionHtml).length} without solution.`); },
    reset: async () => { await idb.clear(); console.log('[DI] Cleared the items captured in this tab.'); },
  };

  // ------------------------------------------------------------------ phase 1: question list
  // Playlist page: groups (data-subtopic) of problem rows with no links; each row's own page data
  // (React props `q`) has slug, number, title, difficulty, topic and default language.
  async function collectPlaylist() {
    await router.push(`/coding/playlist/${PLAYLIST}`);
    const rows = () => [...document.querySelectorAll('[data-subtopic] li')];
    await waitFor(() => rows().length || null);
    await waitStable(() => String(rows().length));
    const qOf = (li) => {
      const fk = Object.keys(li).find((k) => k.startsWith('__reactFiber'));
      for (let f = fk && li[fk], i = 0; f && i < 6; f = f.return, i++) {
        const p = f.memoizedProps;
        if (p && p.q && p.q.slug) return p.q;
      }
      return null;
    };
    const slugify = (t) => t.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
    const title = (document.querySelector('h2') || {}).textContent;
    const out = [];
    for (const grp of document.querySelectorAll('[data-subtopic]')) {
      const head = grp.querySelector(':scope > button');
      const group = head ? head.innerText.split('\n')[0].trim() : grp.getAttribute('data-subtopic');
      for (const li of grp.querySelectorAll('li')) {
        const q = qOf(li) || {};
        const t = q.title || ((li.querySelector('span') || {}).textContent || '').trim();   // fallback: what is shown
        if (!t) continue;
        const slug = q.slug || slugify(t);
        out.push({
          section: SECTION, playlist: PLAYLIST, playlistTitle: title ? title.trim() : PLAYLIST,
          num: String(q.question_number || ''), title: t, href: `/coding/${slug}`, slug,
          library: q.code_library || undefined, companies: q.company || [],
          topic: group, siteTopic: q.topic || '',            // files are grouped by the playlist's own sections
          difficulty: String(q.difficulty || (li.querySelector('.rounded-full:last-child') || {}).textContent || '').trim().toLowerCase(),
        });
      }
    }
    console.log(`[DI] Playlist ${PLAYLIST}: ${out.length} problems`);
    return out;
  }

  async function collectList() {
    if (PLAYLIST) return collectPlaylist();
    const all = new Map();
    let page = 1, pages = 1;
    do {
      const q = new URLSearchParams(CONFIG.filters);
      q.set('page', page); q.set('limit', CONFIG.pageSize);
      const url = `/${SECTION}?${q.toString()}`;
      await router.push(url);
      // wait until the table shows this page (pager text "Page N of M") and rows have settled
      await waitFor(() => new RegExp(`Page\\s+${page}\\s+of\\s+\\d+`).test(document.body.innerText));
      await waitStable(() => [...document.querySelectorAll(`tbody tr a[href*="/${SECTION}/"]`)].map((a) => a.getAttribute('href')).join('|'));
      const m = document.body.innerText.match(/Page\s+\d+\s+of\s+(\d+)/);
      if (m) pages = Number(m[1]);
      for (const r of document.querySelectorAll('tbody tr')) {
        if (/Question of the day/i.test(r.innerText)) continue;   // pinned row, ignores filters
        const tds = [...r.querySelectorAll('td')];
        const a = r.querySelector(`a[href*="/${SECTION}/"]`);
        if (!a || tds.length < 7) continue;
        const href = a.getAttribute('href');
        const slug = href.split(`/${SECTION}/`)[1].split('?')[0];
        all.set(slug, {
          section: SECTION,
          num: tds[0].innerText.trim(),
          title: a.innerText.trim(),
          href,
          slug,
          library: new URLSearchParams(href.split('?')[1] || '').get('library') || undefined,   // coding default
          companies: [...new Set([...tds[3].querySelectorAll('img')].map((i) => i.alt.replace(/ logo$/i, '')))],
          topic: tds[5].innerText.trim(),
          difficulty: tds[6].innerText.trim().toLowerCase(),
        });
      }
      console.log(`[DI] List page ${page}/${pages}: ${all.size} questions so far`);
      page++;
    } while (page <= pages && !stopRequested);
    return [...all.values()];
  }

  // ------------------------------------------------------------------ phase 2: one question
  let lastSolution = '';
  // tabs are found by id (…-trigger-question / -database / -solution): the labels differ per section
  function clickTabId(suffix) {
    const t = [...document.querySelectorAll('[role=tab]')].find((x) => x.id.endsWith('-trigger-' + suffix));
    if (!t) return false;
    t.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, button: 0 }));
    t.click();
    return true;
  }
  // "Similar Questions" box (both sections): clickable rows of title / difficulty / topic, no links.
  // A problem's address is its title in slug form (checked on the site).
  function similarOf(panel) {
    const h = [...panel.querySelectorAll('h3')].find((x) => /^Similar Questions/i.test(x.textContent.trim()));
    const box = h && h.parentElement;
    if (!box) return undefined;
    const slugify = (t) => t.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
    return [...box.querySelectorAll(':scope > div > div')].map((it) => {
      const title = ((it.querySelector('span.text-sm') || it.querySelector('span') || {}).textContent || '').trim();
      const spans = [...it.querySelectorAll('span')].map((x) => x.textContent.trim());
      return { title, difficulty: (spans[1] || '').toLowerCase(), topic: spans[2] || '', slug: slugify(title) };
    }).filter((x) => x.title);
  }
  // Some questions (e.g. Behavioral) have no solution on the site yet: the tab only says "Solution coming soon".
  const NO_SOLUTION = '\u0000no-solution';
  const noSolutionYet = (p) => !!p && !p.querySelector('.prose, .cm-editor')
    && [...p.querySelectorAll('h2,h3,h4,p')].some((h) => /^Solution coming soon/i.test(h.textContent.trim()));
  const extractOne = (item) => (SECTION === 'coding' ? extractCoding(item) : extractQuestion(item));

  // When an item has no solution yet, the site can keep showing the previous item's solution after moving
  // to it inside the site (the "Solution coming soon" note never appears). True when the solution tab still
  // shows the solution captured last.
  const staleSolution = (sameAsLast) => {
    const p = activePanel();
    return !!(lastSolution && p && /content-solution$/.test(p.id) && sameAsLast(p));
  };
  // Goes to the list page and back to the item, which shows its own solution tab; then opens that tab.
  async function reopenForSolution(href, num) {
    console.log('[DI] Solution tab still shows the previous item; opening this one again');
    await router.push('/' + SECTION);
    await sleep(1500);
    await router.push(href);
    clickTabId('question');
    await waitFor(() => {
      const q = activePanel();
      const h = q && q.querySelector('h1');
      return h && new RegExp('^0*' + (Number(num) || num) + '\\.').test(h.textContent.trim()) ? q : null;
    }, 15000);
    await sleep(1000);
    clickTabId('solution');
  }

  async function extractQuestion(item) {
    await router.push(item.href);
    clickTabId('question');

    // full question rendered (h1 matches this question and the premium gate is gone)
    let qp = await waitFor(() => {
      const p = activePanel();
      const h1 = p && p.querySelector('h1');
      if (!h1 || !h1.textContent.trim().startsWith(item.num + '.')) return null;
      const st = p.querySelector('.markdown-prose');
      return st && st.textContent.trim().length > 0 ? p : null;
    });
    // let the statement and hints finish rendering (text present and unchanged between checks)
    if (qp) await waitStable(() => {
      const p = activePanel();
      const parts = [...p.querySelectorAll('.markdown-prose')].map((e) => e.innerHTML);
      return parts.length && parts.every((x) => x.length) ? parts.join('\u0000') : null;
    }, 8000);
    const rec = { ...item, url: location.origin + item.href, extractedAt: new Date().toISOString() };
    if (!qp) {
      const p = activePanel();
      rec.locked = !!(p && TEASER_RE.test(p.innerText));
      rec.error = rec.locked ? 'premium-locked (not signed in / no access?)' : 'question did not render';
      return rec;
    }
    if (await stillLocked()) {                              // only a teaser renders: signed out, or no access
      rec.locked = true; rec.error = 'premium-locked (not signed in / no access?)'; return rec;
    }
    qp = activePanel();
    await waitStable(() => {
      const p = activePanel();
      const parts = [...p.querySelectorAll('.markdown-prose')].map((e) => e.innerHTML);
      return parts.length && parts.every((x) => x.length) ? parts.join('\u0000') : null;
    }, 8000);

    const h1 = qp.querySelector('h1');
    rec.heading = h1.textContent.trim();
    const chips = h1.parentElement.nextElementSibling;
    rec.chips = chips ? leafTexts(chips) : [];                      // e.g. ["medium","Google","entry"]
    rec.statementHtml = qp.querySelector('.markdown-prose').innerHTML;
    rec.hints = [];
    rec.meta = {};
    for (const d of qp.querySelectorAll('details')) {
      const label = d.querySelector('summary').textContent.trim();
      if (d.classList.contains('group')) {                          // Roles / Companies / Levels / Tags
        const body = d.querySelector(':scope > div');
        rec.meta[label] = body ? [...new Set(leafTexts(body))] : [];
      } else {                                                      // Hint 1, Hint 2, …
        const body = d.querySelector('.prose') || d.querySelector(':scope > div');
        rec.hints.push({ label, html: body ? body.innerHTML : '' });
      }
    }
    rec.similar = similarOf(qp);

    // solution tab
    const readQSolution = (timeout) => waitStable(() => {
      const p = activePanel();
      if (!p || !/content-solution$/.test(p.id)) return null;
      if (noSolutionYet(p)) return NO_SOLUTION;
      const prose = p.querySelector('.prose');
      if (!prose || prose.textContent.trim().length < 20) return null;
      if (prose.innerHTML === lastSolution) return null;           // still showing previous question
      return prose.innerHTML;
    }, timeout);
    clickTabId('solution');
    let solHtml = await readQSolution(8000);
    if (!solHtml) {
      if (staleSolution((p) => { const pr = p.querySelector('.prose'); return !!pr && pr.innerHTML === lastSolution; })) await reopenForSolution(item.href, item.num);
      solHtml = await readQSolution();
    }
    if (solHtml === NO_SOLUTION) { rec.solutionHtml = null; rec.noSolution = 'Solution coming soon'; }
    else if (solHtml) { rec.solutionHtml = solHtml; lastSolution = solHtml; }
    else {
      const p = activePanel();
      rec.solutionHtml = null;
      rec.error = p && /premium|upgrade|unlock/i.test(p.innerText) ? 'solution locked' : 'solution did not render';
    }
    clickTabId('question');
    return rec;
  }

  // ---- coding problems -------------------------------------------------------------
  // Code shown in CodeMirror editors -> plain lines (each .cm-line is one source line).
  const editorText = (ed) => [...ed.querySelectorAll('.cm-line')].map((l) => l.textContent).join('\n');
  const editorLang = (ed) => (ed.querySelector('.cm-content') || {}).getAttribute?.('data-language') || '';
  // Copy of a panel's content with editors turned into <pre><code>, section labels into <h3>, buttons removed.
  function cleanHtml(el) {
    const c = el.cloneNode(true);
    for (const ed of c.querySelectorAll('.cm-editor')) {
      const pre = document.createElement('pre');
      const code = document.createElement('code');
      const lang = editorLang(ed);
      if (lang) code.className = 'language-' + lang;
      code.textContent = editorText(ed);
      pre.appendChild(code);
      // replace the whole code box (header with language + Copy button) when there is one
      const box = ed.closest('.rounded-md') && c.contains(ed.closest('.rounded-md')) && ed.closest('.rounded-md').querySelectorAll('.cm-editor').length === 1
        ? ed.closest('.rounded-md') : ed;
      box.replaceWith(pre);
    }
    for (const lab of c.querySelectorAll('.uppercase')) {
      const t = lab.textContent.trim();
      if (t && t.length < 40 && !lab.querySelector('*')) { const h = document.createElement('h3'); h.textContent = t; lab.replaceWith(h); }
    }
    for (const b of c.querySelectorAll('button, svg, img')) b.remove();
    return c.innerHTML;
  }

  // Database tab (SQL / dataframe problems). The schema explorer is drawn as a diagram of table cards (a header,
  // then a row per column: name, type); it becomes a Column / Type table per input table. Each data preview shows
  // 5 rows; its "Expand <table>" button opens an overlay with every row, which replaces the preview.
  const overlayTable = () => {
    const o = [...document.querySelectorAll('div.fixed.inset-0')].find((d) => d.querySelector('table') && !d.closest('[role=tabpanel]'));
    return o ? o.querySelector('table') : null;
  };
  async function captureDatabase(panel) {
    const full = new Map();                                       // marker -> the table with every row
    let k = 0;
    for (const b of [...panel.querySelectorAll('button[title^="Expand "]')]) {
      const sec = b.closest('section');
      if (!sec || !sec.querySelector('table')) continue;
      const id = 'di' + (k++);
      sec.setAttribute('data-di-preview', id);
      press(b);
      const t = await waitFor(overlayTable, 5000, 250);
      if (t) full.set(id, t.cloneNode(true));
      document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
      await waitFor(() => !overlayTable(), 3000, 200);
    }
    const c = panel.cloneNode(true);
    for (const sec of panel.querySelectorAll('[data-di-preview]')) sec.removeAttribute('data-di-preview');
    for (const sec of c.querySelectorAll('[data-di-preview]')) {
      const t = full.get(sec.getAttribute('data-di-preview'));
      sec.removeAttribute('data-di-preview');
      if (!t) continue;
      sec.querySelector('table').replaceWith(t);
      for (const x of [...sec.querySelectorAll('*')]) {          // "Showing 5 of 21 rows" no longer applies
        if (!x.children.length && /^Showing \d+ of \d+ rows?$/i.test(x.textContent.trim())) x.remove();
      }
    }
    // headings: a section's title ("Schema explorer", "Data preview") and each table's name and row count
    for (const sec of [...c.querySelectorAll('section')]) {
      const head = sec.firstElementChild;
      if (!head || head.querySelector('table')) continue;
      const leaves = [...head.querySelectorAll('div, span, p')]                       // text elements (an icon beside is fine)
        .filter((x) => x.textContent.trim() && ![...x.children].some((ch) => ch.tagName.toLowerCase() !== 'svg'));
      if (sec.parentElement && sec.parentElement.closest('section')) {                 // a table in Data preview
        const spans = leaves.filter((x) => x.tagName === 'SPAN');
        if (!spans.length) continue;
        const h = document.createElement('h4');
        h.textContent = spans.map((x) => x.textContent.trim()).join(' · ');
        head.replaceWith(h);
      } else if (leaves[0] && leaves[0].tagName !== 'P' && leaves[0].textContent.trim().length < 50) {
        const h = document.createElement('h3');
        h.textContent = leaves[0].textContent.trim();                                    // drops the icon too
        leaves[0].replaceWith(h);
      }
    }
    // schema diagram -> one Column / Type table per input table
    const colRows = [...c.querySelectorAll('span[title]')].filter((x) => !x.closest('table') && !x.closest('button'));
    const cards = [...new Set(colRows.map((x) => x.parentElement && x.parentElement.parentElement).filter(Boolean))];
    if (cards.length) {
      const box = document.createElement('div');
      for (const card of cards) {
        const h = document.createElement('h4');
        h.textContent = (card.firstElementChild && !card.firstElementChild.querySelector('span[title]') ? card.firstElementChild.textContent : '').trim() || 'table';
        const tbl = document.createElement('table');
        tbl.innerHTML = '<thead><tr><th>Column</th><th>Type</th></tr></thead><tbody></tbody>';
        for (const x of card.querySelectorAll('span[title]')) {
          const tr = document.createElement('tr');
          for (const v of [x.textContent.trim() || x.getAttribute('title'), (x.nextElementSibling ? x.nextElementSibling.textContent : '').trim()]) {
            const td = document.createElement('td'); td.textContent = v; tr.appendChild(td);
          }
          tbl.tBodies[0].appendChild(tr);
        }
        box.append(h, tbl);
      }
      const sec = cards[0].closest('section');
      let root = cards[0];
      if (sec) { while (root.parentElement && root.parentElement !== sec) root = root.parentElement; }
      if (root === cards[0] || !cards.every((x) => root.contains(x))) {      // no section: the cards' common ancestor
        root = cards[0];
        while (root.parentElement && !cards.every((x) => root.contains(x))) root = root.parentElement;
      }
      root.replaceWith(box);
    }
    return cleanHtml(c);
  }

  // Language menu labels per library value (from the site's language picker).
  const LIB_LABELS = { mysql: 'MySQL', postgres: 'PostgreSQL', oracle: 'Oracle SQL', tsql: 'SQL Server (T-SQL)',
    snowflake: 'Snowflake SQL', spark_sql: 'Spark SQL', pandas: 'Pandas', polars: 'Polars',
    pyspark: 'PySpark (DataFrame API)', r_dplyr: 'R (dplyr)', python: 'Python', cpp: 'C++', java: 'Java',
    javascript: 'JavaScript', typescript: 'TypeScript', csharp: 'C#' };
  const LABEL_SET = new Set(Object.values(LIB_LABELS));
  const currentLib = () => new URLSearchParams(location.search).get('library') || '';
  const press = (el) => { el.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, button: 0, pointerType: 'mouse' })); el.click(); };
  // The site may ignore ?library= and show a remembered language, so pick it in the language menu.
  async function ensureLibrary(want) {
    if (!want) return currentLib();
    await waitStable(currentLib, 3000);                         // let the site settle its own choice first
    if (currentLib() === want) return want;
    const label = LIB_LABELS[want];
    if (!label) return currentLib();
    // open the language menu and look for the wanted language; twice, as a slow page can miss the first try
    let item = null;
    for (let attempt = 0; attempt < 2 && !item; attempt++) {
      // the language button ("Select coding language"; its text is now "Language" above the language's name)
      const trigger = document.querySelector('button[aria-label="Select coding language"]')
        || [...document.querySelectorAll('button')].find((b) => LABEL_SET.has(b.innerText.trim().split('\n').pop().trim()));
      if (!trigger) { await sleep(1000); continue; }
      press(trigger);
      item = await waitFor(() => [...document.querySelectorAll('[role=menuitem],[role=option],[role=menuitemradio]')]
        .find((o) => o.innerText.trim().split('\n')[0] === label), 6000);
      if (!item) { document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); await sleep(800); }
    }
    if (!item) return currentLib();                              // this problem does not offer that language
    press(item);
    await waitFor(() => currentLib() === want, 8000);
    await sleep(800);
    return currentLib();
  }

  async function extractCoding(item) {
    const isDb = DB_LIBS.has(item.library) || /database/i.test(item.siteTopic || item.topic || '');
    const want = (isDb ? LANG.db : LANG.code) || item.library || '';
    const href = `/coding/${item.slug}` + (want ? `?library=${encodeURIComponent(want)}` : '');
    await router.push(href);
    clickTabId('question');

    const numRe = item.num ? new RegExp('^0*' + String(Number(item.num) || item.num) + '\\.') : /^\b$/;
    const statementOf = (p) => p && p.querySelector('.text-fg.leading-relaxed .prose, .text-fg.leading-relaxed');
    let qp = await waitFor(() => {
      const p = activePanel();
      const h1 = p && p.querySelector('h1');
      if (!h1) return null;
      const h = h1.textContent.trim();
      if (!numRe.test(h) && !h.toLowerCase().includes(item.title.toLowerCase())) return null;
      const st = statementOf(p);
      return st && st.textContent.trim().length > 0 ? p : null;
    });
    if (qp) {
      await ensureLibrary(want);                                 // preferred language, else the list's default
      clickTabId('question');
      await waitStable(() => { const st = statementOf(activePanel()); return st ? st.innerHTML : null; }, 8000);
    }
    const rec = { ...item, url: location.origin + location.pathname + location.search, extractedAt: new Date().toISOString() };
    rec.library = currentLib() || want || item.library;          // what the page actually shows
    if (want && rec.library !== want) rec.libraryNote = `${want} not available; saved ${rec.library}`;
    if (!qp) {
      const p = activePanel();
      rec.locked = !!(p && TEASER_RE.test(p.innerText));
      rec.error = rec.locked ? 'premium-locked (not signed in / no access?)' : 'problem did not render';
      return rec;
    }

    if (await stillLocked()) {                              // only a teaser renders: signed out, or no access
      rec.locked = true; rec.error = 'premium-locked (not signed in / no access?)'; return rec;
    }
    await waitStable(() => { const st = statementOf(activePanel()); return st ? st.innerHTML : null; }, 8000);
    qp = activePanel();
    const h1 = qp.querySelector('h1');
    rec.heading = h1.textContent.trim();
    const chips = h1.nextElementSibling;
    rec.chips = chips ? leafTexts(chips) : [];
    rec.statementHtml = statementOf(qp).innerHTML;
    // blocks after the statement: table schemas / expected output (hidden on screen), Constraints
    const root = qp.firstElementChild || qp;
    // Function contract, Examples, and any other titled section (kept so nothing new is dropped)
    rec.extraSections = [];
    for (const blk of [...root.children]) {
      if (blk.querySelector('h1') || blk.contains(statementOf(qp))) continue;
      if (blk.querySelector('table') && !blk.querySelector('details') && !rec.schemaHtml) { rec.schemaHtml = cleanHtml(blk); continue; }
      const first = (blk.firstElementChild && blk.firstElementChild.textContent || '').trim();
      const h3 = blk.querySelector('h3');
      const h3t = h3 ? h3.textContent.trim() : '';
      if (/^Function contract/i.test(first) && blk.querySelector('dl')) {
        rec.contract = [...blk.querySelectorAll('dl')].map((dl) => {
          const col = dl.parentElement;
          const lab = col.querySelector('.mb-2') || col.firstElementChild;
          return {
            label: lab && lab !== dl ? lab.textContent.trim() : '',
            items: [...dl.querySelectorAll(':scope > div')].map((r) => ({
              name: (r.querySelector('dt') || {}).textContent ? r.querySelector('dt').textContent.trim() : '',
              type: (r.querySelector('dd') || {}).textContent ? r.querySelector('dd').textContent.trim() : '',
            })),
          };
        });
        continue;
      }
      if (/^Examples?$/i.test(h3t)) {
        rec.examples = [];
        const cards = [...blk.querySelectorAll(':scope > div > div')].filter((c) => c.querySelector('button'));
        for (const c of cards) {               // accordion: open each in turn and read it while open
          const btn = c.querySelector('button');
          if (!c.querySelector('.grid')) { btn.click(); await waitFor(() => c.querySelector('.grid') || null, 4000, 150); }
          const grid = c.querySelector('.grid');
          rec.examples.push({
            label: btn.textContent.trim(),
            parts: grid ? [...grid.children].map((cell) => {
              const pre = cell.querySelector('pre');
              const lab = cell.firstElementChild;
              return { label: lab && !lab.contains(pre) ? lab.textContent.trim() : '',
                       code: !!pre, text: pre ? pre.textContent.replace(/\s+$/, '') : (cell.lastElementChild || cell).innerText.trim() };
            }) : [],
          });
        }
        continue;
      }
      if (/constraint/i.test(h3t)) { rec.constraintsHtml = cleanHtml(blk); continue; }
      if (/^Similar Questions/i.test(h3t)) { rec.similar = similarOf(qp); continue; }
      if (!h3t || blk.querySelector('details') || blk.offsetParent === null) continue;
      rec.extraSections.push({ title: h3t, html: cleanHtml(blk) });
    }
    if (!rec.extraSections.length) delete rec.extraSections;
    rec.hints = [];
    rec.meta = {};
    for (const d of qp.querySelectorAll('details')) {
      const label = d.querySelector('summary').textContent.trim();
      const body = d.querySelector(':scope > div');
      if (/^Hint\b/i.test(label)) rec.hints.push({ label, html: body ? cleanHtml(body) : '' });
      else rec.meta[label] = body ? [...new Set(leafTexts(body))] : [];
    }
    // starter code in the editor beside the description
    const starter = [...document.querySelectorAll('.cm-editor')].find((e) => !e.closest('[role=tabpanel]'));
    if (starter) rec.starterCode = { lang: editorLang(starter), code: editorText(starter) };

    // database tab (SQL / dataframe problems)
    if (clickTabId('database')) {
      const dbHtml = await waitStable(() => {
        const p = activePanel();
        return p && /content-database$/.test(p.id) && p.querySelector('table') ? p.innerHTML : null;
      }, 10000);
      if (dbHtml) rec.databaseHtml = await captureDatabase(activePanel());
    }

    // solution tab: official code + walkthrough
    const readCSolution = (timeout) => waitStable(() => {
      const p = activePanel();
      if (!p || !/content-solution$/.test(p.id)) return null;
      if (noSolutionYet(p)) return NO_SOLUTION;
      if (!p.querySelector('.cm-editor .cm-line') && !(p.querySelector('.prose') && p.querySelector('.prose').textContent.trim().length > 20)) return null;
      const html = cleanHtml(p);
      return html === lastSolution ? null : html;
    }, timeout);
    clickTabId('solution');
    let solHtml = await readCSolution(8000);
    if (!solHtml) {
      if (staleSolution((p) => cleanHtml(p) === lastSolution)) await reopenForSolution(location.pathname + location.search, item.num);
      solHtml = await readCSolution();
    }
    if (solHtml === NO_SOLUTION) { rec.solutionHtml = null; rec.noSolution = 'Solution coming soon'; }
    else if (solHtml) { rec.solutionHtml = solHtml; lastSolution = solHtml; }
    else {
      const p = activePanel();
      rec.solutionHtml = null;
      rec.error = p && /premium|upgrade|unlock/i.test(p.innerText) ? 'solution locked' : 'solution did not render';
    }
    clickTabId('question');
    return rec;
  }

  // ------------------------------------------------------------------ run
  // Hooks for run.ps1 (all optional when pasting by hand):
  //   window.DI_SKIP         slugs already complete on disk -> not fetched again
  //   window.DI_REFRESH_LIST true -> collect the question list again (picks up new questions)
  //   window.__DI_OUT        every record finished in this session, plus browser-saved ones
  //                          the disk copy lacks; run.ps1 copies these to disk as it goes
  //   window.__DI_META       list info (total, slugs) once the list is known
  const SKIP = new Set(window.DI_SKIP || []);
  const OUT = window.__DI_OUT = [];
  if (window.DI_REFRESH_LIST) await idb.set('list', null);
  let list = await idb.get('list');
  if (!list || !list.length) {
    console.log('[DI] Collecting question list…');
    STATE.phase = 'list';
    list = await collectList();
    if (stopRequested) {                       // stopped mid-list: keep nothing partial
      Object.assign(STATE, { stopped: true, phase: 'finished', finished: true });
      return;
    }
    await idb.set('list', list);
  }
  console.log(`[DI] ${list.length} questions in list.`);

  window.__DI_META = { section: SECTION, playlist: PLAYLIST || undefined, lang: LANG, role: CONFIG.role, difficulty: CONFIG.difficulty, name: CONFIG.name,
    filters: CONFIG.filters, total: list.length, slugs: list.map((q) => q.slug) };
  const doneKeys = new Set(await idb.keys());
  // records saved in the browser earlier but missing from the disk copy -> hand them over too
  for (const q of list) {
    if (doneKeys.has('q:' + q.slug) && !SKIP.has(q.slug)) OUT.push(await idb.get('q:' + q.slug));
  }
  let todo = list.filter((q) => !doneKeys.has('q:' + q.slug) && !SKIP.has(q.slug));
  if (TEST && TEST.limit) todo = todo.slice(0, TEST.limit);
  console.log(`[DI] ${list.length - todo.length} already saved, ${todo.length} to go.`);
  Object.assign(STATE, { phase: 'questions', total: list.length, done: list.length - todo.length, todo: todo.length });

  let i = 0;
  for (const item of todo) {
    if (stopRequested) break;
    i++;
    Object.assign(STATE, { index: i, current: `#${item.num} ${item.title}` });
    let rec;
    try { rec = await extractOne(item); }
    catch (e) { rec = { ...item, error: String(e) }; }
    rec.pos = list.indexOf(item) + 1;            // position in the site's list (display order)
    rec.listTotal = list.length;
    // keep failed ones out of the "done" set so a re-run retries them
    if (!rec.error) await idb.set('q:' + item.slug, rec);
    else await idb.set('err:' + item.slug, rec);
    if (rec.error) STATE.errors++; else STATE.done++;
    STATE.message = rec.error || '';
    STATE.lastDone = `#${item.num} ${item.title}`;          // the question that just finished
    OUT.push(rec);
    console.log(`[DI] ${i}/${todo.length} #${item.num} ${item.title}${rec.error ? '  ⚠ ' + rec.error : ''}`);
    if (rec.locked) { STATE.locked = true; console.error('[DI] Content is locked — sign in with an account that has access, then paste the script again.'); break; }
    await sleep(CONFIG.delayMs);
  }

  await DI.status();
  if (window.DI_NO_DOWNLOAD) {                 // run.ps1 reads window.__DI_JSON over the debugging port
    window.__DI_JSON = (await buildPayload()).json;
  } else if (!stopRequested && !TEST && !STATE.locked) {
    await download();
  }
  STATE.stopped = stopRequested;
  STATE.phase = 'finished'; STATE.finished = true;
  console.log('[DI] Finished. Re-paste the script to retry any questions that failed.');
})().catch((e) => {
  window.__DI_STATE = Object.assign(window.__DI_STATE || {}, { phase: 'failed', finished: true, message: String(e) });
  console.error('[DI] Failed:', e);
});
