# Design standard

How K9.app (`macos/`) looks and behaves. The web board (`src/web/`) and the terminal board (`src/tui/`) keep their own sizes and take only the meaning of colors from [Color and state](#color-and-state). Words in all three follow [UI copy](ui-copy.md).

**The standard outranks neighboring code.** The view next to yours is evidence of what exists, never a precedent. Bring the elements you touch up to the standard and leave the rest of the file alone.

## The look in one paragraph

Structure comes from three surfaces and from type, not from boxes. The window is a recessed **base**. On it lies one raised **panel** where the person reads and works. On the panel, content is set like a document: headings, text and space, no cards. Only the block that asks for or takes an action is **raised** above it. Blue marks the action K9 expects, orange what waits for the person, everything else is grey. When a view looks unrefined, it usually has a box, a color or an icon too many: take away before you add.

## How to work

1. Build from [Components](#components). Done when nothing you added or changed redraws something that table already has.
2. When a component almost fits, add the parameter or slot it lacks and update its row, in the same change.
3. When the app has no pattern for the job (a new way to select, navigate, disclose or drag, or a new color meaning), show the owner a small specimen in light and dark and wait for the answer, also when the task asks for the feature by name. Existing patterns need no question.
4. Handle every state in [Data states](#data-states).
5. When this document does not decide, take the native control over a custom one, grey over color, and one over two. Name the choice in your handoff.
6. Look at the result in the running app: light and dark, English and Chinese, text size 80 % and 150 % (⌘- and ⌘+), and the window at its narrowest. [Demo mode](demo-mode.md) has data for most screens. Done when you have seen each one, and named in your handoff the ones you could not.

## Components

In `macos/Sources/Views/`, mostly in `K9Components.swift` and `K9Theme.swift`.

| You need | Use |
| --- | --- |
| The pane a person works in | `.k9RaisedPanel()` on `K9Surface.baseBackground`; its content in `.k9PageColumn(width:)` |
| Edge where content scrolls under a header or above a bar | `.k9ScrollEdgeFade(color)`, `K9PinnedHeaderFade` behind pinned list headers, both in the color of the surface |
| Titled section on a page | `K9CollapsibleSection` with `@K9StoredExpansion` on the task page and for a list that can grow long, `K9Section` elsewhere |
| Setting | `SettingsRow` in a `SettingsGroup` |
| Fact with its label | `K9LabeledRow` |
| The one raised block of a page | `K9Card` |
| Text that is a document itself: log, code, diff, command | `.k9WellSurface()`, content padded by `K9Layout.wellInset` |
| Words somebody else wrote, inside other content | `.k9QuoteSurface()` |
| Part of a section that folds | `K9DisclosureButton` |
| Line between rows | `K9RowDivider()`; `followsIcon: true` when rows start with an icon |
| Message about one object, section, sheet or page | `K9Callout` |
| Condition of the whole window | `K9StatusStrip` |
| Result of an action the page does not show, or one with Undo | `K9Toast`, through `store.noticeMessage` (done; not shown on Live Rex) and `store.errorMessage` (failed) |
| Submit that failed in a sheet or form | `K9InlineError`, above the footer |
| Nothing to show | `K9EmptyState` in a list, page or pane; `K9EmptyRow` in a section, the sidebar or a popover |
| Waiting | `K9Spinner()` beside text, `K9Spinner(size: .area)` alone, `K9LoadingRow` with a sentence |
| State that can change | `K9StatusBadge`; `style: .subtleDot` when another badge in the row matters more |
| Fact that stays put (branch, platform) | `K9MetaTag`; `K9HarnessMetaTag` for an engine |
| Either of the two in a list column | `K9MiniTag` |
| Reference that can be clicked (PR #470, a tab) | `K9TagButtonStyle` on a `Button` whose label is a `K9LinkTag`; a `K9MetaTag` when the fact matters more than the way |
| File | `K9FilePathRow` |
| Count | `K9CountBadge`, `hue: .amber` only for Your Turn |
| Progress in percent | `K9ProgressBar` |
| Size of a change | `K9DiffStat` |
| Agent at work in a row | `K9AgentIndicatorView` |
| Text from an agent or from GitHub | `K9MarkdownBody` |
| Comment or review thread from GitHub | `K9CommentEntryCard` |
| Button that changes something | `K9ActionButtonLabel(title:symbolName:)` with `.buttonStyle(.k9Filled)`, or `.k9Primary` for the one K9 expects |
| Button that opens something, action in the bottom bar of a task | The same label with `K9QuietButtonStyle()` |
| Button with only an icon | `K9IconButton` in a header or toolbar, `K9RowHoverButton` in a row, strip or toast, `K9IconMenu` for a menu |
| Text button (Show All, Retry in a line, Undo) | `K9TextButton` |
| Pill over a scrolling conversation | `K9FloatingButton`, with `detail` and `tone` when something waits there |
| Send and stop in a composer | `K9ComposerActionButton` |
| Attachment or context in a composer | `K9ContextChip` |
| Close a sheet | `K9SheetCloseButton` |
| Copy | `K9MessageCopyButton` |
| Search | `K9SearchField` |
| Text entry | `K9FieldStyle()` for one line, `.k9InputSurface()` around a multi-line editor |
| Label, hint and error of a field | `SettingsSheetField` |
| Checkbox | `K9CheckboxRow` |
| Button, switch or radio in the scroll view of Settings | `SettingsActionButton`, `SettingsSwitchToggleStyle`, `SettingsRadio`, drawn by hand because native ones slow that page down |
| Control that needs the server | `.k9Disabled(store.offlineReason)` |
| Filter above a list | `FilterPillView`, one active at a time |
| Switch the view of a pane | `K9SegmentedControl` |
| Pick one value | `K9SegmentedPicker` for up to five words K9 chose, giving way to a `K9MenuPicker` through `ViewThatFits` where larger text could cut it; `K9MenuPicker` for more and for names a person made up. System popups ignore the text size |
| Menu | Native `Menu`; `K9PopoverMenu` with `K9PopoverMenuRow` when rows need a second line. No icon that only repeats the kind of the row, at most one divider |
| Sheet | `K9SheetHeader`, content, `K9SheetFooter`, in `.k9SheetFrame(...)`. Image viewers and the setup guide keep their own size, toolbar and footer, made of shared parts |
| Own row, tab or segment as a button | `K9BareButtonStyle`. The system's `.plain` dims a disabled label a second time |
| Background of a selectable or clickable row | `K9RowBackground` |
| List beside a detail pane | `K9ColumnResizeDivider`; `K9CompactBackButton` when only one fits |
| Disclosure arrow | `K9DisclosureChevron` |
| GitHub object icon | `K9Octicon` |
| Person | `K9AvatarView` |
| Row that wraps when narrow | `K9AdaptiveRow`, `K9FlowLayout` |
| Edge of a surface you draw yourself | `K9SurfaceEdge`, which turns into a readable line under Increase Contrast |

Files to imitate: `RuntimeView.swift` (page), `CommentsView.swift` (list beside detail), `SettingsSheets.swift` (sheets), `OutdatedServerBanner.swift` (strip).

## Layout

**Surfaces.** Three, in this order in light and dark, each a step lighter than the one below:

| Surface | Holds | Token |
| --- | --- | --- |
| Base | Window, toolbar, sidebar, list columns, side column of the Workbench | `K9Surface.baseBackground` |
| Panel | What the person reads and works on. One per window, two only with a docked simulator or preview | `.k9RaisedPanel()` |
| Raised | The block that asks for or takes an action: next step, composer, status of the service. A selected row, tab or filter | `K9Card`, `.k9ComposerSurface`, `K9RaisedBackground` |

- Columns are told apart by surface. No line between them.
- Content on the panel has no box around it. A **well** is the only recess, for text that is a document itself, and for fields. Nothing nests deeper than one raised block or one well on the panel; radii that nest are concentric.
- One raised block per page. A second one means that neither is the next step.

**Spacing** between elements is a plain number from this scale. Shared components may use finer steps inside.

| Step | Between |
| --- | --- |
| 2 | Title and subtitle, rows of a list column |
| 4, 6 | Icon and its text, tags in a row, label and field |
| 8 | Siblings in a row, blocks in a list header, a row and its divider |
| 10 | Leading icon column and text |
| 12 | Top of a page and its content, edge and content of a callout |
| 14, 16 | Facts in a line, blocks in a sheet, edge and content of a raised block |
| 20 | Heading and content of neighboring groups, sheet edge and content |
| 32 | One section and the next |

- **Page.** One centred column, `.k9PageColumn(width:)` with the width of the pane, `K9Layout.pageBottomInset` below it, so that toasts and the side chat pill never cover the last row. A pane reacts to its own width, never to the window's. The side chat, pill or open, is no part of the column: on every page it stands `K9Layout.floatingInset` from the edge of the window, and the action bar of a task gives way only where the two would meet.
- **One left edge.** Title, headings, text, labels and the text inside the raised block and inside a field start on the same line; the plate of a raised block, a field or a hovered row reaches past it into the gutter. The right ends of trailing actions share one line as well. A quiet button or a tab at a page edge is pulled back by the `inset` of its type, so that its words stand on the line. A row that starts with an avatar or a symbol has two columns, and wrapped lines stay in the second.
- **Section.** A heading, then its content, no line and no fill. A heading that folds has the chevron after its words and steps back to the secondary tone while it is closed. State of the section stands at the right end of the heading, as text. Facts are `K9LabeledRow`s, so that values share one column down the page. Rows are divided by `K9RowDivider` only when they are a list; a clickable one gets a `K9RowBackground` and ends with the symbol of where it leads. An action on the whole section, Add included, stands at the end of its heading.
- **Task page.** Order: next step, banners about the present state, what the task is about with its linked tasks, the requirements a verification checked and its stack, comments and review threads, decision and evidence, how an evaluation was made, CI and quality gates, drafts, screenshots, K9's own checks and fixes, report, usage, history. Comments stand below the report while nobody has written one. A section with nothing to show is absent, unless it is where the person adds the first item. It opens by itself while it holds something that failed or waits for the person. What the next step says is said nowhere else on the page, and a summary leaves out what the open section above it says.
- **Conclusion first, evidence folded.** What the decision needs is open and in full sentences: what needs attention, why, what changed, the risk. What backs it up (blast radius, tradeoffs, blind spots, what was verified) is one line with its label and its count until the person opens it. A list of checks with failures shows what failed or still runs, and folds the rest into one line below that. Branch, commit, worktree and engine wait behind Details in the header. A fact stands on the page once: before you add one, look for the section that already says it.
- **Next step.** One short sentence in the size of a title, the reason or the question under it as `body` in the primary tone, explanations in the secondary tone. A paragraph is never set as a title.
- **Status card** in a conversation (question, confirmation): the state first, an amber dot and its words while it waits for the person, then title, reference, content, and the actions with the filled one last.
- **Pictures** have one label line and the caption below them, nothing on top.
- **Width.** Task pages, conversations and their composer are capped at `K9Layout.readingWidth`, forms at `K9Layout.formWidth`. Pages with tables or logs may go wider, never edge to edge.
- **Headers** that stand side by side share one height: `K9Surface.topChromeHeight` in the window chrome, else `K9TextScale.shared.scaled(n)` with 36 for terminal panes, 42 for detail columns, 54 for Workbench columns.
- **List column.** `K9SearchField`, then filter pills, which wrap and are never cut, then the rows. One action on the whole list is a text button at the end of the pills; several go in a `K9IconMenu` beside the search field. The list of Live Rex has a fixed width, because terminals re-wrap with every change. Titles truncate at the tail and take a second line above 120 % text; paths, branches, SHAs and model names in the middle; times and counts never truncate.

**Shape** comes from tokens, always `.continuous`:

| Token | On |
| --- | --- |
| `K9Radius.mark` 4 | Key hint, swatch |
| `K9Radius.control` 6 | Button, field, segment, menu row, code block |
| `K9Radius.block` 8 | List row, well, tile |
| `K9Radius.card` 12 | Panel, raised block, callout, toast |
| `K9Radius.panel` 14 | Composer, popup drawn inside the window |
| `K9Radius.bubble` 16 | Message bubble, side chat |
| `Capsule` | Filter pill, activity pill |

Glyph tiles and device frames scale their radius with their size.

- **Lines** are 0.5 pt, between rows of a list and as the edge of a surface, never both a line and a fill to say the same. 1 pt marks the focused image tile, 2 pt in accent marks a drop target.
- **Scrolling content** fades at a pinned header and at a bottom bar. No line, and no half line of text at the edge. The fade paints the color of the surface over the content, `K9Surface.wellBackground` in a well; a mask over scrolling content costs a redraw per frame.
- **Fills and borders** come from `K9Surface`, `K9Hue` or `K9StatusTone`.
- **Shadow** comes with the surface: `K9RaisedBackground` brings the soft one of a panel, a raised block or a selected row, `.k9Elevation(.floating)` the one of toasts, pills and popups, `.k9Elevation(.drawer)` over `K9Surface.scrim` the one of drawers. The sidebar and the list of terminals are drawers in a narrow window and touch its edge; a simulator or a preview stays an inset panel. Everything else lies flat. The shadow goes on the shape behind the content, never on the content, or every letter casts one too. A popup, a pill or a toast is opaque, `.k9FloatingSurface` or `K9RaisedBackground` with `level: .floating`: a material turns grey while another app is in front. Popovers, menus and sheets keep the chrome macOS gives them.

## Type

`Font.k9(style, weight:)` sets all text, so ⌘+ and ⌘- reach it. Weights are regular, medium and semibold. Size and tone make the hierarchy, in few clear steps: two neighbors differ by a full step or not at all.

| Text | Style |
| --- | --- |
| Title of the open task and of a Settings category | `largeTitle` semibold, `title` in a pane under 520 pt |
| Title of the page in the toolbar, of a sheet, and of the raised block; figure that is read first | `title` semibold, a figure with `.monospacedDigit()` |
| Heading of a section, second-level heading in Markdown | `headline` semibold |
| Title of a callout or empty state | `body` semibold |
| Title of a row | `body` medium; `caption` medium in a popover |
| Title of a setting | `body` medium |
| Header of a group in a list | `body` semibold when it folds, `meta` semibold when it only labels or folds inside another group |
| Prose, messages, reports | `body` |
| Explanation under a title or setting, subtitle of a sheet, callout text | `caption` |
| Button, field label | `caption` medium; `caption` semibold in the blue button |
| Label of a fact | `caption`, secondary |
| Metadata, hint, field error | `meta` |
| Label over a group inside a section, sidebar section header | `meta` medium |
| Count, key hint, text on a thumbnail | `meta` |

- `K9TextColor.primary` for what is read first and for every sentence a person has to read, `K9TextColor.secondary` for labels, explanations and metadata, `K9TextColor.tertiary` for hints, placeholders, stamps and durations. All without extra opacity: the system's `Color.primary` and `.secondary` are dimmer in dark mode and look washed out. A `Text` that names no color gets the system's, so every one outside a native control names its token.
- Times use the 24-hour clock, through `K9Formatter`.
- SF Mono is for text that could be pasted into a terminal or an editor: code, commands, paths, branches, SHAs, config values, logs. PR and issue numbers are plain text. Numbers that change or line up use `.monospacedDigit()`.
- A fixed `.frame` around text or an icon clips at 150 %. Give text padding or `minHeight`, an icon `.k9IconSlot(width)`, and use `K9TextScale.shared.scaled(n)` where sizes must match.

## Color and state

| Color | Means |
| --- | --- |
| Amber | Waits for the person at this Mac |
| Blue | K9 or an agent is working, connecting and starting included; new or unread |
| Green | Passed, ready, done; a service is up |
| Red | Failed, or destroys something |
| Purple | Merged |
| Grey | Everything else: queued, waiting for others, on hold, paused, off, archived, an outdated result |

- **The model decides.** Views read the tone, symbol and label from the type in `Models/K9Models.swift` (`.tone`, `.symbolName`, `.displayLabel`). A new state gets all three there. When a tone there contradicts the table, fix it there and say which screens change.
- **A task has one state.** The server works it out in `src/core/task-state.ts` and sends it with every task: `task.state` (`K9TaskState`) in K9.app, `taskState(task)` on the boards. Its color follows whose turn it is: amber for you, blue for K9, grey for others, with queued grey and merged purple. `task.step` is the next thing to do and gives the sentence and the buttons of the next step. No view reads `TaskStatus` to choose a word, a color or a group.
- A summary takes the worst state it contains, in the order red, amber, blue, grey, green. An entry about the past keeps the color of its outcome, and is amber only while it still waits.
- Categories, projects, authors, platforms, engines and their marks, counts, money, blind spots, caveats and AI-made content are grey. The count of tasks in Your Turn is the one amber count.
- Yellow marks a search match in text. The series of a chart take the order in `ApiUsageViews.swift`.
- These keep their usual colors: PR states and review verdicts as GitHub shows them, diff counts, risk levels, "passed with notes", and the before and after tags of screenshots.
- `K9Hue` has a role for each use: `textColor` for text, `symbolColor` for icons and dots, `solidFillColor` under white text, `softFillColor` behind a tag, `borderColor` for a tinted edge. From a model, go through `tone.hue`, which is `nil` for grey.
- `Color.accentColor` belongs to controls: checkmark, switch, drop target. State uses `K9Hue.blue`. Text buttons and references are grey; hover brightens them.
- Color sits in the smallest thing that can carry it: a 6 pt dot, a small symbol, a progress line. The word beside it stays grey, except for amber "Your Turn" and red for a failure. Tinted plates are for callouts.
- A dot is 6 pt inside text or a tag and 7 pt at the start of a row, always shows live state, and has a `.help` and an accessibility label that name it. Every color has a word beside it or behind it.
- New color pairs reach 4.5:1 for text and 3:1 for icons in both appearances.

## Icons

Sizes are `K9IconSize`: `mini` disclosure and dense rows, `compact` buttons, tags and search, `standard` sidebar, icon buttons and the symbol that starts a row, `empty` empty states. Weight is medium; semibold beside a button title, in badges and at `mini`; light in empty states.

An icon earns its place when it says something the words beside it do not, or when it stands alone. Section headings, sheet titles, group headers and the rows of a list that all show the same kind have none. There are no tiles behind icons. Octicons say what a GitHub object is, through `TaskKind.octiconName`; SF Symbols say everything else. A state takes the symbol its model type gives. Everything else uses the exact name in this table, or an outline symbol when it is not there.

| Idea | Symbol |
| --- | --- |
| Open a web page, GitHub included | `arrow.up.right.square` |
| Open another Mac app, Rex.app included | `arrow.up.forward.app` |
| Live Rex inside K9 | `terminal` |
| Go to another place in K9 | `chevron.right` at the end of a row, `arrow.right.circle` elsewhere |
| Back, previous / jump to the latest | `chevron.left` / `arrow.down` |
| Make larger / restore the size / zoom in / zoom out | `arrow.up.left.and.arrow.down.right` / `arrow.down.right.and.arrow.up.left` / `plus.magnifyingglass` / `minus.magnifyingglass` |
| Opens a list of values | `chevron.up.chevron.down` |
| Add / edit / delete / copy / search | `plus` / `pencil` / `trash` / `doc.on.doc` / `magnifyingglass` |
| New conversation | `square.and.pencil` |
| Mention a task / command in a composer | `at` / `slash.circle` |
| Attach / send / queue a message / add to the conversation | `paperclip` / `arrow.up` / `text.append` / `plus.bubble` |
| Run / stop | `play.fill` / `stop.fill` |
| Rerun, retry, refresh | `arrow.clockwise` |
| Sync and polling as a topic | `arrow.triangle.2.circlepath` |
| Pause, resume polling or a project | `pause.fill` / `play.fill` |
| Hold / resume a task | `pause.circle` / `play.circle` |
| K9 repairs CI | `wrench.and.screwdriver.fill` |
| Implement or fix an issue | `hammer.fill` |
| Hands-on test | `hand.tap` |
| CI on GitHub | `gearshape.2` |
| Branch, and resolving its conflicts | `arrow.triangle.branch` |
| Stacked PRs | `square.stack` |
| Create PR / merge / auto-merge / cancel auto-merge | `arrow.up.doc.fill` / `arrow.triangle.merge` / `clock.badge.checkmark` / `clock.badge.xmark` |
| Approve / reject | `checkmark.circle.fill` / `xmark.circle` |
| Close on GitHub | `xmark.octagon` |
| Archive / restore | `archivebox` / `arrow.uturn.backward.circle` |
| Publish to GitHub | `paperplane.fill` |
| A run or check failed / passed | `xmark.circle.fill` / `checkmark.circle.fill` |
| Error message, or something needs attention | `exclamationmark.triangle.fill` |
| Explanation | `info.circle` |
| Decision summary | `text.badge.checkmark` |
| What waits for the person / state of K9 as a whole | `tray.full` / `gauge.with.dots.needle.33percent` |
| Steps of a plan / not verified, blind spot | `checklist` / `eye.slash` |
| Quality gate / independent verification / adversarial review | `checkmark.shield` / `checkmark.seal` / `person.fill.questionmark` |
| Check of code comments / earlier commit | `text.magnifyingglass` / `clock.arrow.circlepath` |
| Report / evaluation / tracking only, or what the K9 Agent is looking at | `doc.text.magnifyingglass` / `lightbulb.max` / `eye` |
| Done by an automation | `bolt` |
| Comments / follow-up to a task's agent | `bubble.left.and.bubble.right` / `ellipsis.bubble` |
| Made by AI, or a click asks AI / translate | `sparkles` / `translate` |
| File, document, draft / screenshot, image / server log, description of an issue | `doc.text` / `photo` / `text.alignleft` |
| Simulator / web preview | `iphone` / `globe` |
| Project / repository | `square.stack.3d.up` / `shippingbox` |
| Memory / skill / API provider / engine | `brain` / `puzzlepiece.extension` / `cpu` / `engine.combustion` |
| API key / subscription / API usage | `key` / `person.crop.circle.badge.checkmark` / `chart.bar` |
| How much K9 does on its own | `slider.horizontal.3` |
| Shell and command line | `apple.terminal` |
| Steps of an agent: web, MCP, reasoning, other | `network`, `powerplug`, `text.quote`, `ellipsis.curlybraces` |
| Server / disk / folder, worktree, Reveal in Finder | `server.rack` / `internaldrive` / `folder` |
| New Rex tab / new Rex session / split | `rectangle.badge.plus` / `plus.rectangle.on.rectangle` / `rectangle.split.2x1`, `rectangle.split.1x2` |
| Show or hide a list / details / Live Rex sound | `list.bullet` / `sidebar.right` / `speaker.slash` |
| Simulator home / lock / screenshot / power / rotate | `house` / `lock` / `camera` / `power` / `rotate.right` |
| Settings / more / close, remove from a list | `gearshape` / `ellipsis` / `xmark` |

An idea that is missing here gets a symbol no other row uses, and a row in this table.

## Controls

- **At most one blue button per surface**, `.k9Primary`, for the action K9 expects next. A surface is the task page with its bottom bar, a pane, a strip, a sheet, or a composer. On the task page the next step owns it; callouts there offer only what it lacks, as `.k9Filled`. When nothing is expected from the person, nothing is blue. In a sheet the footer owns it, in a conversation the last open question.
- **A button that changes something looks like one** before the pointer reaches it: `.k9Filled`. Opening a page, a tab, GitHub or Rex is a quiet or text button without a plate. Two exceptions: the bottom bar of a task is quiet throughout, Hold and Archive included, and drops to icon buttons before it drops to a menu; and a pane that has nothing to change may make the button that leads on blue, as Open Task does on a comment. A page about something else leads to the task page instead of repeating Merge, Approve or Rerun.
- State is told by the badge or icon beside a button, so Merge, Approve and Resolve Conflicts are the same blue or the same grey as any other action.
- **Destructive** is `Button(role: .destructive)`, `.k9Filled` and grey on a page. Red stands on the button of the sheet or dialog that confirms it. Remove, which only takes something off a list, has no role.
- **Order** from left to right: text button, grey, blue. In the raised block they stand at its right end, on the line of the sentence they answer.
- **Size** is `.large` in the raised block, regular in sheet footers and page callouts, `.small` everywhere else.
- **Disabled** text is `K9TextColor.disabled` on a fainter plate, never an opacity on the whole control, and stays above 3.9:1. When a whole row is off, only its control dims and the facts stay readable.
- The pressed button shows the progress through `isLoading` and keeps its title.
- A disabled control says why in `.help` (`primaryHelp` in a sheet footer, `disabledReason` on a `K9IconButton`), except while another action runs for a moment and at the end of a stepper; an action that needs the server is disabled while it is stopped. An action that can never apply to the object is absent.
- An action on a whole page, Add included, stands on the line of the page title.
- A setting whose title would repeat its group shows no title, except in search results.
- **Tabs and segments** move with the left and right arrow keys, have a spoken name, say counts and states, and give the reason for an option that is off.
- A setting that applies at once is a switch. A choice sent with a form is a checkbox.
- **Confirm by consequence.** Public on GitHub, or needs input: a sheet, also when something is lost. Only local loss K9 cannot restore: a `.confirmationDialog` that says what is lost. Restorable: act at once, with Undo in the toast when no visible action leads back (a button in `K9Toast`, as in `SettingsUndoToastOverlay`). An action on several objects asks at least as much as the same action on one.
- **Sheets** come from the page, never from another sheet: `.compact` for a question or up to three fields, `.wide` for an editor, `.standard` otherwise. Title and subtitle, then the content as `K9LabeledRow`s on the panel surface, then a footer whose buttons are words. No line, no icon. A sheet that switches its content keeps one height, so the control stays under the pointer. When confirming would lose something, pass `destructiveSymbolName` to the header, which puts the one red symbol before the title, and `isDestructive: true` to the footer, which turns the button red and takes Return off it. Say everything that is lost or stopped in one `K9Callout(hue: nil, symbolName: "info.circle")`. No dialog follows a sheet.

## Lists and selection

Selection looks the same everywhere, on a task, a page of the sidebar, a conversation, a tab and a filter: a raised neutral surface with a fine edge, through `K9RowBackground` or `K9RaisedBackground`. Text keeps its colors. Blue never marks a selection.

- Rows change on hover. A button that appears there stands on the line with the least important text, never over the state. In a popover or popup a trailing checkmark marks the current value, and the row under the pointer or the arrow keys gets `K9Surface.hoverFill`.
- Clicking a row keeps the scroll position. Arrow keys and automatic selection scroll the row into view.
- Unread is a blue dot before the row. Selecting the row marks it read, so nothing is selected until the person does it, and the row stays under an Unread filter until the filter changes.
- A row that stands for an object has a context menu, which also holds everything the row offers on hover or double-click. Rows in Settings need none, their controls are visible. Hover buttons take reserved space, so nothing moves.
- A row is a title and one line of metadata, in the order number, repository, state, author. When it gets narrow the author goes first and the age second, the repository never. The number says the kind when it is not a PR ("Issue #484"). State stands at the right end only when it needs the eye, and marks get a line of their own only when they need attention. Everything else is in the tooltip of the row.
- A list row is an `Equatable` view that receives plain values, `colorScheme` and `isSelected` included, and is used with `.equatable()`. Its id combines group and item, so a row that changes groups gets fresh state.

## Data states

Decide in this order, for every view that shows data from the server:

| State | Show |
| --- | --- |
| Data is here | The data, even when it is old or the server is gone. A refresh that failed adds a red `K9Callout` with Retry above it. |
| Loading, connecting, reconnecting | Spinner |
| Server stopped | `K9EmptyState` or `K9EmptyRow` that says what will appear once it runs. The window strip has the button. |
| Load failed | The reason and Retry: `K9EmptyState` in a pane, a red `K9Callout` in a section or sheet |
| Filter matches nothing | `K9EmptyState` "No Matching …" with Reset Filters |
| Empty | `K9EmptyState` or `K9EmptyRow`, only after a load has succeeded |

Report an event in one channel, the narrowest that fits: field, form, object, window. A toast is for something that just happened; a condition that lasts is a callout or a strip. A callout takes the hue of its state, and `hue: nil` when it only explains. The window shows one strip at a time: server stopped, then server outdated, then a notice. It is a raised card on the base with the margins of the surface below, an amber symbol and a blue button when the person must act, a blue symbol and a grey button when it informs.

Work that takes minutes shows who works, the current step and Stop, in the place where the result will appear. What a person wrote appears at once and survives a failure. A write to GitHub counts as done when GitHub confirms it.

## Motion and access

- Animate with a `K9Motion` token by event: `sidebarSpring` for columns and panels, `selectionSpring` for a changed selection, `revealSpring` for content that opens or appears, `hoverEase` for hover. Under Reduce Motion, movement becomes `.opacity`.
- An object that changes size, like the side chat from pill to card to panel, is one surface that animates its frame, corner and shadow. Its content stands still while the edge reveals it, and fades.
- Heavy content (a transcript, a long list, a terminal) is mounted before an animation starts and removed after it ends, and is neither laid out nor moved in between. `SideChatView` does this with `isPanelMounted`.
- A loop means an agent or a transfer is working right now. Live counts, times and logs update without animation.
- Growing content (chat, log, transcript) follows new lines while the reader is at the end, and otherwise stays put. Nothing covers its last line: a terminal keeps `SideChatView.pillStripHeight` free at the bottom of the window.
- Everything clickable is a `Button` and reacts to hover. An object that is also dragged keeps its gesture and gets the button trait and an accessibility action. The target is at least 20 by 20 pt.
- An icon-only control has one label that is both tooltip and accessibility label. The tooltip adds the shortcut, "Sync Now (⌘R)", or gives the reason while the control is disabled. A toggle changes that label (Show, Hide).
- What can be selected sets `.isSelected`, what opens reports Expanded or Collapsed, titles set `.isHeader`.
- A new page or command gets a menu bar item. ⌘1 to ⌘9 are taken, so it has no shortcut unless the owner gives it one.
- ⌘F raises `store.searchFocusRequestId`: a page with a search field observes it and joins the ⌘F branch in `ContentView.swift`. Esc clears the field, then leaves it. In a sheet Esc cancels.
- The app has no focus rings, drawn ones included; the owner turned them off for every view in `App/K9FocusRings.swift`. The caret marks the focused field.
