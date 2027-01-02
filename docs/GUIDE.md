# TopNote: the full guide

This describes the Mac bar. The window on Windows and Linux has the same notes, folders, drawings, chat, YouTube and PDFs,
but no floating bar. All the looks are there too. There, use Ctrl where this guide says Command.
In the Windows app, Ctrl+Shift+Space opens and hides TopNote from any program; so does its icon beside the clock.

- Your saved notes are on the left: Recent, Favorites, then every folder. Click a note to read or change it, and a folder to open or close it.
- Three tabs above them: Home, Chat and YouTube (Command+1, 2, 3)
- The star at the top of a note puts it in Favorites. They are kept in the hidden file `.favorites` in your notes folder.
- **•••** at the top of the page, or beside a note or folder when you point at it, has everything else: rename, letters, copy, PDF, delete.
- Chat answers from your notes and names the note it used. It never sends password files or notes saved with `/private`.
  "My notes" off: the AI gets only your question. The chat is not saved; "Save as note" keeps an answer.
- YouTube: songs YouTube recommends to you, your liked videos and your playlists, with the Google login TopNote already has.
  Other videos come when you search. The video plays inside TopNote, small in the tab or big on the page, and goes on when TopNote is closed.
- "For this note" finds videos about the note on the page. "Auto" does it by itself. The AI reads the note to choose the searches;
  logins and notes saved with `/private` are never sent.
- Search looks inside your notes (Command+F or Command+K). The ••• beside "Notes" sorts the list by date or by folder.
- Click the + of a folder and the next note goes there. Otherwise the AI chooses the folder.
- Delete a note or a whole folder with the ••• beside it, or a right click. You are asked twice, and it goes to the Trash (the Recycle Bin on Windows). Put it back from there and it is in TopNote again.
- Click the title of a note to rename it, or double-click a note or folder in the list. Its PDFs, password file and links change with it.
- Write or draw by hand with the pen button at the top of the page, or `/draw`: pen, highlighter, eraser, five colours, three sizes, undo. A pen that feels pressure makes thicker lines on a touch screen.
  Once you use a pen, a resting hand writes nothing and fingers move the paper. Two fingers, or the mouse wheel, move it too; pinch makes it bigger.
  Every line is saved at once. Click the handwriting in the note to go on with it; the red x takes it out of the note. It is in the PDF too.
- **Phone or iPad**, on that paper: scan the code with the camera of a phone or tablet on the same Wi-Fi, and write there, also with Apple Pencil. There is nothing to install.
  The code opens that one drawing and nothing else, until you press Done. The computer must stay on, with the paper open.
- Handwriting is never sent to the AI and cannot be searched. Organize puts it back in its place; a note with only handwriting goes to the folder "Handwriting".
  The files are `<your folder>/Pen/*.svg`, ordinary pictures. One you took out of a note goes to the Trash after a week.
- Draw a pipeline with the button at the top of the page, or `/pipeline`. `/pipeline how an online order works` lets the AI draw it at once. You change it right in the note: drag a box to move it,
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
- Drag the edge between the notes and the page to make that side wider, for example for a video. Double-click it for the usual width.
- On a Mac, the red and yellow buttons both make TopNote small again: the black bar, or only the logo. The green one fills the screen. To quit, press Command+Q, or right-click TopNote in the Dock and choose Quit.
- Resize it from any side or corner. Command+0 goes back to the normal size.
- Blocks, as in Notion: type `/` for a to-do list, big or small heading, points, numbers, or a line between two parts. Or type `[]`, `#`, `##`, `-`, `1.` and a space, or `---`.
  Click a box to tick it, or press Command+Shift+Return. Return makes the next line of the list; Return on an empty one ends it.
  They are ordinary text in the file: `[ ] buy ink` is open, `[x] buy ink` is done. Organize keeps every to-do with its tick.
- **To-do** at the side shows every open to-do from all your notes. Click its box when it is done, or its words to open the note.
- Commands: type `/` at the start of a line
- On top, behind other windows, or hidden with only the logo left: the three buttons under your notes.
- Hide the black bar and keep only the logo: right-click it, or use Settings or the T in the menu bar. Click the logo or press Option+Space to open TopNote.
- Settings: the gear, or Command+Comma. Ready-made looks, or Auto by the time of day; theme, page colour, your own picture, letters, PDFs, and where notes are saved.
  Choosing another folder moves everything there; old files go only after every copy is checked.
- Notes: `<your folder>/Notes/<topic>/<note>/` (at first `Documents/TopNote`)
- Passwords: `<your folder>/Passnotes/<topic>/<note>/<topic>_pass.txt`
- A note's PDF shows its real logins. The AI never gets the PDF or the password files.
- AI: Google AI Mode in Chrome. Sign in once, inside TopNote. Settings, **Google** lets you use another account.
- Brand: `brand/` has the logo and app icon. `brand/make.py` draws them all from `shapes.json`.
- Tests: `python3 -m unittest discover -s tests`, `python3 tests/ui_check.py` for the Mac bar and `python3 tests/web_check.py` for the window
