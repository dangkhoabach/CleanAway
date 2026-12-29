# CleanAway

![Three locations ticked in Junk Files, what a running build uses left alone, and the question that names 22.46 GB before anything is cleaned](docs/screenshots/tick-and-confirm.webp)

Free up space on your Mac, safely. A native macOS menu bar app (Swift, SwiftUI) that finds
caches, build leftovers, large and duplicate files, iPhone and iPad backups, old downloads and
what removed apps left behind, measures what fills the disk folder by folder, shows you all of
it first, and moves only what you tick to the Trash. It can also tell you which of your apps
have a newer version, and what on your Mac still needs Rosetta.

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/overview-dark.webp"><img src="docs/screenshots/overview-light.webp" alt="Overview: 38.9 GB ready to clean, the disk as a bar in four parts, and what is worth a look as tiles"></picture>

## What it does

- **Overview.** Everything looked at in one go, the first time it opens: how full the disk is,
  the caches and logs ready to clean (the locations the schedule may clean, cleaned in one press
  after you confirm), and what is worth a look: idle projects, iPhone and iPad backups, virtual
  machines and models, old downloads, apps not opened for three months, what removed apps left
  and the Trash. What was found there shows as tiles, a bigger one for what takes more. Nothing
  in them is picked for you; each opens its own page with what was found. Links under the disk
  open Disk Usage and, when something needs Rosetta, Intel Software.
- **Junk Files.** Caches, browser and Electron apps' caches, logs, iPhone updates and build
  leftovers. Each location opens to show what is in it, app by app, and one entry can be picked
  without the rest. An open app's caches are left until it quits, and a build cache while a
  build is running. The caches that sign-in, iCloud and password apps depend on are never
  touched; AI models and test browsers kept in cache folders are listed apart, marked to check
  first, and go only when ticked themselves. Sizes count a file with several names, or copies
  that share their storage, once. Unavailable simulators, the simulator runtimes Xcode
  downloaded, Homebrew's old versions and Docker's build cache are cleaned by their own tools,
  when those are installed. Emptying the Trash comes last and takes all of it, as Finder shows
  it: locked items, every disk's Trash, and iCloud Drive's through Finder.
- **Projects.** The folders your tools build and can build again (`node_modules`, `.next`,
  `.build`, `bin` and `obj`, `target`, `Pods`) in the projects you have not touched for a
  while: only next to the project's own file and, in a git repository, only what git ignores
  and tracks nothing in; never in a project a program is working in.
- **Large Files.** A scan by size and kind, each file shown with when it was changed and last
  opened; files with the same contents, found by hash, with one copy kept; virtual machines and
  the models kept by Ollama, LM Studio and Hugging Face, each with its size; and the iPhone and
  iPad backups Finder keeps on the Mac, with the device, its system version, the date and
  whether the backup is encrypted, a device's older backups marked. Backups are always to check
  first, and one still being written is left alone.
- **Disk Usage.** What fills a folder, or the whole Mac, measured in one pass and opened folder
  by folder: as a map, where each tile takes as much room as its item takes of the folder, or as
  a list, largest first; what takes less than a hundredth of its folder is counted on one line.
  It stays on the disk it starts from, so a drive, a share or a connected iPhone's files are not
  counted. Only your own files and folders outside `~/Library` can go to the Trash from here,
  after you confirm; an app's data opens Uninstall at that app, caches open Junk Files, git
  repositories open Projects and device backups open Device Backups, and the rest of
  `~/Library` and the system is only shown. A file or folder in iCloud Drive can have its
  download removed once all of it is in iCloud. With the whole Mac, Time Machine's local
  snapshots are listed, which macOS removes by itself when it needs the space.
- **Disk Usage, by category.** The same measurement of the whole Mac sorted into kinds, to see
  what "System Data" in System Settings is made of: app data, caches, logs, virtual memory, what
  macOS starts from and downloads for itself, and the part no folder accounts for. Each kind
  opens into the folders behind it, with their size, and points to the page that can clean it.
- **Old Downloads.** What was added to Downloads longer ago than you choose.
- **Uninstall.** Every app with its size and when it was last opened, removed several at once
  with everything they left: what is named after the app, its helpers or its app groups, its
  background jobs, stopped first, and for apps installed for every user their helper tools and
  installer records, with your password once. CleanAway notices an app you drag to the Trash,
  even one removed while CleanAway wasn't running, and finds what apps removed long ago left
  behind.
- **App Updates.** Off until you turn it on. Which of your apps have a newer version, from the
  update feed an app names or the catalogue of Homebrew. **Update…** downloads the new version
  from its maker, checks it and puts it in place, only after you confirm, and **Update All…**
  does so for one app after the other, new major versions left out. The version before goes to
  the Trash, and **Put Back** returns to it while it is there. An app CleanAway can't check or
  replace has the way to its own update instead: its updater, the command of Homebrew for an app
  it installed, or the maker's page. A new major version is marked, since it may have to be paid
  for; an app matched by its name alone is listed apart and not counted. One version or a whole
  app can be ignored, and a check once a day, with a notification, is a choice of its own.
