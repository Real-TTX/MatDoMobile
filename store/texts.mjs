// The texts of MatDo in the App Store, as they stand in App Store Connect (docs/RELEASE.md › The App Store). `node store/texts.mjs` checks them against Apple's
// limits. A change is made here first. Nothing in here promises what the app does not do; the account for App Review is on the demo server only, never in here.
export const common = {
  bundle: 'info.schmoldt.matdo', version: '1.0.1', copyright: '2026 Matthias Schmoldt', categories: ['PRODUCTIVITY', 'BUSINESS'], colors: ['#e0584e', '#d03d33', '#6d1a14'],
  urls: { support: 'https://matthix.de/app-support#matdo', privacy: 'https://matthix.de/datenschutz#matdo' },
  reviewNotes: `MatDo is a to-do list. It works without any account: tap "Start on this iPhone" on the first page and add a task. Everything below is optional.

To see it with sample tasks and a team, there is a demo server with invented data:

1. On the first page tap the button for your own MatDo server (or later: Settings, add a connection, MatDo).
2. Enter the address demo-matdo.schmoldt.it and tap "Connect".
3. The app shows a code and opens the page of the server. Sign in there with the user name and the password given above, check that the code is the same and tap "Allow" ("Erlauben").
4. Close the page. The app goes on by itself and shows the tasks.

What to try: "Today" as a list and as the timeline of the day, the plus with a line such as "Call Mum tomorrow 6 pm p2", the project "Umzug" as a board, a long press on a task.

The demo server is ours, holds invented data only and cannot be reached from there to anything else. The camera is used only to attach a photo to a task. Notifications are only the reminders of the person's own tasks. The local network is used only when somebody connects a server at home.

ABOUT THE APP (the questions of guideline 2.1)

Purpose and audience: for people, families and small teams who want one simple list for their tasks: on this device alone, or the same on several devices.

Account: none is needed and none can be made in the app. Somebody who wants to sync signs in with an account they have already: on a MatDo server that they or their company run, or on MatCloud (matcloud.info), our own server, where we make the accounts for people who ask for one. The app can be disconnected at any time (Settings, the connection), and an account is deleted on the page of the MatDo server (Account, Data) or, for MatCloud, by us when the person asks (the support page).

External services: none but the server the person connects. No payment, no advertising, no analytics.

Regions: the same functions in all countries; English and German.

Regulated industry, protected material: none.

In-app purchases: none. The app is free.`,
};

