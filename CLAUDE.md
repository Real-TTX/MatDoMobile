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

The phone app of MatDo (as the MatPhoto app is MatPhoto's); on Windows and macOS it is MatDo Desktop ([MatDoDesktop](https://github.com/Real-TTX/MatDoDesktop), called ThixDo until
11.12.2026, as this app until the 10th). The shared docs are MatDoDesktop's `docs/CONCEPT.md`, `FORMAT.md` (the records = cloud items = MatDo's bodies) and `MATDO-API.md` (MatDo's
`/api/apps/v1`; MatDo `docs/APP-API.md`). Bundle `info.schmoldt.matdo`, app group `group.info.schmoldt.matdo` (also the keychain access group),
MatCloud app id `do` (the cloud data of the task family, shared with MatDo Desktop; contract 1.26.0, branch `register-thixdo` of MatCloud), MatDo client
`matdo-ios` (MatDo names it "MatDo für iPhone" and still accepts the old `thixdo-ios`). User agent `MatDo/<version> (ios)`. One extension: the widgets (`MatDoWidgets`, below).

- **Connections** (`Shared/Account.swift`): two kinds (user 10.12.2026: "Lokal ist immer der Sync zur MatCloud – nicht separat führen"):
  `local` = a list on this iPhone, optionally **synced with MatCloud** (`server` = the cloud, default https://matcloud.info, + `accountName`; empty =
  not synced; `syncsWithCloud`) – like a folder of MatDo Desktop that MatCloud mirrors; and `matdo` (a server: the server is the truth). Several
  local lists; at most ONE per cloud account syncs (FORMAT.md: an account has one cloud list). A cloud with **MatDo's module** makes that list a MatDo list on MatCloud (below) – the connection stays `local` with the sync on. MatCloud has several addresses (MatKit `MatCloudAddress`); a new
  sign-in always begins with the main one (`signInServer`). A `matcloud` connection of 0.1 is read
  as `local` with the sync on (`wasCloudList`; `Connections.stored` moves its snapshot into the folder of the local lists and saves – same id, same token,
  same cursor: nothing is downloaded again). Name, address and account in the app group's defaults; the token in the keychain (`token.<id>`, the app
  group as access group); never a secret in anything that syncs. **An account is its id** (`accountID`: MatDo's `me.id`, MatCloud's `userId`), its name
  (`accountName`) is only shown – it can be changed, and two people can have the same: `Connection.isAccount`, `AppModel.list(_:of:id:at:)`. A connection of
  an older version, or of an older cloud, has only the name; the next sync brings the id (`ListStore.onAccount` → `AppModel.learned`). `Connections.deviceName`
  (Settings › This device, else iPhone/iPad) is `updatedBy` of what this iPhone saves; it signs in as `MatDevice.label` of it ("iPhone (K7QF)"): both servers
  keep ONE device of a name per account, and a second "iPhone" would sign out the first.
  What cannot be read is kept (`KeptConnections`): an entry that is damaged or of a kind of a newer version stays in the list as it is, data that is no list
  at all moves to the key `connections.unreadable` before a new list is written. **Before the first unlock** iOS may start the app, and then neither the
  connections nor the keychain nor the lists can be read: that is not "no lists" and not "signed out" (`Connections.keptToken` = `unreadable`,
  `ListStore.isLocked`). `AppModel.ensureLoaded` reads them later (protected data, in front, a notification); before `AppModel.isLoaded` no reminder, no
  widget and no Spotlight entry is touched, and the check-offs of the widgets wait.
- **Records** (`Shared/Model`): `DoProject`, `DoLabel`, `DoTask`, `DoSettings` keep the JSON they came as (`fields: [String: JSONValue]`) and read it
  through typed properties – a newer client's fields survive; `formatVersion` above 1 = shown, not changed. `LocalDate`/`LocalTime` are the floating days and
  times of MatDo, pure arithmetic (`dayNumber` as .NET's); "today" is the Gregorian day whatever calendar the iPhone shows (`Calendar.gregorian` – never read
  the parts of a date with `Calendar.current`: 2569). `ListData` = a list (projects, labels, tasks, settings) with MatDo's rules of a check-off
  (`TaskService.CompleteAsync`: a repeating task moves on with its deadline, opens its sub-tasks, is completed past its end; every check-off a `completions`
  entry, newest first, 100 at most), reopen (the newest one back), delete and move (sub-tasks along), `setDue` (none clears time and repetition), `planned(on:at:)`
  (`DayPlan.swift`, = `TaskRules.Plan`: below, "The timeline of Heute").
  `Merge.merge(base:mine:theirs:)` = CONCEPT.md › Conflicts (what this save changed against its base wins, the rest from the newer version, `comments`/
  `completions` by their ids).
- **Parser** (`Shared/Parsing`): `QuickAddParser` and `Recurrence` are PORTS of MatDo's domain package **MatDo.Domain** (MatDo `src/MatDo.Domain`:
  `Parsing/QuickAddParser.cs`, `Parsing/Recurrence.cs`; the server, MatDo Desktop and MatCloud take that package, MatDesign `docs/DOMAIN-PACKAGES.md`).
  **`Tests/DomainFixtureTests.swift` holds the port to it**: every case of MatDo.Domain's shared fixtures (`quickadd.json`, `recurrence.json` – the Swift
  package `MatDoFixtures` of MatDo's `Package.swift`, `project.yml` takes it by the commit of the tag `MatDo.Domain/v<version>`) must give the C# answer.
  A change of the parser is made in MatDo.Domain first (new fixtures, new version), then here, then the commit in `project.yml` is raised (1.5, 29.12.2026: days in short,
  "mo", "Di.", "mor" – a list on a server reads them once that server has MatDo.Domain 1.5; 1.6, 01.01.2027: "every 3rd friday", "jeden 27. Januar", "every quarter", "every weekend"; 1.6.1: "jede 3 Monate", "jedes Monat", "vierteljährlich"). The patterns are MatDo's, written as .NET patterns: `NetRegex` gives the groups that
  share a name in .NET (`bang`, `wdows`, `mday` …) names of their own for ICU and reads them back as one; positions are UTF-16 offsets as in C#. A pattern with
  a person's keywords goes through `NetRegex(checked:)`: one that does not compile is left out (the keyword is synced – a crash would come back with every letter).
  `Tests/QuickAddParserTests.swift` carries MatDo's `QuickAddParserTests` and `RecurrenceTests` with the same expected results (Monday 19 Oct 2026, 10:00).
  `RecurrenceText` = MatDo's `Recurrence.Describe` (its texts `Recurrence.*` as keys). **Every day and time a person reads is written by `DayText`** (`time`,
  `moment`, `short`, `heading` …; never `formatted(…)` or `LocalTime.text`): the language of the app with the region and the clock of the iPhone
  (`AppLanguage.locale`), the same in the app, the notifications and the widgets.
