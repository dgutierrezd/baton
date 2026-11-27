# Baton

*Never be the reason someone is waiting.*

A macOS menu-bar partner for your workday. It links GitHub and Jira and tells you what to do, in order:

| Section | What's in it |
|---|---|
| **Ready to merge** | Your PRs approved with all checks passed and no conflicts, with a one-click **Merge…**. |
| **Ghosted** | Your PRs with failing checks, conflicts or changes requested. PRs **waiting on your review**, oldest first, plus re-reviews when new commits land after your review. **Unanswered in Slack**: DMs and @-mentions you haven't replied or reacted to (optional, see below). |
| **My tickets** | Your Jira issues in **In Progress** and **To Do** (every status in Jira's To Do category, plus "In Progress") — review/QA statuses are left out. In progress first, then the top 5 to-dos by priority and due date, each with its status chip. To-dos get a **Start…** button. Pick other statuses in **Settings → Jira statuses to show**. |
| **Done — move it** | Tickets that are behind the code: a PR merged but the ticket isn't Done, or you opened a PR but the ticket is still To Do. **Move…** shows the ticket's real transitions and pre-selects the right one. |
| **Waiting on others** | Your PRs pending review, with how long they've waited. |

**Up next** at the top is the single next best action ("Merge web#1412", "Review ana's PR · waiting 2d") with its button. The menu-bar icon shows how many things need you; it turns green when a PR is ready to merge and orange when a review has waited over two days or a ticket is past due.

Keyboard: **↑/↓** select, **⏎** opens in the browser, **⌘O** opens the ticket in the Task window, **⌘⏎** runs the primary action (Merge still asks to confirm; a ticket move always needs a menu choice), **Esc** clears the selection, **⌘R** refreshes.

PRs are linked to tickets by the Jira key (`QL-2043`) in the PR title, description or branch. Only your real Jira project keys count, so `UTF-8` isn't a ticket.

A **morning brief** notification arrives once a day ("3 to do now · 5 for later today · 2 tickets to move"), with a **Copy standup** button. Nothing is merged, moved, created or posted without your click and confirmation.

### Start work
**Start…** on a to-do (or, on hover, an In Progress ticket with no open PR) opens a sheet with an editable branch name — `<prefix>/ql-2043-short-summary`, at most ~50 characters — the repo (**Settings → Start work**, default `quilthealth/platform`) and its default branch. The prefix is the most common one in your PR branches (override it in Settings). **Create branch** then:
1. creates the branch on GitHub from the default branch (if it already exists, Baton says so and carries on);
2. if **Move to In Progress** is checked, moves the ticket to the status named "In Progress" (or the first in-progress status that isn't a review step);
3. copies `git fetch origin && git switch <branch>` to the clipboard.

### Task window
One window per ticket that replaces the tabs you keep open while working on it — built around the Jira ticket, so it's as useful to PMs, QA and designers as to developers. **Click a ticket** in the popover (or a PR row linked to one, or select it and press **⌘O**) to open it; the old "open in browser" is the ↗ hover icon and the context menu. **⌃⌥B** from anywhere opens the In Progress ticket you most recently opened or started ("where was I?"). After **Start…** creates a branch, the window opens on that ticket. Both are on by default (**Settings → Task window**).
- **Header**: key, type, priority, summary, status, due date (red when overdue), **Open in Jira**, and the same **Finish**, **Start…** and **Move** as the popover (with the same confirmations). The toolbar switches between your In Progress and To Do tickets.
- **Description**, rendered from Jira's rich text (headings, lists, code, panels, links, mentions; anything unknown as plain text). Read-only.
- **Checklist**: Jira action items and `- [ ]` / `[ ]` lines become checkboxes you tick **locally**. **Notes**: plain text, saved as you type. Both live in `~/Library/Application Support/Baton/Tasks/<KEY>.json`; nothing is written to Jira.
- **Pull requests** that mention the key (title, description or branch; including recently merged): checks, review, conflicts, age, **Open PR**, copy `git switch`, and **Merge…** when it's ready. None yet: **Start…**.
- **Waiting on**: "Waiting on ana's review · 1d", "You owe a review to lee", "Checks failing on api#12".
- **Slack**: up to 5 recent messages mentioning the key (`search.messages`, read-only), if Slack is connected.

### Standup
**Standup** in the footer writes plain text from what you actually did — no AI:
- **Yesterday** (or **Friday** on Mondays): PRs you merged, PRs you reviewed, tickets you moved in Jira.
- **Today**: what's up next (merge X, review Y) and your In Progress tickets.
- **Blocked / waiting**: your PRs waiting on review for over a day, and PRs with failing checks.

Edit it, then **Copy** — or **Post to Slack…** (asks first, with a preview) when a standup channel is set in Settings.

### Unanswered in Slack
Read-only and conservative (it prefers missing one over nagging you):
- **DMs and group DMs**: the latest message is from someone else (not a bot), older than your threshold (default 2 h), and you haven't reacted or replied in its thread.
- **@-mentions** in channels (last 3 days by default): you haven't reacted to it or written in its thread since.

Each row shows "Priya · DM · 5h" and a one-line snippet, with **Open in Slack**, and on hover **Snooze 2h** and **Mark handled**. They count toward the menu-bar number and "waiting on you". Slack is checked at most every 5 minutes, one run at a time; message text stays in memory and is never logged — only snoozed message keys are saved.

### Flow guard
Notices when you're focused and protects it — no extra permissions. Every 15 s Baton reads idle time (seconds since your last keyboard/mouse input) and watches which app is in front. **Auto** (default) starts flow after **10 minutes** active (idle < 60 s) in the same app with at most **6 switches** in 10 minutes; trips to another app under 20 s don't count against the streak, and calls (Zoom, Teams, FaceTime, Webex) never start flow. It ends after 5 min idle, a switching storm, 5 min away from the app, screen lock or sleep, or **Stop**. **Manual** only starts when you pick **Start flow → 25 min / 50 min / Until I stop**; **Off** never starts on its own.

In flow: **● 0:23** next to the menu-bar icon, music fades in, Baton holds its own notifications (delivered when flow ends), and an optional macOS Shortcut runs (e.g. one with **Set Focus → Do Not Disturb**; Settings explains how). When it ends: music fades out over ~3 s, the popover says "52 min in flow — your longest today", and an optional notification. Sessions (times, app, minutes) stay in `~/Library/Application Support/Baton/Flow/sessions.json`; Settings shows your best focus hours from the last 14 days.

Music: **Built-in lo-fi** (default, offline) is generated live — ~80 BPM swung drums, jazzy 7th/9th chords on a warm electric piano, soft bass, vinyl crackle, tape wobble, a low-pass, seeded so it keeps evolving — or **Lo-fi radio** from a stream URL (falls back to built-in if it won't play). Volume defaults to 35%.

### On-device AI (Apple Intelligence)
Free, offline, no API keys: drafting runs on your Mac with Apple's Foundation Models (macOS 26+, Apple Intelligence on). Nothing is sent, posted or changed without your click and a confirmation. **Settings → AI (on-device)** has a toggle per feature.
- **Reply…** on Unanswered in Slack: streams a draft in your voice from the thread plus any ticket/PR it mentions ("Based on: thread · QL-2049 · platform#674"). Shorter / Clearer / Kinder / Regenerate (⌘R), a no-AI **Holding reply** ("On it — I'll get back to you by …"), Copy (⏎), Open in Slack, and **Send in thread…** when the token has `chat:write`. Times it doesn't know stay `[time]`, and Send stays off until you fill them in.
- **Nudge…** on your PRs waiting over a day: Baton fills in the facts (size, checks, ticket, wait, reviewers); the model words it. Copy, or **Post comment…** (one nudge per PR per day).
- **Why?** on failing checks: reads the failed run's last 150 log lines with `gh run view --log-failed` (read-only, secrets redacted) → cause, where, suggested fix.
- **Polish** in Standup: a friendlier paragraph; if any PR or ticket reference is lost or invented, Baton keeps your original and says so.
- **Ticket check** in Start…: flags missing acceptance criteria / repro steps / design link and drafts questions for the reporter.
- **Ask Baton** (**⌃⌥A**, configurable): a floating command bar. Type or speak (on-device transcription): "what should I do next?", "finish QL-2049 and tell Ana it's ready for review", "nudge the reviewers of platform#675". Answers stream in; anything that changes something comes back as a proposal with its own Confirm (or **Do all**, confirmed once).

Live check (fake data, real on-device model): `BATON_LIVE_AI=1 swift test --filter LiveAISmoke`. Previews: `swift run BatonPreview /tmp/baton-ai ai`.

## Run
```bash
swift test
scripts/bundle.sh --install && open /Applications/Baton.app
```
Then in **Settings…**:
- **GitHub** uses your `gh` login by default (no token to paste), limited to the orgs you list (default `quilthealth`).
- **Jira** needs your site, email and an [API token](https://id.atlassian.com/manage-profile/security/api-tokens).
- **Slack** (optional) needs a user token from a small private Slack app you create (it's only visible to you):
  1. In **Settings → Accounts → How to connect Slack**, click **Copy manifest** (it lists every permission Baton needs).
  2. [api.slack.com/apps](https://api.slack.com/apps) → **Create New App** → **Paste a manifest** (under *From scratch*; skip the templates and the coding-agent box) → pick your workspace → paste → **Create**.
  3. **Install to Workspace → Allow** (an admin may need to approve). Then **OAuth & Permissions** → copy the **User OAuth Token** (`xoxp-…`, not the `xoxb-` bot token), paste it in **Settings → Slack**, and click **Test** ("Connected as … in …").
     Scopes in the manifest: `search:read`, `im:read`, `im:history`, `mpim:read`, `mpim:history`, `channels:history`, `groups:history`, `users:read`, `reactions:read`, and `chat:write` (remove it if Baton should never post).
  4. Optionally set **Unanswered after N hours**, **Look back N days**, and a **Standup channel** (empty = Copy only).

Tokens are stored in the macOS Keychain. Baton talks only to GitHub, Jira and Slack, directly from your Mac.

## Preview the popover
```bash
swift run BatonPreview /tmp/baton-preview   # PNGs of every state, light + dark, from fake sample data
```
`*-native.png` uses real AppKit controls; the others use `ImageRenderer` (buttons show as placeholders).

## Read-only live check
```bash
BATON_LIVE=1 BATON_ORGS=quilthealth swift test --filter LiveSmoke
```

## Next
Nudging reviewers and PR pre-review.
