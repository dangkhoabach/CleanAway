# Security policy

## Reporting a vulnerability

Please report security issues privately, not in a public issue:

- **GitHub:** Security tab → **Report a vulnerability** on this repository, or
- **Contact form** on [dangkhoabach.vn](https://dangkhoabach.vn), asking for a private channel.

Include the app version (Settings), your macOS version and the steps to reproduce. You will get
a reply within a week. Please give a fix the chance to ship before you disclose the issue
publicly.

## Supported versions

Only the latest release gets security fixes. It reaches you through **Check for Updates…**, or
download it from [apps.dangkhoabach.vn/cleanaway](https://apps.dangkhoabach.vn/cleanaway).

## Scope

CleanAway moves files to the Trash, deletes for good what it moved there once it is old enough,
can run on a schedule, and can ask for an administrator's password to remove an app, so these
are in scope:

- **Deleting outside what was chosen:** any file moved to the Trash or deleted that the user did
  not select, or that a scheduled cleanup was not set to clean; a protected location (the
  user's documents, the system, CleanAway itself) reached through a link or an unusual path.
- **Deleting for good:** anything deleted permanently other than what CleanAway itself moved to
  the Trash, or what the user asked it to empty from the Trash.
- **Administrator rights:** the command run with the password doing anything but moving the
  items listed in the dialog to the Trash, or a path in it read in a way that runs something
  else.
- **Imported data:** reading EasyDock's database doing anything but reading it, or a crafted
  database there making CleanAway clean what the user did not choose.
- **Updates:** installing an update that is not signed with the release key.
- **App Updates:** any request before it is turned on, one that says which apps or versions are on
  the Mac, or one that isn't `https`; a crafted feed or catalogue making CleanAway do anything but
  show a version, a link to a web page or the text of a Homebrew command, or offer a download.
- **Updating other apps:** an app replaced without being asked for, or by one that lacks the maker's
  EdDSA signature or the SHA-256 of the catalogue, is signed by another team, or is another app or
  version than the one offered; a crafted archive writing or running anything outside the temporary
  folder it is unpacked in; an app left broken or lost when a check or a move fails.

Out of scope:

- A Mac that is already compromised, or someone using it while it is unlocked.
- Files the user selected and confirmed: the Trash keeps them until it is emptied, or until the
  period set in Settings for what CleanAway moved there.
