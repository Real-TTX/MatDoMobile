<p align="center"><img src="ios/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="MatDo" width="96"></p>

# MatDoMobile

The mobile apps of [MatDo](https://github.com/Real-TTX/MatDo): **`ios/`** – native SwiftUI for iPhone and iPad, talking to MatDo through its API for
apps – and `android/` (later). The shared Swift package is [MatKit](https://github.com/Real-TTX/MatKit). Until 11.12.2026 the app lived in
[MatMobile](https://github.com/Real-TTX/MatMobile).

## Varianten

| | Repo |
|---|---|
| Web (Server, PWA) – das Haupt-Repo | [MatDo](https://github.com/Real-TTX/MatDo) |
| Desktop (Windows, macOS) | [MatDoDesktop](https://github.com/Real-TTX/MatDoDesktop) |
| iOS, später Android | **MatDoMobile** (dieses Repo: `ios/`, `android/`) |

MatDo runs on the iPhone and the **iPad**. On the iPad (full screen, a large window, two thirds of a split) a **sidebar** takes the place of the tabs,
as in Photos, Reminders and Files; grids get more columns, forms and settings stay the width of a page, the texts say "iPad". Slide Over, a third of the
screen and an iPhone held across keep the layout of the phone.

## MatDo for iOS

<p align="center">
  <img src="docs/images/02-today.png" width="190" alt="Heute: overdue and today">
  <img src="docs/images/03-quick-add.png" width="190" alt="The quick add marks what it read: date, time, project, label, priority">
  <img src="docs/images/08-project.png" width="190" alt="A project with its sections">
  <img src="docs/images/05-task.png" width="190" alt="The page of a task">
</p>

<p align="center">
  <img src="docs/images/04-upcoming.png" width="190" alt="Demnächst: the next two weeks">
  <img src="docs/images/21-schedule.png" width="190" alt="Planen: quick days with their day, calendar, time, repetition">
  <img src="docs/images/19-swipe-actions.png" width="190" alt="Swipe left: Planen or Löschen">
  <img src="docs/images/02-today-dark.png" width="190" alt="Heute in dark mode">
</p>

<p align="center">
  <img src="docs/images/60-day.png" width="190" alt="Heute as the timeline of the day: every task at its time, what has none above it">
  <img src="docs/images/62-only-this-time.png" width="190" alt="A repeating task moved in the day: just this once">
  <img src="docs/images/64-free-time.png" width="190" alt="Free time tapped: the quick add at that time">
  <img src="docs/images/60-day-dark.png" width="190" alt="The timeline in dark mode, in English">
</p>

<p align="center">
  <img src="docs/images/26-view-layouts.png" width="190" alt="Ansicht: a project as a list, a board or a calendar">
  <img src="docs/images/27-board.png" width="190" alt="A project as a board: a column per section">
  <img src="docs/images/28-calendar.png" width="190" alt="A project as a calendar: the month with dots, the chosen day, the tasks without a date">
  <img src="docs/images/29-calendar-week-dark.png" width="190" alt="The calendar's week in dark mode">
</p>

<p align="center">
  <img src="docs/images/01-welcome.png" width="190" alt="The first start: on this iPhone, no account">
  <img src="docs/images/16-local-list.png" width="190" alt="A list on this iPhone, its sync with MatCloud">
  <img src="docs/images/17-widgets.png" width="190" alt="The widgets: Today, Upcoming, Add task">
  <img src="docs/images/18-widgets-lock.png" width="190" alt="The lock screen: inline, circular, rectangular">
</p>

The phone app of [MatDo](https://github.com/Real-TTX/MatDo) – its sister on Windows and macOS is [MatDo Desktop](https://github.com/Real-TTX/MatDoDesktop). A list lives **on this iPhone**
(one tap at the first start, no account) – and, if you switch it on, syncs with **MatCloud** (then it is the same list as in MatDo on your computers) –
or on your own **MatDo** server (with its teams and its quick add); you can have several and switch at the top left. One line becomes a task, read as MatDo reads it – German and English, dates, times, repetitions, `#Projekt`, `/Abschnitt`, `@label`,
`p1`–`p4`, `{Frist}` and your keywords –, with what it read marked in the text. Heute, Demnächst, Eingang, Projekte with sections and sub-tasks, labels,
filters, search and Erledigt; swipe right to complete, left to schedule (*Planen*: today, tomorrow, later this week, the weekend, next week – each with its day –, any day in the calendar, a time, a repetition) or delete, a long press for the menu. Heute is a list or the **timeline of the day**: every task at its time and as high as it takes ("Bericht 9–10:30", "Wischen 30 Min."), what has no time yet waits above it and is dragged into the day; the lower edge changes the length, free time adds a task there, and a repeating task moves just this once. Everything works offline and goes up when
the network is back (nothing is lost or made twice, and a task stays on the day it was meant for). Reminders at the time of a task with "Erledigt" and "Morgen"; the number of
what is due on the icon if you like. Widgets for the home and lock screen (Today, Upcoming, a project or a label – check a task off
right there), "Add task" in Control Center, and Siri: "Aufgabe zu MatDo hinzufügen". The screenshots come from the UI test against a list in memory (`scripts/mac.sh screenshots`).

| | |
|---|---|
| Bundle | `info.schmoldt.matdo`, app group `group.info.schmoldt.matdo` |
| Sign-in | none for a list on this iPhone; for its sync in the browser: MatCloud app `do`; MatDo client `matdo-ios` |
| Widgets | `info.schmoldt.matdo.widgets` (same app group) |

**On the iPad** the tabs become a sidebar as in Reminders: Heute and Eingang with their numbers, Demnächst, Suche, the projects, labels and filters
(each folds), Erledigt, the settings; the lists of the account at the top. A task opens in a column at the right, beside the list, a board or a
calendar – which keep the whole width while none is open. Drag and drop as MatDo Desktop's: the task in the hand is a straight card, the place it left fades, and what would take it lights up – a project, a label,
Heute or Eingang of the sidebar, another section or day of a list (the line shows where it lands in the order), a column of the board, a day of the
calendar; what would change nothing takes no drop. The
calendar's month shows the titles of the tasks in its days with the chosen day beside it. A keyboard: ⌘N a new task (with the defaults of the page),
⌘F the search, ⌘1–⌘5 Heute, Demnächst, Eingang, Projekte, Suche. The task widget also comes extra large.

<p align="center">
  <img src="docs/images/ipad/matdo-02-task-across-light.jpg" width="400" alt="iPad across: the sidebar, Heute and a task in the column at the right">
  <img src="docs/images/ipad/matdo-61-day-across-light.jpg" width="400" alt="iPad across: the timeline of the day beside what has no time yet">
  <img src="docs/images/ipad/matdo-08-calendar-across-light.jpg" width="400" alt="A project as a calendar: the titles in the month, the day beside it">
</p>
<p align="center">
  <img src="docs/images/ipad/matdo-07-board-across-dark.jpg" width="400" alt="A project as a board, dark">
  <img src="docs/images/ipad/matdo-05-quick-add-across-light.jpg" width="400" alt="⌘N: the quick add">
</p>
<p align="center">
  <img src="docs/images/ipad/matdo-16-drag-sidebar-across-light.jpg" width="400" alt="A task dragged onto a project of the sidebar: the row lights up">
  <img src="docs/images/ipad/matdo-17-drag-section-across-light.jpg" width="400" alt="A task dragged into another section: the section lights up, the line where it lands">
</p>
<p align="center">
  <img src="docs/images/ipad/matdo-03-task-upright-dark.jpg" width="190" alt="Upright: the task over the list, dark">
  <img src="docs/images/ipad/matdo-09-calendar-upright-light.jpg" width="190" alt="The calendar upright">
  <img src="docs/images/ipad/matdo-30-narrow.jpg" width="190" alt="A narrow window: the tabs of the phone">
</p>

## Building

The Xcode project is generated from `ios/project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen); it is not committed. MatKit comes by its tag
from GitHub; `MATKIT_LOCAL=1` builds with the checkout `../MatKit` beside this repository instead.

```bash
cd ios
brew install xcodegen
bash scripts/build.sh test          # on the Mac: MatDo's unit tests in the simulator
bash scripts/build.sh run           # builds, installs and starts MatDo in the simulator
```

From the PC (Git Bash) on the Mac mini in the network (`ssh mac-mini`), into `~/Development/MatDoMobile/ios` there:

```bash
cd ios
scripts/mac.sh test
MATDO_SERVER=http://… MATDO_TOKEN=… scripts/mac.sh screenshots && scripts/mac.sh fetch-screenshots
```

TestFlight: `scripts/mac.sh archive` checks MatDo as it ships (Release, unsigned), `scripts/mac.sh testflight` signs and uploads it – the account,
the API key of App Store Connect and every step: [docs/RELEASE.md](docs/RELEASE.md). One upload at a time on the Mac, across all app repositories.
