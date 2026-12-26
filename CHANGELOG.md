# Changelog

## [Unreleased]

### Fixed
- `teems mail sync --attachments` moves files saved under a message's old 8-digit short ID into its new folder instead of downloading them again. A file it can't match to one message stays where it is.

## [0.9.0] - 2026-12-17

### Added
- `teems send <chat-or-channel> [message]` posts to a chat or channel (by ID, Teams link, name, or the person of a 1:1; `--reply-to` for a channel thread, `--stdin`), and `teems react` adds or removes a reaction (like, heart, laugh, surprised, sad, angry, an emoji, or a Teams reaction key). Both show what they will do and ask first.
- `teems mail send`, `draft`, `reply`, `reply-all` and `forward`: a preview of the recipients, subject and body, then a question (`--yes` skips it, `--dry-run` sends nothing). `--html` sends an HTML body, `--stdin` reads it, `--cc`/`--bcc` add recipients, and `--draft` saves a reply or forward in Drafts instead.
- `teems avatar [user...]` fetches and caches profile photos (`--size`, `--refresh`), printing the file path or, with `--data-uri`, a `data:` URI.
- `transcripts.skip` in the config never fetches the listed meetings: a string skips every meeting whose subject contains it, an object with a `date` only that day's. Skipped meetings are logged and don't fail the sync.
- `teems cal serve` serves the `cal ics` feed over HTTP (`/calendar.ics`, and `/health`), so the feed no longer needs outlook-cli's `outlook-calendar-server`. It listens on 127.0.0.1:8842 (`--host`, `--port`), reuses a generated feed for `--ttl` seconds (default 300) with one Graph fetch at a time, and takes the `cal ics` options plus `?days=N&days_back=M` per request (clamped to 0-366). A non-loopback `--host` needs `--allow ADDRS` (IPs or CIDR networks, or `any`); others get a 403, logged once per address, and a bad entry stops the server. The `Host` header must name the server (an IP literal or `localhost` under `0.0.0.0`), so a page cannot rebind a hostname to read the feed through your browser. `--token`, `--token-file PATH` or `TEEMS_ICS_TOKEN` moves the feed to a secret `/calendar-TOKEN.ics` path, compared in constant time and redacted from the log. Connections are capped and their reads bounded, it never opens Safari, and it logs one line per request to stderr, with a failed feed's error class and message (the client gets a generic 500).
- `teems chats --unread --deck` and `teems mail list --unread --deck` print a pi-boehsline canvas `triage-deck` widget spec (one JSON object on stdout, warnings on stderr), at most 25 items, newest first. A chat item has the topic (or, for a 1:1, the other person's name), a `1:1`/`Group`/`Meeting` badge, the chat ID and type, the latest sender and their last five messages, and a Draft reply prompt naming the chat (no Mark read, since teems has no command to mark a chat read); channels are left out. A mail item has the subject, sender, preview, Outlook on the web link, Internet Message-ID, a `Flagged` badge, and Archive, Mark read and Trash buttons that carry the short ID `teems mail read` takes. Senders' photos come from the avatar cache at 48x48 and are left out when they cannot be fetched or run over 32 KB; a sender with no photo is remembered for a day and not asked again until then. Prompts quote the title (one line, at most 80 characters, without quotes of any script, brackets, braces, angle brackets or backticks), and only the 25 most recently active chats are read. `--workspace NAME` sets each item's chip (left out unless it is 1-40 letters, digits, spaces, dots, dashes or underscores), e.g. `teems chats --unread --deck --workspace Acme`. `--deck` never marks anything read.
- `TEEMS_NO_INTERACTIVE=1` (or `true`/`yes`) and the global `--no-interactive` flag, for pollers, launchd and cron: teems never signs in on its own. The silent HTTP refreshes still run, with 5 second timeouts, but the headless helper, AppleScript and Safari never do, and `teems auth login` refuses. When a sign-in is needed the command exits 3 and prints `teems: sign-in needed (run: teems auth login)` on stderr, and with `--json` stdout holds only `{"error":"sign_in_needed"}`. Other errors still exit 1; the exit codes are in the README and `teems help`.
- `teems auth status --json` prints `{"authenticated":bool,"token_age_hours":n,"sign_in_needed":bool}`.
- A failed token refresh logs the Entra error and its `AADSTS` codes under `--verbose` (never the description), and `AADSTS700084` warns "Teams web token hit its 24 h limit (AADSTS700084); sign in again": the Teams web client is a single-page app, so its refresh tokens stop 24 hours after the interactive sign-in however often they are refreshed.

### Fixed
- The short mail ID cache (`mail-ids.json`) is written atomically and readable only by you.

## [0.8.0] - 2026-10-28

### Added
- `teems meet [minutes]` puts a Teams meeting on your calendar, starting now for 30 minutes unless `--at` and the minutes say otherwise, and prints its join link alone on stdout. `--title` names it, it opens the link here to join, since people from organizations yours does not trust wait in the lobby until a member of yours joins (`--no-open` skips that), `--copy` copies the link, and `--json` gives the event. `--with` invites people after asking, since Exchange emails each an invitation (`--yes` skips the question).
- `teems cal create --start now`, and `--start` may be left out for now.

## [0.7.0] - 2026-10-28

### Added
- `teems mail thread <id>` lists every message in a message's conversation, from any folder, oldest first, with the folder each sits in (`--tsv`, `--json`). `--full` prints them all as `read` does, Purview and S/MIME labels included, and `--full --decrypt` opens the S/MIME messages with the PIV card on the way.
- `--thread` on the triage commands (`mark-read`, `flag`, `archive`, `move`, `delete` and the rest) takes in the rest of each named message's conversation, skipping messages in Sent Items, Drafts, Deleted Items and Junk Email unless named. It is confirmed like a selection, and `--dry-run` lists it.

- `teems mail open <id>` opens a message in Outlook on the web, which can show Purview protected mail; `--print` prints the link instead.

### Changed
- Purview protected mail now reads "Protected by Purview; open in Outlook on the web", and `read`, `thread --full` and synced Markdown give its Outlook on the web link (an `Open:` line in the headers), where Exchange decrypts it.

### Fixed
- `teems mail sync` now labels S/MIME encrypted mail that Exchange wraps as TNEF, which is most of it: its headers do not say S/MIME and Graph reports no attachments, so sync lists the attachments of a message with no body and looks for an `smime.p7m` envelope. The envelope is not listed or saved as a file. Files synced before keep their old content until the message changes.

## [0.6.0] - 2026-10-27

### Added
- `teems mail rules` lists Inbox rules with what each does, and `rules add`, `enable`, `disable` and `delete` manage them. A new rule takes conditions (`--from`, `--sent-to`, `--subject`, `--body`) and actions (`--move-to`, `--copy-to`, `--mark-read`, `--category`, `--importance`, `--delete`, `--stop`), and `--dry-run` shows it first. Rules never forward or redirect mail, and a forwarding rule made elsewhere is not turned on.
- `teems mail read --decrypt` opens S/MIME encrypted mail with the PIV card (or any keychain identity) through macOS's `security cms -D`, which asks for the PIN. The decrypted message shows like any other: HTML or text body, links, attachment names, and a note when it was also signed (the signature is unwrapped, not checked). Plaintext never touches the disk. Without `--decrypt`, an encrypted message is labelled instead of showing an empty body.
- Purview (rights-managed) mail is labelled "Protected by Purview; open in Outlook" in `teems mail read` (`encryption` in `--json`), and synced Markdown of protected mail gets that note above the body plus a `protection:` frontmatter field. Graph's `hasAttachments` is unreliable for such mail, so protection is read from the internet headers, which makes a full sync download more.

### Changed
- `teems mail read` leaves out the `Categories:` line when a message has none.

## [0.5.0] - 2026-10-26

### Added
- `teems mail` triage: `mark-read`, `mark-unread`, `flag` (with `--due YYYY-MM-DD`, `today`, `tomorrow` or a weekday), `unflag`, `archive`, `move --to FOLDER`, and `delete` (to Deleted Items; nothing is purged). They take message IDs, or a selection: `--search QUERY` (optionally in `--folder`) or `--folder NAME` with `--unread`/`--flagged`, up to 1,000 messages. A selection asks before changing anything (`--yes` skips the question, and without a terminal is required), and `--dry-run` lists the messages instead. One message failing does not stop the rest. Nothing sends mail.
- `teems mail list --flagged` lists flagged messages, and the table marks them.

## [0.4.0] - 2026-10-20

### Added
- `teems mail`, read-only Outlook mail over Microsoft Graph with the same tokens as the rest of teems. `list [folder] [count]` (alias `recent`) shows the newest messages, with `--unread` for unread only. `read <id>` prints headers and a plain-text body with a numbered list of links (tracking redirects such as Safe Links unwrapped), or the raw HTML with `--html`. `folders` shows unread and total counts, and `search <query>` runs a KQL `$search`, optionally limited to one folder. List and search IDs are short handles that `read` accepts. Reading a message does not mark it read.
- `teems mail sync [folder...]` keeps one Markdown file per message plus an `index.json` per folder, fetching only changes after the first run (Graph delta). It is safe to run from launchd: `--no-login` never opens Safari, a lock prevents overlapping runs, and the index is only rewritten when something changed. Messages that leave a folder keep their file and get `removed_at` in the index. Files written by the AppleScript outlook-cli sync in the same directory are adopted, matched on received time, subject and sender, instead of being duplicated. `--attachments` also downloads file attachments.
- `teems cal ics` prints the calendar as an iCalendar feed (default 7 days back through 60 ahead; `--days`, `--days-back`), with attendees, responses, descriptions and Teams join links. `--exclude-attendee` leaves out events given addresses organize or have accepted, `--name` sets the calendar name, and `--no-login` keeps it from opening Safari. `--all-calendars` adds the user's other calendars; one that refuses access (free/busy rights only, owner gone) is skipped with a warning, but the default calendar never is. This replaces the outlook-cli calendar feed, which stopped updating when Outlook lost EWS.

### Fixed
- `teems sync` no longer merges different chats into one folder. Folder names used to identify generic chats ("Group Chat", "1:1 Chat") by the first 20 characters of the chat ID, which every 1:1 chat with the same person starts with, and named chats by their title alone. New chats, and chats whose title or type changes, now get a folder name ending with the chat's full ID. A name already used by another chat is never handed out, and a name that would still clash (IDs differing only in letter case on a case-insensitive filesystem) falls back to the ID plus a hash.
- 1:1 chats are classified as 1:1 chats (`dms/`, "1:1 Chat") instead of group chats.
- Piping a command into something that stops reading early (`teems help | head`) exits quietly instead of printing "Unexpected error: Broken pipe" and logging it. The same holds when stderr's reader is gone.
- Started without a locale (launchd, `env -i`), teems read its files as US-ASCII and failed on any non-ASCII name it had saved, and arguments with accents matched nothing. It now reads files and arguments as UTF-8 regardless of locale.

### Changed
- Existing chat folders keep their names when only one chat uses them, so links into the sync folder keep working. 1:1 chats an older version filed under `groups/` move to `dms/`. `teems sync --migrate-dirs` renames every folder to the full-ID naming and writes an old to new map to `sync/dir-maps/`.
- `teems sync` detaches folders that an older version gave to more than one chat that has synced into them. The folders and their files are left untouched (the path is recorded as `legacy_shared_dir` in `sync_state.json`). Each affected chat gets its own folder and re-fetches history back to the oldest message in the old folder, or `--since` days if that is earlier. `teems sync --chat ID` only detaches that chat. Chats that never synced don't count toward a folder being shared.
- `teems sync` lists each folder move as old → new, warns when the new folder already exists and the old one is left in place, and keeps listing old shared folders while they are still on disk. `teems sync --dry-run` previews every folder move and detach without changing anything.

## [0.3.4] - 2026-10-05

### Added
- `teems cal create --all-day --end YYYY-MM-DD` creates one multi-day all-day event. `--end` is the last day, inclusive (like `teems ooo --end`), so `--date 2026-11-12 --end 2026-11-13` covers both days. Leaving out `--end` still creates a single-day event.
- `teems cal create --all-day --start YYYY-MM-DD` works as an alias for `--date`.

### Changed
- `teems cal create --all-day` now rejects options it used to silently ignore: `--duration`, an `--end` before the first day, a time of day in `--start` or `--end`, and `--date` combined with `--start`.
- The created-event summary shows the date range of a multi-day all-day event (`2026-11-12 to 2026-11-13 (all day)`).

### Fixed
- `teems cal --help` examples that continue onto a second line render as two lines instead of being run together.

## [0.3.3] - 2026-10-02

### Added
- Inline images (screenshots pasted into a message) are no longer dropped when message HTML is stripped. `teems messages` lists them under the message, and `--json` includes an `images` array with the AMS URL, full-size URL, alt text, and dimensions.
- `teems messages --download` saves inline images alongside file attachments, fetching the original-resolution AMS view (falling back to the message's preview URL) with the skype token. The token is only sent to Teams/AMS hosts over HTTPS and is dropped on redirects elsewhere.
- `teems sync` records inline images in `messages.json` and renders `[image: alt (WxH)]` placeholders in `messages.md`. `teems sync --images` downloads them into each chat's `images/` directory, links them from `messages.md`, and backfills already-synced chats.

### Fixed
- `teems messages <teams-url>` for a message in a group or 1:1 chat no longer fails with "Failed to fetch message"; those chats have no reply threads, so the replies endpoint's 404 now means no replies.
- `teems messages --json <teams-url>` no longer crashes with "no implicit conversion from nil to integer" after printing the thread.

## [0.3.2] - 2026-09-29

### Added
- `teems transcripts sync` discovers calendar Teams meetings and downloads available WebVTT transcripts into a private XDG data directory. The first run scans 30 days; subsequent runs scan seven, with an idempotent manifest and catch-up after time away. `--date`, `--since`, and `--dry-run` are supported. Recordings and audio are not downloaded.
- Transcript sync writes speaker-turn Markdown copies to `~/.local/share/teems/transcripts-md/` for local search indexes such as qmd.
- Transcript sync can run a `transcripts.post_sync_command` from `config.json` (for example, a qmd index refresh) after a sync that changed Markdown. The command gets the changed paths in `TEEMS_TRANSCRIPTS_*` environment variables, is bounded by `post_sync_timeout` (default 300 seconds), and warns rather than failing the sync. `--no-post-sync` skips it for one run.
- Transcript sync keeps one transcript per recording, so meetings that were restarted mid-session no longer lose the later recording's transcript. Existing per-meeting downloads are reused when identical rather than duplicated.
- `teems meeting --json` prints call events, recording links, and transcript markers as JSON (the option was documented but ignored).
- `teems meeting --transcript --recording-url URL` downloads the transcript for a specific recording in the meeting instead of the first one.

## [0.3.1] - 2026-09-02

### Added
- `teems meeting --date YYYY-MM-DD` - Pick a single occurrence of a recurring meeting series by date. Filters call events, recordings, transcripts, and chat messages to that day in the user's local timezone, so iterating multiple days from the same series is a one-liner shell loop. Errors when nothing matches.
- `teems meeting --date` automatically paginates the chat thread via `_metadata.backwardLink` until the page covers the requested date — using `lastCompleteSegmentStartTime` as the boundary cursor so pages with interleaved old replies/system messages don't terminate pagination prematurely. Capped at 50 pages of 200 messages as a safety net; cap-hit surfaces a user-visible error. API errors mid-pagination now exit non-zero instead of rendering partial data as success.
- `teems messages <teams-url>` now treats a message permalink as a thread root: it fetches the linked message and its replies and renders them with a `--- N replies ---` separator (modelled after `slk view`). Falls back to listing recent messages when the URL has no message ID.

### Fixed
- `teems auth login` no longer hangs and then fails on a first login. The Safari OAuth flow read its tenant from `tokens.json` and bailed when it was absent, so the flow that obtains tokens required tokens to already exist; it now falls back to the `common` tenant. The redirect poll also assumed silent SSO with a 12-second budget, which never survived an account picker, MFA, or a PIV/CAC certificate prompt — it now polls every tab for three minutes and prints a visible "waiting for sign-in" notice instead of sitting silent
- `teems auth login` records the tenant the token was actually issued for instead of the placeholder used to start the flow, so refreshes and the headless helper use the tenant-specific endpoint
- Interrupting a command that is waiting on a child process (Safari sign-in, the headless helper, or the Swift compile) no longer prints `Open3` reader-thread `IOError` backtraces before exiting
- `teems org` no longer hangs when the manager chain contains a cycle; cycle detection breaks the walk on the first repeated manager

## [0.3.0] - 2026-04-23

### Added
- `teems meeting --audio` - Download audio-only M4A alongside or instead of video (ideal for transcription)
- `teems meeting --no-video` - Skip the video download for audio-only output
- `teems ooo` now supports timed schedules via `--start`/`--end` (e.g., "today 14:00") in addition to all-day dates
- `teems ooo --invite` - Override the configured notify list for a single invocation

### Changed
- Recording, audio, and transcript files share a common base name derived from the SharePoint file (e.g., `2026-01-20 - Team Sync.mp4`/`.m4a`/`.vtt`)

### Fixed
- `teems meeting` shows call duration once on the event header instead of repeating it per participant

## [0.2.0] - 2026-04-14

### Added
- `teems meeting` - View meeting details, download transcripts, and download recordings
- Auto-authentication when tokens are missing or expired (no manual `auth login` needed)

### Fixed
- `teems cal delete` now uses configured endpoints instead of hardcoded defaults

## [0.1.0] - 2026-04-10

### Added
- `teems auth login` - Headless, Safari OAuth, and Safari-based token extraction
- `teems auth status` - Show authentication status
- `teems auth logout` - Clear stored tokens
- `teems channels` - List joined teams and channels
- `teems chats` - List recent chats
- `teems messages` - Read messages from channels and chats
- `teems cal` - List calendar events, view details, accept/decline/tentative
- `teems cal create` - Create calendar events with attendees, rooms, and all-day support
- `teems cal delete` - Delete calendar events
- `teems activity` - Show activity feed (mentions, reactions, calendar)
- `teems who` - Look up user profiles
- `teems org` - Show org chart
- `teems ooo` - Manage out-of-office (auto-reply, status, presence, calendar event)
- `teems status` - View and manage presence status
- `teems sync` - Sync chat history locally
- Automatic token refresh via OIDC
- Configurable API endpoints for commercial and GCC environments
- JSON output support with `--json` flag
- Pure Ruby implementation with no runtime dependencies
