# Image parsing

Parsing a screenshot into structured data for:
Snapping and possibly triangulating drawings to elements. As in, 
Claude reads bbox of Submit button (0,0,100,100), highlight it. 
Or, a button that failed to parse is to the right, Claude can approximate a box

Ways to go about:

### 1. Feed the parse as text
Claude gets the screenshot plus a list like `[17] icon @ 675,149 22x16`, and would draw by id. The list is built, drawing isn't.
- Good: exact positions
- Bad: on busy screens it's long and costs more than the image (Ableton: 280 lines). Doesn't say what an icon is, or if a toggle is on

### 2. Hybrid: parse first, screenshot if needed
If the parse is small enough, Claude gets only that and can ask for the screenshot. Otherwise it gets the screenshot.
- Good: saves tokens when a big window has little in it
- Bad: usually the screenshot is cheaper. Claude can't tell what the parse is missing, so it may not know to ask
- Better fit for guidance: after each step, return only what changed (`appeared: "Add deploy key"`)

### 3. Snapping
Claude only gets the screenshot. It draws at a rough position, plus the text if there is any. The app keeps the parse and snaps to the element if it matches and is close, otherwise uses Claude's position as is.
- Good: cheap, clean image. An element the parse missed still gets a rough drawing
- Bad: can snap to the wrong neighbor when elements are packed together. Send back a close-up so Claude can check

### 4. Number picking (set-of-mark)
Claude gets the screenshot with every element boxed and numbered, no labels. It draws by number, or by corners `[left, top, right, bottom]` if there is no number.
- Good: exact, no guessing pixels
- Bad: numbers cover things on busy screens. Numbers go stale when the screen changes, so the app has to check before drawing

### 5. Zooming in
Goes with 3 or 4. Claude asks for one area of the screen, enlarged.
- Good: makes room for numbers, and small text is easier to read
- Bad: one extra call

### Leaning towards
4 + 5. Numbers when they fit, otherwise a clean screenshot to zoom into. Corners when something has no number.

## Where the elements come from

- **Accessibility tree**: tried, removed. Great in System Settings (names, on/off), almost nothing in VS Code and Firefox. Needs a broad permission
- **Vision OCR**: used for text. Fast (~0.3s), some misreads
- **Edge detection**: used for icons. Finds where they are, not what they are

> To fix: tightly packed buttons (Ableton) merge into one big shape and get dropped. Affects every option above, since they all need the element to be found.
