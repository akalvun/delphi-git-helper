# Git Helper
![Git Helper](docs/screenshot.png)

A small **Delphi (VCL)** desktop tool that puts the everyday Git commands
behind buttons. Instead of typing `git add` / `git commit` / `git push` in a
console, you pick a repository folder, type a commit message, and click.

It was built to scratch a real itch: running the same Git commands by hand,
over and over, on the same repositories.

## What it demonstrates

- **Launching an external process** (`git.exe`) with `CreateProcess`
- **Capturing stdout and stderr** through an anonymous pipe and showing the
  combined output in the UI
- Reading the process **exit code** to report success or failure
- A code-built VCL UI (no design-time component placement)

## Features

- Pick any local Git repository folder (with validation that it contains a
  `.git` directory)
- One-click **Status**, **Add all**, **Commit** (with a message field) and
  **Push**
- Combined command output shown in a monospaced log, newest action at the
  bottom
- Buttons disable while a command runs, with an exit-code summary in the
  status bar

## Tech stack

- Delphi (VCL)
- Windows API: `CreateProcess`, anonymous pipes (`CreatePipe`, `ReadFile`)
- UTF-8 decoding of Git output

## Project structure

```
GitHelper.dpr   Project file
MainForm.pas    Main form: process launching, pipe capture, UI
MainForm.dfm    Minimal form definition (UI is created in code)
```

## How to run

1. Open `GitHelper.dpr` in RAD Studio.
2. Set the target platform to **Win64**.
3. Build and run. **Git must be installed and available on the system PATH.**
4. Select a repository folder, type a commit message, and use the buttons.

## Design note

`RunGit` runs each command **synchronously** — it waits for the process to
finish before returning. This keeps the logic simple and predictable; the
window is briefly unresponsive during a long `push`. For a small personal
helper that trade-off is intentional. Moving the call onto a background
thread would be the natural next step.

## License

MIT — see [LICENSE](LICENSE).
