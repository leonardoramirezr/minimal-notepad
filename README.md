# Scratchpad

<p align="center">
<img src="Resources/Icon/AppIcon.svg" width="96" height="96" alt="Scratchpad app icon">
</p>

A minimal, distraction-free notepad for macOS. Built with plain AppKit — no
Xcode project, no dependencies, just Swift and system frameworks.

Scratchpad opens full-screen with a single text area. Your text is saved
automatically as you type, so there's nothing to name and nothing to save.
It's meant to stay open in its own Space as a permanent, always-available
scratchpad.

![Scratchpad](docs/images/Screenshot.png)

## Features

- **Autosave** — every keystroke is persisted immediately (via
  `UserDefaults`); close the app or restart your Mac and your text is right
  where you left it.
- **Markdown preview** — flip the "Markdown" switch to render the text as
  formatted output (headings, bold/italic, inline code, code blocks,
  blockquotes, ordered/unordered lists, links, tables and horizontal rules)
  using a custom lightweight Markdown renderer, no third-party libraries.
- **Paste rich text as Markdown** — paste from a web page, Google Docs, Word,
  Pages, Notes or Mail and the formatting comes in as Markdown: headings,
  bold, italic, strikethrough, inline code and code blocks, links, images,
  nested and task lists, quotes, tables and horizontal rules. Text without any
  formatting, and code copied from an editor or a terminal, is pasted as it is.
  `Edit ▸ Paste as Plain Text` (`⌥⇧⌘V`) pastes without converting.
