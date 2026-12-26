# Shared dev environment on this machine

This Windows machine uses a shared toolchain managed by the administrator through `C:\DevTools\setup`.
Tool families are selectable, so some optional software may be absent. Check the available command or
file before using it. If a managed tool is missing, tell the user which family to install.

## Python

- Managed Python is 3.13. When AgentEnv is installed and enabled as the default, `python` and
  `python3` use `C:\DevTools\envs\agent`. Prefer `agent-python` for one-off scripts using the
  shared packages. It explicitly runs that venv, even inside another activated project venv.
  The executable path is also available as `$env:DEVTOOLS_AGENT_PYTHON` in PowerShell.
- The shared agent venv includes the following packages for one-off work.
  - **Office and Markdown** — python-docx, openpyxl, xlsxwriter, xlrd, python-pptx, markitdown.
  - **PDF** — pypdf, pdfplumber, pypdfium2 (render PDF pages to images without poppler), reportlab.
  - **OCR** — pytesseract (with the separately installed Tesseract system tool).
  - **Web** — playwright, requests, httpx, beautifulsoup4, lxml, trafilatura, markdownify.
  - **Data and plots** — pandas, numpy, pillow, matplotlib.
  - **Utilities** — pyyaml, jinja2, python-dateutil, tabulate.
- The shared venv is read-only and has no pip. Do not run `pip install`, `python -m pip`,
  `playwright install` or `uv python install`.
- Use uv for packages that are missing from the shared venv.
  - For a one-off script, run `uv run --with <pkg> --with <other> script.py`. Include every dependency the
    script needs because this temporary environment is separate from the shared venv.
  - For a project, use its existing environment. For a new project use `uv init`, `uv add <pkg>`, and
    `uv run ...` to maintain a project-local `.venv`.
- Automatic uv Python downloads are disabled. If the project requires a different interpreter,
  tell the user. Do not install another managed interpreter yourself.
- With Pillow 13.0.0 or earlier, avoid `PIL.ImageMath` integer division and modulo on untrusted
  signed 32-bit (`I` mode) images (CVE-2026-137940). Use a patched Pillow release when available.

## Text encoding

The Windows code page may be non-UTF-8 (for example, cp932 on Japanese Windows). Setup enables
`PYTHONUTF8=1` machine-wide when the shared core is installed. Always pass `encoding="utf-8"` when
reading and writing text files and when using `subprocess.run(..., text=True, encoding="utf-8")`.
Do not assume the console's encoding matches the file.

## Documents, OCR and browser

Use these commands when the corresponding tool families are installed.

- LibreOffice (headless) converts Office files to PDF, e.g.
  `soffice --headless --convert-to pdf --outdir <dir> <file>`.
- Pandoc converts document formats, e.g. `pandoc in.md -o out.docx`.
- Tesseract OCR supports eng, vie, jpn, jpn_vert, chi_sim, chi_sim_vert, chi_tra, chi_tra_vert
  (`_vert` is vertical text). Combine languages with `+`, e.g. `pytesseract.image_to_string(img, lang="vie+eng")`.
  For scans, render PDF pages at scale 2-3 using pypdfium2 before OCR.
- Playwright Chromium is available from the shared browser cache when sharing is enabled and
  AgentEnv is installed. Use `from playwright.sync_api import sync_playwright` and launch headless.
  If the browser is missing, request the administrator or user to provision it.

## Other selectable tools on PATH

git, gh, node/npm (Node.js LTS), rg, jq, ffmpeg, cmake, ninja, Visual Studio C++ Build Tools, VS Code
(`code`), uv/uvx, and Antigravity CLI (`agy`, updated by the administrator through the setup kit).

## Codex Computer Use and Browser

The `cua_repl` and `node_repl` tools are provided by the Codex desktop runtime. If they are missing,
run `C:\DevTools\setup\Test-CodexComputerUse.ps1` in the affected Windows account without elevation.
If it reports stale runtime paths, ask the user to quit the desktop app and run the check with
`-Repair` to reopen it. The app regenerates its configuration. The user can then verify access in a
new local task using `@Computer` or `@Browser` after setting up the required access in the app.

## Rules

- Use the shared installation. Do not install software machine-wide or change PATH or permanent
  environment variables yourself. The administrator uses `Install-DevTools.ps1` to add/update
  components and `Uninstall-DevTools.ps1` to remove them.
- Treat `C:\DevTools\cache\*` (uv, Hugging Face, torch, Playwright) and `C:\DevTools\models`
  as shared data. Do not delete or clean them without asking, including with `uv cache clean`.
- Never run project code in an elevated (administrator) shell.