- **Lists on this iPhone** (kind `local`): the first start offers "Auf diesem iPhone starten" first (`WelcomeView`, one tap = `AppModel.startLocal`,
  named "Mein iPhone", Heute opens), then "MatCloud verbinden" (a new local list with the sync on at once) and "Server verbinden"; Settings ›
  Verbindungen adds the same three. The sign-in is `SignInView` in MatKit's building blocks (`MatServer.reach`, `MatSignInButton` – as a grey row under the empty field a tester took "Verbinden" for a second field –, the page of the server with the code above it, `MatSignInWaiting`
  behind it with "Adresse ändern"); what an error means says `SignInView.problem`, under the address. `LocalListView`: name, tasks, the switch "Mit MatCloud synchronisieren" (on = `SignInView(target: .cloud(listID:))`, the
  sign-in in the browser → `AppModel.linkCloud`; off = `unlinkCloud` after a question: the device signs out of the cloud (`leaveCloud`), token and link go,
  the list stays as it is), with the sync on the account, last sync, changes waiting, "Jetzt synchronisieren"; delete (asks; the file goes and the device signs out – with the
  sync on the cloud list stays; MatDo has no call to sign out, the question names "Verbundene Apps"). `linkCloud`: the same list again = only the new token;
  another list already synced with that account = `LinkError.accountTaken`: THAT list takes the new token – the cloud ended its old one with this sign-in – and
  the sheet names it; a list that syncs with one account and is signed in with another = `LinkError.otherAccount`: nothing is changed, `SignInView` asks, then
  `confirmed: true` (its tasks go into that account). The same for "Neu verbinden" of a MatDo list (`connectedMatDo(listID:)`): another account is a list of its
  own. A new list never has the name of another one (`freeName`: "MatCloud (Anna)"). Else `ListStore.prepareCloudLink(for:)` marks what the cloud has to get, then `link` in the same store. Switched off, a list
  keeps what it had in common with its account (`bases`, whose in `basesOf`; `dropCloudState(of:)`): on again with that account only what was changed here in the
  meantime goes up, merged field by field – what others did meanwhile stays. Without a base (the first time, another account, a list switched off by an older version)
  every record goes up, and where the cloud has it too the later version counts as a whole (`bring`), comments, check-offs and sections of both united – the
  settings and an inbox without sections only if the cloud has none (`ListSnapshot.linkBasics`, decided after the first pull: the account's keywords stay). A new list
  with the sync on makes no inbox/keywords before the cloud was read (`ensureBasics` after the pull). Not synced, the store is the same without the sync:
  `keepsRecords` (every local list) changes the records themselves, `dirty()` marks nothing, `sync()` only says `.ok`, no live loop; its basics (inbox
  `inbox`, MatDo's keywords) are made when the store is created. Deletes made while the sync was off are not taken to the cloud when it is switched on
  again (the records come back down). **A cloud that knows less than the list** (its data was deleted there, an older backup is back) loses nothing: signed in again,
  or when `sync/wait` answers with a lower revision than the list has read, the cloud is read from the start (`readAgain`), what it had once and has no more goes up
  again (`sendWhatIsMissing`), and so does what is newer here. A lower revision is answered at once, every time: `liveLoop` reads anew once, then waits
  (`CloudAgainTests`). The snapshot (`ListSnapshot`, the records of FORMAT.md) of every local list lies in the app group:
  `Library/Application Support/Lists/<id>.json` (`ListStore.localFolder`; the app's own folder without an app group; MatDo lists stay in the app's own
  Application Support).
- **The file of a list** (for a list on this iPhone the only copy): `ListSnapshot.read` tells missing / loaded / locked / unreadable apart, and only missing
  is a new list. Unreadable (damaged, or a higher `schema` – raise `currentSchema` only for what an older version must not read) = the file is moved beside it
  as `<id>.damaged-<date>.json`, the list starts anew and an alert says so once (`isPutAside`, `toldOfPutAside`); it goes only with the list. New fields of
  `ListSnapshot` and `PendingOp` are optional: a file and a queue of an older version are read. One writer at a time takes the list as it is then (`write`),
  `flush()` waits for it, `forget()` deletes the file and stops every later write. A write that fails is kept as `saveProblem` (`noSpace`, `other`;
  `SaveProblemBanner` on the pages of all tabs and on the page of the list in the settings; `StatusSections` = it, the first loading and `SyncBanner` as the first sections of a
  list, `PageStatus` the same above a board and a calendar)
  and tried again with the next change, in front, after a minute and by "Erneut versuchen".
- **Store** (`Shared/Sync/ListStore.swift`): ONE per list as long as the list is on this iPhone – a new name, a new sign-in and the switch of the sync change
  `connection` in place (`take`, `link`, `unlink`); a second store would write over what the first one still brings. Its state is a `ListSnapshot` (the
  records; MatDo: cursor, queue, `stuck`, `idMap`, `me`; MatCloud: `latest`, `bases`, `basesOf`, `dirty`, `tooLong`; `untold`, `files`). Every change is made locally at once (it works offline) and
  then synced; a sync that brought nothing writes no file and calls no `onChange` (`publish` sets only what differs). `enteredBackground` holds the app
  (`BackgroundTime`) until what is under way is done (`finish`). Everything in the store takes an id from before MatDo's answer too (`currentID`; `task(_:)`,
  `project(_:)`, `label(_:)` instead of `data.tasks[id]` in a page, a sheet, a notification).
- **The queue of a MatDo list** (`PendingOp`, its rules in `MatDoQueue.swift`): calls (method, path, body) replayed in order before the feed is read. A record
  made here has the id `local-<uuid>` until MatDo answers; `resolve` puts MatDo's number into the id fields only (a title may begin with "local-"). *Nothing
  is lost*: only a 4xx with MatDo's code and message is a refusal – no network, 401, 408, 429, 5xx, the page of a proxy and a success without the record leave
  the queue as it is. `refuse` takes out what MatDo names in `field` and sends the rest again (a refused project: the task goes to the inbox); a name MatDo
  has already means that record (`namesake`, out of the archive if need be); only a call with nothing left is dropped. What was not taken is said with the name of the
  record (alert "Nicht alles wurde gespeichert"; `untold` in the file of the list until somebody has read it – `AppModel.untold`: the list shown first, then the
  others by name; `toldOfMessage`) and the whole list read again. *A call MatDo stumbles over* (500 three times, while the feed works) does not stop the rest: it goes to
  `stuck` with the later calls that need it (`Shared/Sync/StuckCalls.swift`), what it was about stays in the list as it is here and counts as waiting, each start
  tries again, deleting the record lets go of it. What was made here and deleted again before MatDo heard of it is not sent (`isMoot`; a task of
  MatDo's that was put into such a project is deleted by itself: `deleteWithItsPlace`), and the delete never reaches a record of the same name that somebody
  else made (`isHere`: its refused name is dropped instead of adopted, a lost answer counts only for a record nobody has put anything into) – deleting a
  project takes all its tasks along. *Nothing is done twice*: a task carries a `clientId`; the other calls MatDo would carry out again (`deed`: check-off,
  reopen, comment, project, section, label) are on disk with `attempts` before they are sent, and after a lost answer – a check-off of a repeating task, one that
  waited a minute and every reopen: always (`mayBeDone`; somebody else may have been faster, and MatDo would take the next day), and one that is taken back behind it – `done` looks into the feed first
  whether MatDo has it. MatDo writes a check-off for the date the task has THERE: one that was put on another day meanwhile is found by what the list did not have before
  (`checkOff(of:in:sent:)`, `known` = every check-off of the task; without that the reopen behind it was dropped and the task stayed done). MatDo takes back the NEWEST check-off: a reopen that meant another one is dropped (never `condition ? json : nil` for a `JSONValue`: the literal `nil` is the value null there – "not
  done" was an answer and the call was lost). *Everything stays on its day*: a quick add that MatDo's clock (`matDosClock`: a later day, another time zone)
  would read as another date goes as the fields read here (`sendAsRead`); a check-off carries its `day`, and when MatDo counted from a later one `corrections`
  puts the date and the deadline right. MatDo's answer is shown only once nothing else waits.
- **What MatDo takes** (`ContractTests`): it cuts a text that is too long without a word, counted in UTF-16. `Limits` (`Shared/Model/Limits.swift`) has its lengths; a field that is
  longer says by how much (`TooLongHint`) and is not saved: the quick add keeps the sheet (its title is measured after parsing: `ListStore.excess(ofQuickAdd:)`), the
  page of a task stays open (`TaskDraft.isTooLong`), a shortcut fails with the reason; a text that was too long before and is not touched stops nothing. U+0000 is taken out
  (`withoutNulls`: MatDo's database refuses it). An editor sends only what was changed in it (`DoProject.changes`, `DoLabel.changes`, `MatDoTeam.changes`): a field
  sent along would undo somebody else's change. A project of a team offers edit, favourite, archive and delete only to who may (`DoProject.offers`, the field `canManage`
  of a newer MatDo; missing = yes). A sub-task is always where its task is: `#project` and `/section` in its text only go out of the title; another place chosen by hand makes a
  task of its own.
- **Sync**: 401 = the list is signed out (`SyncState.signedOut`, the token is deleted; no question comes over the page, the banner above every page says "Abgemeldet." with "Neu verbinden" –
  `SyncBanner`, `\.signInAgain` – and so do the row and the page of the list in the settings); 0, 408, 429, 502–504 = offline; what a
  server says itself with a 5xx (507: the account is full) is shown in its words. The quick add of a MatDo list is MatDo's (`POST tasks/quick` with the
  page's defaults; the task shown at once is the local parser's);
  the live marks ask `POST parse` 350 ms after typing and fall back to the local parser. Feed: `changes?since=`, `full: true` replaces everything, else the
  newer revision wins, `deleted` removes. **MatCloud** (a local list with the sync on): items of app `do` (`projects`, `labels`, `tasks`, `settings`; `libraries` only kept): pull
  (`allChanges`), then push the dirty items; an item changed here and there is merged on the pull; a push that lost gets `current`, is merged against its
  base and pushed again with an `updatedAt` after the winner's; a delete is a tombstone, later than what it deletes whatever the clocks say; a record too long
  for the cloud waits here (`tooLong`, said once) until it changes. The inbox of a MatCloud list has the fixed id `inbox`
  (FORMAT.md; stored name "Eingang", shown in the language of the app): made, with MatDo's default keywords, once the cloud was read without them
  (`ensureBasics`; two devices that do it at once write the same record); another project with `isInbox` (by hand, an older client) gives its tasks to
  `inbox` – without their sections – and goes (`ListData.adoptStrayInboxes`). A MatDo list keeps MatDo's inbox (its number). Live while in front: MatDo `events` (SSE) + every
  30 s, the cloud's long poll; at the start, on returning to the app, by pull to refresh and after every change.
  **MatCloud with MatDo's module** (MatDesign `docs/PRODUCT-MODULES.md` sections 4–5, MatCloud PR #7; the apps ship BEFORE the server switches, so
  both paths work): a synced list asks `GET <cloud>/api/v1/do/me` at its first sync after a start, then every `moduleInterval` (10 min) while it answers
  404 or 401 (a MatCloud before the module answers every address it does not know with 401: only the general sync says that the iPhone is signed out), and at once when the general sync refuses a push with 403 (after the switch `projects`/`labels`/`tasks`/`settings` take no pushes). 404 (or no
  MatDo `me`, or a 5xx) = an older MatCloud: the general sync as above. 200 = **the move, once** (`ListStore.moveToModule` → `ModuleMove.plan`, pure,
  `Shared/Sync/ModuleMove.swift`): `legacy-ids` (MatCloud moved the account's items at its first request to `/api/v1/do`, so `me` comes first) and MatDo's
  full feed, then the snapshot becomes a MatDo list's – every record under MatDo's id (`legacy-ids`; MatDo has the same id; the inbox is MatDo's; a project
  or label made here whose name MatDo has is that one; else `local-<old id>` until MatDo answers), the old ids in `idMap` (`currentID` follows
  old → `local-…` → number: widgets' actions and links, reminders, App Intents entities keep working), and what was not pushed (`dirty` against `bases`)
  as the queue: changed = `PATCH` with only the fields changed against the base (no base: against MatDo's version; a sub-task moved with its parent sends no
  `projectId`; an unpushed inbox and a record matched by name send nothing), a check-off/reopen as `complete`/`reopen` (its moved dates not sent), new
  comments, a comment deleted here (MatDo's of the same text); made here = `POST` (a task with `clientId` = its old uuid – MatCloud's import stores the old key as the moved task's `ClientId`, so a create of a
  task the cloud already had answers that task –, then its check-off and comments;
  a project with its `sections` – `settle` renames them by name); deleted = `DELETE`; projects, sections, labels, tasks (parents first), deletes.
  **An old state of this iPhone never goes over a newer one** (28.12.2026, as MatDo Desktop): what other devices had pushed before the switch is read from the general sync first; MatCloud's
  import gives every record its own time, so only a later time TOGETHER with a value that is not the base's any more means "changed in MatDo later" – then that field is not sent
  (`changedThere`), a deleted record stays (`isKept`; so do its project and the tasks above it, and a project somebody put a new task into), a check-off is not made twice; without a base
  the later version counts as a whole. Files attached before the list was synced go up as `WaitingFile`s.
  `settings` is not replayed (MatDo's keywords, `me.keywords`, changed in its web: `/Do/Account/Keywords`). Saved at once (`ListSnapshot.cloudModule`),
  then the queue and the feed as any MatDo list – `isMatDo` is true (teams, comments, MatDo's quick add and `parse` from `me.features`), `keepsRecords`
  false, `MatDoAPI.cloud` = `<cloud>/api/v1/do` with the cloud's device token and `X-MatCloud-Protocol: 1` on every request (no `device/start`: the
  sign-in stays MatCloud's); errors `{ message, field }` (MatCloud) and `{ error, message, field }` (MatDo) both read by `MatAPIError`; 401 signs the list
  out as before. `libraries` is not touched (only kept). Switching the sync off keeps the records (MatDo's ids) and drops queue, cursor and the module.
- **The day** is `AppModel.day`, the pages take it from the environment (`\.today`; never `LocalDate.today()` in a body – nothing would draw it again): `checkDay` in
  front, with a link of a widget and at `significantTimeChange` (midnight, another zone); reminders and widgets follow. **What a day brings is the person's own**
  (`ListStore.isMine`, `due(by:)`: given to nobody or to oneself, as MatDo's web): Heute, Demnächst, the numbers, the widgets' Today/Upcoming, `GetTasksIntent`,
  the reminders; projects, labels, the search and Erledigt show everybody's.
- **Views** (`App/Views`): tabs Heute (overdue with "Verschieben" – the swipe's `ScheduleSheet` with `many`: only the day, each task keeps its time and repetition (`ListStore.reschedule`: a task that is done or on another day by then stays) – + today) · Demnächst (14 days) · Eingang · Projekte (projects with sections,
  sub-tasks indented and foldable, labels, filters, Erledigt) · Suche (text + filter chips: priority, date, label, project, completed); the list switcher at the
  top left with two lists or more, the gear opens the settings; beside it "Ansicht" (`ViewMenu`, user 10.12.2026; `ViewOptions` per page in `@AppStorage("view.<page>")` – sort by, descending, show completed: `CompletedSection`, every check-off of the page's tasks, a repeating task's too) on Heute, Demnächst, Eingang, a project (replaces its old toggle; "Aufgaben sortieren" only with the manual order), a label and a filter (`ViewOptionsTests`, tour `test11View`). **The layout of a project** (list, board, calendar; MatDoDesktop CONCEPT.md › A project as a list, a board or a calendar) is the first section of a project's "Ansicht" (`ViewMenu(layout:)`): the project's field `view` (`ProjectLayout`, `DoProject.layout` – a newer client's view kept and shown as the list), saved by `ListStore.updateProject` (MatDo: a `PATCH` with only `view`, which every member may send), so every device shows it. `App/Views/ProjectLayouts.swift`: `ProjectBoardView` (the title in the bar – `.inline`: the board never scrolls up, a large title stood above it for good and on the iPad left its room empty (user 11.12.2026 "zu viel Abstand oben drüber", tour `test14BoardTop`/`test15BoardTopDark`, 30–30c) –; the columns keep 8 pt away from the bar and what belongs above them stands in the same stack, never in a `safeAreaInset`: a view that scrolls only across and touches the safe area is drawn the height of the bar lower once more, which the frames of XCUITest do not show (the tour compares colours of the picture); a column per section plus "Ohne Abschnitt", most of the screen wide, snapping; `BoardCard`; a card dragged (`TaskDrag`, below) onto a card goes before it (the line, with the manual order), onto a column to its end: `update` with `sectionId` + `parentId: null` (sub-tasks along), then `reorder` of the column (`ListDrop`); the long-press menu and VoiceOver move it to the column left or right; "Spalte hinzufügen" = a new section) and `ProjectCalendarView` (month: a compact grid with dots, a tap chooses the day – its tasks and "+" below –, a tap on the chosen day adds a task there; `MonthLayout`: titles in the days from 60 pt a column, the day's list beside the month only where 720 pt are there; week: a row per day with "+"; `calendar.week` of this iPhone; a task dragged onto a day = `Schedule.moved` (only this date: time and rule stay), onto "Ohne Datum" no date; later dates of a repeating task dimmed, never dragged). `Shared/Model/ProjectCalendar.swift` is a PORT of MatDo.Domain's `ProjectCalendar` (1.1; server, desktop and MatCloud take the package), held to it by `DomainFixtureTests.testCalendarFixtures` (`calendar.json`). Tests `ProjectCalendarTests`, `ProjectLayoutStoreTests`, tour `test12Layouts`/`test13LayoutsDark` (26–29). **All tasks** (1.1.2027, as MatDo's "Filter & Suche"): the first of `TaskFilter.presets` is "Alle Aufgaben" (Projekte, Suche, the iPad's sidebar), and every preset has the three layouts in "Ansicht", kept on this iPhone (`view.layout.<list>.<filter>`; a project keeps its own): the same `ProjectBoardView`/`ProjectCalendarView` with `filter` instead of `projectID` – a column per project with a task (`columns(of:in:options:today:)`, the inbox always while nothing is filtered), a card into another column = that project (`DropGroup.Kind.project`, its place there is the sort's), the calendar names the project under a task. Tours `test16AllTasks`/`test17AllTasksDark` (31–35), iPad `test8AllTasks`. "+" on every list opens `QuickAddView` with the page's defaults (`QuickDefaults`; the text
  wins), as MatDo's dialog (`_QuickAdd`) and Todoist: `MarkedTextView` (a UITextView: the parser's marks behind the text; as high as its text up to `limit`, then it scrolls), a description, the chips of what the text says – the x of a chip leaves those words in the title (`QuickChoices.off`) –, suggestions while typing `#`/`@`/`/` (`QuickSuggestions`), the buttons Datum (`ScheduleSheet`), Priorität, Labels (`LabelPicker`), Frist (`DeadlineSheet`) and at the foot the project with its sections (teams grouped) and the round add button; a choice by hand wins over the text (`QuickChoices`: a date, priority or deadline picked stops the text's reading of it, labels add, a project wins) – `ListStore.quickAdd(off:)`, then `QuickChoices.changes` as one `update`; a MatDo list with a part switched off gets the task as fields (`POST tasks`: MatDo's `tasks/quick` cannot be told so). Return adds and stays open for the next one (same project, the cursor back in the title: `turn`); "Fertig" adds what is still typed, "Abbrechen" drops it. Marks, chips and buttons colour the ground or the symbol, never the words (green and orange on white could not be read). The defaults are taken once, when the sheet opens (`MainView.quick`): a change of the list – a sync, a new label – never makes the open sheet anew; a section, label or parent that is gone by then is left out (`QuickChoices.known`, `ListStore.known`). What is typed is not lost: a swipe down does nothing then, and when a route closes the sheet the next one of that list begins with it (`QuickKeeper`) until it is added or "Abbrechen". Tests `QuickChoicesTests`, `QuickChoicesStoreTests`, tour `test10QuickAdd` (03b–03f). `TaskRow`: the check in
  the priority's colour (a repeating task moves on; `TaskCheck`/`TaskCheckButton` – the one check of rows, board, calendar, Putzplan and the page of a task:
  a second tap while the circle fills does nothing, `ListStore.complete` ignores the same task within a second, and only the day that was shown is checked off (`shown`), else its next day would go, too; 44 pt to tap,
  `hitArea(height:)` gives small buttons theirs without making the row higher), swipe right = complete (full swipe), left = "Planen" (full swipe) / "Löschen", long press = `TaskMenu`
  (edit, Planen, priority, move, delete). The row never presents anything itself: it calls `TaskActions` (environment), and `TaskActionsHost` (on the
  tabs in `MainView`, on `TaskDetailView` for its sub-tasks) presents the schedule sheet and the question before a delete – a swipe button with
  `role: .destructive` made the list take the row away at once and the row's own dialog never came (0.1.0: "swipe, delete" only hid the row); the
  swipe's delete is a red button without that role, the row stays until the delete is confirmed. **`ScheduleSheet`** (`App/Views/ScheduleSheet.swift`,
  "Planen", one sheet for the swipe, the menu and the page of a task, as MatDo's `_DuePop`/`pick.js` and Todoist): the quick days with the day they mean
  (`Schedule.quickDays`: Heute, Morgen, Später diese Woche Mon–Wed = +2, Am Wochenende = Saturday – on the weekend today, as MatDo –, Nächste Woche = the
  next Monday; one falling on a day above it is left out) and "Kein Datum" – a tap takes it at once –, the graphical month (any day), the time, the
  repetition (`RepeatEditor`: MatDo's presets and a rule of one's own, `RepeatChoice` – the switch is a rule at once, reading a rule never rewrites it) – with "Fertig". `Schedule.resolve`: a new day keeps the time and the rule (a
  repeating task moves only this occurrence), no day clears time and rule, a rule chosen anew starts on its first day on or after the day;
  `Schedule.changes` = the fields that change (`dueDate`, `dueTime`, `recurrence`, `recurrenceText`) → `ListStore.schedule` → `update` (a local record; MatDo
  a `PATCH`, queued offline). No multi-select yet. `TaskDetailView` edits a **`TaskDraft`** (`App/TaskDraft.swift`), which `MainView` owns (`show(_:in:)`): only the fields
  that changed are sent, what another device changes meanwhile is shown beside them; going on to another task, a route or a wider window saves it (`leave`), "Speichern" takes a
  typed comment along, Cancel asks before it drops something, a swipe down does nothing then (the date with `ScheduleSheet` into
  the draft; deadline, priority, labels, project/section/parent, the assignee of a MatDo team project via `projects/{id}/members`, sub-tasks,
  comments – only one's own can be deleted (`authorId`) –, history, "Reihum": `RotationPicker`, the field `rotation`). Whatever cannot be taken back asks first: a task, a comment, a section, a label, a keyword, a project. `CompletedView` (Erledigt) lists the check-offs; the newest one of a task can be taken back. MatDo's feed has only the tasks completed in the last 30 days: "Ältere laden" at the end of Erledigt (all or of a project) reads the rest from `tasks/completed` (`CompletedHistory`: kept in the page only, needs the network). A list says the first task only when it is read and really empty (`emptyText`), "Noch nicht geladen" with "Erneut versuchen" before that (`NotLoadedView`).
- **How long a task takes and the timeline of Heute** (25.12.2026; MatDo.Domain 1.4, as MatDo's web and Desktop): `DoTask.durationMinutes` (1–1440, also without
  a date; `ScheduleSheet` offers `DayPlan`'s steps, the quick add reads "30 Min." and "9–10:30") and `plannedAt` (the time of just this occurrence of a repeating task,
  valid only on its date). **Where a task stands is `task.time`**, never `dueTime` alone (rows, order, calendar, reminders, widgets, Siri); every other change of date, time
  or rule ends `plannedAt`. `Shared/Model/DayPlan.swift` is a PORT of MatDo.Domain's `DayPlan` (the scale: an hour with tasks is higher than a free one; columns, free
  time), held to it by `DomainFixtureTests` (`dayplan.json`). `DayTimelineView` (Heute, `DayLookButton` in the bar – one button that leads to the other look –, `today.layout` of this iPhone): what is overdue or
  has no time above the day (wide: at its left), a task dragged with `TaskDragSource` onto the day (`DayDrop`: the frame shows the quarter of an hour; `EdgeScroller`
  scrolls at the edges, a drag of iOS does not) = `ListStore.plan` (a repeating task just this once – a note says so –, a team task nobody has becomes the person's), back
  out = no time; the lower edge = `durationMinutes`; free time opens the quick add at that time; VoiceOver has actions for all of it. A MatDo server without the feature
  `duration` is offered neither length nor timeline (`ListStore.plansDays`). `MATDO_DAY=1` fills the demo list's day. Tests `DayTimelineTests`, tour
  `TimelineScreenshotTests` (60–72, iPhone and iPad; `carry` lifts a task again when XCUITest's long press opened the menu instead).
- **Attachments** (25.12.2026; MatDo's feature `attachments`, MatDoDesktop `docs/ATTACHMENTS.md`): `AttachmentRules` (`Shared/Model/Attachments.swift`) is a PORT of
  MatDo.Domain's rules and of the server's `CleanName` (25 MB, 50 per task, no programs; names NFC – the Files app writes "ö" as two characters). The files lie beside
  the list (`AttachmentFiles`: `<id>.files/`), never in the JSON of a record that is sent (`body(of:)` leaves the field out), and never count as a change of the page of a
  task. *A MatDo list*: an attached file is on the disk at once (`waiting/<id>/<name>` + `ListSnapshot.files`: `WaitingFile`) and in the list ("Wartet auf die Verbindung"),
  works offline, survives a restart and counts in `pending`. `sendFiles` runs after a sync and beside the next ones (`filesTask`: a check-off never waits for a film), one
  file after the other. *Nothing is sent twice*: a try is on the disk before it begins (`attempts`), and after a lost answer `made(by:among:)` looks into the feed (name,
  size, mine, not among those `known` before) – only into one that was asked for after the try ended (`tries`, `lastGoodSync`): a sync that ran beside the upload does
  not know of it yet, and its end sent the file a second time (found 25.12.2026 on a busy Mac). What MatDo refuses with its own words, 413, and a 500 three times = given up and told ("Nicht alles wurde gespeichert");
  everything else waits for the next sync. Removed while on its way = `isRemoved`, deleted at MatDo once it is there. Removing an attachment of MatDo's is a call of the
  queue; only one's own are offered. A tap downloads it once into the caches (`Attachments/<list>/<attachment id>/<name>`; what was sent becomes that copy), old
  copies go once per start. *A list on this iPhone*: the folder is the truth (`tasks/<task id>/<name>`, a second one of a name "(2)", nothing in the record);
  `fileChanges` draws it again; it goes with the task, the project, the list – after the list was written. *Synced with MatCloud* nothing can be attached (`takesFiles`: no
  room for files in the contract); what was there stays, with a note, and the question before deleting names it. An older MatDo is not offered the section.
  `App/Views/AttachmentViews.swift`: `AttachmentDesk` + `AttachmentSheets` belong to the page, not to the rows (a sent file's row is made anew); camera, photo library
  (`PhotosPicker`, needs no permission), files; QuickLook shows one. `UntoldAlert` also stands on the sheet of a task: an alert of the page below it never came.
  `MATDO_SAMPLE_FILES=1` (DEBUG): "Dateien auswählen" takes a letter, a picture and a refused "setup.exe". Tests `AttachmentRulesTests`, `AttachmentStoreTests`,
  `LiveMatDoTests.testAnAttachment…`, tour `AttachmentScreenshotTests` (80–90, iPhone and iPad; the camera only on a device).
- **Buttons never lie over one another** (26.12.2026, user: "teilweise sind die buttons in der ios app übereinander oder an der falschen stelle"). Since iOS 26 the
  buttons of a bar are glass that floats over the rows. *The bar has a ground*: every form and sheet with a small title gets `.solidBar()`, every page with a large
  title `.pageBar()` (iOS's hard edge – a ground would cover that title), both in `MainView.swift`; the task's column on the iPad begins below its bar instead (its
  ground stays white whatever colour it is given). *No segmented control in a bar* (it has a glass of its own and sticks out of the group). *The gear is the last button on
  every tab* (`.primaryAction`). *Nothing wide in a bar*: what has no room there costs the other buttons – beside a list named "matdo.example.com" iOS
  put "Ansicht" and the gear away into a "…"; the `ListSwitcher` of the phone is a small name of at most 72 pt ("Mein iPhone"). *Nothing small at the right edge* where the round "+" floats: the "+" of a day stands beside its date. *A question is an `.alert`*
  with its own "Cancel": a `confirmationDialog` is a popover at the view it hangs on – on a whole page that is its middle, without a way back, on the iPad the wrong
  row; only "Discard changes?" stays one, at its button. The search field of the phone is always there (`displayMode: .always`; iOS hid it until the page was drawn
  down). `UITests/LayoutCheck.swift` measures it: with every picture of a tour it writes `<name>.layout.txt` (controls over one another, under a bar, off the screen,
  too small), and `LayoutTests` (every page at the top, scrolled and at its end, usual and large letters, iPhone and iPad; `test11TwoLists`: the switcher of the lists beside the other buttons) fails on the first two kinds that are always
  wrong: two controls over one another, one off the screen.
- **iPad** (`App/Views/DoSplitView.swift`): wide, `MainView` shows `DoSplitView` – `DoSidebar` (a `List(selection:)` of `DoPage`: Heute and Eingang with
  their badges, Demnächst, Suche; the sections Projekte – every project, personal then by team, `ProjectRow` –, Labels, Filter – the presets and
  Erledigt – folded by `Section(isExpanded:)`, kept in `sidebar.projects|labels|filters`; "Alle Projekte" = `ProjectsView` with teams and archive; the
  settings as the sheet of the gear; `ListSwitcher` at the top with two lists or more, in the place of the title; ids `sidebar.<page>`; what stands in a row in a colour of its own says `RowColor`: on the red of the row chosen it is white) beside the page in a `NavigationStack`
  (`.id(page)`, its path reset when the page changes; the gear and the switcher of the phone's tabs are not on it). A task is the `.inspector` of the
  split view, NOT of that stack: there only the first page of the stack had it – a task of a page pushed onto it (a project of "Alle Projekte", a filter of the
  search) did not open –, and the bar of the page ran on over the task (`TaskDetailView(draft:onClose:)`: its × and Speichern at the column's top right,
  `cancelTask`; upright the sidebar makes room for it; opaque and with the rows of the phone's page – glass let the red "+" of the list shine through, grey rows
  looked disabled), the sheet only when narrow (one `TaskDraft` drives both). **A page pushed onto the stack gets MatKit's `.matPushedPage()`** at its
  `NavigationLink`/destination: after any keyboard on the screen (quick add, task, search) iPadOS lays a pushed page out as if it were still there – white from the
  middle down; found 23.12.2026, only with the keyboard on the screen, not on the phone and not on the first page of the stack. While somebody types, the page makes room for the keyboard. A list of a page pushed in the column
  itself (`LabelPicker`, `RotationPicker`) takes the rows and the ground of the phone by `\.isTaskColumn`. On a wide screen the buttons of a page stand at its left
  (`ToolbarItemPlacement.page(wide:)`), away from those of the task; its title is in the bar (a large one was drawn or left empty as iPadOS liked). A page whose
  project or label is gone makes room (`DoPage.isGone`: Projekte). `widePage` and `tab` follow each other when the window changes
  (`DoPage(tab:)`, `.tab`; a project or label of the sidebar becomes the path of the tab Projekte); routes of widgets and Siri set both.
  `DoKeyboardShortcuts` (also narrow, invisible): ⌘N the quick add with `DoPage.quickDefaults(today:)` (Heute: that day, a project, a label), ⌘F Suche,
  ⌘1–⌘5. **Drag and drop** (`App/Views/TaskDrag.swift`, as MatDo Desktop's "a task in the hand" as far as iOS lets it: a drag's preview cannot change while it moves, so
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
  the first three titles per day (+n, later dates dimmed) beside the chosen day's list (320 pt; with a task open or upright the list stands below: `MonthLayout`); the board keeps its columns ≤ 340 pt and scrolls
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
  `Shared/Sync/MatDoAPI+Teams.swift`): `TeamsView`, `TeamView` (members with roles, add by e-mail address, role, remove, leave, delete, its projects, a new team
  project), `TeamEditor`, `PutzplanView` (`teams/{id}/plan`, a week person by person, the check-off of the one due now; an answer counts only for the week shown); each loads, says why it could not
  (`TeamProblemSection`) and tries again. Suche: chip "Zugewiesen", `SortMenu`
  (`TaskSort`: manual/date/priority/name/created, descending; also on a filter). `KeywordsView` (Settings › Schlüsselwörter of the list shown: local lists
  edit their `settings` record – `ListStore.addKeyword`/`removeKeyword`, always on the words of now, never on a copy of the page; not before an account was read (`canChangeKeywords`) –, MatDo shows them with a link to its web; "Ausprobieren" with the local parser). Settings: the app
  at the top (`MatAppHeader`: logo, name, version), "Verbindungen" (`PartingText`: what a disconnect or a delete would lose), at the end `AboutView` ("Über": "MatDo iOS", what becomes of the tasks, the pages on matthix.de), reminders at the time or 10/30/60 min before (`Reminders.minutesBefore`) and the daily overview (`Reminders.digest`/`digestTime`:
  the next 7 days, each with what is due).
- **Reminders**: what iOS is to say and when is worked out by `ReminderPlan` (`App/ReminderPlan.swift`, a pure function of the lists' own open tasks –
  `ListStore.reminders`, none of an archived project –, the settings, the time and what was said already): the tasks with a time (category `task`, the actions
  "Erledigt"/"Morgen"), the overview, and with the number on the icon (opt-in: due today and overdue) a silent one at midnight for each day that has another
  number. The nearest 60 of all kinds (iOS keeps 64). An identifier ends in a mark of the moment and the text – whatever changes about a notification must change
  it, iOS keeps the one it has. Too late for the minutes before = at the time itself, unless iOS has said it already (`reminders.planned`). `Reminders`
  (`App/Reminders.swift`) hands the plan over (`ReminderCenter`, the tests have their own): one run after the other, what is over also leaves the notification
  centre; a second after every change (`scheduleSoon`) and, awaited, whenever iOS may stop the app after it (`plan()`: an answer, an intent, the background).
  An answer (`AppModel.handleNotification`) names the day it is about (`ReminderSubject`): "Erledigt" and "Morgen" do nothing to a task that is on another one by now. A tap is a route
  as a widget's (`AppModel.route`): its list, then the task.
- **Widgets** (extension `MatDoWidgets`, `ios/Widgets`, bundle `info.schmoldt.matdo.widgets`, iOS 18, app group `group.info.schmoldt.matdo`,
  its own privacy manifest and `de.lproj`; compiled with `Shared/Widget`, `Shared/Model/LocalDate.swift`, `AppLanguage.swift` and `ThisDevice.swift`, flag `MATDO_WIDGETS`). The extension never
  asks the network and never opens a list's file: the app writes `WidgetFeed` (`Shared/Widget/WidgetFeed.swift`: `Widgets/snapshot.json` in the app
  group – per list its open tasks, the nearest first, at most 400, projects, labels; the list shown) 0.3 s after every change, on switching the list and
  when going to the background (`App/WidgetSync.swift`), then `WidgetCenter.reloadAllTimelines` – only when something a widget shows differs
  (`WidgetSnapshot.shows(sameAs:)`). Widgets: "Aufgaben" (`TasksWidget`,
  `AppIntentConfiguration` with `TaskListConfiguration`: list, view Today/Upcoming/Inbox/Project/Label, project or label – `ListEntity`,
  `FilterEntity` `<list>|p|<id>`; small, medium, large, lock screen circular/rectangular/inline, StandBy by the system), timeline: now and
  midnight (late is a task of an earlier day, as in the app – its time does not count); "Aufgabe hinzufügen" (small, circular: `matdo://add`). The check of a row = `Button(intent: CompleteTaskIntent)`: a `WidgetAction` file
  first (`Widgets/Actions/<ms>-<id>.json`: list, task, the date shown, when), then the app makes it through the list's store (`WidgetSync.apply`: only a task
  still open with that date, counted from the day of the tap), so local, MatCloud and MatDo lists get their rules, sync and queue. iOS runs the intent in the APP,
  started in the background for it (`ForegroundContinuableIntent`, in both targets) → `AppModel.checkedOffInWidget` (saved, widgets, reminders; the sync goes on).
  Should it run in the extension, the file and a Darwin notification are the way (`applyWidgetActions`: at the start, in front, on the notification); until then the
  widget leaves out that task on that day (`WidgetOccurrence` – a repeating one is there again on its next). Controls (iOS 18): "Aufgabe hinzufügen" (`OpenQuickAddIntent`) and "Heute" (`OpenTodayIntent`), both
  `openAppWhenRun` (run in the app: `AppModel.route`). Links `matdo://today|upcoming|inbox|add`, `matdo://task/<id>`, `matdo://project|label/<id>`, all
  with `?list=<id>` (`AppModel.open` → `route` → `MainView.follow`: it closes the sheet that is open first, those of the pages by `.closedByRoute { … }` – every new sheet of a page that holds nothing typed gets it; an editor stays, what the route opens comes when it is closed; `matdo://project|label/<id>` push that page on the tab Projekte – `ProjectsPage`,
  the path of its `NavigationStack`). The views (`Shared/Widget/WidgetViews.swift`) are compiled into the app too:
  `WidgetGallery` (DEBUG, `MATDO_WIDGET_GALLERY=1|2`) draws them in the widget sizes for the screenshots – the simulator cannot place widgets by script.
- **Siri, Shortcuts, Spotlight** (`App/Intents`, `App/Shortcuts.swift`; app only – the intents run in the app's process, which iOS starts in the
  background, so they need no open app and no network: they read and change the lists through the same stores – `IntentLists.live` = `AppModel`'s
  stores, the tests set `IntentLists.override`; a change is saved, then `IntentLists.settle` waits ≤ 6 s for the sync (offline the MatDo queue / the dirty
  MatCloud records keep it), then widgets and reminders). Entities (`Entities.swift`, ids `<list>|<record>`): `TaskEntity` (`@Property` title, due –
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
  `Localizable.strings` as `${name}`. Errors: `ShortcutError`. "Liste" stays the word (a list may live only on this iPhone or in MatCloud – not a server).
- Strings: as MatPhoto (English keys, `Resources/de.lproj`, plurals in the stringsdicts; the extension: `Widgets/de.lproj`, and `Shared/Widget` in both
  tables); `check-strings.mjs` checks every app (also App Intents titles, `IntentDescription`, `@Property`, parameter descriptions, `Summary` with its
  `${parameter}`s, `.configurationDisplayName`, `dialog:` … and the `phrases:` of App Shortcuts against `AppShortcuts.strings`).
- Decisions: one cloud list per cloud account (FORMAT.md) – MatCloud is the sync of a list on this iPhone, not a list of its own; a MatDo list never makes projects from the text (`allowNewProjects` false, as MatDo's dialog);
  label names have no spaces (MatDo makes them `-`, `DoLabel.cleanName`) and mean one label whatever their case is; `#Projekt` in a text is chosen as MatDo
  does (`ListData.project(named:)`: "Eingang" and "Inbox" are the inbox, never an archived project, one's own before a team's); a project's name is taken as
  in MatDo (`project(taking:team:)`: the archive counts), a section's within its project (`section(taking:in:)`) – on a MatDo list `ProjectEditor` and
  `ProjectTasksView.saveSection` say so at once; the inbox is shown as "Eingang"/"Inbox" whatever its stored name; teams exist only on a MatDo server
  (a local or MatCloud list shows none – never faked); the keywords of a MatDo account are changed in its web.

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
  `MATDO_DEMO=1` = the list "Privat" on this iPhone, synced with `DemoCloud` (a MatCloud in memory, `Shared/Debug/FakeServer.swift`, with sample tasks around
  today – the screenshots; seeded anew every start, so the copy of the list on the iPhone of an earlier start is removed then, and without `MATDO_KEEP` the views chosen in it, too); `MATDO_DEMO_SIGNED_OUT=1` = that cloud
  refuses the first change with a 401; `MATDO_SIGN_IN_AT=<address>` = the address already written in the sign-in (`demo.matdo.invalid` is the cloud in memory),
  `MATDO_SIGN_IN_PAGE=1` opens its page too, `MATDO_SIGNS_IN=<seconds>` until it allows the iPhone; `MATDO_SERVER` + `MATDO_TOKEN` = the connection `test-matdo` (the token of a device sign-in of a test MatDo:
  `node scripts/test-token.mjs <MatDo> matdo-ios "<device name>"` in the MatDo repository – it signs in as `admin@example.com` / `Start12345`; never print
  or commit the token, keep it in the scratchpad); `MATDO_CLOUD_SERVER` + `MATDO_CLOUD_TOKEN` a test cloud; `MATDO_SHOW=<id>` shows that list;
  `MATDO_RESET=1` starts as if nothing were connected (what is added then is kept only in memory: the first start every run); `MATDO_KEEP=1` (`run` sets it) keeps them; `MATDO_APPEARANCE=dark|light`; `MATDO_NO_ASK=1` asks
  no permission for notifications (the screenshots). `test` hands the `MATDO_*` to the unit tests: `LiveMatDoTests` then runs a quick add, change, comment,
  check-off, reopen, schedule (a day, time and rule, then none) and delete against the test MatDo (skipped without); `LiveQueueTests` (the same two values) what waited without a network, names another device was faster with, places that went;
  `LiveCloudTests` a list in a test MatCloud: `MATDO_CLOUD_SERVER`, `MATDO_CLOUD_TOKEN` and `MATDO_CLOUD_TOKEN2`, two devices of one account. All three delete what they made. The unit tests talk to `FakeCloud` and `FakeMatDo` (`Tests/FakeMatDo.swift`) through
  `FakeServerProtocol` (offline, a lost or a held answer, the answer of a proxy, a push that loses or is refused, a revoked token; `FakeMatDo` refuses what MatDo
  refuses, in its order, and has a day and a time zone of its own). `ModuleStoreTests`: a `FakeCloud` with `module` (a `FakeMatDo` at `prefix` `/api/v1/do/`; `adopt` = MatCloud's import, 403 for a push outside `libraries`, 404 without it): asked again after the
  interval, the move with its replay, nothing twice, nothing old over something newer, files, 401, the protocol header. `MatDoQueueTests`: a refused label, project and name, what was made and deleted again,
  answers that are not MatDo's, every call whose answer is lost made once – also after a restart –, texts and check-offs sent on a later day, the ids of
  before, the queue of the version before.
  `SavingTests`: a damaged, newer, locked or unwritable file, connections that cannot be read. `AppModelTests`: one store per list through a new name, a
  sign-in and the switch of the sync; the end of a sync in the background (`Connections.keepInMemory`); whose list it is (a renamed account, another one, two of
  the same name, a taken one), signing out with the list, the answers to a notification, the check in a widget, a new day. `ReminderTests`: the plan and its hand-over. `CheckOffTests`:
  a double tap. `DayTextTests`: other calendars, regions and clocks. `TaskDraftTests`: what is saved, asked and kept while a task is open. `RepeatChoiceTests`: a rule read, switched on and
  put together. `CompletedHistoryTests`: the older ones page by page, offline, taken back. `PageTests`: pages whose record is gone, the empty states, the month's widths. The tour (`UITests/ScreenshotTests.swift`): welcome, then the demo list
  light (`test2Tour`: Heute, quick add, Demnächst, a task, its date, the menu, Eingang, Projekte, a project, Erledigt, Suche, settings) and dark, the test
  MatDo (`test4MatDo`, skipped without it; it ADDS a task there each run), the first start on this iPhone (`test5Local`/`test6LocalDark`: welcome,
  "Auf diesem iPhone starten", an empty Heute, two quick adds, settings, the list's page, its switch of the sync → the sign-in), and the widgets
  (`test7Widgets`: the gallery, home and lock screen, light and dark), the swipe and the schedule sheet (`test8SwipeAndSchedule`: swipe → Löschen → the
  question → gone, also from Eingang; swipe → Planen → Morgen keeps 18:00; the menu's Planen opens the sheet, its Löschen deletes; `test9SwipeAndScheduleDark`
  the swipe and the sheet in dark), signed out (`test16SignedOut`: no question, "Neu verbinden" above the list and in the settings, what a delete would lose), the sign-in (`test19SignIn`, on the iPad `test6SignIn`: an
  address that is none, the code above the page of the server, back to the address, the list comes by itself), the page of a task (`test17TaskPage`: the question at Cancel, a
  repetition of one's own, a comment with "Speichern"), the editors and what is asked before a label or a section goes (`test18EditorsAndQuestions`), a link over an open sheet (`test20RouteOverASheet`: what was typed is there again); `IPadScreenshotTests.test5TaskBesideTheList` (going on saves, a project deleted while its page is shown, a task of a pushed page and of the search, pushed pages down to the bottom after typing), `test7Team` (needs the test MatDo below: a task of a team beside its list, the Putzplan, the row chosen in the sidebar); `ParityScreenshotTests` (`SCREENSHOT_CLASS=ParityScreenshotTests`, needs a test MatDo seeded with a team – the
  throwaway on ve-docker-2 port 14861 of 10.12., `seed.mjs` in the scratchpad of that session: Ben, "WG Lindenstraße", "Haushalt" with a rotation): the menu with
  Projekt, Projekte with the team, Teams, the team, the Putzplan, a team project, sorting, a task with assignee and Reihum, Mir zugewiesen, the settings head and
  the keywords, light and dark – every screen fails on English words left in German (`german(_:)`). `ParityMatDoTests`/`ParityLocalTests` (order, sections,
  a team project, rotation, archive, labels, Mir zugewiesen, teams and plan, keywords of a local list); `LiveMatDoTests.testATeamWithAProjectARotationAndItsPlan`
  (skipped without `teamAdmin`). `ScheduleTests` (quick days, resolve, changes), `TaskActionStoreTests` (delete with the sub-tasks in a local list –
  a restart, the widgets' snapshot –, a MatCloud list – tombstones –, a MatDo list – a change queued before the delete –; schedule in all three). `LocalStoreTests`: a new list, quick add, a repeating check-off, a restart,
  deleting, switching the sync on (push, the cloud list down, the account's keywords stay) and off, a new synced list, the migration of 0.1, one list per
  account; `WidgetTests`: the snapshot, the views, a check-off in a widget made once by the store and counted from its day, others' tasks, the links; `ShortcutTests` (the intents' `run`/`perform`:
  add with project, section, labels – a new one –, priority, date, deadline, description on this iPhone; the text alone; a repetition in words; refusals
  that make nothing; get today/upcoming/inbox/project/label/overdue/priority; complete – repeating – and reschedule; a MatDo through its queue with a new
  label, a project chosen over `#Arbeit`, a section, a team member as assignee, complete, reschedule; offline: the entity finds MatDo's number later;
  the queries of tasks, projects, sections, labels). Test MatDo of the MatDo agent: http://10.10.238.204:14860 (9.12.2026).
- `SCREENSHOT_CLASS=LayoutTests` = no button over another one (above; `MATDO_APPEARANCE=dark` for the dark pictures); `SCREENSHOT_SIZE=UICTContentSizeCategoryAccessibilityM`
  = a tour of `ScreenshotTests` with large letters.
- **Every UI test starts the app with `launch(for: self)`** (`UITests/QuickLaunch.swift`, as MatGate's): XCTest otherwise waits five minutes at the end of each
  test for crash reports that never come on the Mac mini; the end of the test looks itself whether the app still runs. `IPadScreenshotTests` (started by
  MatTestSupport) only leaves out the wait. The demo list begins with the views the app comes with (`Connections.forgetViews`): a new key of `@AppStorage`
  for how a page shows its tasks begins with one of its prefixes (`view.`, `today.`, `calendar.`, `search.`, `sidebar.`), else one tour changes the next.
- MatDo's icon: the icon of the Matthix icon system (Matthix.Apps `docs/ICONS.md`, 11.12.2026: one main colour as the tile, the motif in white: a card with tasks on #d03d33) – the same icon on web, desktop and iOS. Source: `Matthix.Apps/proposals/icon-system/icons/MatDo-bleed.svg` (full bleed; once the product's own repository has `branding/icon-bleed.svg`, that one), rendered with `node Matthix.Apps/tools/icon-system/render.mjs MatDo --png bleed 1024 AppIcon.png --rgb` (1024 px, RGB without alpha) and `… --png bleed 1024 Logo.png --rgb` (`Logo.imageset`, 1024 px). Never drawn by hand here (no CoreGraphics, no own SVG): when the icon changes, render both again.
- CI: `.github/workflows/ios.yml` (in `ios/`): started by hand it runs on the Mac mini, pull requests on GitHub's macos-26 (its runners sometimes get no machine – dispatch again).
- **Release** (`docs/RELEASE.md`): `scripts/mac.sh archive` = an unsigned Release archive checked (every bundle – MatPhoto: app, share extension, widgets; MatDo: app and `MatDoWidgets.appex`; MatPaper: app, `MatPaperShare.appex`, `MatPaperWidgets.appex` – with `PrivacyInfo.xcprivacy`, one build
  number, no `MATPHOTO_*` / `MATDO_*` of the DEBUG hooks in the binary) – run it after a change of `project.yml` or of a DEBUG hook; `scripts/mac.sh testflight` = signed
  (automatic signing with the team key of App Store Connect, `-allowProvisioningUpdates`) and uploaded (`scripts/testflight.sh`). Over SSH the login
  keychain is locked: the script uses `matmobile-build.keychain` (its own password in `~/.appstoreconnect/keychain-password`) as the default while it
  runs. The key (`~/.appstoreconnect/private_keys/AuthKey_<id>.p8`) lies only there (chmod 600) – never in the repo, a log or a chat, never print it; `matmobile.env` holds TEAM_ID and
  ASC_ISSUER_ID. A new use of an API with a required reason (UserDefaults, free space, file times, uptime …) goes into the privacy manifests.
- **TestFlight lock**: `scripts/testflight.sh` takes `~/.appstoreconnect/testflight.lock` on the Mac (a folder with the pid), so only one upload runs at a
  time – for every app repository (they share the keychain of the builds and the key). A lock whose process is gone is taken over.