- **Find and replace** — `Edit ▸ Find ▸ Find…` (`⌘F`) opens a find box in the
  top-right corner of the editor, or of the Markdown preview while it's
  showing. It searches as you type and highlights every match; lit buttons
  choose whether the search matches case, whole words or diacritics
  (`a ≠ á`, `n ≠ ñ`), or takes a regular expression. `Find and Replace…`
  (`⌥⌘F`) adds a row to replace one match or all of them. See
  [Find and replace](#find-and-replace).
- **Line numbers** — the "Line numbers" switch (or `View ▸ Show Line Numbers`)
  numbers the lines in the left margin, with the cursor's line brighter. A
  wrapped line keeps a single number. In the Markdown preview each heading,
  paragraph, list item, quote, line of code and table row shows the number of
  the Markdown line it came from, so the same number points at the same text in
  both views. The choice is remembered between launches.
- **Centered / focus layout** — the "Center" switch constrains text to a
  fixed page width and centers it in the window, for a more comfortable
  reading and writing measure on wide screens.
- **Move lines with the keyboard** — `⌥↑` / `⌥↓` moves the current line up
  or down, like most modern code editors.
- **Bundled typography** — ships with IBM Plex Serif and IBM Plex Sans
  (regular, italic, bold, bold italic) for Markdown preview rendering,
  registered at launch so no system installation is required.
- **Adjustable font size** — `Scratchpad ▸ Settings…` (`⌘,`) opens a settings
  window with a slider that changes the text size (10–32 pt) live, for the
  editor, the Markdown preview and LLM answers; the choice is remembered
  between launches.
- **Serif or sans Markdown** — the same Settings window lets you choose
  whether rendered Markdown (the preview and LLM answers) is set in IBM Plex
  Serif or IBM Plex Sans. Serif is the default, and the choice is remembered
  between launches.
- **LLM Responds panel** — `View ▸ Show LLM Responds` (`⇧⌘L`) opens a panel on
  the left where you write a prompt about your note. It isn't a chat: each
  time you ask, the prompt is sent together with the note as it is right
  now, and the new answer replaces the previous one. See
  [LLM Responds](#llm-responds).
- **Launches full-screen** — opens maximized/full-screen by default to get
  out of your way immediately.
- **Tiny footprint** — a single-window AppKit app with no external
  dependencies, compiled directly with `swiftc`.

## Find and replace

`Edit ▸ Find ▸ Find…` (`⌘F`) opens a find box in the top-right corner of the
text: the editor, or the Markdown preview while it's showing. With text
selected on one line, it searches for that text straight away.

- It searches as you type, highlights every match and selects the first one
  after the cursor. The box shows which match is selected and how many there
  are, such as *2 of 5*.
- `Return` or `⌘G` goes to the next match and `⇧Return` or `⇧⌘G` to the
  previous one, going round at the end; the arrows in the box do the same.
- `Esc` or the close button closes the box, leaving the match selected.
- `⌘E` (`Use Selection for Find`) searches for the selected text without
  leaving the editor.

Four buttons to the right of the search field choose how text matches. Each
one is lit while it's on and dimmed while it's off:

| Button | Option | While it's on |
| --- | --- | --- |
| `Aa` | Match Case | `Note` doesn't find `note`. |
| `ab` | Match Whole Words | `cat` finds `cat`, but not the `cat` in `catalog`. |
| `á` | Match Diacritics | `a` doesn't find `á` and `n` doesn't find `ñ`. Off, `cafe` finds `café`. |
| `.*` | Regular Expression | The search is a regular expression ([ICU syntax](https://unicode-org.github.io/icu/userguide/strings/regexp.html)). |

The regular expression stands on its own: turning it on turns the other three
off, and they can't be turned on again until it's off, when they come back as
they were. It's used exactly as written, so it matches case unless it starts
with `(?i)`, and `^` and `$` match at the start and end of every line. While
the expression can't be compiled the box says *Invalid regex*.

The options are remembered between launches.

### Replacing

`Edit ▸ Find ▸ Find and Replace…` (`⌥⌘F`), or the arrow at the left of the
box, shows a second row with a replace field:

- **Replace** (`Return` in the replace field) replaces the selected match and
  selects the next one. If no match is selected yet, it selects the next one
  first, so you see what is about to change.
- **Replace All** (`⌥Return` in the replace field) replaces every match at
  once, and the box says how many it replaced.
- Each replacement is undone with `⌘Z`; Replace All is undone in one step.
- With a regular expression, `$1`, `$2`… insert the groups it captured and
  `$0` the whole match; `\n` inserts a line break and `\t` a tab. Otherwise the
  replacement is inserted exactly as typed.

Only the editor can be changed: while the Markdown preview is showing, the
replace row is greyed out.

## LLM Responds

A side panel that answers the same question about your note whenever you ask,
for example *"What's still unresolved in these notes?"* or *"Summarize this in
three bullet points"*.

1. Open it with `View ▸ Show LLM Responds` (`⇧⌘L`).
2. The first time, fill in the settings (the gear button in the panel's
   header shows or hides them):
   - **Endpoint** — the base URL of any OpenAI-compatible Chat Completions
     API, e.g. `https://api.openai.com/v1`, or a local server such as Ollama
     (`http://localhost:11434/v1`) or LM Studio (`http://localhost:1234/v1`).
     A full `…/chat/completions` URL works too.
   - **API key** — sent as a bearer token; leave it empty for local servers
     that don't need one. It is stored in your login Keychain, not in the
     app's preferences.
   - **Model** — the model name the server expects.
   - **Meta prompt** — optional instructions for every answer, such as
     *"Answer in Spanish"* or *"Keep it short"*. They are added to the app's
     own system prompt. `Return` starts a new line in this field.
3. Write your prompt and press `Return` (`⇧↩` adds a line break).
4. Keep writing. Whenever you want a fresh answer about the current text, press
   `⌘↩` (`View ▸ Get Response`) from anywhere, even while typing in the
   editor. `⌘.` stops an answer in progress.

Each request contains only a short system prompt (followed by your meta
prompt, if you set one), your note and your prompt; there is no conversation
history. Answers stream in and are rendered as Markdown, tables included.
Two buttons at the right of **Get Response** act on the answer:

- `</>` switches between the formatted answer and the raw one, exactly as the
  model wrote it, in a fixed-width font.
- The copy button puts the answer on the clipboard as Markdown.

The prompt, the last answer, the raw or formatted view, the connection
settings and the meta prompt are remembered between launches.

Plain `http://` endpoints are only allowed for local servers (such as
`localhost` or `.local` hosts); anything else must use `https://`.

## Requirements

- macOS 15.0 or later
- Xcode Command Line Tools (for `swiftc`)

## Building

```bash
make build
```

This runs [`build.sh`](build.sh), which compiles the sources in `src/`
directly with `swiftc`, bundles the fonts from `Resources/Fonts`, and
produces `build/Scratchpad.app`.

## Installing

```bash
make install
```

Builds the app and copies it to `/Applications/Scratchpad.app`.

## Project structure

```
src/
  main.swift              # App entry point
  AppDelegate.swift        # Window, UI layout, and app lifecycle
  FindBar.swift            # Find and replace box (fields, option toggles, match highlighting)
  NumberedTextView.swift   # Text view with line numbers in its margin (editor and preview)
  TextSearch.swift         # Finds matches (case, whole words, diacritics, regex) and their replacements
  MarkdownRenderer.swift   # Custom Markdown → NSAttributedString renderer
  RichTextPaste.swift      # Reads pasted rich text (HTML, web archives, RTF) as Markdown
  HTMLParser.swift         # Forgiving HTML parser for pasteboard fragments
  MarkdownConverter.swift  # HTML → Markdown translation
  RichTextDocument.swift   # Rich text (RTF) paragraphs → HTML, inferring headings and code
  Fonts.swift              # Bundled typefaces (IBM Plex Serif / Sans)
  SettingsWindowController.swift  # Settings window (font size, Markdown font)
  LLMRespondsView.swift    # LLM Responds side panel (prompt, answer, connection)
  LLMClient.swift          # OpenAI-compatible Chat Completions client (streaming)
  Keychain.swift           # Keychain storage for the API key
Resources/Fonts/           # Bundled .ttf font files
Resources/Icon/            # Source app icon
Info.plist                 # App bundle metadata
build.sh                   # Compiles and packages the .app bundle
Makefile                   # `make build` / `make install` targets
```

## License
Code released under the GNU GENERAL PUBLIC License.