- **Intel Software.** What on this Mac still needs Rosetta, which macOS 28 will no longer have
  for most software: apps, and the helpers inside apps made for Apple silicon, plug-ins, printer
  and scanner drivers, background items, command-line tools and installers. It is sorted by how
  sure CleanAway is: what stops with macOS 28, plug-ins that need Rosetta to load, older games
  Apple says may keep working, what is to check, and what this Mac doesn't use any more. Each
  line says why it is there, whether macOS counted it running through Rosetta and, from what App
  Updates last read, whether there is a newer version. From there you can go to App Updates,
  uninstall the app, move one of your own plug-ins to the Trash after you confirm, or keep
  something for now, which leaves it out of the count. **Export…** writes the list as a table
  (CSV) or as text (Markdown). CleanAway reads the files; it never starts one to find out. The
  page is there on Macs with Apple silicon.
- **Background Items.** The launch agents and daemons apps installed, with their app, whether
  they run and their memory; your own can be switched off.
- **History.** What each of the last hundred cleans took, and what it left and why.
- **Scheduled cleanup.** The cache locations you choose, cleaned daily, weekly or monthly, with
  a notification when a run finishes. Xcode's archives, projects, the Trash and everything
  marked to check first are cleaned only by hand.

Everything is previewed first and goes to the Trash, except emptying the Trash itself and what
the developer tools' own commands remove; CleanAway asks before each of those. Removing a
download from iCloud Drive deletes nothing: the file stays in iCloud and downloads again when
opened. What CleanAway
moved to the Trash is deleted for good after a week, or when you choose in Settings; the rest of
the Trash is left alone.

The menu bar panel shows how much is ready to clean, location by location, and cleans the ones
ticked after you confirm. The ticks start on what is ready to clean, never on the Trash or on
what is marked to check first. It runs in English and Vietnamese, light and dark.

<table>
  <tr>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/junk-dark.webp"><img src="docs/screenshots/junk-light.webp" alt="Junk Files: 41.56 GB to reclaim, 38.9 GB of it ready to clean now, the app caches opened app by app"></picture></td>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/projects-dark.webp"><img src="docs/screenshots/projects-light.webp" alt="Projects: the build folders of five idle projects, two ticked"></picture></td>
  </tr>
  <tr>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/large-files-dark.webp"><img src="docs/screenshots/large-files-light.webp" alt="Large Files: the biggest videos in the home folder"></picture></td>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/duplicates-dark.webp"><img src="docs/screenshots/duplicates-light.webp" alt="Duplicates: three sets of copies with all but the oldest ticked"></picture></td>
  </tr>
  <tr>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/models-dark.webp"><img src="docs/screenshots/models-light.webp" alt="VMs and Models: two virtual machines and four local AI models"></picture></td>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/backups-dark.webp"><img src="docs/screenshots/backups-light.webp" alt="Device Backups: two backups of an iPhone, the older one marked, and one of an iPad"></picture></td>
  </tr>
  <tr>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/disk-usage-dark.webp"><img src="docs/screenshots/disk-usage-light.webp" alt="Disk Usage: the home folder as a map, each tile as large as its item, with the details of the one picked"></picture></td>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/disk-usage-apps-dark.webp"><img src="docs/screenshots/disk-usage-apps-light.webp" alt="Disk Usage inside Application Support, as a list: each app's data with a button to uninstall it"></picture></td>
  </tr>
  <tr>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/categories-dark.webp"><img src="docs/screenshots/categories-light.webp" alt="Disk Usage by category: 171.46 GB of System Data taken apart into app data, caches, what macOS downloads and starts from, and the part no folder accounts for"></picture></td>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/app-updates-dark.webp"><img src="docs/screenshots/app-updates-light.webp" alt="App Updates: apps with a newer version, each with a button to update it or the way to its own update"></picture></td>
  </tr>
  <tr>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/uninstall-dark.webp"><img src="docs/screenshots/uninstall-light.webp" alt="Uninstall: every app with its size and when it was last opened"></picture></td>
    <td width="50%"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/history-dark.webp"><img src="docs/screenshots/history-light.webp" alt="History: what each clean took and what it left"></picture></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/intel-software-dark.webp"><img src="docs/screenshots/intel-software-light.webp" width="50%" alt="Intel Software: seven things that need Rosetta, sorted by how sure it is that macOS 28 ends them, each with what is known and what can be done"></picture></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/menubar-dark.webp"><img src="docs/screenshots/menubar-light.webp" width="360" alt="The menu bar panel: free disk space, 38.9 GB ready to clean and the junk found, location by location"></picture></td>
  </tr>
