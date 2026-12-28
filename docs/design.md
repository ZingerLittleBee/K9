# Design standard

How K9.app (`macos/`) looks and behaves. The web board (`src/web/`) and the terminal board (`src/tui/`) keep their own sizes and take only the meaning of colors from [Color and state](#color-and-state). Words in all three follow [UI copy](ui-copy.md).

**The standard outranks neighboring code.** Much of K9.app predates it, so the view next to yours is evidence of what exists, never a precedent. Bring the elements you touch up to the standard and leave the rest of the file alone.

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
| Titled group on a page | `K9CollapsibleSectionCard` with `@K9StoredExpansion` on the task page and for a list that can grow long, `K9SectionCard` elsewhere |
| Setting | `SettingsRow` in a `SettingsCard` |
| Group without a title | `K9Card`; `K9Card(padding: 0)` when it holds rows |
| Block inside a card or sheet | `.k9WellSurface()`, content padded by `K9Layout.wellInset` |
| Part of a card that folds | `K9DisclosureButton` |
| Line between rows of a card | `K9RowDivider()`; `followsIcon: true` when rows start with an icon |
| Message about one object, card, sheet or page | `K9Callout` |
| Condition of the whole window | `K9StatusStrip` |
| Result of an action the page does not show, or one with Undo | `K9Toast`, through `store.noticeMessage` (done; not shown on Live Rex) and `store.errorMessage` (failed) |
| Submit that failed in a sheet or form | `K9InlineError`, above the divider of the footer |
| Nothing to show | `K9EmptyState` in a list, page or pane; `K9EmptyRow` in a card, sidebar section or popover |
| Waiting | `K9Spinner()` beside text, `K9Spinner(size: .area)` alone, `K9LoadingRow` with a sentence, padded by `K9Layout.cardInset` in a card |
| State that can change | `K9StatusBadge`; `style: .subtleDot` when another badge in the row matters more |
| Fact that stays put (branch, platform) | `K9MetaTag`; `K9HarnessMetaTag` for an engine |
| Either of the two in a list column | `K9MiniTag` |
| Tag that can be clicked | `K9TagButtonStyle` on a `Button` whose label is a `K9MetaTag` or `K9StatusBadge` |
| Count | `K9CountBadge`, `hue: .amber` only for Your Turn |
| Progress in percent | `K9ProgressBar` |
| Size of a change | `K9DiffStat` |
| Agent at work in a row | `K9AgentIndicatorView` |
| Text from an agent or from GitHub | `K9MarkdownBody` |
| Comment or review thread from GitHub | `K9CommentEntryCard` |
| Button with icon and text | `K9ActionButtonLabel(title:symbolName:)` in a `.bordered` or `.borderedProminent` button |
| Button with only an icon | `K9IconButton` in a header or toolbar, `K9RowHoverButton` in a row, strip or toast, `K9IconMenu` for a menu |
| Text button (Show All, Retry in a line, Undo) | `K9TextButton`, `isQuiet: true` when it matters less than the text around it |
| Pill over a scrolling conversation | `K9FloatingButton`, with `detail` and `tone` when something waits there |
| Send and stop in a composer | `K9ComposerActionButton` |
| Attachment or context in a composer | `K9ContextChip` |
| Close a sheet | `K9SheetCloseButton` |
| Copy | `K9MessageCopyButton` |
| Search | `K9SearchField` |
| Text entry | Native `.roundedBorder` field for one line in a form; `.k9InputSurface(isEditor: true)` around a multi-line editor |
| Label, hint and error of a field | `SettingsSheetField` |
| Checkbox | `K9CheckboxRow` |
| Button, switch or radio in the scroll view of Settings | `SettingsActionButton`, `SettingsSwitchToggleStyle`, `SettingsRadio`, drawn by hand because native ones slow that page down |
| Control that needs the server | `.k9Disabled(store.offlineReason)` |
| Filter above a list | `FilterPillView`, one active at a time |
| Switch the view of a pane | `K9SegmentedControl` |
| Pick one value | Native `Picker`: segmented for up to five words K9 chose, menu for more and for names a person made up |
| Menu | Native `Menu`; `K9PopoverMenu` with `K9PopoverMenuRow` when rows need a second line |
| Sheet | `K9SheetHeader`, content, `Divider`, `K9SheetFooter`, in `.k9SheetFrame(...)`. Image viewers and the setup guide keep their own size, toolbar and footer, made of shared parts |
| Background of a selectable or clickable row | `K9RowBackground` |
| List beside a detail pane | `K9ColumnResizeDivider`; `K9CompactBackButton` when only one fits |
| Disclosure arrow | `K9DisclosureChevron` |
| GitHub object icon | `K9Octicon` |
| Person | `K9AvatarView` |
| The K9 Agent | `WorkbenchAgentGlyph` |
| Row that wraps when narrow | `K9AdaptiveRow`, `K9FlowLayout` |

Files to imitate: `CommentsView.swift` (list beside detail), `SettingsSheets.swift` (sheets), `OutdatedServerBanner.swift` (strip).

## Layout

**Spacing** between elements is a plain number from this scale. Shared components may use finer steps inside.

| Step | Between |
| --- | --- |
| 2 | Title and subtitle, rows of a list column |
| 4, 6 | Icon and its text, tags in a row, label and field |
| 8 | Siblings in a row, blocks in a list header, a card row and its divider |
| 10 | Leading icon column and text |
| 12 | Top of a page and its content, edge and content of a callout |
| 14 | Card edge and content, one card and the next, blocks in a sheet |
| 20 | Pane edge and content, sheet edge and content |

- **Page.** Gutter `K9Layout.pageGutter(for: width)` with the width of the pane, 12 above the content and `K9Layout.pageBottomInset` below it, so that toasts and the side chat pill never cover the last row. A pane reacts to its own width, never to the window's.
- **Card.** Everything inside starts at `K9Layout.cardInset`, the same line as the header. A leading icon sits in `.k9IconSlot(18)`, `K9Layout.rowIconGap` before the text. Rows are divided by `K9RowDivider`; a clickable one has a `K9RowBackground(kind: .place)` 4 inside the card and ends with the symbol of where it leads. An action on the whole card, Add included, is a `.bordered` button at the end of its header.
- **Nesting.** A card holds rows, wells and, above them, a callout about that card. A well holds content. That is the deepest it goes.
- **Task page.** Order: next step, banners about the present state, what the task is about with its stack and linked tasks, comments and review threads, decision and evidence, CI and quality gates, drafts, screenshots, K9's own checks and fixes, report, usage, history. A card with nothing to show is absent, unless it is where the person adds the first item. A card opens by itself while it holds something that failed or waits for the person.
- **Width.** Reading text, conversations and their composer are capped at `K9Layout.readingWidth`, forms at `K9Layout.formWidth`. Card pages fill the pane.
- **Headers** that stand side by side share one height: `K9Surface.topChromeHeight` in the window chrome, else `K9TextScale.shared.scaled(n)` with 36 for terminal panes, 42 for detail columns, 54 for Workbench columns.
- **List column.** `K9SearchField`, then filter pills, then rows that start with their kind or state and end with metadata. One action on the whole list is a text button at the end of the pills; several go in a `K9IconMenu` beside the search field. The list of Live Rex has a fixed width, because terminals re-wrap with every change. Titles truncate at the tail; paths, branches, SHAs and model names in the middle; times and counts never truncate.

**Shape** comes from tokens, always `.continuous`:

| Token | On |
| --- | --- |
| `K9Radius.mark` 4 | Key hint, swatch |
| `K9Radius.control` 6 | Button, input, `K9MetaTag`, menu row, code block |
| `K9Radius.block` 8 | List row, well, tile, segmented control |
| `K9Radius.card` 10 | Card, callout, toast |
| `K9Radius.panel` 12 | Composer, popup drawn inside the window |
| `K9Radius.bubble` 16 | Message bubble, side chat |
| `Capsule` | Filled state badge, mini tag, count, filter pill |

Glyph tiles and device frames scale their radius with their size.

- **Lines** are 0.5 pt `strokeBorder`. 1 pt marks the focused card or image tile, 2 pt in accent marks a drop target.
- **Fills and borders** come from `K9Surface`, `K9Hue` or `K9StatusTone`.
- **Shadow** means the surface floats above others: `.k9Elevation(.floating)` for toasts, pills and popups, `.k9Elevation(.drawer(edge))` over `K9Surface.scrim` for drawers. Cards, callouts, inputs and bubbles lie flat. Popovers, menus and sheets keep the chrome macOS gives them.

## Type

`Font.k9(style, weight:)` sets all text, so ⌘+ and ⌘- reach it. Weights are regular, medium and semibold.

| Text | Style |
| --- | --- |
| Title of a page, card, callout or empty state | `body` semibold |
| Title of a sheet, a Settings section, or an object in a detail pane | `title` semibold |
| Title of the open task | `largeTitle` semibold, `title` in a pane under 520 pt |
| Headline of the next-step card, figure in a tile | `title` semibold, a figure with `.monospacedDigit()` |
| Second-level heading in Markdown | `headline` semibold |
| Title of a row | `body` medium; `caption` medium when the row has three lines, or sits in a card or popover |
| Title of a setting | `body` medium |
| Header of a group in a list | `body` semibold when it folds, `meta` semibold when it only labels or folds inside another group |
| Prose, messages, reports | `body` |
| Explanation under a title or setting, subtitle of a sheet, callout text | `caption` |
| Button, field label | `caption` medium; `caption` semibold in a filled button |
| Metadata, hint, field error | `meta` |
| Label over a group inside a card | `meta` semibold |
| Count, key hint, text on a thumbnail, sidebar section header | `micro` |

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
- A summary takes the worst state it contains, in the order red, amber, blue, grey, green. An entry about the past keeps the color of its outcome, and is amber only while it still waits.
- Categories, projects, authors, platforms, engines, counts, money, blind spots, caveats and AI-made content are grey. The count of tasks in Your Turn is the one amber count.
- Yellow marks a search match in text. The series of a chart take the order in `ApiUsageViews.swift`.
- These keep their usual colors: PR states and review verdicts as GitHub shows them, diff counts, brand marks, risk levels, "passed with notes", and the before and after tags of screenshots.
- `K9Hue` has a role for each use: `textColor` for text, `symbolColor` for icons and dots, `solidFillColor` under white text, `softFillColor` behind a tag, `borderColor` for a tinted edge. From a model, go through `tone.hue`, which is `nil` for grey.
- `Color.accentColor` belongs to controls: checkmark, drop target, a toggled icon button. State, links and text buttons use `K9Hue.blue`.
- A dot is 6 pt inside text or a tag and 7 pt at the start of a row, always shows live state, and has a `.help` and an accessibility label that name it. Every color has a word beside it or behind it.
- New color pairs reach 4.5:1 for text and 3:1 for icons in both appearances.

## Icons

Sizes are `K9IconSize`: `mini` disclosure and dense rows, `compact` buttons, tags and search, `standard` card headers, sidebar, icon buttons and the symbol that starts a row, `empty` empty states. Weight is medium; semibold beside a button title, in badges and at `mini`; light in empty states.

Octicons say what a GitHub object is, through `TaskKind.octiconName`, and head the groups of the Overview. SF Symbols say everything else. A state takes the symbol its model type gives. Everything else uses the exact name in this table, or an outline symbol when it is not there.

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
| Server / disk / build cache / folder, worktree, Reveal in Finder | `server.rack` / `internaldrive` / `externaldrive` / `folder` |
| New Rex tab / new Rex session / split | `rectangle.badge.plus` / `plus.rectangle.on.rectangle` / `rectangle.split.2x1`, `rectangle.split.1x2` |
| Show or hide a list / details / Live Rex sound | `list.bullet` / `sidebar.right` / `speaker.slash` |
| Simulator home / lock / screenshot / power / rotate | `house` / `lock` / `camera` / `power` / `rotate.right` |
| Settings / more / close, remove from a list | `gearshape` / `ellipsis` / `xmark` |

An idea that is missing here gets a symbol no other row uses, and a row in this table.

## Controls

- **At most one filled button per surface**, `.borderedProminent` without a tint, for the action K9 expects next. A surface is the task page with its bottom bar, a pane, a strip, a sheet, or a composer. On the task page the next-step card owns it; callouts there offer only what the card lacks, as `.bordered`. When nothing is expected from the person, nothing is filled. In a sheet the footer owns it, in a conversation the last open question.
- **Filled changes something.** Opening a page, a tab, GitHub or Rex is `.bordered` or a text button. Only a pane that has nothing to change may fill the button that leads on, as Open Task does on a comment. A page about something else leads to the task page instead of repeating Merge, Approve or Rerun.
- State is told by the badge or icon beside a button, so Merge, Approve and Resolve Conflicts are the same blue or the same grey as any other action.
- **Destructive** is `Button(role: .destructive)`, `.bordered` on a page. Remove, which only takes something off a list, has no role.
- **Order** from left to right: text button, bordered, filled.
- **Size** is regular in action bars, the next-step card, page callouts and sheet footers, `.small` everywhere else.
- The pressed button shows the progress through `isLoading` and keeps its title.
- A disabled control says why in `.help` (`primaryHelp` in a sheet footer, `disabledReason` on a `K9IconButton`), except while another action runs for a moment and at the end of a stepper; an action that needs the server is disabled while it is stopped. An action that can never apply to the object is absent.
- A setting that applies at once is a switch. A choice sent with a form is a checkbox.
- **Confirm by consequence.** Public on GitHub, or needs input: a sheet, also when something is lost. Only local loss K9 cannot restore: a `.confirmationDialog` that says what is lost. Restorable: act at once, with Undo in the toast when no visible action leads back (a button in `K9Toast`, as in `SettingsUndoToastOverlay`). An action on several objects asks at least as much as the same action on one.
- **Sheets** come from the page, never from another sheet: `.compact` for a question or up to three fields, `.wide` for an editor, `.standard` otherwise. When confirming would lose something, pass `isDestructive: true` to header and footer, which turns them red and takes Return off the button, and say everything that is lost or stopped in one `K9Callout(hue: nil, symbolName: "info.circle")`. No dialog follows a sheet.

## Lists and selection

`K9RowBackground` has two kinds. `.content(isWindowKey:)` is a row whose object fills the pane beside it (task, comment, conversation, terminal): solid blue, primary text white, all other text `K9TextColor.onSelection`; grey with normal text while the window is inactive. `.place` is a row that leads somewhere (sidebar page, Settings category, setup step): grey.

- Rows change on hover. In a popover a trailing checkmark marks the current value.
- Clicking a row keeps the scroll position. Arrow keys and automatic selection scroll the row into view.
- Unread is a blue dot before the row. Selecting the row marks it read, so nothing is selected until the person does it, and the row stays under an Unread filter until the filter changes.
- A row that stands for an object has a context menu, which also holds everything the row offers on hover or double-click. Rows in Settings need none, their controls are visible. Hover buttons take reserved space, so nothing moves.
- A list row is an `Equatable` view that receives plain values, `colorScheme`, `isSelected` and `isWindowKey` included, and is used with `.equatable()`. Its id combines group and item, so a row that changes groups gets fresh state.

## Data states

Decide in this order, for every view that shows data from the server:

| State | Show |
| --- | --- |
| Data is here | The data, even when it is old or the server is gone. A refresh that failed adds a red `K9Callout` with Retry above it. |
| Loading, connecting, reconnecting | Spinner |
| Server stopped | `K9EmptyState` or `K9EmptyRow` that says what will appear once it runs. The window strip has the button. |
| Load failed | The reason and Retry: `K9EmptyState` in a pane, a red `K9Callout` in a card or sheet |
| Filter matches nothing | `K9EmptyState` "No Matching …" with Reset Filters |
| Empty | `K9EmptyState` or `K9EmptyRow`, only after a load has succeeded |

Report an event in one channel, the narrowest that fits: field, form, object, window. A toast is for something that just happened; a condition that lasts is a callout or a strip. A callout takes the hue of its state, and `hue: nil` when it only explains. The window shows one strip at a time: server stopped, then server outdated, then a notice. It is amber with a filled button when the person must act, blue with a bordered one when it informs.

Work that takes minutes shows who works, the current step and Stop, in the place where the result will appear. What a person wrote appears at once and survives a failure. A write to GitHub counts as done when GitHub confirms it.

## Motion and access

- Animate with a `K9Motion` token by event: `sidebarSpring` for columns and panels, `selectionSpring` for a changed selection, `revealSpring` for content that opens or appears, `hoverEase` for hover. Under Reduce Motion, movement becomes `.opacity`.
- A loop means an agent or a transfer is working right now. Live counts, times and logs update without animation.
- Growing content (chat, log, transcript) follows new lines while the reader is at the end, and otherwise stays put.
- Everything clickable is a `Button` and reacts to hover. An object that is also dragged keeps its gesture and gets the button trait and an accessibility action. The target is at least 20 by 20 pt.
- An icon-only control has one label that is both tooltip and accessibility label. The tooltip adds the shortcut, "Sync Now (⌘R)", or gives the reason while the control is disabled. A toggle changes that label (Show, Hide).
- What can be selected sets `.isSelected`, what opens reports Expanded or Collapsed, titles set `.isHeader`.
- A new page or command gets a menu bar item. ⌘1 to ⌘9 are taken, so it has no shortcut unless the owner gives it one.
- ⌘F raises `store.searchFocusRequestId`: a page with a search field observes it and joins the ⌘F branch in `ContentView.swift`. Esc clears the field, then leaves it. In a sheet Esc cancels.
- The app has no focus rings; the owner turned them off for every view in `App/K9FocusRings.swift`.
