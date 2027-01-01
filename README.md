<p align="center"><img src="docs/logo.png" width="420" alt="TopNote"></p>

Write messy notes in Khmer or English. TopNote organizes them, puts them in the right
folder, and makes a clean PDF when you want one. It works on Mac, Windows and Linux.

![TopNote on a Mac](docs/mac.png)

## Watch the video

[![Watch the TopNote video on YouTube](docs/video.jpg)](https://youtu.be/FZsExJ3scO8)

[What TopNote does, how to install it and how to use it](https://youtu.be/FZsExJ3scO8), in 3 minutes. It opens to everyone on 28 December 2026 at 7:00 PM, Cambodia time.

This is version 1. It works best on Mac. On Windows you may see some small issues.

## What it does

- **Organizes messy notes.** Write anything, click **Organize**, and the AI gives it a title, a summary, action items and a folder.
- **Draws pipelines.** Drag boxes, connect them with arrows, or tell the AI what to draw.
- **Answers questions** about your own notes in Chat.
- **Makes PDFs** of your notes and drawings.
- **Plays YouTube** next to your note, and can suggest videos about it.
- **Keeps passwords away from the AI.** Logins go into a separate file on your computer. Always write them with `/account`.

## Install

You need three free programs:

| | Mac | Windows | Linux |
|---|---|---|---|
| [Google Chrome](https://www.google.com/chrome/) | install it | install it (or use Edge, which you already have) | install it, or Chromium |
| [Python 3.9 or newer](https://www.python.org/downloads/) | install it | install it, and tick **Add python.exe to PATH** | you probably have it |
| [Git](https://git-scm.com/downloads) | type `xcode-select --install` in Terminal | install it | `sudo apt install git` |

Then open **Terminal** (Mac, Linux) or **Command Prompt** (Windows) and paste:

```
git clone https://github.com/EngMengeang/topnote.git
cd topnote
```

## Start

| | Do this |
|---|---|
| **Mac** | Double-click `start.command` in the `topnote` folder. The first start takes about a minute. |
| **Windows** | Double-click `start.bat` in the `topnote` folder. (In PowerShell, type `.\start.bat`.) |
| **Linux** | Type `sh start.sh` in the `topnote` folder. |

**The first time,** Chrome opens so you can sign in to Google. Sign in, go back to the text window, and press Return (Enter).
Keep that text window open while you use TopNote.

On a Mac, a small black bar appears at the top of the screen. Click it, or press **Option+Space**.
On Windows and Linux, TopNote opens in its own window.

## Use it

1. **Write.** Type your thoughts, one per line. It saves by itself.
2. **Organize.** Click **Organize** (Command+Return, or Ctrl+Enter). Your note gets a title and a folder.
3. **Read and change it.** Click a note on the left to open it. Click its title to rename it.
4. **Make PDF.** Click **Make PDF** when the note is ready.
5. **Draw.** Click the draw button at the top, or type `/pipeline how an online order works` and the AI draws it. Drag a box to move it, double-click to rename it, and click the green **+** for an arrow.
6. **Delete.** Point at a note or a folder, click **•••**, then **Delete**. It asks twice, then moves it to the Trash (the Recycle Bin on Windows), so you can still put it back.

Useful commands, typed at the start of a line:

| Command | What it does |
|---|---|
| `/account Kaggle: email password` | Keeps a login in a separate file. The AI never sees it. |
| `/private Work: text` | Saves the note exactly as you wrote it, without the AI |
| `/find budget` | Searches your notes |
| `/pipeline how an online order works` | The AI draws it. Without words, you draw it yourself |

Everything else is in the [full guide](docs/GUIDE.md).

![TopNote on Windows and Linux](docs/window.png)

## Update

In the `topnote` folder, type `git pull`, then start TopNote again. Your notes are not in that folder, so they are safe.

## Your notes and your privacy

- Notes are ordinary text files on your computer, in `Documents/TopNote`. You can choose another folder in Settings.
- When you use the AI, the text of that note or question is sent to Google. Notes saved with `/private` and password files are not.
- TopNote also looks for passwords in ordinary text and hides them, but it can miss one. Use `/account` for logins.
- Password files are plain text on your computer, not encrypted. A note's PDF shows its logins unless you turn that off in Settings.
- **Never share your `chrome-profile` folder.** It holds your Google login.

## If something goes wrong

| Problem | Do this |
|---|---|
| Google asks if you are human | Tick the box in the Chrome window. TopNote goes on by itself. |
| "Close the other TopNote window first" | It is already running. Close it, then start again. |
| Windows says it can't find Python | Install Python again and tick **Add python.exe to PATH**. |
| The Mac shows a window, not the black bar | Type `xcode-select --install` in Terminal, then start again. |
| The Mac blocks `start.command` | System Settings, Privacy & Security, **Open Anyway** |
| Google blocks the AI often | Use your own [Gemini API key](https://aistudio.google.com/apikey): make a file called `.env` in the `topnote` folder with the line `GEMINI_API_KEY=your key` |

The AI normally works through Google's own website in Chrome, so it can stop working when Google changes that page.

## For developers

Python with no packages to install, SwiftUI for the Mac bar, and one HTML page for Windows and Linux.

```
python3 -m unittest discover -s tests   # the program
python3 tests/web_check.py              # the Windows and Linux window, in a hidden browser
python3 tests/ui_check.py               # the Mac bar
```

GitHub runs the first two on Windows, Linux and Mac after every change, and starts the real app there.

## Owner

TopNote is made and owned by [EngMengeang](https://github.com/EngMengeang). © 2026 EngMengeang. All rights reserved.