</table>

The pictures were taken with made-up apps, projects and files.

### Coming from EasyDock

CleanAway is the Cleanup of [EasyDock](https://github.com/dangkhoabach/EasyDock) as an app of
its own; EasyDock 1.12.0 and later no longer has it. On its first launch CleanAway reads
EasyDock's database, without changing it, and brings over the scheduled cleanup, the period
after which what was moved to the Trash is deleted, the list of what was moved there, the apps
it knew, and the history. Nothing already set in CleanAway is overwritten, and it happens once.

## Requirements

macOS 14 Sonoma or later, Apple silicon or Intel.

Every page works without a permission. These are used when you allow them:

| Permission | Used for | Without it |
| :--- | :--- | :--- |
| Full Disk Access | Seeing what is in the Trash and measuring it; listing the iPhone and iPad backups; measuring the folders macOS protects in Disk Usage | Emptying the Trash is asked of Finder instead; backups aren't listed; those folders show as needing it |
| Automation (Finder) | Emptying the Trash when CleanAway can't read it | Asked the first time; the Trash stays as it is |
| Notifications | The scheduled cleanup's report, an app removed with files left, new versions of apps if you ask for them | Asked when you turn one of these on, or the first time an app is removed |
| Administrator password | Removing what an app installed for every user, asked once per removal | Those files stay; the rest still goes |

CleanAway is not sandboxed: reading other apps' caches, logs and leftovers and moving them to the
Trash is not possible from the sandbox.

## Install

Download the latest version from
[apps.dangkhoabach.vn/cleanaway](https://apps.dangkhoabach.vn/cleanaway) or from
[Releases](https://github.com/dangkhoabach/CleanAway/releases), and drag CleanAway to
Applications.

- The app is signed with an Apple Development certificate, not a Developer ID, and is not
  notarized, so macOS blocks the first launch. Open it once from
  **System Settings → Privacy & Security → Open Anyway**.
- Updates arrive through **Check for Updates…** (in the menu bar panel, or right-click the menu
  bar icon), signed with the release key.

## Privacy

- No account, no telemetry, no analytics. CleanAway uses the network for two things, and each
  can be turned off in Settings:
  - its own update check (Sparkle) to `updates.dangkhoabach.vn`;
  - App Updates, once you turn it on. It downloads the public list of all Homebrew casks from
    `formulae.brew.sh` and compares it with your apps on your Mac. For an app that names its own
    update feed, it reads that feed from the app's maker, as the app does when it checks by
    itself. When you update an app from CleanAway, it downloads the new version from the
    address its maker or that list gives. The list of your apps is never sent anywhere.
- App Updates asks over `https` only, without cookies and without saying which version you have.
  Reading the feeds has a switch of its own, and an app you exclude isn't asked about. Every
  request is made in one file,
  [`UpdateNetwork.swift`](CleanAwayApp/Updates/UpdateNetwork.swift).
- The history keeps, for the last hundred cleans, the names of what was taken and of what was
  left, in CleanAway's database on your Mac. Looking for copies reads the files it compares;
  nothing of them is kept.
- Of an iPhone or iPad backup, CleanAway reads only the device's name and model, its system
  version, the date, whether the backup is encrypted and whether it is finished; the device's
  identifier only groups its backups and is not kept. What is inside a backup is never opened.
  A backup moved to the Trash goes into the history by its device's name and date.
- What Disk Usage measured stays in memory until CleanAway quits; it is never saved. What App
  Updates was told, the versions you ignore, and which apps you updated from which version, are
  kept on your Mac.
- Intel Software makes no network request. What it found inside each app, and what you chose to
  keep for now, are kept in CleanAway's database on your Mac, so that the next look is short. An
  exported list holds names and paths from your Mac, and is only where you save it.
- Logs (`log stream --predicate 'subsystem == "com.dangkhoabach.cleanaway"'`) carry counts and
  sizes, not the names of your files.

## Limitations

- Background Items switches off only your own launch agents: one an app registered turns itself
  back on when the app opens, and one for every user needs an administrator, so those are
  switched in System Settings › Login Items.
- Removed apps are noticed in `/Applications` and `~/Applications` only; what an app kept
  elsewhere left is found when Uninstall looks for leftovers.
- Disk Usage's figures can differ from System Settings › Storage: it counts a file with several
  names, or copies that share their storage, once, and with the whole Mac it measures the data
  volume, not the read-only system volume. In iCloud Drive, and in Desktop and Documents when
  they are kept there, a file counts in full: iCloud keeps a hidden copy of each file it
  uploads that shares its storage, and lets it go when the download is removed.
- The categories of Disk Usage follow CleanAway's own rules: Apple doesn't publish how Storage in
  System Settings counts, so the figures differ. Folders only macOS can read, local snapshots and
  what the file system keeps for itself have no folder to show and are given as one figure.
- App Updates knows an app only if it names a feed or is in the catalogue of Homebrew; the rest
  are listed as having no source. Apps from the App Store are left to the App Store. The
  catalogue can be some days behind a maker, or list a version offered only to some at first.
- CleanAway replaces an app only when it can tell that the new version is the maker's. All of
  this must hold, or the app stays as it is: the file has the maker's EdDSA signature or the
  SHA-256 in the catalogue of Homebrew; it holds the same app in the version offered; the new
  version is signed by the same team and meets what the installed one asks of its updates; and
  Gatekeeper accepts it, unless it doesn't accept the installed one either and the maker's own
  signature vouches for the file. So it never replaces an app signed without a team, one that
  comes as an installer package, one only an administrator can move, one Homebrew installed, or
  one that is open: CleanAway doesn't quit your apps.
- Updating other apps was tried on macOS 27 with Apple silicon. An earlier version of macOS may
  ask you to allow CleanAway in System Settings › Privacy & Security › App Management first.
- Intel Software doesn't look into disk images, the contents of installer packages, other disks,
  virtual machines, or apps kept in Documents, Desktop, Downloads or iCloud Drive; the page says
  so too. Apple hasn't said which games keep working, so none is promised. A plug-in is listed
  because an app would need Rosetta to load it, not because one loads it now.
- Printer and scanner drivers, plug-ins and kernel extensions for Intel were only tried with
  made-up files so far.
- A file deleted for good from the Trash can't be brought back by CleanAway. It deletes only
  what it moved there itself, checked by the file's disk and identity, never something else that
  took the same name.

## How it works

- **`CleanAwayCore`** (Swift package: Foundation and GRDB): settings, the scheduler, the cleanup
  rules (what each location is, what is protected, what a project may lose, which files are
  copies of each other, what fills a folder and what each of its items may do, what kind of data
  it is), the comparison of app versions, the reading of what a program file runs on and the
  rules of what needs Rosetta, the list of what CleanAway moved to the Trash, the
  history, and the import from EasyDock. It is tested headless.
- **`CleanAwayApp`** (SwiftUI and AppKit): the menu bar panel, the main window, and the code that
  measures, moves to the Trash, uninstalls, reads launch items, and looks for updates and
  installs them.
- GRDB and Sparkle are pinned in `Package.resolved`. The names of the cache folders CleanAway
  leaves alone come from [Purge](https://github.com/jithin-sabu/purge-app). Their licenses are
  in Settings › Third-Party Software and in
  [`ThirdPartyNotices.txt`](CleanAwayApp/Resources/ThirdPartyNotices.txt).

## Build from source

Requirements: Xcode 26 or later.

```zsh
cp Local.xcconfig.example Local.xcconfig   # then pick a signing identity in it
open CleanAway.xcodeproj
```

`Local.xcconfig` (gitignored) is the project's base configuration, so the build fails until it
exists rather than silently picking an identity. The example explains the choices: ad-hoc
signing builds but makes macOS ask for the permissions again after every build, and
`./scripts/create-signing-cert.sh` makes a self-signed identity that keeps them.

Tests:

```zsh
cd CleanAwayCore && swift test
xcodebuild test -project CleanAway.xcodeproj -scheme CleanAwayApp -destination 'platform=macOS'
```

Every test that moves or deletes files does so in a temporary folder of its own. As the tests'
host the app opens a database of its own, makes no network request and starts nothing that
cleans.

`./scripts/render-pages.sh <folder>` draws every page and the menu bar panel to PNG files, in
English and light and in Vietnamese and dark, from a home folder of sample files it makes for
the purpose, so the pictures never show your own files.

The app icon is `CleanAwayApp/Resources/AppIcon.icon`, an Icon Composer document with a default,
a dark and a tinted look; Xcode also makes the icon for macOS 14 and 15 from it.
`swift scripts/generate-app-icon.swift` draws the same picture as PNG files, for use outside the
app.

Releases are built, verified and packaged locally: see [docs/release.md](docs/release.md).

## Forking

Change these before you ship your own build, so it doesn't share data or updates with the
official app:

- `PRODUCT_BUNDLE_IDENTIFIER` in the Xcode project.
- `SUFeedURL` and `SUPublicEDKey` in `CleanAwayApp/Info.plist`, with your own Sparkle key.

## Security

Please report vulnerabilities privately, as described in [SECURITY.md](SECURITY.md).

## Contributing

Issues are welcome. This is a personal project, so pull requests are read but may not be
merged.

## License

[MIT](LICENSE) for the source code. The CleanAway name and app icon are not covered by the
license; use your own for a fork.
