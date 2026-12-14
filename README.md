# DataInterview extractor

Saves DataInterview **Questions** (`/questions`), **Coding** problems (`/coding`) and **Coding playlists** (`/coding/playlist/...`) as Markdown, one file per item, **Roadmap courses** (`/courses/...`) lesson by lesson as PDF and/or Markdown, and **Roadmap outlines** (`/roadmaps`, each of your roadmaps' topics and steps) as Markdown and PDF. It uses your own signed-in account in a separate Chromium window.

Put the scripts in a folder named `extraction_script` (for example `<media>\extraction_script\`). Output goes beside it, into `Questions\`, `Coding\` and `Roadmaps\` in the same parent folder (`<media>`).

To get them, from inside `<media>`:

```powershell
git clone https://github.com/dsouzaankit/datainterview-extractor extraction_script
```

## Requirements

- **PowerShell 7** (`pwsh`). `winget install Microsoft.PowerShell`
- **Chromium**. `winget install Hibbiki.Chromium`
- **Python 3** on PATH (standard library only)
- A datainterview.com account with access to the content

## Run

Right-click **`run.ps1`** > **Run with PowerShell**, or run:

```powershell
pwsh -File .\run.ps1
```

1. The picker asks for the following. Enter on any step keeps the saved choice.
   - **Sections**: any of Questions, Coding, Playlists, Courses, Outlines (Outlines asks nothing more)
   - **Roles**: one or more, e.g. Data Engineer (only for Questions and Coding)
   - **Difficulties**: Easy, Medium, Hard, or All, one combined list (only for Questions and Coding)
   - **Playlists**, only if Playlists is ticked: a checklist of the playlists linked from the Coding page (Data Engineering, FAANG SQL 50, DSA 150, MLE Coding 75, Meta SQL, Pandas Pro, Stats Superhero, ML Ninja, Learn Python in 14 Days, Learn NumPy in 14 Days, Learn SQL in 21 Days), and an **Other** item: tick it to type more playlists as slugs or addresses (e.g. `https://www.datainterview.com/coding/playlist/data-engineering`). Playlists you type are remembered and appear next time as ticked items marked "(typed earlier)".
   - **Languages**, only if Coding or Playlists is ticked:
     - algorithm and other problems: Python (default), C++, Java, JavaScript, TypeScript, C#, or the site default
     - database (SQL) problems: Pandas (default), PySpark, Polars, MySQL, PostgreSQL, Snowflake, Spark SQL, T-SQL, Oracle, R dplyr, or the site default
   - **Courses**, only if Courses is ticked: the roadmaps (Data Engineer, AI Engineer), then their courses (all ticked the first time), then how to save lessons: PDF and Markdown (default), PDF only, or Markdown only
   - **Output root**: default the folder that holds `extraction_script` (`<media>`)

   Checklists: arrow keys move, Space ticks, A ticks all or none, Enter confirms. The ticked items are listed under the checklist. If you move to an item and press Enter without ticking anything, it asks whether you meant only that item, to add it, or to keep the ticked ones. Single choices: arrow keys and Enter. At the end a summary shows what will run: Enter starts, B goes back to change. Esc cancels.
2. Chromium opens with its own profile in `%USERPROFILE%\.datainterview-browser`. The first time, or whenever you're signed out, it opens the login page. Sign in there and the run continues by itself. With a saved sign-in (`-SetLogin`, below) it signs in by itself.
3. Each item's Markdown is written as soon as the item is captured. The list index is refreshed after every item. (On some drives, File Explorer doesn't show new files until you press F5.)
4. **Press Enter** in the console to stop after the current item. Press Enter again at the end to close the window.
   While a run is going, the PC won't go to sleep on its own (closing the lid or choosing Sleep still works). If the connection to the browser is lost anyway, e.g. after sleep, or the browser stops answering for 5 minutes, the run reconnects and carries on instead of waiting forever.

## Options (`run.ps1`)

| Option | Effect |
|---|---|
| `-UseSaved` | Skip the picker and use `config.json` |
| `-OutDir <folder>` | Output root for this run only. Relative paths start from the media folder |
| `-Refresh` | Also visit lists that are already complete, to pick up items added on the site since |
| `-Rebuild` | Write the Markdown again from the records saved in `extraction_script\data`, without the site or the browser (see below) |
| `-CheckOnly` | Check the browser connection and sign-in, then exit |
| `-SetLogin` | Save your email and password for automatic sign-in, then exit (see Saved sign-in) |
| `-ClearLogin` | Remove the saved sign-in, then exit |
| `-KeepBrowser` | Leave the browser open at the end (see below) |
| `-Port <n>` | DevTools port, default 9227 |

## What is captured

**Questions:** the question statement, hints, roles, companies, levels and tags, Similar Questions (as site links), and the solution.

**Coding:**
- **Description tab:** the statement, table schemas and expected output, Function contract (inputs and returns), Examples (every example, including collapsed ones), Constraints, Hints, roles/companies/levels/tags, Similar Questions (as site links), any other titled section, and starter code in the chosen language
- **Database tab** (database problems only): the schema as a Column / Type table per input table (the site draws it as a diagram), the expected result's columns, and every row of each input table and of the expected result. The site previews 5 rows per table; the extractor opens each table's Expand view to get all of them.
- **Solution tab:** the solution code in the chosen language, and the walkthrough

Some questions (all Behavioral ones, at present) have no solution on the site yet; the Solution tab only says "Solution coming soon". These are saved as complete, with a note in place of the solution, and are not retried. When the site, moving from one item to the next, keeps showing the previous item's solution instead of that note, the extractor goes to the list page and back to the item, which shows the right tab. A few problems are very large and freeze the page for 10–30 s while they render (e.g. Coding #1775 Find Right Interval, #1816 Array Nesting and #1880 Global and Local Inversions); waits count only the time the page is responsive, so these are not reported as "problem did not render".

**Playlists:** every problem in the playlist, in playlist order, captured exactly like a Coding problem (all tabs, chosen language). The list comes from the playlist page's own data: each problem's number, slug, difficulty, companies and default language.

The site remembers the last language used and ignores the one in the address. So the extractor picks the language from the page's language menu and checks the switch worked before capturing. If a problem doesn't offer that language, it keeps the problem's own language and notes this in the file.

Code samples shown in the site's small code viewers (with a language label, line numbers and a Copy button) become fenced code blocks tagged with that language, such as `python` or `text`. The label, line numbers and Copy button are dropped, and `#` comments inside stay code rather than turning into headings. Math (for example in Constraints and complexity notes) is written once, as LaTeX between `$` signs, such as `$O(n \cdot k)$`, or between `$$` lines for a formula on its own line; Obsidian, GitHub and VS Code show it as formatted math, and elsewhere you see the LaTeX source. Markdown written before these fixes (before 2026-12-12 15:50) has the code viewers' label and line numbers as stray lines and each formula repeated several times run together; `run.ps1 -Rebuild` rewrites it from the saved records.

### File layout

A Questions file:

```
# <num>. <title>            header: company, topic, difficulty, level, roles, tags, source link
## Question
## Hints                    each hint collapsible
### Similar Questions       - [Title](site link) · Difficulty · Topic
## Solution
```

A Coding file (sections the problem doesn't have are left out):

```
# <num>. <title>            header: as above, plus the language saved
## Description
### Tables and expected output
### Function contract       one table: Inputs and Returns rows, each with name and type
### Examples
#### Example 1
##### Input                code block
##### Output               code block
#### Example 2 ...
### Constraints
### <any other titled section>
## Hints
### Similar Questions
## Starter code
## Database
## Solution
### Solution Code
### Walkthrough
```

## Output

Each list gets a folder named after its chosen options. Inside it, each run gets its own timestamped folder holding **only the items captured in that run**, with that run's index beside it:

```
<root>\Questions\<options>\<run>.md                               index of that run's items (checkboxes)
<root>\Questions\<options>\<run>\<topic>\<pos>-<num>-<slug>.md     one file per question
<root>\Coding\<options>\<run>.md
<root>\Coding\<options>\<run>\<topic>\<pos>-<num>-<slug>.md
<root>\Questions|Coding\<options>\all_runs.md                       combined index across all runs
```

- **`all_runs.md`** lists every item saved for the list so far, in list order within each topic, each linked to its file in whichever run folder holds it, with the run's timestamp. If an item has files in several runs (a failure re-captured later), it links the newest. Items whose Markdown is in an older-layout folder (`<root>\Coding\<run>\<list>\`, from before options folders) are linked there. Older-layout files are matched by problem number and slug only, not language, so if the same list was once extracted in another language under the old layout, it may link that copy. It is refreshed at the end of each run of the list, when a complete list is skipped (only if something changed since it was written, as rebuilding it reads every saved record, which is slow on cloud drives), and by `-Rebuild`. Boxes ticked in it or in any run's index are kept.
- **Complete folder:** when a run finishes a list, a folder `<run>_complete` is written beside that run's folder with every item of the list, not just the ones the run captured (the items may be spread over several run folders, if runs were stopped or items failed and were retried later), and its index heading says "complete". Ticked boxes are carried over, and `all_runs.md` then links to it. A list finished in a single run gets one too, so every finished list has a `_complete` folder (the run's own folder then holds the same items; cleanup with `-Keep 1` removes it). A list skipped as already complete gets one the same way if it has none yet.
- **Finding the full copy:** the newest complete folder of a list has `_complete` added to its name, on the folder and its index (e.g. `2026-12-13_101458_complete\` and `2026-12-13_101458_complete.md`), so it is the one to open. It is written beside the folder of the run that finished the list, which keeps only that run's items. Only one folder per list has the suffix: when a newer complete copy is made (a later run, e.g. with `-Refresh`, added items, and the list was finished again), the suffix moves to it and the older one gets its plain name back. A complete folder made before the suffix existed gets it on the next run of that list. (A shortcut or junction pointing at it isn't used: cloud-mounted drives such as rclone ones can't hold them.)

- `<options>` joins the list's chosen options: `data_engineer_medium` for Questions; for Coding the two languages are added, `ai_engineer_medium_python_pyspark` (coding language, then database language; `sitedefault` if left to the site).
- A playlist's folder is `playlist_<name>_<coding language>_<database language>`, e.g. `Coding\playlist_meta_sql_python_postgres\`. Inside a run folder, files are grouped by the playlist's own sections and numbered in playlist order, and the index is titled "Coding Playlist: <title>". Each file links back to its playlist.
- `<run>` is the run's start time to the second, `yyyy-MM-dd_HHmmss` (e.g. `2026-12-12_134502`). Every list processed in one run uses the same timestamp.
- Running the same options again goes into the same `<options>` folder and adds a new `<run>` folder with whatever that run captures (items not saved before, and earlier failures that now succeed). So the run folders side by side hold mutually exclusive partial extracts; together they make up the list. Items saved by earlier runs are not written again.
- A run that captures nothing new (for example, a list that is already complete) makes no run folder.
- A problem that appears in several lists (e.g. a role list and a playlist) is saved separately for each.
- To remove old run folders, use `cleanup.ps1`; to remove everything, `cleanup_all.ps1` (see below).

- `<pos>` is the item's position in the site's list, zero-padded (e.g. `005-1911-accurate-project-forecasting.md`), so files sort in the order the site shows them. `<num>` is the site's own question number. The index lists items in the same order within each topic, each line starting with its position.
- If positions shift within a run folder (for example, after `-Refresh` picks up new items), its files are renamed to match and the old names are removed.
- Boxes you tick in a run's index stay ticked when that index is refreshed during the run.
- Folders this tool creates contain a `.datainterview-extract` marker. If a folder of the same name exists that this tool didn't create, output goes to `<name>.extracted\` beside it, and the index to `<name>.extracted.md`. Existing files are never overwritten.

**Jumping around a file:** Markdown has no bookmarks, but most Markdown viewers list a file's headings in an outline you can click to jump to. In Typedown, Ctrl+Shift+L opens the sidebar, which has an **Outline** tab (clicking a heading in the file highlights its entry in the tab, so you can see where you are); in VS Code, it's the **Outline** section of the Explorer sidebar (Ctrl+Shift+E); in Typora, View > Outline (Ctrl+Shift+1). The outline lists each topic's `## Topic (count)` heading in a run index or `all_runs.md`, an item's sections (Question, Hints, Solution; Description, Examples, Solution Code and so on), a course lesson's headings (plus `## Step N` in guided lessons), and a roadmap outline's topics. The PDFs have no bookmarks.

## Roadmap courses

Courses are saved lesson by lesson, in the same Chromium window and sign-in as everything else:

```
<root>\Roadmaps\<roadmap folder>\<NN course>\NN - Lesson title.pdf
<root>\Roadmaps\<roadmap folder>\<NN course>\NN - Lesson title.md
<root>\Roadmaps\<roadmap folder>\<NN course>\_index.md        every lesson in order, linking its Markdown and PDF
```

- The roadmaps, their courses and the folder names are listed in `roadmaps.psd1`; edit it when a roadmap changes.
- Lessons are numbered in the order of the lesson sidebar (only the sidebar's lesson list is read; links in the lesson text, the breadcrumb and Previous / Next are ignored). In courses whose sidebar groups lessons into sections (Product SQL: YouTube, Instagram, OpenAI), the section lessons come first, so they keep the numbers of PDFs made before, and the loose pages (Product SQL's hands-on exercises) are numbered after them.
- A lesson is skipped when what you asked for already exists: its PDF and/or its saved record. A PDF counts only if both its number and its title match the lesson: the sidebar title, or else the heading of the lesson page, which is then opened to check. Matches are noted in `extraction_script\data\course_<course>\_meta_pdfs.json`, so later runs skip them without opening the page.
- Only these saved files decide what is done: marking a lesson complete or incomplete on the site makes no difference, and the run never marks lessons itself. To extract a lesson again, delete its PDF from the course folder and/or its record `extraction_script\data\course_<course>\q_<lesson>.json`; for a whole course, move its PDFs elsewhere and delete `data\course_<course>`.
- **PDF**: answers behind "Reveal" / "Show answer" buttons are opened first, lazily loaded blocks are scrolled into view, the site's header and sidebar are hidden, long code lines wrap, and wide tables are shrunk to the page (A4). Guided lessons (SQL, Polars, Spark), which show one step at a time, get every step in one PDF.
- **Markdown**: the lesson's text, with code blocks and math converted as described above. A guided lesson gets a `## Step N` section per step, plus its lesson notes. Each lesson is saved as a record in `extraction_script\data\course_<course>\`, so `-Rebuild` can write the Markdown again (PDF-only exports keep no records).
- A short lesson (a few bullets and a diagram) counts as loaded once its text stops changing for 3 seconds.
- A lesson's video (YouTube or Vimeo) is kept as a link: in the Markdown, and printed under the player in the PDF. A video-only lesson (just the title, the instructor and the video, such as ML System Design's "Design ChatGPT") counts as loaded as soon as the video is there. Lessons saved before video links were added keep their Markdown without them: delete their records to extract them again.
- Lessons that show the paywall are reported as GATED; after three in a row the course stops, so you can check the sign-in.
- When the course's order has changed since its files were made, each lesson's PDF and Markdown are renamed to its number now (found by title), its saved record gets the new number and its Markdown is written again; the run lists what it renamed. Earlier versions could read the order wrongly (Knowledge Graphs, Snowflake); the next run of those courses puts their files right.
- A PDF with a lesson's number but a title that is no lesson of the course is left alone and reported as CONFLICT, with no new PDF for that lesson. Move it elsewhere (or delete it) to print that lesson.

## Resuming

Every captured item is saved in `extraction_script\data\<list>\` as `q_<slug>.json`, or as `err_<slug>.json` if it failed. Coding lists use `extraction_script\data\coding_<list>_<coding language>_<database language>\`, playlists `extraction_script\data\coding_playlist_<name>_<languages>\`. Coding records are kept per language pair, so choosing other languages starts a separate extract instead of skipping problems saved in another language. (Stores saved before this split are adopted automatically the first time you run with the languages they were saved in.) A combined `datainterview_*.json` with everything saved so far is written at the end.

**The files in `extraction_script\data` are the only memory** of what has been captured. Each run collects the list from the site afresh, then skips the items saved there. So to make a list start over, delete its folder in `extraction_script\data` (for Coding, the one with the languages you want, e.g. `coding_ai_engineer_medium_python_pyspark`). Deleting Markdown output does not do that: saved items are still skipped, and show in `all_runs.md` as having no Markdown file until you run `-Rebuild`.

**Rebuilding Markdown:** `pwsh -File run.ps1 -Rebuild` (add `-UseSaved` to reuse the last choices) writes every saved item of each chosen list, failed ones included, into a new run folder `<options>\<run>\` with its own index, marked "rebuilt", and refreshes `all_runs.md` to link to it. It doesn't open the browser or visit the site, so it takes seconds, and items show what was captured when they were saved (items saved by an older extractor lack the sections added since). Lists with nothing saved are reported and skipped. Use it after deleting Markdown output, or after a change to how Markdown is written.

Nothing is stored in the browser. (Earlier versions kept progress in a browser database; the extractor deletes those databases, the ones named `di_extract_…`, the next time it runs. The site's own data in the Chromium profile, including your sign-in, is left alone.)

Run again with the same choices and it carries on where it stopped: saved items are skipped, failed ones are retried, and complete lists are skipped. Use `-Refresh` to pick up new items on the site.

Items saved by an older version of the extractor lack the sections added since (Function contract, Examples, Similar Questions). To capture them again, delete that list's folder in `extraction_script\data\` and run again. Changes that affect only the Markdown layout need no new extraction: run `build_markdown.py` on the saved `datainterview_*.json`.

If the browser loses the page, the script reinjects itself, up to 5 times. If the content becomes locked, it checks sign-in again.

An item counts as locked when the site shows its note that the full question, hints and solution are part of Premium, which happens when the session has ended or the account has no access. The site briefly shows that note on every page while it checks the account, so the extractor waits up to 15 seconds for it to go before calling an item locked. The run then stops the list at once, signs in again (with the saved sign-in, or by waiting for you in the window), and carries on; locked items are retried. If items are still locked after signing in three times, that list stops, and the run moves on to the next one.

### Saved sign-in

`.\login.ps1` (or `pwsh -File run.ps1 -SetLogin`) asks for your datainterview.com email and password and saves them in `config.json` under `Login`. From then on, whenever the run finds itself signed out, at the start or partway through, it fills in the login form itself.

- The password is encrypted with Windows DPAPI, so only your Windows account on this PC can read it. A copy of `config.json` on another PC or account can't be decrypted; run `-SetLogin` there.
- `config.json` is not committed to git (`.gitignore`). The picker keeps the saved sign-in when it saves your choices. Full cleanup's Settings part deletes `config.json`, sign-in included.
- Only email and password accounts work. With Google or GitHub sign-in, a CAPTCHA, or a code check, or after two failed attempts in a run, the run waits for you to sign in in the window, as before.
- `.\login.ps1 -Clear` (or `run.ps1 -ClearLogin`) removes it.

## Cleaning up old runs

Right-click **`cleanup.ps1`** > **Run with PowerShell**, or run `pwsh -File .\cleanup.ps1`.

1. It lists the run folders under `<root>\Questions\<options>\` and `<root>\Coding\<options>\` (and older-layout ones directly under `Questions\` and `Coding\`), newest first, list by list.
2. It asks how many of the newest runs **of each list** to keep. Enter keeps the last answer, 3 the first time. Lists are counted separately, so running one list later never pushes out another list's newest runs.
3. It shows the folders it would remove, with file counts and sizes, and removes them only after you type Y. They go to the Recycle Bin, except on drives that have none: network and removable drives (such as a mapped cloud drive). There they are deleted permanently, and the script says so before asking.

- Each run folder holds the only Markdown copy of the items that run captured, so removing an old run removes those items' Markdown (their records in `extraction_script\data` are kept). A run's index file is removed with its folder. In the list's `all_runs.md`, links into removed folders are turned into plain text marked "Markdown removed with its run folder". A list folder left completely empty is removed too.
- A list's newest complete copy (`<run>_complete`) is never removed, however few runs you keep; it is listed as left alone. With `-Keep 1`, a finished list is left with its newest run and its complete copy. The complete copy counts as newer than the folder of the run that made it, so for a list completed by its last run that is the complete copy alone.
- Only folders named like a run timestamp are considered. A run folder holding anything these tools didn't write is left alone, and the reason is shown.
- The saved records in `extraction_script\data` are never touched, so resuming still works. If a run folder was removed by mistake, `run.ps1 -Rebuild` writes the Markdown of the chosen lists again from those records (into a new run folder marked "rebuilt"), in seconds and without the site.
- Options: `-Keep N`, `-WhatIf` (preview only), `-Yes` (no confirmation), `-Permanent` (delete instead of the Recycle Bin; cannot be undone), `-OutRoot <folder>`.

## Roadmap outlines

**Outlines** saves the top-level page of each roadmap on your account (`/roadmaps`, "My roadmaps"), in the same Chromium window and sign-in:

```
<root>\Roadmaps\<Title> . <level · goal · length>\_roadmap.md
<root>\Roadmaps\<Title> . <level · goal · length>\_roadmap.pdf
```

- One folder per roadmap, named like the course folders (e.g. `Data Engineer . Senior+ · Interview prep · 6 months`), so a roadmap's outline sits beside its courses. Two roadmaps with the same title but another length (2 weeks, 6 months) get separate folders.
- Each outline has the roadmap's summary (estimated pace, progress, next step), a table of its topics, and for each topic its **Learn** and **Practice** steps in order, with each step's label (e.g. "Coding question · hard", "Hands on practice") and a link to the full course.
- **Markdown** links each step to your saved copy where there is one: a course lesson's Markdown (and its PDF beside it), found by lesson number from the course's saved records or else by title; a coding problem's newest saved Markdown under `Coding`. Other steps link to the site. Run Courses first if you want the lesson links; Outlines runs after Courses in the same run.
- **PDF** is the same outline printed by the browser (A4); its links go to the site.
- The capture only opens roadmaps, topics and tabs; it changes nothing on your account. Three roadmaps take about half a minute.
- Every run reads the outlines afresh and writes both files again. The capture is kept in `extraction_script\data\roadmap_outlines\outlines.json`, so `-Rebuild` writes the Markdown again without the site (the PDFs are left as they are).

## Full cleanup

Right-click **`cleanup_all.ps1`** > **Run with PowerShell**, or run `pwsh -File .\cleanup_all.ps1`. It lists what it can remove; **press Enter for the full cleanup** (parts 1-4), or type numbers such as `1,4`, or `Q` to quit:

| # | Part | What it removes |
|---|---|---|
| 1 | Markdown output | Every run folder, run index (`<run>.md`) and `all_runs.md` under `Questions` and `Coding`, older-layout run folders too, and list folders left empty; course lesson Markdown and `_index.md`, and roadmap outlines' `_roadmap.md`, under `Roadmaps` (course and outline PDFs are kept). Saved records are kept, so `run.ps1 -Rebuild` can write it all again in seconds. |
| 2 | Saved records | `extraction_script\data`: the captured items themselves. After this, every list is extracted from the start again (about 10 seconds per item). |
| 3 | Settings | `config.json` (picker choices and saved sign-in) and `cleanup.json` |
| 4 | Temp files | `datainterview_*.json` the runner leaves in `%TEMP%` |
| 5 | Browser profile | `%USERPROFILE%\.datainterview-browser`: signs you out of the site. Only when chosen by number; close the extraction browser first. |

- It shows everything it found, then asks: **press Enter to delete**, or N to cancel. So Enter, Enter, Enter runs the full cleanup and closes the window. That includes the saved records: to keep them, type `1,3,4` at the menu instead of pressing Enter.
- Only what these tools wrote is removed. A run folder holding other files, a file in `data` that isn't a saved record, and your own folders (such as `ign`) are left alone and listed.
- Everything is **deleted permanently** by default and cannot be restored. Add `-RecycleBin` to send items to the Recycle Bin instead, where the drive has one (a network drive has none, so there they are always deleted).
- From a console: `pwsh -File .\cleanup_all.ps1 [-Markdown] [-Records] [-Settings] [-Temp] [-BrowserProfile] [-All] [-OutRoot <folder>] [-RecycleBin] [-Yes] [-WhatIf]`. Naming parts skips the menu; `-All` is parts 1-4; `-WhatIf` shows what would go and removes nothing.

## Files

| File | Role |
|---|---|
| `cleanup.ps1` | Removes old run folders, keeping the newest N runs |
| `cleanup_all.ps1` | Full cleanup: Markdown output, saved records, settings, temp files and, if chosen, the browser profile |
| `run.ps1` | Starts Chromium, checks sign-in, runs the extractor, saves each item, writes the Markdown |
| `courses.ps1` | Roadmap courses: saves each lesson as PDF and/or Markdown (loaded by `run.ps1`) |
| `course_page.js` | Runs in each lesson page: finds lessons and steps, reveals answers, keeps video links, prepares the page for printing |
| `outlines.ps1` | Roadmap outlines: each of your roadmaps as `_roadmap.md` and `_roadmap.pdf` (loaded by `run.ps1`) |
| `roadmap_page.js` | Runs in the `/roadmaps` page: opens each roadmap, topic and tab and reads the steps |
| `roadmaps.psd1` | The roadmaps, their courses and output folder names |
| `config.ps1` | Interactive picker, saves `config.json` |
| `common.ps1` | Helpers shared by `run.ps1`, `config.ps1` and the cleanup scripts: output root, run-folder names, finding Python (loaded by them) |
| `login.ps1` | Saved sign-in: run it to save your login (`-Clear` removes it), and signing in again when a session ends (loaded by `run.ps1`) |
| `extract_datainterview.js` | Runs in the page and captures each item. Can also be pasted into the browser Console on a list page |
| `build_markdown.py` | Converts captured JSON to Markdown. `python build_markdown.py <json> --out <folder>`; also `--index-only`, `--one <record> --name <list>`, `--force` |

## Console use (without `run.ps1`)

Open a filtered list page or a playlist, e.g. `/questions?roles=data_engineer&difficulty=medium`, `/coding?roles=Data%20Engineer&difficulty=medium` or `/coding/playlist/data-engineering`, and paste `extract_datainterview.js` into DevTools → Console. When it finishes it downloads a JSON file; convert it with `build_markdown.py`.

For Coding languages, set this before pasting:

```js
window.DI_CODING_LANG = { code: 'python', db: 'pandas' }
```

Console helpers: `DI.status()`, `DI.stop()`, `DI.download()`, `DI.reset()`.

Pasted by hand, the extractor keeps captured items in memory only: keep the tab open until it finishes, or use `DI.download()` to save what it has so far. A pasted run cannot resume after the tab is closed; runs started by `run.ps1` can, because every item is saved to disk as it goes.

## Notes

- A Coding list is slow: each problem needs a language switch and three tabs. Allow roughly 10–15 seconds per problem; 800 problems take a few hours. Stop and resume whenever you like.
- Speed is not throttled on purpose: the only deliberate pause is 1.5 seconds between items. The browser `run.ps1` opens has Chrome's background slow-down turned off. Without that, after a few minutes in the background (minimised or covered) Chrome runs the page's timers once a minute, and each item takes 60 seconds. If the run reuses a browser that was already open, close it and run again so it is reopened with these settings.
- When you press Enter to close at the end (after a finish, a stop with Enter, or an error), `run.ps1` closes the browser if it opened it, so the next run starts it afresh with current settings. A browser that was already open when the run started is left alone, and `-KeepBrowser` keeps it open. Ctrl+C or closing the PowerShell window leaves it open. The sign-in is kept either way: it's in the browser profile.
- The content is your account's paid material. Keep the output for your own study.
