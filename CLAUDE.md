# CLAUDE.md

Guidance for working in this repository. Keep it in sync with the code. The commands and the paths of code below are relative to `ios/` (`cd ios`);
`docs/` is at the root of the repository.

## What this is

MatDo for iOS (native SwiftUI, iOS 17+, iPhone and iPad) in `ios/` – the phone and tablet app of [MatDo](https://github.com/Real-TTX/MatDo); `android/`
is a placeholder. It talks to its server through the server's API for apps with a token of the device sign-in; nothing here has its own backend.
Until 11.12.2026 the app lived in [MatMobile](https://github.com/Real-TTX/MatMobile) (`Apps/MatDo`, history kept). Shared code is the Swift package
**MatKit** ([github.com/Real-TTX/MatKit](https://github.com/Real-TTX/MatKit), its CLAUDE.md says what is in it), taken by its tag in `ios/project.yml`;
`MATKIT_LOCAL=1 scripts/mac.sh …` builds with the checkout of MatKit beside this repository (`Development/MatKit`) instead – for changing both together
(then tag MatKit and raise `from:` here). The UI tests' base `IPadScreenshotCase` is MatKit's product `MatTestSupport`.

Bundle IDs, the app group, App Store Connect and TestFlight are those of before (the repository plays no part in them).

**iPhone and iPad** (user 11.12.2026: "dass die apps auch mobile und tablet funktionieren"): every screen is built for both. MatKit's `MatLayout`
(`Sources/MatKit/MatLayout.swift`): `@WideLayout var wide` = horizontal AND vertical size class regular – an iPad in full screen, a large window, two
thirds of a split; an iPhone held across is wide but low and stays the phone, so do Slide Over and a third of the iPad. Wide: a `NavigationSplitView`
with a sidebar instead of the `TabView` (the pages are the tabs' views, each with its own `NavigationStack`; held upright iPadOS 26 keeps the sidebar
beside the page too), forms and lists of settings no wider than a page (`.matReadableWidth()` after a `Form`/`List`: `MatLayout.readableWidth` 680
centred by `safeAreaPadding` – NOT `contentMargins`: on iPadOS 26 the page reaches under the floating sidebar, whose safe area swallowed the leading
margin; the width measured is `size.width`, which already leaves the sidebar out), grids more columns of the phone's tile size (`MatLayout.columns`:
4 → 8 upright, 11 across). A narrow window keeps exactly the phone's layout. Sheets are form sheets on the iPad by themselves. **Texts that name the
iPhone** say "iPad" there: `node scripts/device-strings.mjs` writes for every key of a German table whose English text names the iPhone a variant per
device into the stringsdicts of en.lproj and de.lproj (`NSStringDeviceSpecificRuleType`, between `<!-- device: begin/end -->`; format specifiers
work; the folder "iPhone" of a phone's backup is kept) – the code keeps its one key; `check-strings.mjs` says when they are stale. A page that loads in
`.task` must take a cancelled load quietly: the split view makes a detail page anew when it is chosen (on the phone the `TabView` kept it).

## MatDo (`ios/`)

The phone app of MatDo (as the MatPhoto app is MatPhoto's); ThixDo is the desktop app of the same task family (this app was called ThixDo too until
10.12.2026). The shared docs are ThixDo's `docs/CONCEPT.md`, `FORMAT.md` (the records = cloud items = MatDo's bodies) and `MATDO-API.md` (MatDo's
`/api/apps/v1`; MatDo `docs/APP-API.md`) – ThixDo's repository is MatDoDesktop now: its `FORMAT.md` and `MATDO-API.md` describe the server side, also of
MatDo's module on MatCloud (below, MatDesign `docs/PRODUCT-MODULES.md` sections 4–5). Bundle `info.schmoldt.matdo`, app group `group.info.schmoldt.matdo` (also the keychain access group),
MatCloud app id `do` (the cloud data of the task family, shared with ThixDo; contract 1.26.0, branch `register-thixdo` of MatCloud), MatDo client
`matdo-ios` (MatDo names it "MatDo für iPhone" and still accepts the old `thixdo-ios`). User agent `MatDo/<version> (ios)`. One extension: the widgets (`MatDoWidgets`, below).

- **Connections** (`Shared/Account.swift`): two kinds (user 10.12.2026: "Lokal ist immer der Sync zur ThixCloud – nicht separat führen"):
  `local` = a list on this iPhone, optionally **synced with ThixCloud** (`server` = the cloud, default https://cloud.thixapps.de, + `accountName`; empty =
  not synced; `syncsWithCloud`) – like a folder of ThixDo on the desktop that MatCloud mirrors; and `matdo` (a server: the server is the truth). Several
  local lists; at most ONE per cloud account syncs (FORMAT.md: an account has one cloud list; `isSameCloudAccount`). A cloud with **MatDo's module** makes
  that list a MatDo list on MatCloud (Store, below) – the connection stays `local` with the sync on (name, place, token and sign-in as before). A `matcloud` connection of 0.1 is read
  as `local` with the sync on (`wasCloudList`; `Connections.stored` moves its snapshot into the folder of the local lists and saves – same id, same token,
  same cursor: nothing is downloaded again). Name, address and account in the app group's defaults; the token in the keychain (`token.<id>`, the app
  group as access group); never a secret in anything that syncs. `Connections.deviceName` (Settings › This device) is `updatedBy` of what this iPhone saves.
- **Records** (`Shared/Model`): `DoProject`, `DoLabel`, `DoTask`, `DoSettings` keep the JSON they came as (`fields: [String: JSONValue]`) and read it
  through typed properties – a newer client's fields survive; `formatVersion` above 1 = shown, not changed. `LocalDate`/`LocalTime` are the floating days and
  times of MatDo, pure arithmetic (`dayNumber` as .NET's). `ListData` = a list (projects, labels, tasks, settings) with MatDo's rules of a check-off
  (`TaskService.CompleteAsync`: a repeating task moves on with its deadline, opens its sub-tasks, is completed past its end; every check-off a `completions`
  entry, newest first, 100 at most), reopen (the newest one back), delete and move (sub-tasks along), `setDue` (none clears time and repetition).
  `Merge.merge(base:mine:theirs:)` = CONCEPT.md › Conflicts (what this save changed against its base wins, the rest from the newer version, `comments`/
  `completions` by their ids).
- **Parser** (`Shared/Parsing`): `QuickAddParser` and `Recurrence` are PORTS of MatDo's domain package **MatDo.Domain** (MatDo `src/MatDo.Domain`:
  `Parsing/QuickAddParser.cs`, `Parsing/Recurrence.cs`; the server, MatDo Desktop and MatCloud take that package, MatDesign `docs/DOMAIN-PACKAGES.md`).
  **`Tests/DomainFixtureTests.swift` holds the port to it**: every case of MatDo.Domain's shared fixtures (`quickadd.json`, `recurrence.json` – the Swift
  package `MatDoFixtures` of MatDo's `Package.swift`, `project.yml` takes it by the commit of the tag `MatDo.Domain/v<version>`) must give the C# answer.
  A change of the parser is made in MatDo.Domain first (new fixtures, new version), then here, then the commit in `project.yml` is raised. The patterns are MatDo's, written as .NET patterns: `NetRegex` gives the groups that
  share a name in .NET (`bang`, `wdows`, `mday` …) names of their own for ICU and reads them back as one; positions are UTF-16 offsets as in C#.
  `Tests/QuickAddParserTests.swift` carries MatDo's `QuickAddParserTests` and `RecurrenceTests` with the same expected results (Monday 19 Oct 2026, 10:00).
  `RecurrenceText` = MatDo's `Recurrence.Describe` (its texts `Recurrence.*` as keys), `DayText` the dates in words.
- **Lists on this iPhone** (kind `local`): the first start offers "Auf diesem iPhone loslegen" first (`WelcomeView`, one tap = `AppModel.startLocal`,
  named "Mein iPhone", Heute opens), then "Mit ThixCloud anmelden" (a new local list with the sync on at once) and "MatDo-Server verbinden"; Settings ›
  Lists adds the same three. `LocalListView`: name, tasks, the switch "Mit ThixCloud synchronisieren" (on = `SignInView(target: .cloud(listID:))`, the
  sign-in in the browser → `AppModel.linkCloud`; off = `unlinkCloud` after a question: the device signs out of the cloud (`logout`), token and link go,
  the list stays as it is), with the sync on the account, last sync, changes waiting, "Sync now"; delete (asks; the file goes – with the sync on the cloud
  list stays). `linkCloud`: the same list again = only the new token; another list already synced with that account = `LinkError.accountTaken` (the new
  token is signed out again, the sheet names that list); else `ListStore.prepareCloudLink` marks every record to be pushed without a base (the pull merges
  what the cloud has of the same record per field, this device's fields win) – the settings and an inbox without sections only if the cloud has none
  (`ListSnapshot.linkBasics`, decided after the first pull: the account's keywords stay) –, then the store with the sync on reads that file. A new list
  with the sync on makes no inbox/keywords before the cloud was read (`ensureBasics` after the pull). Not synced, the store is the same without the sync:
  `keepsRecords` (every local list) changes the records themselves, `dirty()` marks nothing, `sync()` only says `.ok`, no live loop; its basics (inbox
  `inbox`, MatDo's keywords) are made when the store is created. Deletes made while the sync was off are not taken to the cloud when it is switched on
  again (the records come back down). The snapshot (`ListSnapshot`, the records of FORMAT.md) of every local list lies in the app group:
  `Library/Application Support/Lists/<id>.json` (`ListStore.localFolder`; the app's own folder without an app group; MatDo lists stay in the app's own
  Application Support). Writes are chained (`writing`), `flush()` waits for them, `forget()` deletes the file and stops every later write.
- **Store** (`Shared/Sync/ListStore.swift`, one per connection, all of them loaded): a snapshot in Application Support/Lists/<id>.json (`ListSnapshot`:
  the records; MatDo: cursor, queue, `idMap`, `me`; ThixCloud: `latest`, `bases`, `dirty`). Every change is made locally at once (it works offline) and then
  synced. **MatDo**: the queue of calls (`PendingOp`: method, path, body) replayed in order before the feed is read – a record made here has the id
  `local-<clientId>` until MatDo answers (later calls with that id are sent with MatDo's number); creates carry a `clientId` (`POST tasks`, `tasks/quick`), so
  a lost answer never makes a task twice; a network failure, 408, 429 or 5xx stops the queue (sent again later), another 4xx drops the change with MatDo's
  message (alert "Nicht gesichert") and reads the whole list again; 401 = the list is signed out (`SyncState.signedOut`, the token is deleted, an alert
  offers the sign-in). The quick add of a MatDo list is MatDo's (`POST tasks/quick` with the page's defaults; the task shown at once is the local parser's);
  the live marks ask `POST parse` 350 ms after typing and fall back to the local parser. Feed: `changes?since=`, `full: true` replaces everything, else the
  newer revision wins, `deleted` removes. **ThixCloud** (a local list with the sync on): items of app `do` (`projects`, `labels`, `tasks`, `settings`; `libraries` only kept): pull
  (`allChanges`), then push the dirty items; an item changed here and there is merged on the pull; a push that lost gets `current`, is merged against its
  base and pushed again with an `updatedAt` after the winner's; a delete is a tombstone. The inbox of a ThixCloud list has the fixed id `inbox`
  (FORMAT.md; stored name "Eingang", shown in the language of the app): made, with MatDo's default keywords, once the cloud was read without them
  (`ensureBasics`; two devices that do it at once write the same record); another project with `isInbox` (by hand, an older client) gives its tasks to
  `inbox` – without their sections – and goes (`ListData.adoptStrayInboxes`). A MatDo list keeps MatDo's inbox (its number). Live while in front: MatDo `events` (SSE) + every
  30 s, the cloud's long poll; at the start, on returning to the app, by pull to refresh and after every change.
  **ThixCloud with MatDo's module** (MatDesign `docs/PRODUCT-MODULES.md` sections 4–5, MatCloud PR #7; the apps ship BEFORE the server switches, so
  both paths work): a synced list asks `GET <cloud>/api/v1/do/me` at its first sync after a start, then every `moduleInterval` (10 min) while it answers
  404, and at once when the general sync refuses a push with 403 (after the switch `projects`/`labels`/`tasks`/`settings` take no pushes). 404 (or no
  MatDo `me`, or a 5xx) = an older MatCloud: the general sync as above. 200 = **the move, once** (`ListStore.moveToModule` → `ModuleMove.plan`, pure,
  `Shared/Sync/ModuleMove.swift`): `legacy-ids` (MatCloud moved the account's items at its first request to `/api/v1/do`, so `me` comes first) and MatDo's
  full feed, then the snapshot becomes a MatDo list's – every record under MatDo's id (`legacy-ids`; MatDo has the same id; the inbox is MatDo's; a project
  or label made here whose name MatDo has is that one; else `local-<old id>` until MatDo answers), the old ids in `idMap` (`currentID` follows
  old → `local-…` → number: widgets' actions and links, reminders, App Intents entities keep working), and what was not pushed (`dirty` against `bases`)
  as the queue: changed = `PATCH` with only the fields changed against the base (no base: against MatDo's version; a sub-task moved with its parent sends no
  `projectId`; an unpushed inbox and a record matched by name send nothing), a check-off/reopen as `complete`/`reopen` (its moved dates not sent), new
  comments, a comment deleted here (MatDo's of the same text); made here = `POST` (a task with `clientId` = its old uuid – MatCloud's import stores the old key as the moved task's `ClientId`, so a create of a
  task the cloud already had answers that task –, then its check-off and comments;
  a project with its `sections` – `applyAnswer` renames them by name); deleted = `DELETE`; projects, sections, labels, tasks (parents first), deletes.
  `settings` is not replayed (MatDo's keywords, `me.keywords`, changed in its web: `/Do/Account/Keywords`). Saved at once (`ListSnapshot.cloudModule`),
  then the queue and the feed as any MatDo list – `isMatDo` is true (teams, comments, MatDo's quick add and `parse` from `me.features`), `keepsRecords`
  false, `MatDoAPI.cloud` = `<cloud>/api/v1/do` with the cloud's device token and `X-MatCloud-Protocol: 1` on every request (no `device/start`: the
  sign-in stays MatCloud's); errors `{ message, field }` (MatCloud) and `{ error, message, field }` (MatDo) both read by `MatAPIError`; 401 signs the list
  out as before. `libraries` is not touched (only kept). Switching the sync off keeps the records (MatDo's ids) and drops queue, cursor and the module.
- **Views** (`App/Views`): tabs Heute (overdue with "Verschieben" – the swipe's `ScheduleSheet` with `many`: only the day, each task keeps its time and repetition (`Schedule.moved`) – + today) · Demnächst (14 days) · Eingang · Projekte (projects with sections,
  sub-tasks indented and foldable, labels, filters, Erledigt) · Suche (text + filter chips: priority, date, label, project, completed); the list switcher at the
  top left with two lists or more, the gear opens the settings; beside it "Ansicht" (`ViewMenu`, user 10.12.2026; `ViewOptions` per page in `@AppStorage("view.<page>")` – sort by, descending, show completed: `CompletedSection`, every check-off of the page's tasks, a repeating task's too) on Heute, Demnächst, Eingang, a project (replaces its old toggle; "Aufgaben sortieren" only with the manual order), a label and a filter (`ViewOptionsTests`, tour `test11View`). **The layout of a project** (list, board, calendar; ThixDo CONCEPT.md › A project as a list, a board or a calendar) is the first section of a project's "Ansicht" (`ViewMenu(layout:)`): the project's field `view` (`ProjectLayout`, `DoProject.layout` – a newer client's view kept and shown as the list), saved by `ListStore.updateProject` (MatDo: a `PATCH` with only `view`, which every member may send), so every device shows it. `App/Views/ProjectLayouts.swift`: `ProjectBoardView` (the title in the bar – `.inline`: the board never scrolls up, a large title stood above it for good and on the iPad left its room empty (user 11.12.2026 "zu viel Abstand oben drüber", tour `test14BoardTop`/`test15BoardTopDark`, 30–30c) –; a column per section plus "Ohne Abschnitt", most of the screen wide, snapping; `BoardCard`; a card dragged (`TaskDrag`, below) onto a card goes before it (the line, with the manual order), onto a column to its end: `update` with `sectionId` + `parentId: null` (sub-tasks along), then `reorder` of the column (`ListDrop`); the long-press menu and VoiceOver move it to the column left or right; "Spalte hinzufügen" = a new section) and `ProjectCalendarView` (month: a compact grid with dots, a tap chooses the day – its tasks and "+" below –, a tap on the chosen day adds a task there; week: a row per day with "+"; `calendar.week` of this iPhone; a task dragged onto a day = `Schedule.moved` (only this date: time and rule stay), onto "Ohne Datum" no date; later dates of a repeating task dimmed, never dragged). `Shared/Model/ProjectCalendar.swift` is a PORT of MatDo.Domain's `ProjectCalendar` (1.1; server, desktop and MatCloud take the package), held to it by `DomainFixtureTests.testCalendarFixtures` (`calendar.json`). Tests `ProjectCalendarTests`, `ProjectLayoutStoreTests`, tour `test12Layouts`/`test13LayoutsDark` (26–29). "+" on every list opens `QuickAddView` with the page's defaults (`QuickDefaults`; the text
  wins), as MatDo's dialog (`_QuickAdd`) and Todoist: `MarkedTextView` (a UITextView: the parser's marks behind the text), a description, the chips of what the text says – the x of a chip leaves those words in the title (`QuickChoices.off`) –, suggestions while typing `#`/`@`/`/` (`QuickSuggestions`), the buttons Datum (`ScheduleSheet`), Priorität, Labels (`LabelPicker`), Frist (`DeadlineSheet`) and at the foot the project with its sections (teams grouped) and the round add button; a choice by hand wins over the text (`QuickChoices`: a date, priority or deadline picked stops the text's reading of it, labels add, a project wins) – `ListStore.quickAdd(off:)`, then `QuickChoices.changes` as one `update`; a MatDo list with a part switched off gets the task as fields (`POST tasks`: MatDo's `tasks/quick` cannot be told so). Return adds and stays open for the next one (same project). Tests `QuickChoicesTests`, `QuickChoicesStoreTests`, tour `test10QuickAdd` (03b–03e). `TaskRow`: the check in
  the priority's colour (a repeating task moves on), swipe right = complete (full swipe), left = "Planen" (full swipe) / "Löschen", long press = `TaskMenu`
  (edit, Planen, priority, move, delete). The row never presents anything itself: it calls `TaskActions` (environment), and `TaskActionsHost` (on the
  tabs in `MainView`, on `TaskDetailView` for its sub-tasks) presents the schedule sheet and the question before a delete – a swipe button with
  `role: .destructive` made the list take the row away at once and the row's own dialog never came (0.1.0: "swipe, delete" only hid the row); the
  swipe's delete is a red button without that role, the row stays until the delete is confirmed. **`ScheduleSheet`** (`App/Views/ScheduleSheet.swift`,
  "Planen", one sheet for the swipe, the menu and the page of a task, as MatDo's `_DuePop`/`pick.js` and Todoist): the quick days with the day they mean
  (`Schedule.quickDays`: Heute, Morgen, Später diese Woche Mon–Wed = +2, Am Wochenende = Saturday – on the weekend today, as MatDo –, Nächste Woche = the
  next Monday; one falling on a day above it is left out) and "Kein Datum" – a tap takes it at once –, the graphical month (any day), the time, the
  repetition (`RepeatEditor`: MatDo's presets and a rule of one's own) – with "Fertig". `Schedule.resolve`: a new day keeps the time and the rule (a
  repeating task moves only this occurrence), no day clears time and rule, a rule chosen anew starts on its first day on or after the day;
  `Schedule.changes` = the fields that change (`dueDate`, `dueTime`, `recurrence`, `recurrenceText`) → `ListStore.schedule` → `update` (a local record; MatDo
  a `PATCH`, queued offline). No multi-select yet. `TaskDetailView` edits a draft and sends only the fields that changed (the date with `ScheduleSheet` into
  the draft; deadline, priority, labels, project/section/parent, the assignee of a MatDo team project via `projects/{id}/members`, sub-tasks,
  comments – only one's own can be deleted (`authorId`) –, history, "Reihum": `RotationPicker`, the field `rotation`). MatDo's answer to a change queued before a delete never brings the task back (`waitsForDelete`). `CompletedView` (Erledigt) lists the check-offs; the newest one of a task can be taken back. Empty lists offer the first task.
- **iPad** (`App/Views/DoSplitView.swift`): wide, `MainView` shows `DoSplitView` – `DoSidebar` (a `List(selection:)` of `DoPage`: Heute and Eingang with
  their badges, Demnächst, Suche; the sections Projekte – every project, personal then by team, `ProjectRow` –, Labels, Filter – the presets and
  Erledigt – folded by `Section(isExpanded:)`, kept in `sidebar.projects|labels|filters`; "Alle Projekte" = `ProjectsView` with teams and archive; the
  settings as the sheet of the gear; `ListSwitcher` at the top with two lists or more; ids `sidebar.<page>`) beside the page in a `NavigationStack`
  (`.id(page)`, its path reset when the page changes; the gear and the switcher of the phone's tabs are not on it). A task is the `.inspector` of that
  stack (`TaskDetailView(onClose:)`: its × and Speichern at the column's top right, `cancelTask`; upright iPadOS lays it over the list and closes it
  when the iPad is turned), the sheet only when narrow (`openID` drives both). `widePage` and `tab` follow each other when the window changes
  (`DoPage(tab:)`, `.tab`; a project or label of the sidebar becomes the path of the tab Projekte); routes of widgets and Siri set both.
  `DoKeyboardShortcuts` (also narrow, invisible): ⌘N the quick add with `DoPage.quickDefaults` (Heute: today, a project, a label), ⌘F Suche,
  ⌘1–⌘5. **Drag and drop** (`App/Views/TaskDrag.swift`, as ThixDo's "a task in the hand" as far as iOS lets it: a drag's preview cannot change while it moves, so
  the targets show themselves): a row (only wide – on a phone a long press is its menu and the swipes stay), a card of the board and a task of the calendar
  are lifted by `TaskDragSource` (`onDrag`; the item's `suggestedName` is the task – `TaskDrag.task(in:)` reads it before the drop) as `TaskInHand` (a
  straight card: priority circle, title, "mit n Unteraufgaben", surface colour, accent outline); the place it left is faded. `TaskDrag.shared` = the
  task in the hand and the target under it: SwiftUI asks for the item more than once (in a list even for another row) – only the first counts, its
  release ends the drag; a long press that only opens the menu asks too, but only once: a drag asks again when the finger starts to move (or a target hears
  of it) – `moving`; a lift that has not moved within 1.5 s is the menu and over (`stillLimit`; was 3 s: the list then
  took no tap for that long). The drop zone still comes at the lift – without it (shown only once the task moved) the long press left UIKit so that the
  next drag of a board card did not start; `onAppear` of the menu is no sign (SwiftUI makes the menu when the press begins). Targets are lit
  (`DropLook`: the accent's soft fill and outline, the line where the order counts) only when the drop would change something – otherwise refused; they
  propose `.copy` (a `.move` of a drag SwiftUI began never dropped – the "+" badge shows). The sidebar's Heute (`Schedule.moved`; not a task due today),
  Eingang and projects (`projectId`, section and parent off; not its own) and labels (one more) (`SidebarDrop`), board columns and cards, calendar days:
  `TaskDropDelegate` (`taskDrop`). **A list never gives a drag of its own rows to a drop target of a row (nor `onInsert`, nor a drop on the list):**
  `ListDropZone` (on `TaskListPage`) lays a clear overlay with the drop over the list while a task is in the hand (it takes the touches then – a tap
  clears a forgotten drag), the rows (`ListDropTarget`) report their places on the screen (`DropSpots`, global – the drop's point is the overlay's, which
  lies under the bars), and the nearest row says the group (`DropGroup`, `ListDrop.plan`): a project's part (no section / a section; onto a row = before it
  – the line –, onto the heading = its top, onto "Aufgabe hinzufügen" = its end; another section = `sectionId`, sub-tasks along; its own = the order,
  only with the manual order), a day of Heute and Demnächst (`Schedule.moved`; not its own day). A drop ticks (haptic). Tests `TaskDropTests`, tour
  `IPadScreenshotTests.test4Drag` (sidebar, a section of a list, the menu of a long press, the board; while it holds a drag it writes `<name>.hold` into
  `SCREENSHOT_DIR`: `xcrun simctl io <udid> screenshot` on the Mac then shows the target lit – images 16–18 in `docs/images/ipad`). `ProjectCalendarView` wide: the month with
  the first three titles per day (+n, later dates dimmed) beside the chosen day's list (320 pt); the board keeps its columns ≤ 340 pt and scrolls
  across. Quick add: iOS's form sheet on the iPad (`presentationSizing(.fitted)` did not make it shorter – the content takes the height). Every
  settings form and `ProjectsView`, `TeamsView`, `CompletedView` `.matReadableWidth()`; task lists, board and calendar the whole width. Widget
  "Aufgaben" also `.systemExtraLarge`. Tour `IPadScreenshotTests` (demo list; `MATDO_NARROW=1`).
- **Parity with MatDo's web** (`docs/MATDO-PARITY.md`, the table of every feature): the long-press menu says "Projekt" (as the web's field) with the
  sections of each project (`TaskMenu.move`); tab badges Heute (due and overdue) and Eingang; Demnächst has a "+" per day. **Projekte** (`ProjectsView`): favourites (projects
  and labels), my projects (sub-projects indented: `ProjectTree`, `parentId`), a section per team (MatDo), Zusammenarbeit › Teams (`managesTeams` = feature
  `teamAdmin` of `me`, read once per start), labels (context menu: edit – `LabelEditor` name/colour/favourite –, favourite, delete), the filters (`TaskFilter.presets(for:)`:
  "Mir zugewiesen" with team projects), Erledigt, Archiv (`ListIndex.archived`). `ProjectEditor`: name, favourite, archived, "In Projekt" (parent), colour, on
  MatDo "Geteilt mit" (personal or a team: `teamId`; asks first when assignees go). A project's menu: sections, "Aufgaben sortieren" (edit mode, `onMove` per
  part → `ListStore.reorder`: `sortOrder` 1…n, MatDo `tasks/reorder`), "Abschnitte sortieren" (`SectionOrderSheet` → `reorderSections`: `PATCH sections/{id}`),
  "Team und Mitglieder" (team project) / "Mit einem Team teilen". **Teams** (`App/Views/TeamsView.swift`, MatDo only, online – `store.api`, the calls in
  `Shared/Sync/MatDoAPI+Teams.swift`): `TeamsView`, `TeamView` (members with roles, add by address, role, remove, leave, delete, its projects, a new team
  project), `TeamEditor`, `PutzplanView` (`teams/{id}/plan`, a week person by person, the check-off of the one due now). Suche: chip "Zugewiesen", `SortMenu`
  (`TaskSort`: manual/date/priority/name/created, descending; also on a filter). `KeywordsView` (Settings › Schlüsselwörter of the list shown: local lists
  edit their `settings` record – `ListStore.setKeywords` –, MatDo shows them with a link to its web; "Ausprobieren" with the local parser). Settings: the app
  at the top (`MatAppHeader`), reminders at the time or 10/30/60 min before (`Reminders.minutesBefore`) and the daily overview (`Reminders.digest`/`digestTime`:
  the next 7 days, each with what is due, ids `digest.<day>…`).
- **Reminders** (`App/Reminders.swift`): local notifications for the nearest 60 tasks with a time of all lists, category `task` with the actions
  "Erledigt"/"Morgen" (handled in `AppDelegate`; a tap opens the task); the number on the icon (opt-in) = due today and overdue. Planned again a second after
  every change and when the app goes to the background.
- **Widgets** (extension `MatDoWidgets`, `ios/Widgets`, bundle `info.schmoldt.matdo.widgets`, iOS 18, app group `group.info.schmoldt.matdo`,
  its own privacy manifest and `de.lproj`; compiled with `Shared/Widget` and `Shared/Model/LocalDate.swift`, flag `MATDO_WIDGETS`). The extension never
  asks the network and never opens a list's file: the app writes `WidgetFeed` (`Shared/Widget/WidgetFeed.swift`: `Widgets/snapshot.json` in the app
  group – per list its open tasks, the nearest first, at most 400, projects, labels; the list shown) 0.3 s after every change, on switching the list and
  when going to the background (`App/WidgetSync.swift`), then `WidgetCenter.reloadAllTimelines`. Widgets: "Aufgaben" (`TasksWidget`,
  `AppIntentConfiguration` with `TaskListConfiguration`: list, view Today/Upcoming/Inbox/Project/Label, project or label – `ListEntity`,
  `FilterEntity` `<list>|p|<id>`; small, medium, large, lock screen circular/rectangular/inline, StandBy by the system), timeline: now, every time of a
  task today, midnight; "Aufgabe hinzufügen" (small, circular: `matdo://add`). The check of a row = `Button(intent: CompleteTaskIntent)` – it runs in
  the extension: a `WidgetAction` file (`Widgets/Actions/<ms>-<id>.json`: list, task, the date shown) + a Darwin notification; the widget leaves the task
  out at once (`hiddenTasks`); the app (`AppModel.applyWidgetActions`: at the start, on becoming active, on the notification) makes it through the
  list's store (`WidgetSync.apply`: only a task still open with that date – a repeating one is not checked off twice), so local, ThixCloud and MatDo
  lists get their rules, sync and queue. Controls (iOS 18): "Aufgabe hinzufügen" (`OpenQuickAddIntent`) and "Heute" (`OpenTodayIntent`), both
  `openAppWhenRun` (run in the app: `AppModel.route`). Links `matdo://today|upcoming|inbox|add`, `matdo://task/<id>`, `matdo://project|label/<id>`, all
  with `?list=<id>` (`AppModel.open` → `route` → `MainView.follow`; `matdo://project|label/<id>` push that page on the tab Projekte – `ProjectsPage`,
  the path of its `NavigationStack`). The views (`Shared/Widget/WidgetViews.swift`) are compiled into the app too:
  `WidgetGallery` (DEBUG, `MATDO_WIDGET_GALLERY=1|2`) draws them in the widget sizes for the screenshots – the simulator cannot place widgets by script.
- **Siri, Shortcuts, Spotlight** (`App/Intents`, `App/Shortcuts.swift`; app only – the intents run in the app's process, which iOS starts in the
  background, so they need no open app and no network: they read and change the lists through the same stores – `IntentLists.live` = `AppModel`'s
  stores, the tests set `IntentLists.override`; a change is saved, then `IntentLists.settle` waits ≤ 6 s for the sync (offline the MatDo queue / the dirty
  ThixCloud records keep it), then widgets and reminders). Entities (`Entities.swift`, ids `<list>|<record>`): `TaskEntity` (`@Property` title, due –
  with its time –, project, list, priority, labels, deadline, description, repetition, completed, link `matdo://task/…`; `EntityStringQuery` over title
  and description, suggested = the open ones, nearest first; a `local-…` id of a MatDo task finds MatDo's number later: `ListStore.currentID`),
  `ProjectEntity` (inbox first, team projects say "Team X"), `SectionEntity`, `LabelEntity` (`<list>|+<name>` = a new label the shortcut makes – offered
  by the search while adding; names cleaned as MatDo's: no "@", spaces → `-`), `MemberEntity` (the team of a MatDo project, `store.members` online),
  `ListEntity` of the widgets; `TaskEntity`/`ProjectEntity` are `IndexedEntity` (iOS 18: `SpotlightTasks.update` indexes the open tasks ≤ 1000 and
  the projects when the app goes to the background; a tap = `OpenTaskIntent`/`OpenProjectIntent`). The queries read the choices of the intent that asks
  through `@IntentParameterDependency` – ONE parameter each (a dependency on two is there only when both have a value). Intents (`TaskIntents.swift`):
  **`AddTaskIntent`** "Aufgabe hinzufügen" (text; Liste – nil: the project's, else the one shown –; Projekt – nil: what the text says, else Eingang –;
  Abschnitt; Labels; Priorität `TaskPriority` p1–p4; Fällig – midnight = no time; Wiederholung in words, read by the parser of the list; Frist;
  Beschreibung; Zuweisen an – a MatDo team project only): the text goes through `quickAdd` (MatDo: `tasks/quick`) with project, section and labels as
  its defaults, then what was chosen and differs goes as one `update` (MatDo: a `PATCH` of the queue) – the choices win over the text; a repetition it
  cannot read or an assignee without a team project is refused BEFORE anything is made; the summary "Aufgabe ‹Text› zu ‹Projekt› in Liste ‹Liste›
  hinzufügen" (`When(\.$list, .hasAnyValue)`), returns the `TaskEntity`. **`GetTasksIntent`** "Aufgaben abrufen" (`TaskScope` today/upcoming (7 days)/
  inbox/project/label/assignedToMe/all, list – nil: all –, priority, only overdue; returns the tasks, Siri says "3 Aufgaben: A, B, C"),
  **`SearchTasksIntent`**, **`MarkTaskDoneIntent`** (the store's check-off: a repeating task moves on), **`RescheduleTaskIntent`** (today/tomorrow/next
  week/a date/no date via `Schedule.resolve`: time and rule stay), **`OpenProjectIntent`**/**`OpenTaskIntent`** (`OpenIntent`, `AppModel.route`
  `.project`/`.task`). `MatDoShortcuts`: 9 App Shortcuts, at most one parameter per phrase (an entity or an enum), `updateAppShortcutParameters` on
  `reload` and in the background; German phrases in `Resources/de.lproj/AppShortcuts.strings` (`${applicationName}`, `${list}` …), the summaries in
  `Localizable.strings` as `${name}`. Errors: `ShortcutError`. "Liste" stays the word (a list may live only on this iPhone or in ThixCloud – not a server).
- Strings: as MatPhoto (English keys, `Resources/de.lproj`, plurals in the stringsdicts; the extension: `Widgets/de.lproj`, and `Shared/Widget` in both
  tables); `check-strings.mjs` checks every app (also App Intents titles, `IntentDescription`, `@Property`, parameter descriptions, `Summary` with its
  `${parameter}`s, `.configurationDisplayName`, `dialog:` … and the `phrases:` of App Shortcuts against `AppShortcuts.strings`).
- Decisions: one cloud list per cloud account (FORMAT.md) – ThixCloud is the sync of a list on this iPhone, not a list of its own; a MatDo list never makes projects from the text (`allowNewProjects` false, as MatDo's dialog);
  label names have no spaces (MatDo makes them `-`); the inbox is shown as "Eingang"/"Inbox" whatever its stored name; teams exist only on a MatDo server
  (a local or ThixCloud list shows none – never faked); the keywords of a MatDo account are changed in its web.

## Build / test

- The project is generated: `xcodegen generate` (`project.yml`); never commit `*.xcodeproj`.
- **On the Mac mini** (`ssh mac-mini`, key `~/.ssh/mac-mini`, user `administrator`): from the PC `scripts/mac.sh <build|test|run|screenshots>` copies
  `ios/` to `~/Development/MatDoMobile/ios` and runs `scripts/build.sh` there; every `MATDO_*`, `SCREENSHOT_*`, `SIM_UDID`, `LAUNCH_ARGS` and `MATKIT_LOCAL` goes along.
  `run` opens the simulator on the Mac's screen (Xcode 27: DeviceHub, there is no Simulator.app any more). A second checkout (a worktree) builds in a
  folder of its own: `MAC_DIR=Development/MatDoMobile-<name>/ios`.
- The Mac mini has no Homebrew: XcodeGen is its release in `~/opt/xcodegen` behind the wrapper `~/bin/xcodegen` (a symlink loses its setting presets);
  `build.sh` puts `~/bin` on the PATH. Without a simulator runtime `build.sh build` still compiles (`generic/platform=iOS Simulator`).
- **iPad**: the simulator "MatMobile iPad Pro 11 (iPad-Layouts)" (`SIM_UDID=FC26D5EB-E0CE-4DC2-924F-838D232841B7`, iPad Pro 11" M5, iOS 27.2; for
  the tests and screenshots of the iPad of every app – not the person's) and "MatMobile iPhone 18 Pro Max (iPad-Layouts)" (`BB1688DE-58D0-4E35-9FE7-B7ACACFF4559`)
  to check that the phone stayed as it was. `SCREENSHOT_CLASS=IPadScreenshotTests` (every app has one, on `IPadScreenshotCase` of MatKit's product `MatTestSupport` –
  linked into the UI-test target by project.yml –; skipped on an iPhone, the phone's tours do not
  run on an iPad – they tap the tab bar): across and upright (`XCUIDevice.orientation`), light and dark (`<APP>_APPEARANCE`), and a narrow window
  (`MATPHOTO_NARROW=1` / `MATDO_NARROW=1` / `MATPAPER_NARROW=1`, DEBUG: the horizontal size class compact – XCUITest cannot make Slide Over).
  XCUIScreen gives a device held across as the upright panel: `upright` turns the picture before it is written. `scripts/ipad-shots.sh <folder>
  <names…>` makes JPEGs (≤ 1400 px, sips on the Mac) in `../docs/images/ipad/` – never one with the address of a server (no settings, no sign-in).
- **MatDo**: `scripts/mac.sh test|screenshots|run|archive`
  (`TEST_ONLY=<class>` runs one class of the unit tests). Its own simulator on the Mac mini: "MatDo iPhone 18 Pro Max"
  (`SIM_UDID=DF678547-21C8-433A-894E-191D9E3EF725`); a worktree builds in `MAC_DIR=Development/MatDoMobile-<name>/ios`. DEBUG hooks (`Shared/Account.swift`):
  `MATDO_DEMO=1` = the list "Privat" on this iPhone, synced with the ThixCloud `DemoCloud` (a MatCloud in memory, `Shared/Debug/FakeServer.swift`, with sample tasks around
  today – the screenshots; seeded anew every start, so the copy of the list on the iPhone of an earlier start is removed then, and so are the pages' views
  `view.*` of `@AppStorage` unless `MATDO_KEEP=1` – kept, `test11View` found "show completed" on from the run before and failed every second run; its
  cloud has no module: `GET /api/v1/do/me` answers 404 at once, the general sync runs); `MATDO_SERVER` + `MATDO_TOKEN` = the connection `test-matdo` (the token of a device sign-in of a test MatDo:
  `node scripts/test-token.mjs <MatDo> matdo-ios "<device name>"` in the MatDo repository – it signs in as `admin@example.com` / `Start12345`; never print
  or commit the token, keep it in the scratchpad); `MATDO_CLOUD_SERVER` + `MATDO_CLOUD_TOKEN` a test cloud; `MATDO_SHOW=<id>` shows that list;
  `MATDO_RESET=1` starts as if nothing were connected (what is added then is kept only in memory: the first start every run); `MATDO_KEEP=1` (`run` sets it) keeps them; `MATDO_APPEARANCE=dark|light`; `MATDO_NO_ASK=1` asks
  no permission for notifications (the screenshots). `test` hands the `MATDO_*` to the unit tests: `LiveMatDoTests` then runs a quick add, change, comment,
  check-off, reopen, schedule (a day, time and rule, then none) and delete against the test MatDo (skipped without). The unit tests talk to `FakeCloud` and `FakeMatDo` (`Tests/FakeMatDo.swift`) through
  `FakeServerProtocol` (offline, a lost answer, a push that loses, a revoked token). `FakeCloud` checks `X-MatCloud-Protocol`; with `module` (a
  `FakeMatDo` at `prefix` `/api/v1/do/`, the cloud's token) it is a MatCloud with MatDo's module: `legacy-ids`, `moveItems` at the first request there
  (`FakeMatDo.adopt` = MatCloud's import), 403 for a push outside `libraries`; without it `/api/v1/do/…` is 404. `ModuleStoreTests`: 404 keeps the general
  sync (asked again after the interval), the 403 of a push moves the list (replay with mapped ids, `PATCH` of only the changed field, `POST` with
  `clientId`, `DELETE`, a check-off, a comment, nothing twice, `currentID`), a new start moves at the first sync and only once, 401, the protocol header,
  `ModuleMove.plan` by itself. The tour (`UITests/ScreenshotTests.swift`): welcome, then the demo list
  light (`test2Tour`: Heute, quick add, Demnächst, a task, its date, the menu, Eingang, Projekte, a project, Erledigt, Suche, settings) and dark, the test
  MatDo (`test4MatDo`, skipped without it; it ADDS a task there each run), the first start on this iPhone (`test5Local`/`test6LocalDark`: welcome,
  "Auf diesem iPhone loslegen", an empty Heute, two quick adds, settings, the list's page, its switch of the sync → the sign-in), and the widgets
  (`test7Widgets`: the gallery, home and lock screen, light and dark), the swipe and the schedule sheet (`test8SwipeAndSchedule`: swipe → Löschen → the
  question → gone, also from Eingang; swipe → Planen → Morgen keeps 18:00; the menu's Planen opens the sheet, its Löschen deletes; `test9SwipeAndScheduleDark`
  the swipe and the sheet in dark); `ParityScreenshotTests` (`SCREENSHOT_CLASS=ParityScreenshotTests`, needs a test MatDo seeded with a team – the
  throwaway on ve-docker-2 port 14861 of 10.12., `seed.mjs` in the scratchpad of that session: Ben, "WG Lindenstraße", "Haushalt" with a rotation): the menu with
  Projekt, Projekte with the team, Teams, the team, the Putzplan, a team project, sorting, a task with assignee and Reihum, Mir zugewiesen, the settings head and
  the keywords, light and dark – every screen fails on English words left in German (`german(_:)`). `ParityMatDoTests`/`ParityLocalTests` (order, sections,
  a team project, rotation, archive, labels, Mir zugewiesen, teams and plan, keywords of a local list); `LiveMatDoTests.testATeamWithAProjectARotationAndItsPlan`
  (skipped without `teamAdmin`). `ScheduleTests` (quick days, resolve, changes), `TaskActionStoreTests` (delete with the sub-tasks in a local list –
  a restart, the widgets' snapshot –, a ThixCloud list – tombstones –, a MatDo list – a change queued before the delete –; schedule in all three). `LocalStoreTests`: a new list, quick add, a repeating check-off, a restart,
  deleting, switching the sync on (push, the cloud list down, the account's keywords stay) and off, a new synced list, the migration of 0.1, one list per
  account; `WidgetTests`: the snapshot, the views, a check-off in a widget made once by the store, the links; `ShortcutTests` (the intents' `run`/`perform`:
  add with project, section, labels – a new one –, priority, date, deadline, description on this iPhone; the text alone; a repetition in words; refusals
  that make nothing; get today/upcoming/inbox/project/label/overdue/priority; complete – repeating – and reschedule; a MatDo through its queue with a new
  label, a project chosen over `#Arbeit`, a section, a team member as assignee, complete, reschedule; offline: the entity finds MatDo's number later;
  the queries of tasks, projects, sections, labels). Test MatDo of the MatDo agent: http://10.10.238.204:14860 (9.12.2026).
- MatDo's icon: the icon of the Matthix icon system (Matthix.Apps `docs/ICONS.md`, 11.12.2026: one main colour as the tile, the motif in white: a card with tasks on #d03d33) – the same icon on web, desktop and iOS. Source: `Matthix.Apps/proposals/icon-system/icons/MatDo-bleed.svg` (full bleed; once the product's own repository has `branding/icon-bleed.svg`, that one), rendered with `node Matthix.Apps/tools/icon-system/render.mjs MatDo --png bleed 1024 AppIcon.png --rgb` (1024 px, RGB without alpha) and `… --png bleed 1024 Logo.png --rgb` (`Logo.imageset`, 1024 px). Never drawn by hand here (no CoreGraphics, no own SVG): when the icon changes, render both again.
- CI: `.github/workflows/ios.yml` (macos-26 – the iOS 26 SDK –, dispatch and pull requests, in `ios/`; GitHub's macOS runners sometimes get no machine – dispatch again).
- **Release** (`docs/RELEASE.md`): `scripts/mac.sh archive` = an unsigned Release archive checked (every bundle – MatPhoto: app, share extension, widgets; MatDo: app and `MatDoWidgets.appex`; MatPaper: app, `MatPaperShare.appex`, `MatPaperWidgets.appex` – with `PrivacyInfo.xcprivacy`, one build
  number, no `MATPHOTO_*` / `MATDO_*` of the DEBUG hooks in the binary) – run it after a change of `project.yml` or of a DEBUG hook; `scripts/mac.sh testflight` = signed
  (automatic signing with the team key of App Store Connect, `-allowProvisioningUpdates`) and uploaded (`scripts/testflight.sh`). Over SSH the login
  keychain is locked: the script uses `matmobile-build.keychain` (its own password in `~/.appstoreconnect/keychain-password`) as the default while it
  runs. The key (`~/.appstoreconnect/private_keys/AuthKey_<id>.p8`) lies only there (chmod 600) – never in the repo, a log or a chat, never print it; `matmobile.env` holds TEAM_ID and
  ASC_ISSUER_ID. A new use of an API with a required reason (UserDefaults, free space, file times, uptime …) goes into the privacy manifests.
- **TestFlight lock**: `scripts/testflight.sh` takes `~/.appstoreconnect/testflight.lock` on the Mac (a folder with the pid), so only one upload runs at a
  time – for every app repository (they share the keychain of the builds and the key). A lock whose process is gone is taken over.
