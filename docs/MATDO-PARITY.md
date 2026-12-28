# MatDo: the web app (PWA) and the iPhone app

What MatDo's web app (`MatDo/src/MatDo/Pages`, README "Auf einen Blick", 10.12.2026) offers, and what the iPhone app (this repository) had before and has
now. "MatDo" = a list on a MatDo server; "local" = a list on this iPhone, with or without the sync of MatCloud – there are no teams there (FORMAT.md: a
cloud list belongs to one account), so the team features are not shown for it, never faked. Once its cloud has MatDo's module (`GET <cloud>/api/v1/do/me`
answers; CLAUDE.md) a synced list IS a MatDo list on MatCloud: the column "MatDo" counts for it, teams included.

Server side: `GET|POST|PATCH|DELETE teams`, `teams/{id}/members` (add by e-mail address, role, remove,
leave), `teams/{id}/plan` (the Putzplan of a week), `teamId` on `POST|PATCH projects`, the field `rotation` of a task (`PATCH tasks/{id}`), `authorId` of a
comment, features `teamAdmin`, `rotation`, `reorder` in `me` (MatDo `docs/APP-API.md`, tests `AppTeamsTests`).

| Feature (web) | PWA | App before | App now | Note |
|---|---|---|---|---|
| **Teams** | | | | |
| List of one's teams, role, members, projects (`/Teams`) | ✓ | – | ✓ MatDo | Projekte › Zusammenarbeit › Teams (`TeamsView`); needs the network |
| Create a team (name, description, colour) | ✓ | – | ✓ MatDo | `TeamEditor`, the creator is its owner |
| Change / delete a team (owner) | ✓ | – | ✓ MatDo | deleting keeps its projects as the deleter's own |
| Members with roles ("who is in it") | ✓ | – | ✓ MatDo | `TeamView`: name, address, Eigentümer/Mitglied, "(du)" |
| Add a member by the address of their account | ✓ | – | ✓ MatDo | one message for "no account" and "already a member", as the web |
| Change a role, remove a member (owner); leave (every member, not the last owner) | ✓ | – | ✓ MatDo | context menu / swipe; tasks of someone who goes lose the assignee; the only owner is not offered to leave |
| Edit, archive, favour or delete a team project (its owner and the team's owners) | ✓ (refused otherwise) | – | ✓ MatDo | not offered to other members, once MatDo sends `canManage` with a project; until then its refusal is said |
| Texts that are too long | cut without a word | – | said, not saved | `Limits`: the app has MatDo's lengths |
| Team projects in the menu, grouped by team | ✓ | marked only | ✓ MatDo | Projekte: a section per team with a link to the team |
| Make a project a team project / personal again | ✓ | – | ✓ MatDo | `ProjectEditor` "Geteilt mit"; asks first: assignees and rotations go |
| From a team project to its team and members | ✓ (menu icon) | – | ✓ MatDo | project menu › "Team und Mitglieder" (personal: "Mit einem Team teilen") |
| Assign a task to a member | ✓ | ✓ | ✓ | task page; the row shows the assignee |
| Filter "Zugewiesen" (to me / to others) | ✓ | – | ✓ MatDo | Suche chip "Zugewiesen", preset "Mir zugewiesen" (with team projects) |
| Rotation of a repeating task ("Putzplan") | ✓ | – | ✓ MatDo | task page › "Reihum" (order by dragging); MatDo hands over at each check-off |
| Putzplan of a team (week, person by person, check-off, done by) | ✓ | – | ✓ MatDo | `PutzplanView`, week back/forward |
| **Tasks** | | | | |
| Quick add with marks, chips, keywords, defaults of the page | ✓ | ✓ | ✓ | MatDo lists: MatDo's parser (`tasks/quick`, `parse`); per-day "+" in Demnächst now too |
| Date panel (quick days, calendar, time, repeat presets and own rule) | ✓ | ✓ | ✓ | `ScheduleSheet` |
| Priority, labels, deadline, description | ✓ | ✓ | ✓ | |
| Project and section of a task | ✓ | ✓ (page); menu "Move to" | ✓ | the long-press menu says "Projekt" (as the web's field) with the sections of each project |
| Sub-tasks (tree, fold, add) | ✓ | ✓ | ✓ | |
| Comments with author | ✓ | ✓ | ✓ | only one's own can be deleted (as the web; `authorId`) |
| Attachments: add, open, remove (25 MB, 50 per task, no programs) | ✓ | – | ✓ | camera, photos, files; MatDo lists (also offline: sent later) and lists on this iPhone; not with the sync of MatCloud; only one's own can be removed |
| History of check-offs (who, when, for which date, next) | ✓ | ✓ | ✓ | task page "Verlauf", Erledigt (by whom in MatDo lists); the feed has the tasks completed in the last 30 days, older ones come with "Ältere laden" (needs the network) |
| Reopen the newest check-off | ✓ | ✓ | ✓ | |
| Swipe: complete / schedule / delete; long-press menu | ✓ | ✓ | ✓ | |
| Drag & drop order | ✓ | – | ✓ | project menu › "Aufgaben sortieren" (each part, sub-tasks go along); on the iPad also by dragging a row (into another section, onto a day of Demnächst/Heute, onto the sidebar – the targets light up, 11.12.2026); MatDo `tasks/reorder` |
| Heute with overdue and "Verschieben" (the sheet of the swipe for all of them) | ✓ | ✓ | ✓ | as the web only what is given to nobody or to oneself (`ListStore.isMine`, 22.12.2026) |
| Demnächst (14 days) | ✓ | ✓ | ✓ | the same rule |
| Counts in the menu (Heute red when overdue, Eingang, projects) | ✓ | projects only | ✓ | tab badges Heute and Eingang; Heute by the same rule |
| **Filter & search** | | | | |
| Text search | ✓ | ✓ | ✓ | also labels and comments |
| Filter priority, label, date (overdue/today/7 days/none), project | ✓ | ✓ | ✓ | |
| Filter assigned | ✓ | – | ✓ MatDo | see Teams |
| Sort (manual, date, priority, name, created; descending) | ✓ | – | ✓ | Suche and the filters (icon in the bar) |
| Completed as a filter | ✓ | ✓ | ✓ | also alone, without another filter; of a MatDo list those of the last 30 days |
| Saved filters | – | – | – | the web has none (presets only, as the app) |
| **Projects, sections, labels** | | | | |
| Project: name, colour, favourite | ✓ | ✓ | ✓ | |
| Archive / restore a project | ✓ | – | ✓ | editor and context menu; Projekte › Archiv |
| Favourites group | ✓ | star only | ✓ | projects and labels |
| Sub-projects (`parentId`) | API only | – | ✓ | editor "In Projekt", indented under the parent (the web shows them flat) |
| Sections: add, rename, delete | ✓ | ✓ | ✓ | |
| Sections: order | ✓ (sort order field) | – | ✓ | project menu › "Abschnitte sortieren" |
| Delete a project (with its tasks) | ✓ | ✓ | ✓ | |
| Completed tasks of a project (filter "Erledigt") | ✓ | – | ✓ | Ansicht › "Erledigte zeigen", older ones with "Ältere laden" |
| Labels: add, delete | ✓ | ✓ | ✓ | |
| Labels: rename, colour, favourite | ✓ | – | ✓ | `LabelEditor`, context menu |
| A project as a list, a board (Kanban) or a calendar – the project's field `view`, the same on every device | ✓ (10.12.2026) | – | ✓ | Ansicht › Darstellung; board: a column per section, drag a card or its menu; calendar: month/week, drag onto a day, tap the chosen day to add |
| **Settings** | | | | |
| Keywords (Schlüsselwörter) with "Ausprobieren" | ✓ | – | ✓ | local lists: editable (the cloud account's); MatDo: shown, changed in its web (link) |
| Reminder at the time or 10/30/60 min before | ✓ | at the time | ✓ | local notifications of this iPhone; as MatDo's only one's own tasks and none of an archived project |
| Daily overview at a time | ✓ | – | ✓ | the next 7 days, each with what is due; the same rule |
| Number on the app icon | ✓ | ✓ | ✓ | the same rule; at midnight it goes on by itself |
| Head of the menu: logo and name | ✓ | – | ✓ | `MatAppHeader` (MatKit) at the top of the settings, with the version |
| Profile (name, language, time zone, theme) | ✓ | – | – | the iPhone's language and appearance; the name of this device |
| Webhooks, connected apps, password, your data (GDPR), hotkeys | ✓ | – | – | web only (account and server matters; the app is one of the connected apps) |
| Administration (users, connections, system) | ✓ | – | – | web only |
| **Sync** | | | | |
| Live changes | ✓ | ✓ | ✓ | events / long poll |
| Offline | notes only | everything, queued | everything, queued | the app is better here |

Still missing, and why: the profile, webhooks, password, data export and administration stay in the web (they belong to the account or the server, not to
a list on a phone); saved filters exist in neither. Teams need the network (the list of teams, members and the plan are read when opened); a team change
reaches the tasks with the next sync. The keywords of a MatDo account are changed in its web (the app API has no call to write them).

## German everywhere

The long-press menu had "Move to" (in German "Verschieben nach" – the key was there, so `check-strings.mjs` had nothing to report); it is "Projekt" now,
as the field of the web's page of a task, with the sections. `ParityScreenshotTests` walks every screen of a MatDo list in German (Heute, the menu and
its submenu, Projekte, Teams, a team, the Putzplan, a team project and its menu, sorting, a task, Reihum, Suche, the settings) and fails on any text or button
that is one of the app's English words – the run of 10.12. found none (the keywords screen is left out: its words are data in both languages).

## Screenshots (10.12.2026, German, test MatDo with a team)

| Menu: Projekt with sections | Projekte with the team | The team | Putzplan |
|---|---|---|---|
| ![](images/21b-menu-project.png) | ![](images/22-projects-team.png) | ![](images/24-team.png) | ![](images/25-putzplan.png) |

| A team task (assigned, Reihum) | Settings with the app at the top | The team, dark |
|---|---|---|
| ![](images/28-task-team.png) | ![](images/30-settings-header.png) | ![](images/24-team-dark.png) |
