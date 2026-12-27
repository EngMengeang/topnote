# TopNote: the full guide

This describes the Mac bar. The window on Windows and Linux has the same notes, folders, drawings, chat, YouTube and PDFs,
but no floating bar, and no Option+Space. All the looks are there too. There, use Ctrl where this guide says Command.

- Your saved notes are listed on the right: click one to read or change it
- Three tabs on the right: Notes, Chat and YouTube (Command+1, 2, 3)
- Chat answers from your notes and names the note it used. It never sends password files or notes saved with `/private`.
  "My notes" off: the AI gets only your question. The chat is not saved; "Save as note" keeps an answer.
- YouTube: songs YouTube recommends to you, your liked videos and your playlists, with the Google login TopNote already has.
  Other videos come when you search. The video plays inside TopNote, small in the tab or big on the page, and goes on when TopNote is closed.
- "For this note" finds videos about the note on the page. "Auto" does it by itself. The AI reads the note to choose the searches;
  logins and notes saved with `/private` are never sent.
- Search looks inside your notes (Command+F). Sort the list by date or by folder.
- Sorted by folder, click a folder (or its +) and the next note goes there. Otherwise the AI chooses the folder.
- Delete a note or a whole folder with the bin beside it in the list (sort by Folder to see the folders). You are asked twice, and it goes to the Trash (the Recycle Bin on Windows). Put it back from there and it is in TopNote again.
- Click the title of a note to rename it, or double-click a note or folder in the list. Its PDFs, password file and links change with it.
- Draw a pipeline with the button at the top of the page, or `/pipeline`. You change it right in the note: drag a box to move it,
  double-click it to rename it, **Add box** makes a new one. Click beside the drawing, or **Done**, when you are finished.
  Click a green + and an arrow follows the mouse: click a box to connect it, or an empty place to leave it there. Its round end can go to a box later.
  Point at an arrow and click its x to delete it; drag it to bend it. No box moves unless you move it.
  Tell the AI what to draw, or click **Ask AI** to let it improve or change the drawing; Undo brings yours back. Only the red x
  at the right of a drawing deletes it; no key does. Only your words and
  the drawing are sent, never passwords or private notes.
  It is saved while you draw, as text, `Extract -> Clean -> Load`; the page and the PDF show only the drawing.
  Where the boxes are is in the hidden file `.drawings`: numbers only, no words of your notes. The last drawing you deleted from the
  rough note is in `.removed_drawing`; a new pipeline offers to bring it back.
- Writing saves by itself. Command+Return organizes it, then makes the PDF.
- Drag the handle beside the tabs to make that side wider, for example for a video. Double-click it for the usual width.
- Resize it from any side or corner. Command+0 goes back to the normal size.
- Commands: type `/` at the start of a line
- On top, behind other windows, or hidden with only the logo left: the three buttons at the top left of the page.
- Hide the black bar and keep only the logo: right-click it, or use Settings or the T in the menu bar. Click the logo or press Option+Space to open TopNote.
- Settings: the gear, or Command+Comma. Ready-made looks, or Auto by the time of day; theme, page colour, your own picture, letters, PDFs, and where notes are saved.
  Choosing another folder moves everything there; old files go only after every copy is checked.
- Notes: `<your folder>/Notes/<topic>/<note>/` (at first `Documents/TopNote`)
- Passwords: `<your folder>/Passnotes/<topic>/<note>/<topic>_pass.txt`
- A note's PDF shows its real logins. The AI never gets the PDF or the password files.
- AI: Google AI Mode in Chrome. Sign in once; delete `chrome-profile/signed-in` to sign in again.
- Brand: `brand/` has the logo and app icon. `brand/make.py` draws them all from `shapes.json`.
- Tests: `python3 -m unittest discover -s tests`, `python3 tests/ui_check.py` for the Mac bar and `python3 tests/web_check.py` for the window