export const texts = {
  de: {
    name: 'MatDo',
    subtitle: 'Aufgaben einfach aufschreiben',
    whatsNew: `• Alle Aufgaben zusammen als Kanban-Tafel oder Kalender: unter „Filter“ auf „Alle Aufgaben“ tippen
• Mehr Wiederholungen in einer Zeile: „jeden dritten Monat“, „jedes Quartal“, „jeden 2. Montag im Monat“, „jeden 27. Januar“
• Kurze Tage genügen: „Zahnarzt fr 19 Uhr“, „Müll mor 18 Uhr“
• Im Kalender auf einen Tag tippen und dort eine Aufgabe anlegen`,
    promotional: 'Eine Zeile tippen, fertig: MatDo erkennt Tag, Uhrzeit, Wiederholung und Projekt. Ohne Konto auf deinem iPhone, oder gemeinsam auf deinem eigenen Server.',
    keywords: 'ToDo,Liste,Erinnerung,Planer,Projekte,Kanban,Kalender,Einkaufsliste,Team,Haushalt,Termine,Putzplan',
    description: `MatDo ist eine Aufgabenliste, die dich versteht: „Mama anrufen morgen 18 Uhr p2“ eintippen, und Tag, Uhrzeit und Wichtigkeit stehen da.

SOFORT LOSLEGEN
• Ohne Konto: Die Liste bleibt auf deinem iPhone oder iPad
• Datum, Uhrzeit, Dauer, Wiederholung, Projekt und Label in einer Zeile, auf Deutsch und Englisch
• Unteraufgaben, Fristen, Notizen, Fotos und Dateien an einer Aufgabe

DEN TAG IM BLICK
• „Heute“ als Liste oder als Zeitleiste: Aufgaben auf ihre Uhrzeit ziehen und freie Zeit sehen
• „Demnächst“ zeigt die nächsten Tage
• Erinnerungen an Aufgaben mit Uhrzeit

PROJEKTE, WIE DU SIE MAGST
• Als Liste, als Kanban-Tafel oder als Kalender
• Abschnitte, Farben, Favoriten und Labels
• Wischen, um eine Aufgabe zu erledigen, zu planen oder zu löschen

GEMEINSAM
• Mit einem MatDo-Server, den du oder deine Firma betreibt: Teams, Zuständige, Kommentare
• Putzplan: Aufgaben, die reihum gehen
• Dieselbe Liste auf mehreren Geräten. Auch mit einem Konto der MatCloud.

IPAD, WIDGETS UND KURZBEFEHLE
• Auf dem iPad stehen Projekte, Liste und Aufgabe nebeneinander
• Widgets für den Home-Bildschirm und den Sperrbildschirm
• Aufgaben per Siri und Kurzbefehle anlegen

DEINE DATEN
• Ohne Verbindung verlässt keine Aufgabe dein Gerät
• Mit Verbindung gehen sie nur zu dem Server, den du auswählst
• Keine Werbung, kein Tracking

Einen eigenen Server aufsetzen: github.com/Real-TTX/MatDo`,
    shots: {
      '1-today': ['Heute, und nichts vergessen', 'Alles, was ansteht, auf einen Blick'],
      '2-day': ['Der Tag als Zeitleiste', 'Aufgaben auf ihre Uhrzeit ziehen'],
      '3-quick': ['Eine Zeile genügt', 'Tag, Uhrzeit und Projekt werden erkannt'],
      '4-board': ['Projekte als Kanban-Tafel', 'Oder als Liste, oder als Kalender'],
      '5-task': ['Alles zu einer Aufgabe', 'Datum, Frist, Labels, Unteraufgaben'],
      '6-upcoming': ['Die nächsten Tage im Blick', 'Hell und dunkel, wie du magst'],
    },
    ipadShots: {},
  },
  en: {
    urls: { support: 'https://matthix.de/app-support-en#matdo', privacy: 'https://matthix.de/app-privacy#matdo' }, // (instead of the German pages above)
    name: 'MatDo',
    subtitle: 'Just write your tasks down',
    whatsNew: `• All tasks together as a Kanban board or a calendar: tap “All tasks” under “Filters”
• More repeats in one line: “every 3 months”, “every quarter”, “every 2nd monday”, “every jan 27”
• Short days are enough: “report fri 7pm”
• Tap a day of the calendar to add a task there`,
    promotional: 'Type one line and you are done: MatDo reads the day, the time, the repetition and the project. On your iPhone without an account, or shared on your own server.',
    keywords: 'todo,list,reminder,planner,projects,kanban,calendar,shopping list,team,chores,schedule,organizer',
    description: `MatDo is a to-do list that understands you: type “Call Mum tomorrow 6 pm p2”, and the day, the time and the priority are set.

START AT ONCE
• No account: the list stays on your iPhone or iPad
• Date, time, duration, repetition, project and label in one line, in English and German
• Sub-tasks, deadlines, notes, photos and files on a task

YOUR DAY AT A GLANCE
• “Today” as a list or as a timeline: drag tasks to their time and see what is free
• “Upcoming” shows the next days
• Reminders for tasks with a time

PROJECTS THE WAY YOU LIKE THEM
• As a list, as a Kanban board or as a calendar
• Sections, colours, favourites and labels
• Swipe to complete, plan or delete a task

TOGETHER
• With a MatDo server that you or your company run: teams, assignees, comments
• Chores plan: tasks that go round
• The same list on several devices. With a MatCloud account, too.

IPAD, WIDGETS AND SHORTCUTS
• On the iPad the projects, the list and the task stand side by side
• Widgets for the Home Screen and the Lock Screen
• Add tasks with Siri and Shortcuts

YOUR DATA
• Without a connection no task leaves your device
• With one, they go only to the server you choose
• No advertising, no tracking

Set up a server of your own: github.com/Real-TTX/MatDo`,
    shots: {
      '1-today': ['Today, and nothing forgotten', 'Everything that is due at a glance'],
      '2-day': ['Your day as a timeline', 'Drag tasks to their time'],
      '3-quick': ['One line is enough', 'It reads the day, time and project'],
      '4-board': ['Projects as a Kanban board', 'Or as a list, or as a calendar'],
      '5-task': ['Everything about a task', 'Date, deadline, labels, sub-tasks'],
      '6-upcoming': ['See the next days coming', 'Light and dark, as you like it'],
    },
    ipadShots: {},
  },
};

const limits = { name: 30, subtitle: 30, whatsNew: 4000, promotional: 170, keywords: 100, description: 4000 };

export function check() {
  const problems = [];
  for (const [code, t] of Object.entries(texts)) {
    for (const [field, limit] of Object.entries(limits)) if ([...t[field]].length > limit) problems.push(`${code}.${field}: ${[...t[field]].length} of ${limit}`);
    const taken = new Set(`${t.name} ${t.subtitle}`.toLowerCase().split(/[^\p{L}\p{N}]+/u));
    for (const word of t.keywords.split(',')) if (taken.has(word.toLowerCase())) problems.push(`${code}.keywords: "${word}" is in the name or the subtitle already`);
  }
  if ([...common.reviewNotes].length > 4000) problems.push('reviewNotes');
  return problems;
}

if (process.argv[1]?.endsWith('texts.mjs')) {
  const problems = check();
  if (process.argv[2] === 'json') console.log(JSON.stringify({ common, texts }));
  else for (const [code, t] of Object.entries(texts)) {
    console.log(`\n===== ${code}`);
    for (const field of Object.keys(limits)) console.log(`--- ${field} (${[...t[field]].length}/${limits[field]})\n${t[field]}`);
  }
  if (problems.length) { console.error('\n' + problems.join('\n')); process.exit(1); }
}
